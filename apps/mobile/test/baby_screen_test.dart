import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:momentnest_mobile/baby_screen.dart';
import 'package:momentnest_mobile/family_controller.dart';
import 'package:momentnest_mobile/family_models.dart';
import 'package:momentnest_mobile/models.dart';
import 'package:momentnest_mobile/transfer_controller.dart';
import 'package:photo_manager/photo_manager.dart';

/// 模拟已有的媒体检查结果，不允许额外读取原文件。
class AlbumDateTransfer extends TransferController {
  final metadata = <String, Json>{};

  @override
  Future<Json> inspectPhoto(AssetEntity asset, {bool useCache = false}) async =>
      {'hash': asset.id, 'size': 1, ...?metadata[asset.id]};
}

/// 页面测试只操作合成记录，不读取系统相册或建立网络连接。
class BabyPageController extends FamilyController {
  BabyPageController(super.transfer);
  int scans = 0, pauses = 0, rematches = 0;

  @override
  Future<void> rematchCached() async {
    rematches++;
    changed();
  }

  @override
  Future<void> scan({bool requestPermission = true}) async {
    scans++;
    scanning = true;
    progress = '已整理 2 项';
    changed();
  }

  @override
  void pauseScan() {
    pauses++;
    scanning = false;
    changed();
  }
}

BabyProfile profile(String id, String name, {bool references = false}) =>
    BabyProfile({
      'id': id,
      'name': name,
      'birthday': '2024-02-01',
      'autoMatch': true,
      'referenceFaces': references
          ? [
              {'assetId': 'photo', 'faceId': 'face'},
            ]
          : [],
    });

