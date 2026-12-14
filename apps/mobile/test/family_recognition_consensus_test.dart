import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:momentnest_mobile/family_controller.dart';
import 'package:momentnest_mobile/family_models.dart';
import 'package:momentnest_mobile/models.dart';
import 'package:momentnest_mobile/transfer_controller.dart';
import 'family_initialization_test.dart' as initialization;
import 'family_test.dart' as fixture;

List<double> angleVector(int degrees) => [
  cos(degrees * pi / 180),
  sin(degrees * pi / 180),
  ...List.filled(126, 0.0),
];
Json consensusFace(String id, int degrees, {bool review = false}) => {
  ...fixture.localFace(id, angleVector(degrees)),
  if (review) 'reviewRequired': true,
};
FamilyAsset cachedAsset(String id, List<Json> faces) => FamilyAsset({
  'id': id,
  '_localId': id,
  'faceState': 'done',
  '_faceModel': 'sface-mobile-v1',
  'faces': faces,
});

class ConsensusCase {
  const ConsensusCase(
    this.name,
    this.references,
    this.targets,
    this.expected, {
    this.targetReview = false,
    this.manual,
    this.previous,
  });
  final String name;
  final List<(int, int, bool)> references;
  final List<int> targets;
  final String? expected, manual, previous;
  final bool targetReview;
}

class CacheOnlyTransfer extends TransferController {
  int inspections = 0;
  @override
  Future<Json> inspectPhoto(AssetEntity asset, {bool useCache = false}) async {
    inspections++;
    throw StateError('缓存匹配不能重新读取原图或计算指纹。');
  }
}

class ConsensusController extends FamilyController {
  ConsensusController(super.transfer, {super.store, super.mediaResolver});
  final classified = <String, int>{};
  void Function(FamilyAsset)? onClassified;
  @override
  void classify(FamilyAsset asset) {
    super.classify(asset);
    classified.update(asset.id, (value) => value + 1, ifAbsent: () => 1);
    onClassified?.call(asset);
  }
}

