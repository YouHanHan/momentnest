import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:momentnest_mobile/app.dart';
import 'package:momentnest_mobile/app_update.dart';
import 'package:momentnest_mobile/app_update_screen.dart';
import 'package:momentnest_mobile/home_screen.dart';
import 'app_test.dart' as home;
import 'app_update_test.dart' as fixture;

void main() {
  late fixture.UpdateGateway gateway;
  late AppUpdateController model;

  setUp(() {
    gateway = fixture.UpdateGateway();
    model = AppUpdateController(gateway: gateway);
  });
  tearDown(() async {
    model.dispose();
    await gateway.events.close();
  });

  testWidgets('设置页展示真实版本，无兼容更新时可重新检查', (tester) async {
    gateway.response = fixture.releaseResponse(assets: []);
    await tester.pumpWidget(
      MomentNestApp(home: AppUpdateScreen(controller: model)),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前版本 0.4.30 · 正式版'), findsOneWidget);
    expect(find.text('当前没有适用于此版本的更新。'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-install')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('update-check')));
    await tester.pumpAndSettle();
    expect(gateway.latestCalls, 2);
  });

  testWidgets('仅点击后下载，未知来源授权返回后续接系统安装', (tester) async {
    gateway.installResults
      ..clear()
      ..addAll(['permissionRequired', 'installerOpened']);
    await tester.pumpWidget(
      MomentNestApp(home: AppUpdateScreen(controller: model)),
    );
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 0.4.31'), findsOneWidget);
    expect(gateway.downloadCalls, 0);
    expect(gateway.installCalls, 0);
    await tester.ensureVisible(find.byKey(const ValueKey('update-install')));
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pumpAndSettle();
    expect(gateway.downloadCalls, 1);
    expect(
      gateway.installCalls,
      1,
      reason:
          'path=${model.downloadedPath}, busy=${model.busy}, message=${model.message}',
    );
    expect(find.text('授权并继续安装'), findsOneWidget);
    gateway.allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(gateway.installCalls, 2);
    expect(find.text('已打开系统安装界面，请按提示完成升级。'), findsOneWidget);
  });

  testWidgets('下载进度可见，取消后的迟到结果不会打开安装', (tester) async {
    gateway.pendingDownload = Completer<String>();
    await tester.pumpWidget(
      MomentNestApp(home: AppUpdateScreen(controller: model)),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('update-install')));
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pump();
    gateway.events.add(const AppUpdateProgress(50, 100));
    await tester.pump();
    expect(find.text('正在下载 50%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('update-cancel')));
    await tester.pump();
    gateway.pendingDownload!.complete('/private/cache/updates/late.apk');
    await tester.pumpAndSettle();
    expect(gateway.cancelCalls, 1);
    expect(gateway.installCalls, 0);
    expect(model.downloadedPath, isNull);
    expect(find.text('已取消下载。'), findsOneWidget);
  });

  testWidgets('小屏大字体与长更新说明可滚动，按钮不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    gateway.response = fixture.releaseResponse(notes: '照片整理与应用更新说明。' * 80);
    await tester.pumpWidget(
      MomentNestApp(home: AppUpdateScreen(controller: model)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新说明'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('update-install')),
      400,
      maxScrolls: 80,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('有媒体任务时保留已下载更新，暂停后才能安装', (tester) async {
    var allowed = false;
    await tester.pumpWidget(
      MomentNestApp(
        home: AppUpdateScreen(
          controller: model,
          installationAllowed: () => allowed,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('update-install')));
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pumpAndSettle();
    expect(gateway.downloadCalls, 1);
    expect(gateway.installCalls, 0);
    expect(model.downloadedPath, isNotNull);
    expect(find.text('请先暂停同步或人脸整理，再继续安装更新。'), findsOneWidget);
    allowed = true;
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pumpAndSettle();
    expect(gateway.installCalls, 1);
  });

  testWidgets('后台下载完成保留安装包，回到前台后可继续安装', (tester) async {
    gateway.pendingDownload = Completer<String>();
    await tester.pumpWidget(
      MomentNestApp(home: AppUpdateScreen(controller: model)),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('update-install')));
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    gateway.pendingDownload!.complete('/private/cache/updates/verified.apk');
    await tester.pumpAndSettle();
    expect(gateway.installCalls, 0);
    expect(model.downloadedPath, isNotNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(gateway.installCalls, 0);
    await tester.tap(find.byKey(const ValueKey('update-install')));
    await tester.pumpAndSettle();
    expect(gateway.downloadCalls, 1);
    expect(gateway.installCalls, 1);
  });

  testWidgets('首页自动提示更新，设置入口进入更新页且不自动下载', (tester) async {
    final transfer = home.TestController();
    await tester.pumpWidget(
      MomentNestApp(
        home: HomeScreen(
          controller: transfer,
          familyController: home.TestFamilyController(transfer),
          galleryController: home.TestGalleryController(),
          updateController: model,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('发现拾光匣新版本 0.4.31'), findsOneWidget);
    expect(gateway.downloadCalls, 0);
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdateScreen), findsOneWidget);
    expect(gateway.downloadCalls, 0);
  });
}