void main() {
  late TransferController transfer;
  late BabyPageController model;

  setUp(() {
    transfer = TransferController();
    model = BabyPageController(transfer)..ready = true;
  });

  tearDown(() {
    model.dispose();
    transfer.dispose();
  });

  Future<void> mount(WidgetTester tester, {VoidCallback? choose}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: model,
            builder: (_, _) => BabyScreen(
              controller: model,
              onTransfer: (_) {},
              onChooseMedia: choose,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tools(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('baby-tools')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('窄屏大字体空态可直接建档或去相册，无需先扫描', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    var chosen = 0;
    await mount(tester, choose: () => chosen++);
    expect(find.text('建立宝宝档案'), findsOneWidget);
    expect(find.text('整理手机照片和视频'), findsNothing);
    expect(find.text('同步电脑相册'), findsNothing);
    await tester.ensureVisible(find.text('选择宝宝照片'));
    await tester.tap(find.text('选择宝宝照片'));
    await tester.pumpAndSettle();
    expect(chosen, 1);
    expect(model.scans, 0);
    expect(tester.takeException(), isNull);
    await tools(tester);
    await tester.ensureVisible(find.text('媒体类型'));
    expect(find.text('媒体类型'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('默认混排明确包含疑似，已加入与待核对筛选保持独立', (tester) async {
    final baby = profile('baby', '小满', references: true);
    model.babies[baby.id] = baby;
    model.activeBaby = baby.id;
    for (final entry in {'photo': 'photo', 'video': 'video'}.entries) {
      model.assets[entry.key] = FamilyAsset({
        'id': entry.key,
        '_localId': entry.key,
        'kind': entry.value,
        if (entry.value == 'video') 'duration': 72,
        'date': '2024-03-01',
        'dateConfirmed': true,
      });
      model.decisions['baby:${entry.key}'] = {
        'babyId': 'baby',
        'assetId': entry.key,
        'state': entry.key == 'photo' ? 'included' : 'candidate',
        'origin': 'manual',
      };
    }
    model.assets['unmatched'] = FamilyAsset({
      'id': 'unmatched',
      '_localId': 'unmatched',
      'date': '2024-03-01',
      'dateConfirmed': true,
      'faceState': 'done',
    });
    await mount(tester);
    expect(find.text('小满'), findsOneWidget);
    expect(find.text('成长相册'), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-photo')), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-video')), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-unmatched')), findsNothing);
    expect(find.text('全部（含疑似）'), findsOneWidget);
    expect(
      find.byTooltip('这里同时展示已加入和疑似。疑似尚未确认，确认后才加入宝宝相册。'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('baby-edit-profile')), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-avatar')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('baby-candidates')),
        matching: find.text('疑似 1'),
      ),
      findsOneWidget,
    );
    expect(find.text('全部已整理媒体'), findsNothing);
    expect(find.byType(InkWell), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('baby-filter-included')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('baby-media-photo')), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-video')), findsNothing);
    expect(
      find.byTooltip('已加入包括人工确认和自动匹配。疑似尚未确认，确认后才加入宝宝相册。'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('baby-candidates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('baby-media-photo')), findsNothing);
    expect(find.byTooltip('疑似尚未确认，确认后才加入宝宝相册。'), findsOneWidget);
    expect(find.byIcon(Icons.videocam), findsOneWidget);
    expect(find.text('01:12'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('baby-filter-review')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('baby-media-unmatched')), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-photo')), findsNothing);
    expect(find.byKey(const ValueKey('baby-media-video')), findsNothing);
    expect(
      find.text('尚无可靠匹配证据，请人工核对。'),
      findsOneWidget,
    );
    await tools(tester);
    await tester.ensureVisible(find.text('全部已整理媒体'));
    await tester.tap(find.text('全部已整理媒体'));
    await tester.pumpAndSettle();
    expect(find.text('全部已整理媒体'), findsOneWidget);
    await tools(tester);
    await tester.ensureVisible(find.text('媒体类型'));
    await tester.tap(find.text('媒体类型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('照片'));
    await tester.pumpAndSettle();
    expect(find.text('仅照片'), findsOneWidget);
    expect(find.byIcon(Icons.videocam), findsNothing);
    await tester.tap(find.byTooltip('显示照片和视频'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.videocam), findsOneWidget);
    await tester.tap(find.byTooltip('返回成长相册'));
    await tester.pumpAndSettle();
    expect(find.text('成长相册'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换宝宝与参考工具可用，移除参考不移除媒体和人工归属', (tester) async {
    final baby = profile('first', '小满', references: true);
    model.babies.addAll({'first': baby, 'second': profile('second', '小雨')});
    model.activeBaby = 'first';
    model.assets['photo'] = FamilyAsset({'id': 'photo', '_localId': 'photo'});
    model.decisions['first:photo'] = {
      'babyId': 'first',
      'assetId': 'photo',
      'state': 'included',
      'origin': 'manual',
    };
    model.decisions['first:auto'] = {
      'babyId': 'first',
      'assetId': 'auto',
      'state': 'included',
      'origin': 'recognition',
    };
    var chosen = 0;
    await mount(tester, choose: () => chosen++);
    await tools(tester);
    await tester.tap(find.text('管理人脸参考'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 个本机参考。'), findsOneWidget);
    expect(
      find.text('建议至少选择两张不同照片中的宝宝人脸。只有一张参考时，仅较强匹配保留为疑似，仍需人工确认。'),
      findsOneWidget,
    );
    await tester.tap(find.text('移除参考关联'));
    await tester.pumpAndSettle();
    expect(baby.references, isEmpty);
    expect(model.assets, contains('photo'));
    expect(model.decision('first', 'photo'), 'included');
    expect(model.decisions, isNot(contains('first:auto')));
    await tools(tester);
    await tester.tap(find.text('管理人脸参考'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择宝宝照片').last);
    await tester.pumpAndSettle();
    expect(chosen, 1);
    expect(model.scans, 0);
    await tester.tap(find.text('小满'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小雨'));
    await tester.pumpAndSettle();
    expect(model.activeBaby, 'second');
    expect(find.text('选择宝宝照片'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('注册媒体优先人工和拍摄日，保存日先读原生入库日再回退系统日期', () async {
    final source = AlbumDateTransfer();
    final gallery = FamilyController(source);
    addTearDown(source.dispose);
    addTearDown(gallery.dispose);
    final systemDate = DateTime(2024, 7, 13).millisecondsSinceEpoch ~/ 1000;
    Future<FamilyAsset> register(String id, int? seconds) =>
        gallery.registerMedia(
          AssetEntity(
            id: id,
            typeInt: 1,
            width: 10,
            height: 10,
            createDateSecond: seconds,
          ),
        );

    source.metadata['saved'] = {'creationDate': '2024-05-22'};
    final saved = await register('saved', systemDate);
    expect(saved.date, '2024-05-22');
    expect(saved.data['dateSource'], 'creation');
    expect(saved.data['dateConfirmed'], isFalse);
    source.metadata['invalid'] = {
      'captureDate': '2024-02-31',
      'creationDate': '2024-13-05',
    };
    final fallback = await register('invalid', systemDate);
    expect(fallback.date, '2024-07-13');
    expect(fallback.data['dateConfirmed'], isFalse);
    source.metadata['capture'] = {
      'captureDate': '2024-02-29',
      'creationDate': '2024-05-22',
    };
    final captured = await register('capture', null);
    expect(captured.date, '2024-02-29');
    expect(captured.data['dateConfirmed'], isTrue);
    expect(captured.data['creationDate'], '2024-05-22');
    gallery.assets['edited-1'] = FamilyAsset({
      'date': '2024-04-01',
      'dateSource': 'manual',
    });
    source.metadata['edited'] = source.metadata['capture']!;
    expect((await register('edited', null)).date, '2024-04-01');
    gallery.assets['legacy-1'] = FamilyAsset({'date': '2024-02-29'});
    final historical = await register('legacy', null);
    expect(historical.date, '2024-02-29');
    expect(historical.data['dateConfirmed'], isFalse);
    expect((await register('bad', 1 << 60)).date, isNull);
  });

  test('历史记录的人工日期、拍摄日期优先于保存日，非法值不能覆盖有效日期', () {
    final asset = FamilyAsset({
      'date': '2024-05-01',
      'dateSource': 'creation',
      'captureDate': '2024-03-05',
      'creationDate': '2024-05-01',
    });
    expect(asset.calendarDate, '2024-03-05');
    asset.data['dateSource'] = 'manual';
    expect(asset.calendarDate, '2024-05-01');
    asset.data['date'] = 0;
    expect(asset.calendarDate, '2024-03-05');
    asset.data['captureDate'] = '2024-02-30';
    expect(asset.calendarDate, '2024-05-01');
  });

  testWidgets('保存日用于自然月分组和排序，不参与月龄筛选和成长水印', (tester) async {
    final baby = profile('baby', '小满');
    model.babies[baby.id] = baby;
    model.activeBaby = baby.id;
    void add(String id, Json data) {
      model.assets[id] = FamilyAsset({'id': id, '_localId': id, ...data});
      model.decisions['baby:$id'] = {'state': 'included', 'origin': 'manual'};
    }

    add('saved', {'date': '2024-05-04', 'dateSource': 'creation'});
    add('cached', {'creationDate': '2024-05-05'});
    add('capture', {
      'date': '2024-03-03',
      'dateSource': 'capture',
      'dateConfirmed': true,
    });
    await mount(tester);
    expect(find.text('2024年5月'), findsOneWidget);
    expect(find.text('日期待确认'), findsNothing);
    Finder tile(String id) => find.byKey(ValueKey('baby-media-$id'));
    expect(
      tester.getTopLeft(tile('cached')).dx,
      lessThan(tester.getTopLeft(tile('saved')).dx),
    );
    expect(
      growthWatermarkDisplayText(model.assets['saved']!, baby, 'included'),
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('growth-month-1')));
    await tester.pumpAndSettle();
    expect(tile('capture'), findsOneWidget);
    expect(tile('saved'), findsNothing);
    expect(tile('cached'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('baby-all-months')));
    await tester.pumpAndSettle();
    expect(tile('saved'), findsOneWidget);
    expect(tile('cached'), findsOneWidget);
  });

  testWidgets('历史日期不能滚到次月，仅无法取得任何有效自然日时显示待确认', (tester) async {
    model.babies['baby'] = profile('baby', '小满');
    model.activeBaby = 'baby';
    model.assets['invalid'] = FamilyAsset({
      'id': 'invalid',
      '_localId': 'invalid',
      'date': '2024-02-31',
      'dateConfirmed': true,
      'dateSource': 'capture',
      'creationDate': '2024-02-29',
    });
    model.decisions['baby:invalid'] = {'state': 'included'};
    await mount(tester);
    expect(find.text('2024年2月'), findsOneWidget);
    expect(find.text('日期待确认'), findsNothing);
    model.assets['invalid']!.data['creationDate'] = '2024-99-01';
    model.changed();
    await tester.pumpAndSettle();
    expect(find.text('日期待确认'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同一宝宝编辑或同步出生日期后重新选择真实成长月份', (tester) async {
    final baby = profile('baby', '小满');
    model.babies['baby'] = baby;
    model.activeBaby = 'baby';
    model.assets['photo'] = FamilyAsset({
      'id': 'photo',
      '_localId': 'photo',
      'date': '2025-02-01',
      'dateConfirmed': true,
    });
    model.decisions['baby:photo'] = {
      'babyId': 'baby',
      'assetId': 'photo',
      'state': 'included',
      'origin': 'manual',
    };
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('growth-month-12')));
    await tester.pumpAndSettle();
    expect(find.text('2025-02-01 – 2025-02-28'), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-photo')), findsOneWidget);
    baby.data['birthday'] = '2024-12-01';
    model.changed();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('growth-month-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('growth-month-12')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('growth-month-2')));
    await tester.pumpAndSettle();
    expect(find.text('2025-02-01 – 2025-02-28'), findsOneWidget);
    expect(find.byKey(const ValueKey('baby-media-photo')), findsOneWidget);
    expect(find.text('这个成长月份还没有照片'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('整理与暂停仅操作本机相册，工具中不提供电脑同步', (tester) async {
    model.babies['baby'] = profile('baby', '小满');
    model.activeBaby = 'baby';
    await mount(tester);
    await tools(tester);
    await tester.ensureVisible(find.text('整理手机照片和视频'));
    await tester.tap(find.text('整理手机照片和视频'));
    await tester.pump();
    expect(model.scans, 1);
    await tester.pump(const Duration(seconds: 1));
    await tools(tester);
    expect(find.text('已整理 2 项'), findsOneWidget);
    await tester.ensureVisible(find.text('暂停整理'));
    await tester.tap(find.text('暂停整理'));
    await tester.pumpAndSettle();
    expect(model.pauses, 1);
    await tools(tester);
    expect(find.text('同步电脑相册'), findsNothing);
    expect(find.text('连接电脑后同步相册记录'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('编辑档案直接可见，保存失败保留草稿并可在当前弹窗修正', (tester) async {
    model.babies['baby'] = profile('baby', '小满');
    model.activeBaby = 'baby';
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('baby-edit-profile')));
    await tester.pumpAndSettle();
    expect(
      find.text('在本机离线匹配。建议至少选择两张不同照片中的宝宝人脸；单张参考的匹配需人工确认。'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('保存档案'));
    await tester.pumpAndSettle();
    expect(find.text('编辑宝宝档案'), findsOneWidget);
    expect(find.textContaining('请填写宝宝姓名'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '小雨');
    await tester.tap(find.text('保存档案'));
    await tester.pumpAndSettle();
    expect(find.text('编辑宝宝档案'), findsNothing);
    expect(model.babies['baby']!.name, '小雨');
    expect(model.scans, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缓存重匹配入口不启动原图整理，整理或匹配中禁用', (tester) async {
    model.babies['baby'] = profile('baby', '小满');
    model.activeBaby = 'baby';
    await mount(tester);
    await tools(tester);
    final rematch = find.byKey(const ValueKey('baby-rematch-cached'));
    expect(tester.widget<ListTile>(rematch).onTap, isNotNull);
    await tester.tap(rematch);
    await tester.pumpAndSettle();
    expect(model.rematches, 1);
    expect(model.scans, 0);
    await tools(tester);
    model.scanning = true;
    model.changed();
    await tester.pump();
    expect(tester.widget<ListTile>(rematch).onTap, isNull);
    model.scanning = false;
    model.matching = true;
    model.changed();
    await tester.pump();
    expect(tester.widget<ListTile>(rematch).onTap, isNull);
    model.matching = false;
    model.changed();
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(rematch).onTap, isNotNull);
    expect(model.rematches, 1);
    expect(model.scans, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏大字体可滚动选择待核对，结果说明完整换行', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    model.babies['baby'] = profile('baby', '小满');
    model.activeBaby = 'baby';
    await mount(tester);
    expect(find.text('全部（含疑似）'), findsOneWidget);
    final review = find.byKey(const ValueKey('baby-filter-review'));
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(
      find.text('尚无可靠匹配证据，请人工核对。'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