class ConsensusStore extends initialization.InitializationStore {
  bool failWrites = false;
  @override
  Future<void> setPreference(String key, Object? value) async {
    if (failWrites) throw StateError('合成存储写入失败');
    await super.setPreference(key, jsonDecode(jsonEncode(value)));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const cases = [
    ConsensusCase('单参考弱相似保持待核对', [(0, 0, false)], [60], null),
    ConsensusCase('单参考强相似仅为候选', [(0, 0, false)], [0], 'candidate'),
    ConsensusCase(
      '双独立弱支持进入候选',
      [(0, 0, false), (1, 10, false)],
      [60],
      'candidate',
    ),
    ConsensusCase(
      '双独立强支持可自动加入',
      [(0, 0, false), (1, 10, false)],
      [5],
      'included',
    ),
    ConsensusCase(
      '同一参考照片多脸不能凑弱支持',
      [(0, 0, false), (0, 10, false)],
      [60],
      null,
    ),
    ConsensusCase(
      '同一参考照片多脸不能自动加入',
      [(0, 0, false), (0, 10, false)],
      [5],
      'candidate',
    ),
    ConsensusCase(
      '不同目标脸的弱命中不能凑共识',
      [(0, 0, false), (1, 180, false)],
      [60, 120],
      null,
    ),
    ConsensusCase(
      '不同目标脸的强命中不能自动加入',
      [(0, 0, false), (1, 90, false)],
      [0, 90],
      'candidate',
    ),
    ConsensusCase(
      '补检参考只贡献候选',
      [(0, 0, false), (1, 10, true)],
      [5],
      'candidate',
    ),
    ConsensusCase(
      '补检目标只贡献候选',
      [(0, 0, false), (1, 10, false)],
      [5],
      'candidate',
      targetReview: true,
    ),
    ConsensusCase(
      '旧弱候选按缓存降为待核对',
      [(0, 0, false)],
      [60],
      null,
      previous: 'candidate',
    ),
    ConsensusCase(
      '旧单参考自动加入按缓存降为候选',
      [(0, 0, false)],
      [0],
      'candidate',
      previous: 'included',
    ),
    ConsensusCase(
      '人工加入不降级',
      [(0, 0, false)],
      [60],
      'included',
      manual: 'included',
    ),
    ConsensusCase(
      '人工排除不重新加入',
      [(0, 0, false), (1, 10, false)],
      [5],
      'excluded',
      manual: 'excluded',
    ),
  ];

  for (final scenario in cases) {
    test('共识：${scenario.name}', () async {
      final transfer = CacheOnlyTransfer();
      var originalReads = 0;
      final model = ConsensusController(
        transfer,
        mediaResolver: (_) async {
          originalReads++;
          throw StateError('缓存匹配不能请求原文件。');
        },
      );
      addTearDown(() {
        model.dispose();
        transfer.dispose();
      });
      final references = <Json>[];
      for (var index = 0; index < scenario.references.length; index++) {
        final reference = scenario.references[index],
            assetId = 'reference-${scenario.references[index].$1}';
        final asset = model.assets.putIfAbsent(
          assetId,
          () => cachedAsset(assetId, []),
        );
        final faces = asset.faces;
        faces.add(
          consensusFace('face-$index', reference.$2, review: reference.$3),
        );
        asset.data['faces'] = faces;
        references.add({'assetId': assetId, 'faceId': 'face-$index'});
      }
      model.babies['baby'] = BabyProfile({
        ...fixture.profile().data,
        'referenceFaces': references,
      });
      final target = cachedAsset('target', [
        for (var index = 0; index < scenario.targets.length; index++)
          consensusFace(
            'target-$index',
            scenario.targets[index],
            review: scenario.targetReview,
          ),
      ]);
      model.assets[target.id] = target;
      if (scenario.previous != null) {
        model.decisions['baby:target'] = {
          'babyId': 'baby',
          'assetId': 'target',
          'origin': 'recognition',
          'state': scenario.previous,
          'score': 1,
        };
      }
      if (scenario.manual != null) {
        await model.decide('baby', 'target', scenario.manual!);
      }
      await model.rematchCached();
      expect(model.decision('baby', 'target'), scenario.expected);
      if (scenario.manual != null) {
        expect(model.decisions['baby:target']!['origin'], 'manual');
      }
      expect(transfer.inspections, 0);
      expect(originalReads, 0);
      for (final asset in model.assets.values) {
        expect(asset.faces.any((face) => face.containsKey('assetId')), isFalse);
      }
    });
  }

  group('缓存持久化与参考变更', () {
    const directoryChannel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late ConsensusStore store;
    late CacheOnlyTransfer transfer;
    late ConsensusController model;
    var originalReads = 0, nativeDetections = 0;

    setUp(() async {
      final directory = await Directory.systemTemp.createTemp(
        'momentnest-consensus-',
      );
      store = ConsensusStore();
      transfer = CacheOnlyTransfer();
      originalReads = 0;
      nativeDetections = 0;
      messenger.setMockMethodCallHandler(
        directoryChannel,
        (_) async => directory.path,
      );
      messenger.setMockMethodCallHandler(FamilyController.channel, (
        call,
      ) async {
        if (call.method == 'ready') return {'ready': true};
        if (call.method == 'analyze') nativeDetections++;
        throw StateError('缓存匹配不能调用原生检测。');
      });
      model = ConsensusController(
        transfer,
        store: store,
        mediaResolver: (_) async {
          originalReads++;
          throw StateError('缓存匹配不能请求原文件。');
        },
      );
      store.values['family-babies'] = [fixture.profile().data];
      store.values['family-assets'] = [
        cachedAsset('reference', [consensusFace('face', 0)]).data,
        cachedAsset('target', [consensusFace('face', 0)]).data,
      ];
      store.values['family-decisions'] = [
        {
          'id': 'baby-target',
          'babyId': 'baby',
          'assetId': 'target',
          'origin': 'recognition',
          'state': 'included',
          'score': 1,
        },
      ];
      store.values['family-growth-watermark:baby'] = false;
      await model.initialize();
      expect(model.ready, isTrue);
    });

    tearDown(() {
      model.dispose();
      transfer.dispose();
      messenger.setMockMethodCallHandler(directoryChannel, null);
      messenger.setMockMethodCallHandler(FamilyController.channel, null);
    });

    test('手动重匹配保存新规则结果，重新初始化可恢复且不重新分析原图', () async {
      await model.rematchCached();
      expect(model.decision('baby', 'target'), 'candidate');
      final saved = (store.values['family-decisions'] as List).cast<Map>();
      expect(
        saved.singleWhere((item) => item['assetId'] == 'target')['state'],
        'candidate',
      );
      final restored = FamilyController(transfer, store: store);
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.decision('baby', 'target'), 'candidate');
      expect(restored.growthWatermarkVisible('baby'), isFalse);
      expect(nativeDetections, 0);
      expect(originalReads, 0);
      expect(transfer.inspections, 0);
    });

    test('持久化失败结束匹配状态并允许重试，不把未保存结果当恢复记录', () async {
      store.failWrites = true;
      await expectLater(model.rematchCached(), throwsStateError);
      expect(model.matching, isFalse);
      expect(
        (store.values['family-decisions'] as List).single['state'],
        'included',
      );
      store.failWrites = false;
      await model.rematchCached();
      final restored = FamilyController(transfer, store: store);
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.decision('baby', 'target'), 'candidate');
      expect(restored.growthWatermarkVisible('baby'), isFalse);
    });

    test('关闭自动加入仍重新评价旧弱候选，充分证据只生成候选', () async {
      model.babies['baby']!.data['autoMatch'] = false;
      model.assets['target']!.data['faces'] = [consensusFace('face', 60)];
      model.decisions['baby:target']!['state'] = 'candidate';
      await model.rematchCached();
      expect(model.decision('baby', 'target'), isNull);
      model.assets['second'] = cachedAsset('second', [
        consensusFace('face', 10),
      ]);
      model.babies['baby']!.data['referenceFaces'] = [
        {'assetId': 'reference', 'faceId': 'face'},
        {'assetId': 'second', 'faceId': 'face'},
      ];
      model.assets['target']!.data['faces'] = [consensusFace('face', 5)];
      await model.rematchCached();
      expect(model.decision('baby', 'target'), 'candidate');
    });

    test('新增或移除第二独立参考仅使用缓存，归属随共识重新评价', () async {
      await model.rematchCached();
      expect(model.decision('baby', 'target'), 'candidate');
      final second = cachedAsset('second', [consensusFace('face', 10)]);
      model.assets[second.id] = second;
      await model.reference(model.babies['baby']!, second, second.faces.single);
      expect(model.decision('baby', 'target'), 'included');
      await model.removeReference(model.babies['baby']!, {
        'assetId': 'second',
        'faceId': 'face',
      });
      expect(model.decision('baby', 'target'), 'candidate');
      expect(model.decision('baby', 'second'), 'included');
      expect(nativeDetections, 0);
      expect(originalReads, 0);
      expect(transfer.inspections, 0);
    });

    test('匹配让出期间排除有效参考会重评已经处理的目标，人工结果保持不变', () async {
      model.assets['second'] = cachedAsset('second', [
        consensusFace('face', 10),
      ]);
      model.babies['baby']!.data['referenceFaces'] = [
        {'assetId': 'reference', 'faceId': 'face'},
        {'assetId': 'second', 'faceId': 'face'},
      ];
      for (var index = 0; index < 90; index++) {
        final id = 'target-$index';
        model.assets[id] = cachedAsset(id, [consensusFace('face', 5)]);
      }
      await model.decide('baby', 'target-89', 'included');
      final manual = Map.of(model.decisions['baby:target-89']!);
      final entered = Completer<void>();
      model.onClassified = (asset) {
        if (asset.id == 'target-5' && !entered.isCompleted) entered.complete();
      };
      final matching = model.rematchCached();
      await entered.future;
      expect(model.decision('baby', 'target-5'), 'included');
      await model.decide('baby', 'reference', 'excluded');
      await matching;
      expect(model.classified['target-5'], greaterThanOrEqualTo(2));
      expect(model.decision('baby', 'target-5'), 'candidate');
      expect(model.decision('baby', 'target-88'), 'candidate');
      expect(model.decisions['baby:target-89'], manual);
      expect(model.decision('baby', 'reference'), 'excluded');
      final saved = (store.values['family-decisions'] as List).cast<Map>();
      expect(
        saved.singleWhere((item) => item['assetId'] == 'target-5')['state'],
        'candidate',
      );
      model.classified.clear();
      await model.decide('baby', 'target-50', 'excluded');
      expect(model.classified, isEmpty, reason: '普通归属决定不能触发整库重新匹配。');
      expect(nativeDetections, 0);
      expect(originalReads, 0);
    });
  });
}
