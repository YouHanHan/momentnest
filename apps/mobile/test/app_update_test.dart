import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:momentnest_mobile/app_update.dart';
import 'package:momentnest_mobile/local_store.dart';

const installedRelease = InstalledAppVersion(
  versionName: '0.4.30',
  versionCode: 2041,
  architecture: 'arm64',
  channel: 'release',
);
final updateHash = List.filled(64, 'a').join();

Map<String, dynamic> releaseAsset({
  String version = '0.4.31',
  int build = 42,
  String architecture = 'arm64',
  String channel = 'release',
}) {
  final name = 'MomentNest-$version-build$build-$architecture-$channel.apk';
  return {
    'name': name,
    'state': 'uploaded',
    'size': 82772645,
    'digest': 'sha256:$updateHash',
    'browser_download_url':
        'https://github.com/YouHanHan/momentnest/releases/download/v0.4.41/$name',
  };
}

String releaseResponse({
  List<Map<String, dynamic>>? assets,
  String notes = '修复与更新',
}) => jsonEncode({
  'tag_name': 'v0.4.41',
  'draft': false,
  'prerelease': false,
  'body': notes,
  'assets': assets ?? [releaseAsset()],
});

class UpdateStore extends LocalStore {
  final values = <String, Object?>{};
  @override
  Future<dynamic> preference(String key) async => values[key];
  @override
  Future<void> setPreference(String key, Object? value) async {
    values[key] = value;
  }
}

class UpdateGateway extends AppUpdateGateway {
  InstalledAppVersion installed = installedRelease;
  String response = releaseResponse();
  int infoCalls = 0,
      latestCalls = 0,
      downloadCalls = 0,
      installCalls = 0,
      cancelCalls = 0;
  Object? latestError, downloadError;
  Object? installError;
  Completer<String>? pendingLatest, pendingDownload;
  final events = StreamController<AppUpdateProgress>.broadcast(sync: true);
  Stream<AppUpdateProgress>? progressOverride;
  final installResults = <String>['installerOpened'];
  bool allowed = false;
  @override
  Future<InstalledAppVersion> info() async {
    infoCalls++;
    return installed;
  }

  @override
  Future<String> latest() async {
    latestCalls++;
    if (latestError != null) throw latestError!;
    return pendingLatest == null ? response : await pendingLatest!.future;
  }

  @override
  Stream<AppUpdateProgress> get progress => progressOverride ?? events.stream;
  @override
  Future<String> download(AppUpdateRelease release) async {
    downloadCalls++;
    if (downloadError != null) throw downloadError!;
    return pendingDownload == null
        ? '/private/cache/updates/verified.apk'
        : await pendingDownload!.future;
  }

