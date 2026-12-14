import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:momentnest_mobile/family_controller.dart';
import 'package:momentnest_mobile/family_models.dart';
import 'package:momentnest_mobile/models.dart';
import 'package:momentnest_mobile/transfer_controller.dart';
import 'family_test.dart' as fixture;

List<double> vector(double similarity) => [
  similarity,
  sqrt(1 - similarity * similarity),
  ...List.filled(126, 0.0),
];
Json face({String id = 'face', double similarity = 1, bool review = false}) => {
  ...fixture.localFace(id, vector(similarity)),
  if (review) 'reviewRequired': true,
};
FamilyAsset localAsset(String id, {List<Json>? faces}) => FamilyAsset({
  'id': id,
  '_localId': id,
  'faces': faces ?? [face()],
});

FamilyController modelWithReference() {
  final transfer = TransferController();
  final model = FamilyController(transfer);
  model.babies['baby'] = fixture.profile();
  model.assets.addAll({
    'reference': localAsset('reference'),
    'target': localAsset('target'),
  });
  addTearDown(() {
    model.dispose();
    transfer.dispose();
  });
  return model;
}

void main() {
  test('有限但溢出的128维特征不能被NaN钳制成满分', () {
    final huge = List<double>.filled(128, 1e308);
    expect(huge.every((value) => value.isFinite), isTrue);
    expect(cosineSimilarity(huge, huge), -1);
    expect(cosineSimilarity(vector(1), vector(1)), 1);
    expect(cosineSimilarity(vector(1), vector(0.7)), closeTo(0.7, 1e-12));
    expect(recognitionState(0.65), 'included');
    expect(recognitionState(0.4), 'candidate');
    expect(recognitionState(0.399), isNull);
    final model = modelWithReference();
    model.assets['reference']!.data['faces'] = [
      fixture.localFace('face', huge),
    ];
    model.assets['target']!.data['faces'] = [fixture.localFace('face', huge)];
    model.classify(model.assets['target']!);
    expect(model.decision('baby', 'target'), isNull);
  });

  test('参考和目标共用完整框与检测分数门禁，缺失或异常输入不自动匹配', () {
    final model = modelWithReference();
    final invalid = <Json>[
      {...face(), 'score': 0.49},
      {...face(), 'score': double.nan},
      {...face(), 'x': -0.1},
      {...face(), 'y': double.infinity},
      {...face(), 'width': 0},
      {...face(), 'height': -0.1},
      {...face(), 'x': 0.9, 'width': 0.2},
      {...face(), 'y': 0.9, 'height': 0.2},
      {...face()}..remove('score'),
      {...face()}..remove('width'),
      {...face(), 'embedding': List.filled(128, 0.0)},
      {...face(), 'embedding': List.filled(127, 1.0)},
      {
        ...face(),
        'embedding': [double.nan, ...List.filled(127, 0.0)],
      },
    ];
    expect(model.canReferenceFace({...face(), 'score': 0.5}), isTrue);
    expect(model.canReferenceFace({...face(), 'x': 0.7, 'width': 0.3}), isTrue);
    for (final invalidFace in invalid) {
      expect(model.canReferenceFace(invalidFace), isFalse);
      model.assets['target']!.data['faces'] = [invalidFace];
      model.classify(model.assets['target']!);
      expect(model.decision('baby', 'target'), isNull);
      model.assets['reference']!.data['faces'] = [invalidFace];
      model.assets['target']!.data['faces'] = [face()];
      model.classify(model.assets['target']!);
      expect(model.decision('baby', 'target'), isNull);
      expect(model.validReferenceCount(model.babies['baby']!), 0);
      model.assets['reference']!.data['faces'] = [face()];
    }
  });

  for (final invalidation in [
    'authorization',
    'missing-face',
    'invalid-face',
    'empty-reference',
  ]) {
    test('参考因$invalidation失效时撤回旧自动决定，人工加入和排除保持不变', () {
      final model = modelWithReference();
      final target = model.assets['target']!;
      model.classify(target);
      expect(model.decision('baby', 'target'), 'candidate');
      for (final state in ['included', 'excluded']) {
        final id = 'manual-$state';
        model.assets[id] = localAsset(id);
        model.decisions['baby:$id'] = {
          'state': state,
          'origin': 'manual',
          'updatedAt': 'retained',
        };
      }
      final manual = {
        'baby:manual-included': Map.of(
          model.decisions['baby:manual-included']!,
        ),
        'baby:manual-excluded': Map.of(
          model.decisions['baby:manual-excluded']!,
        ),
      };
      switch (invalidation) {
        case 'authorization':
          model.assets['reference']!.data['_authorized'] = false;
        case 'missing-face':
          model.assets['reference']!.data['faces'] = [face(id: 'different')];
        case 'invalid-face':
          model.assets['reference']!.data['faces'] = [
            {...face(), 'width': 0},
          ];
        case 'empty-reference':
          model.babies['baby']!.data['referenceFaces'] = <Json>[];
      }
      model.classify(target);
      model.classify(model.assets['manual-included']!);
      model.classify(model.assets['manual-excluded']!);
      expect(model.decision('baby', 'target'), isNull);
      expect(
        model.decisions['baby:manual-included'],
        manual['baby:manual-included'],
      );
      expect(
        model.decisions['baby:manual-excluded'],
        manual['baby:manual-excluded'],
      );
      expect(model.validReferenceCount(model.babies['baby']!), 0);
    });
  }

  test('自动匹配关闭后也不保留已经失去参考支持的旧自动候选', () {
    final model = modelWithReference();
    model.classify(model.assets['target']!);
    model.babies['baby']!.data['autoMatch'] = false;
    model.classify(model.assets['target']!);
    expect(model.decision('baby', 'target'), 'candidate');
    model.assets['reference']!.data['_authorized'] = false;
    model.classify(model.assets['target']!);
    expect(model.decision('baby', 'target'), isNull);
  });

  test('人工排除的参考不再提供该宝宝正证据，但不改变其他宝宝参考和人工决定', () {
    final model = modelWithReference();
    model.babies['other'] = BabyProfile({
      ...fixture.profile().data,
      'id': 'other',
    });
    final target = model.assets['target']!;
    model.classify(target);
    expect(model.decision('baby', 'target'), 'candidate');
    expect(model.decision('other', 'target'), 'candidate');
    model.decisions['baby:reference'] = {
      'origin': 'manual',
      'state': 'excluded',
      'updatedAt': 'retained',
    };
    final manual = Map.of(model.decisions['baby:reference']!);
    model.classify(target);
    model.classify(model.assets['reference']!);
    expect(model.validReferenceCount(model.babies['baby']!), 0);
    expect(model.validReferenceCount(model.babies['other']!), 1);
    expect(model.decision('baby', 'target'), isNull);
    expect(model.decision('other', 'target'), 'candidate');
    expect(model.decisions['baby:reference'], manual);
  });

  test('排除一份参考后其余有效参考仍可参与，不学习整张排除照片的人脸', () {
    final model = modelWithReference();
    model.assets['another'] = localAsset('another');
    model.babies['baby']!.data['referenceFaces'] = [
      {'assetId': 'reference', 'faceId': 'face'},
      {'assetId': 'another', 'faceId': 'face'},
    ];
    model.decisions['baby:reference'] = {
      'origin': 'manual',
      'state': 'excluded',
    };
    model.classify(model.assets['target']!);
    expect(model.validReferenceCount(model.babies['baby']!), 1);
    expect(model.decision('baby', 'target'), 'candidate');
  });

  test('待复核目标脸或参考脸的强相似仅进入候选，正常有效输入沿用原规则', () {
    final model = modelWithReference();
    final target = model.assets['target']!;
    target.data['faces'] = [face(review: true)];
    model.classify(target);
    expect(model.decision('baby', 'target'), 'candidate');
    target.data['faces'] = [face()];
    model.assets['reference']!.data['faces'] = [face(review: true)];
    model.classify(target);
    expect(model.decision('baby', 'target'), 'candidate');
    model.assets['reference']!.data['faces'] = [face()];
    target.data['faces'] = [face(similarity: 0.7)];
    model.classify(target);
    expect(model.decision('baby', 'target'), 'candidate');
    target.data['faces'] = [face(similarity: 0.5)];
    model.classify(target);
    expect(model.decision('baby', 'target'), isNull);
  });

  test('合照中的待复核脸不阻断另一张正常人脸提供有效强匹配', () {
    final model = modelWithReference();
    model.assets['another'] = localAsset('another');
    model.babies['baby']!.data['referenceFaces'] = [
      {'assetId': 'reference', 'faceId': 'face'},
      {'assetId': 'another', 'faceId': 'face'},
    ];
    model.assets['target']!.data['faces'] = [
      face(id: 'review', review: true),
      face(id: 'normal', similarity: 0.7),
    ];
    model.classify(model.assets['target']!);
    expect(model.decision('baby', 'target'), 'included');
  });
}
