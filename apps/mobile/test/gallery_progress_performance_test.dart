import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:momentnest_mobile/app.dart';
import 'package:momentnest_mobile/app_update.dart';
import 'package:momentnest_mobile/baby_screen.dart';
import 'package:momentnest_mobile/family_controller.dart';
import 'package:momentnest_mobile/family_models.dart';
import 'package:momentnest_mobile/home_screen.dart';
import 'package:momentnest_mobile/system_gallery.dart';
import 'package:momentnest_mobile/transfer_controller.dart';

class ProgressTransferController extends TransferController {
  @override
  Future<void> initialize() async {
    ready = true;
    changed();
  }
}

class ProgressGalleryController extends SystemGalleryController {
  @override
  Future<void> initialize() async {
    ready = true;
    permission = PermissionState.denied;
    notifyListeners();
  }
}

/// 统计真实集合查询，不依赖计时阈值，也不读取个人照片或模型。
class CountingFamilyController extends FamilyController {
  CountingFamilyController(super.transfer)
    : super(mediaResolver: (_) async => null) {
    babies['baby'] = BabyProfile({
      'id': 'baby',
      'name': '小满',
      'birthday': '2024-01-01',
      'autoMatch': false,
      'referenceFaces': [],
    });
    activeBaby = 'baby';
    for (var index = 0; index < 500; index++) {
      final id = 'asset-$index';
      assets[id] = FamilyAsset({
        'id': id,
        '_localId': id,
        'filename': '$id.jpg',
        'kind': 'photo',
        'date': '2024-03-01',
        'dateSource': 'capture',
        'dateConfirmed': true,
      });
      decisions['baby:$id'] = {
        'babyId': 'baby',
        'assetId': id,
        'state': index % 10 == 0 ? 'candidate' : 'included',
        'origin': 'manual',
      };
    }
  }

  int collectionReads = 0;

  @override
  Future<void> initialize() async {
    ready = true;
    changed();
  }

  @override
  List<FamilyAsset> collection(
    String baby, {
    bool candidates = false,
    bool includeCandidates = false,
  }) {
    collectionReads++;
    return super.collection(
      baby,
      candidates: candidates,
      includeCandidates: includeCandidates,
    );
  }
}

class NoUpdateController extends AppUpdateController {
  @override
  Future<bool> check({bool automatic = false}) async => false;
}

Finder navigationTab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

void main() {
  late ProgressTransferController transfer;
  late CountingFamilyController family;
  late ProgressGalleryController gallery;
  late NoUpdateController updates;

  setUp(() {
    transfer = ProgressTransferController();
    family = CountingFamilyController(transfer);
    gallery = ProgressGalleryController();
    updates = NoUpdateController();
  });

  Future<void> mount(WidgetTester tester) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      updates.dispose();
    });
    await tester.pumpWidget(
      MomentNestApp(
        home: HomeScreen(
          controller: transfer,
          familyController: family,
          galleryController: gallery,
          updateController: updates,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('核对进度不重算隐藏宝宝集合，宝宝记录变化仍更新', (tester) async {
    await mount(tester);
    final baseline = family.collectionReads;
    expect(baseline, greaterThan(0));

    transfer.checking = true;
    for (var index = 0; index < 12; index++) {
      transfer.checkProgress = '相册核对 $index/500';
      transfer.changed();
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(family.collectionReads, baseline);

    family.babies['baby']!.data['name'] = '更新后的宝宝';
    family.changed();
    await tester.pumpAndSettle();
    expect(family.collectionReads, greaterThan(baseline));
    expect(find.text('更新后的宝宝', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换页面和核对进度保留宝宝筛选、选择及滚动位置', (tester) async {
    await mount(tester);
    await tester.tap(navigationTab('宝宝'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('baby-candidates')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('baby-select')));
    await tester.pumpAndSettle();
    final firstMedia = find.byKey(const ValueKey('baby-media-asset-0'));
    await tester.ensureVisible(firstMedia);
    await tester.tap(firstMedia);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: firstMedia,
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    final babyState = tester.state(find.byType(BabyScreen));
    final timeline = find.byKey(const PageStorageKey('baby-timeline'));
    await tester.drag(timeline, const Offset(0, -200));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: timeline, matching: find.byType(Scrollable)).first,
    );
    final scrollOffset = scrollable.position.pixels;
    expect(scrollOffset, greaterThan(0));

    await tester.tap(navigationTab('相册'));
    await tester.pumpAndSettle();
    final baseline = family.collectionReads;
    transfer.changed();
    await tester.pump(const Duration(milliseconds: 250));
    expect(family.collectionReads, baseline);
    await tester.tap(navigationTab('宝宝'));
    await tester.pumpAndSettle();

    expect(tester.state(find.byType(BabyScreen)), same(babyState));
    expect(scrollable.position.pixels, closeTo(scrollOffset, 0.01));
    scrollable.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 张'), findsOneWidget);
    final filter = tester.widget<TextButton>(
      find.byKey(const ValueKey('baby-candidates')),
    );
    expect(filter.style!.backgroundColor!.resolve({}), isNotNull);
    expect(tester.takeException(), isNull);
  });
}