  @override
  Future<String> install(String path) async {
    installCalls++;
    if (installError != null) throw installError!;
    return installResults.length > 1
        ? installResults.removeAt(0)
        : installResults.single;
  }

  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> cancel() async {
    cancelCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('根据 Android 附件而非桌面发行标签比较真实版本', () {
    final release = parseAppUpdateRelease(
      releaseResponse(
        assets: [
          {'name': 'MomentNest-0.4.41-win32-x64-Setup.exe'},
          releaseAsset(),
        ],
      ),
      installedRelease,
    )!;
    expect(release.versionName, '0.4.31');
    expect(release.versionCode, 2042);
    expect(release.sha256, updateHash);
    expect(release.size, 82772645);
  });

  test('同版本、相同或更低版本代码及回退版本名不提供更新', () {
    for (final asset in [
      releaseAsset(version: '0.4.30', build: 41),
      releaseAsset(build: 41),
      releaseAsset(build: 40),
      releaseAsset(version: '0.4.29', build: 100),
    ]) {
      expect(
        parseAppUpdateRelease(
          releaseResponse(assets: [asset]),
          installedRelease,
        ),
        isNull,
      );
    }
  });

  test('不同架构与签名渠道不混装，每种架构使用真实版本代码', () {
    expect(
      parseAppUpdateRelease(
        releaseResponse(
          assets: [
            releaseAsset(architecture: 'arm'),
            releaseAsset(channel: 'debug'),
          ],
        ),
        installedRelease,
      ),
      isNull,
    );
    for (final entry in {
      'universal': 0,
      'arm': 1000,
      'arm64': 2000,
      'x64': 4000,
    }.entries) {
      final installed = InstalledAppVersion(
        versionName: '0.4.30',
        versionCode: entry.value + 41,
        architecture: entry.key,
        channel: 'debug',
      );
      final release = parseAppUpdateRelease(
        releaseResponse(
          assets: [releaseAsset(architecture: entry.key, channel: 'debug')],
        ),
        installed,
      )!;
      expect(release.versionCode, entry.value + 42);
    }
  });

  test('正式发行只接受本仓库且与附件名和发行标签一致的 HTTPS 地址', () {
    for (final url in [
      'http://github.com/YouHanHan/momentnest/releases/download/v0.4.41/package.apk',
      'https://evil.example/YouHanHan/momentnest/releases/download/v0.4.41/package.apk',
      'https://github.com/Other/project/releases/download/v0.4.41/package.apk',
      '${releaseAsset()['browser_download_url']}?token=unexpected',
      (releaseAsset()['browser_download_url'] as String).replaceFirst(
        'v0.4.41',
        'v0.4.42',
      ),
      (releaseAsset()['browser_download_url'] as String).replaceFirst(
        'build42-',
        'build43-',
      ),
    ]) {
      final asset = releaseAsset()..['browser_download_url'] = url;
      expect(
        () => parseAppUpdateRelease(
          releaseResponse(assets: [asset]),
          installedRelease,
        ),
        throwsFormatException,
      );
    }
  });

  test('缺失 SHA-256、无效大小或未上传完成的包被拒绝', () {
    for (final patch in <String, Object?>{
      'digest': null,
      'size': maxUpdateApkBytes + 1,
      'state': 'new',
    }.entries) {
      final asset = releaseAsset()..[patch.key] = patch.value;
      expect(
        () => parseAppUpdateRelease(
          releaseResponse(assets: [asset]),
          installedRelease,
        ),
        throwsFormatException,
      );
    }
    for (final size in [0, -1, '82772645']) {
      expect(
        () => parseAppUpdateRelease(
          releaseResponse(assets: [releaseAsset()..['size'] = size]),
          installedRelease,
        ),
        throwsFormatException,
      );
    }
    for (final digest in [
      'sha256:abc',
      'sha512:$updateHash',
      'sha256:${List.filled(64, 'g').join()}',
    ]) {
      expect(
        () => parseAppUpdateRelease(
          releaseResponse(assets: [releaseAsset()..['digest'] = digest]),
          installedRelease,
        ),
        throwsFormatException,
      );
    }
  });

  test('拒绝草稿、预发布和超出范围的更新响应，限制说明长度', () {
    for (final key in ['draft', 'prerelease']) {
      final json = jsonDecode(releaseResponse()) as Map<String, dynamic>;
      json[key] = true;
      expect(
        () => parseAppUpdateRelease(jsonEncode(json), installedRelease),
        throwsFormatException,
      );
    }
    expect(
      () => parseAppUpdateRelease(
        List.filled(2 * 1024 * 1024 + 1, 'x').join(),
        installedRelease,
      ),
      throwsFormatException,
    );
    expect(
      parseAppUpdateRelease(
        releaseResponse(notes: List.filled(6100, '新').join()),
        installedRelease,
      )!.notes.length,
      6000,
    );
  });

  test('拒绝与原生规则不一致的发行标签及无效响应', () {
    for (final tag in ['.invalid', '-invalid', List.filled(81, 'a').join()]) {
      final response = jsonDecode(releaseResponse()) as Map<String, dynamic>;
      response['tag_name'] = tag;
      expect(
        () => parseAppUpdateRelease(jsonEncode(response), installedRelease),
        throwsFormatException,
      );
    }
    expect(
      () => parseAppUpdateRelease('not a release', installedRelease),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('更新信息格式无效'),
        ),
      ),
    );
  });

  test('同一发行多个匹配包选择更高版本，版本字段必须有效', () {
    expect(
      parseAppUpdateRelease(
        releaseResponse(
          assets: [
            releaseAsset(),
            releaseAsset(version: '0.4.32', build: 43),
          ],
        ),
        installedRelease,
      )!.versionCode,
      2043,
    );
    expect(
      () => InstalledAppVersion.fromJson({
        'versionName': '0.4.30',
        'versionCode': 2041,
        'architecture': 'other',
        'channel': 'release',
      }),
      throwsFormatException,
    );
    expect(
      () => InstalledAppVersion.fromJson({
        'versionName': '0.4.30',
        'versionCode': 0,
        'architecture': 'arm64',
        'channel': 'release',
      }),
      throwsFormatException,
    );
  });

  group('更新操作与生命周期', () {
    late UpdateGateway gateway;
    late UpdateStore store;
    late AppUpdateController model;
    var now = DateTime(2026, 12, 6, 9);

    setUp(() {
      gateway = UpdateGateway();
      store = UpdateStore();
      now = DateTime(2026, 12, 6, 9);
      model = AppUpdateController(
        gateway: gateway,
        store: store,
        clock: () => now,
      );
    });
    tearDown(() async {
      model.dispose();
      await gateway.events.close();
    });

    test('启动每天最多检查一次，手动检查可随时重试，不自动下载', () async {
      expect(await model.check(automatic: true), isTrue);
      expect(await model.check(automatic: true), isFalse);
      expect(gateway.latestCalls, 1);
      expect(gateway.downloadCalls, 0);
      expect(model.message, isEmpty);
      await model.check();
      expect(gateway.latestCalls, 2);
      now = now.add(const Duration(days: 1));
      await model.check(automatic: true);
      expect(gateway.latestCalls, 3);
      expect(gateway.infoCalls, 1);
    });

    test('重启后沿用本地检查时间，系统时间回退时可重新检查', () async {
      await model.check();
      final reopened = AppUpdateController(
        gateway: gateway,
        store: store,
        clock: () => now,
      );
      addTearDown(reopened.dispose);
      expect(await reopened.check(automatic: true), isFalse);
      expect(gateway.latestCalls, 1);
      now = now.subtract(const Duration(days: 1));
      expect(await reopened.check(automatic: true), isTrue);
      expect(gateway.latestCalls, 2);
    });

    test('离线自动检查静默且限频，手动检查显示失败并可重试', () async {
      gateway.latestError = StateError('离线');
      expect(await model.check(automatic: true), isFalse);
      expect(model.message, isEmpty);
      await model.check(automatic: true);
      expect(gateway.latestCalls, 1);
      expect(await model.check(), isFalse);
      expect(model.message, contains('联网'));
      gateway.latestError = null;
      expect(await model.check(), isTrue);
      expect(model.checking, isFalse);
    });

    test('未打开本地设置数据库不妨碍版本检查', () async {
      final noStore = AppUpdateController(
        gateway: gateway,
        store: LocalStore(),
      );
      addTearDown(noStore.dispose);
      expect(await noStore.check(), isTrue);
    });

    test('慢请求期间重复检查只发一个请求', () async {
      gateway.pendingLatest = Completer<String>();
      final pending = model.check();
      await Future<void>.delayed(Duration.zero);
      expect(await model.check(), isFalse);
      expect(gateway.latestCalls, 1);
      gateway.pendingLatest!.complete(gateway.response);
      expect(await pending, isTrue);
    });

    test('主动下载显示进度，重复点击不重复下载，完成后才可安装', () async {
      await model.check();
      expect(await model.install(), isFalse);
      expect(gateway.installCalls, 0);
      gateway.pendingDownload = Completer<String>();
      final pending = model.download();
      await model.download();
      expect(gateway.downloadCalls, 1);
      gateway.events.add(const AppUpdateProgress(40, 100));
      expect(model.progress, 0.4);
      gateway.pendingDownload!.complete('/private/cache/updates/verified.apk');
      await pending;
      expect(model.downloading, isFalse);
      expect(model.downloadedPath, isNotNull);
      expect(model.progress, 1);
      expect(await model.install(), isTrue);
      expect(model.message, contains('系统安装'));
    });

    test('进度订阅异步清理未结束也可继续系统安装', () async {
      final cancelled = Completer<void>();
      final progress = StreamController<AppUpdateProgress>(
        onCancel: () => cancelled.future,
      );
      gateway.progressOverride = progress.stream;
      await model.check();
      await model.download();
      expect(cancelled.isCompleted, isFalse);
      expect(model.busy, isFalse);
      expect(await model.install(), isTrue);
      cancelled.complete();
      await progress.close();
    });

    test('取消下载丢弃迟到结果且不会启动安装', () async {
      await model.check();
      gateway.pendingDownload = Completer<String>();
      final pending = model.download();
      final cancelled = model.cancelDownload();
      expect(model.busy, isTrue);
      await model.download();
      expect(gateway.downloadCalls, 1);
      gateway.events.add(const AppUpdateProgress(100, 100));
      gateway.pendingDownload!.complete('/private/cache/updates/late.apk');
      await pending;
      await cancelled;
      expect(gateway.cancelCalls, 1);
      expect(model.busy, isFalse);
      expect(model.downloadedPath, isNull);
      expect(model.message, '已取消下载。');
      expect(await model.install(), isFalse);
      expect(gateway.installCalls, 0);
    });

    test('下载失败可重试，未校验完成的结果不进入安装', () async {
      await model.check();
      gateway.downloadError = PlatformException(
        code: 'UPDATE_INVALID',
        message: '安装包签名与当前应用不同。',
      );
      await model.download();
      expect(model.downloadedPath, isNull);
      expect(model.message, contains('签名'));
      expect(await model.install(), isFalse);
      gateway.downloadError = null;
      await model.download();
      expect(model.downloadedPath, isNotNull);
    });

    test('安装前缓存丢失或校验失败清除旧路径，允许重新下载', () async {
      await model.check();
      await model.download();
      gateway.installError = PlatformException(
        code: 'UPDATE_INVALID',
        message: '安装包缓存已失效，请重新下载。',
      );
      expect(await model.install(), isFalse);
      expect(model.downloadedPath, isNull);
      expect(model.permissionPending, isFalse);
      gateway.installError = null;
      await model.download();
      expect(gateway.downloadCalls, 2);
      expect(await model.install(), isTrue);
    });

    test('切到后台暂停安装保留有效包，回到前台后无需重新下载', () async {
      await model.check();
      await model.download();
      final path = model.downloadedPath;
      gateway.installError = PlatformException(
        code: 'UPDATE_FOREGROUND_REQUIRED',
      );
      expect(await model.install(), isFalse);
      expect(model.downloadedPath, path);
      expect(model.progress, 1);
      expect(model.permissionPending, isFalse);
      expect(model.message, contains('应用前台'));
      gateway.installError = null;
      expect(await model.install(), isTrue);
      expect(gateway.downloadCalls, 1);
      expect(gateway.installCalls, 2);
    });

    test('未知来源授权后只续接用户已发起的安装，拒绝授权不重复打开设置', () async {
      await model.check();
      await model.resumeInstallation();
      expect(gateway.installCalls, 0);
      await model.download();
      gateway.installResults
        ..clear()
        ..addAll(['permissionRequired', 'installerOpened']);
      expect(await model.install(), isFalse);
      expect(model.permissionPending, isTrue);
      await model.resumeInstallation();
      expect(gateway.installCalls, 1);
      gateway.allowed = true;
      await model.resumeInstallation();
      expect(gateway.installCalls, 2);
      expect(model.permissionPending, isFalse);
      await model.resumeInstallation();
      expect(gateway.installCalls, 2);
    });

    test('重新进入检查保留同一已校验安装包，发布内容变化使旧下载失效', () async {
      await model.check();
      await model.download();
      final previousPath = model.downloadedPath;
      await model.check();
      expect(model.downloadedPath, previousPath);
      gateway.response = releaseResponse(
        assets: [releaseAsset(version: '0.4.32', build: 43)],
      );
      await model.check();
      expect(model.downloadedPath, isNull);
    });
  });

  test('控制器释放后的迟到检查不通知界面或保留更新结果', () async {
    final gateway = UpdateGateway()..pendingLatest = Completer<String>();
    final model = AppUpdateController(gateway: gateway);
    var notifications = 0;
    model.addListener(() => notifications++);
    final pending = model.check();
    await Future<void>.delayed(Duration.zero);
    model.dispose();
    final count = notifications;
    gateway.pendingLatest!.complete(gateway.response);
    expect(await pending, isFalse);
    expect(model.available, isNull);
    expect(notifications, count);
    await gateway.events.close();
  });

  test('控制器释放后取消原生下载并丢弃迟到完成结果', () async {
    final gateway = UpdateGateway();
    final model = AppUpdateController(gateway: gateway);
    await model.check();
    gateway.pendingDownload = Completer<String>();
    final pending = model.download();
    model.dispose();
    gateway.pendingDownload!.complete('/private/cache/updates/late.apk');
    await pending;
    expect(gateway.cancelCalls, 1);
    expect(model.downloadedPath, isNull);
    await gateway.events.close();
  });

  test('平台通道只传更新字段，安装和权限续接使用固定方法', () async {
    const channel = MethodChannel('dev.momentnest/update');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'info' => {
              'versionName': '0.4.30',
              'versionCode': 2041,
              'architecture': 'arm64',
              'channel': 'release',
              'canInstall': false,
            },
            'latest' => releaseResponse(),
            'download' => '/private/cache/updates/verified.apk',
            'install' => 'permissionRequired',
            'canInstall' => true,
            'cancel' => null,
            _ => throw StateError('未知更新方法'),
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final gateway = PlatformAppUpdateGateway();
    expect((await gateway.info()).versionCode, 2041);
    final release = parseAppUpdateRelease(
      await gateway.latest(),
      installedRelease,
    )!;
    final path = await gateway.download(release);
    expect(calls.last.arguments, {
      'url': release.url,
      'sha256': updateHash,
      'size': release.size,
      'versionCode': 2042,
    });
    expect(await gateway.install(path), 'permissionRequired');
    expect(calls.last.arguments, {'path': path});
    expect(await gateway.canInstall(), isTrue);
    await gateway.cancel();
    expect(calls.map((call) => call.method), [
      'info',
      'latest',
      'download',
      'install',
      'canInstall',
      'cancel',
    ]);
  });
}
