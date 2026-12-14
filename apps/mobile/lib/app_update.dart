import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'local_store.dart';

const maxUpdateApkBytes = 512 * 1024 * 1024;
const _architectureOffsets = {
  'universal': 0,
  'arm': 1000,
  'arm64': 2000,
  'x64': 4000,
};
final _versionPattern = RegExp(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$');

bool _validVersion(String value) =>
    value.length <= 32 &&
    _versionPattern.hasMatch(value) &&
    value.split('.').every((part) {
      final number = int.tryParse(part);
      return number != null && number <= 2147483647;
    });

/// 读取已安装包的真实版本和渠道，不用桌面发行标签判断手机更新。
class InstalledAppVersion {
  const InstalledAppVersion({
    required this.versionName,
    required this.versionCode,
    required this.architecture,
    required this.channel,
  });

  final String versionName, architecture, channel;
  final int versionCode;

  factory InstalledAppVersion.fromJson(Map<Object?, Object?> value) {
    final name = value['versionName'], code = value['versionCode'];
    final architecture = value['architecture'], channel = value['channel'];
    if (name is! String ||
        !_validVersion(name) ||
        code is! int ||
        code <= 0 ||
        code > 2147483647 ||
        !_architectureOffsets.containsKey(architecture) ||
        (channel != 'release' && channel != 'debug')) {
      throw const FormatException('无法确认当前应用的版本与安装渠道。');
    }
    return InstalledAppVersion(
      versionName: name,
      versionCode: code,
      architecture: architecture as String,
      channel: channel as String,
    );
  }
}

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.versionName,
    required this.versionCode,
    required this.size,
    required this.notes,
    required this.url,
    required this.sha256,
  });

  final String versionName, notes, url, sha256;
  final int versionCode, size;
}

int _compareVersions(String a, String b) {
  final left = a.split('.').map(int.parse).toList();
  final right = b.split('.').map(int.parse).toList();
  for (var index = 0; index < left.length; index++) {
    final comparison = left[index].compareTo(right[index]);
    if (comparison != 0) return comparison;
  }
  return 0;
}

/// 只接受官方仓库、本机架构和同签名渠道的更高版本，下载后仍由原生层核验包体。
AppUpdateRelease? parseAppUpdateRelease(
  String response,
  InstalledAppVersion installed,
) {
  if (response.length > 2 * 1024 * 1024) {
    throw const FormatException('更新信息过大，请稍后重试。');
  }
  Object? decoded;
  try {
    decoded = jsonDecode(response);
  } catch (_) {
    throw const FormatException('更新信息格式无效，请稍后重试。');
  }
  if (decoded is! Map ||
      decoded['draft'] != false ||
      decoded['prerelease'] != false) {
    throw const FormatException('更新信息不是正式发行版本。');
  }
  final tag = decoded['tag_name'], assets = decoded['assets'];
  if (tag is! String ||
      !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$').hasMatch(tag) ||
      assets is! List ||
      assets.length > 500) {
    throw const FormatException('更新信息格式无效。');
  }
  final rawNotes = decoded['body'];
  final notes = rawNotes is String
      ? rawNotes.substring(0, rawNotes.length.clamp(0, 6000))
      : '';
  final filename = RegExp(
    r'^MomentNest-(\d+\.\d+\.\d+)-build([1-9]\d*)-(arm64|arm|x64|universal)-(release|debug)\.apk$',
  );
  AppUpdateRelease? latest;
  for (final asset in assets) {
    if (asset is! Map || asset['name'] is! String) continue;
    final name = asset['name'] as String;
    final match = filename.firstMatch(name);
    if (match == null ||
        match[3] != installed.architecture ||
        match[4] != installed.channel) {
      continue;
    }
    final versionName = match[1]!;
    final build = int.tryParse(match[2]!);
    if (!_validVersion(versionName) || build == null || build > 2147483647) {
      continue;
    }
    final versionCode = build + _architectureOffsets[installed.architecture]!;
    if (versionCode > 2147483647 ||
        versionCode <= installed.versionCode ||
        _compareVersions(versionName, installed.versionName) < 0) {
      continue;
    }
    final size = asset['size'],
        digest = asset['digest'],
        url = asset['browser_download_url'];
    final expectedUrl =
        'https://github.com/YouHanHan/momentnest/releases/download/$tag/$name';
    if (asset['state'] != 'uploaded' ||
        size is! int ||
        size <= 0 ||
        size > maxUpdateApkBytes ||
        digest is! String ||
        !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest) ||
        url != expectedUrl) {
      throw const FormatException('新版安装包的下载地址或校验信息无效，请稍后重试。');
    }
    final candidate = AppUpdateRelease(
      versionName: versionName,
      versionCode: versionCode,
      size: size,
      notes: notes,
      url: expectedUrl,
      sha256: digest.substring(7).toLowerCase(),
    );
    if (latest == null || candidate.versionCode > latest.versionCode) {
      latest = candidate;
    }
  }
  return latest;
}

class AppUpdateProgress {
  const AppUpdateProgress(this.received, this.total);
  final int received, total;
  double? get fraction =>
      total <= 0 ? null : (received / total).clamp(0.0, 1.0);
}

/// 更新网络与安装均使用独立、有限的原生通道，不携带相册或配对数据。
abstract class AppUpdateGateway {
  Future<InstalledAppVersion> info();
  Future<String> latest();
  Stream<AppUpdateProgress> get progress;
  Future<String> download(AppUpdateRelease release);
  Future<String> install(String path);
  Future<bool> canInstall();
  Future<void> cancel();
}

class PlatformAppUpdateGateway extends AppUpdateGateway {
  static const _channel = MethodChannel('dev.momentnest/update');
  static const _events = EventChannel('dev.momentnest/update_progress');

  @override
  Future<InstalledAppVersion> info() async => InstalledAppVersion.fromJson(
    await _channel.invokeMapMethod<Object?, Object?>('info') ?? {},
  );
  @override
  Future<String> latest() async =>
      await _channel.invokeMethod<String>('latest') ?? '';
  @override
  Stream<AppUpdateProgress> get progress => _events
      .receiveBroadcastStream()
      .where(
        (event) =>
            event is Map && event['received'] is int && event['total'] is int,
      )
      .map(
        (event) =>
            AppUpdateProgress(event['received'] as int, event['total'] as int),
      );
  @override
  Future<String> download(AppUpdateRelease release) async =>
      await _channel.invokeMethod<String>('download', {
        'url': release.url,
        'sha256': release.sha256,
        'size': release.size,
        'versionCode': release.versionCode,
      }) ??
      '';
  @override
  Future<String> install(String path) async =>
      await _channel.invokeMethod<String>('install', {'path': path}) ?? '';
  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;
  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}

/// 检查失败不阻塞相册；下载由明确点击启动，安装授权后仅续接本次安装。
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({
    AppUpdateGateway? gateway,
    LocalStore? store,
    DateTime Function()? clock,
  }) : gateway = gateway ?? PlatformAppUpdateGateway(),
       _store = store,
       _clock = clock ?? DateTime.now;

  final AppUpdateGateway gateway;
  final LocalStore? _store;
  final DateTime Function() _clock;
  static const _checkPreference = 'app-update-last-check-v1';
  InstalledAppVersion? installed;
  AppUpdateRelease? available;
  String? downloadedPath;
  bool checking = false,
      downloading = false,
      installing = false,
      permissionPending = false;
  bool _disposed = false, _cancelling = false, _resuming = false;
  double? progress;
  String message = '';
  bool get busy =>
      checking || downloading || installing || _cancelling || _resuming;
  int _generation = 0;
  DateTime? _lastCheck;
  Future<InstalledAppVersion>? _infoFuture;
  StreamSubscription<AppUpdateProgress>? _progressSubscription;
  Completer<void>? _downloadCompletion;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  /// 设置页可独立读取当前版本，不需要等待联网检查。
  Future<void> initialize() async {
    if (_disposed || installed != null) return;
    final operation = _infoFuture ??= gateway.info();
    try {
      final value = await operation;
      if (!_disposed) installed = value;
    } catch (_) {
      // 未接入的平台或临时读取失败不影响本地相册，手动检查仍可重试。
    } finally {
      if (identical(_infoFuture, operation)) _infoFuture = null;
      _changed();
    }
  }

  Future<DateTime?> _previousCheck() async {
    if (_lastCheck != null) return _lastCheck;
    try {
      final previous = await _store?.preference(_checkPreference);
      if (previous is int) return DateTime.fromMillisecondsSinceEpoch(previous);
    } catch (_) {
      /* 本地设置暂不可用时仍可检查更新。 */
    }
    return null;
  }

  Future<void> _recordCheck(DateTime now) async {
    _lastCheck = now;
    try {
      await _store?.setPreference(_checkPreference, now.millisecondsSinceEpoch);
    } catch (_) {
      /* 保存失败只影响下次启动的限频，不影响本次更新。 */
    }
  }

  Future<bool> check({bool automatic = false}) async {
    if (_disposed || busy) return false;
    final generation = ++_generation;
    checking = true;
    message = '';
    _changed();
    try {
      await initialize();
      if (!_current(generation)) return false;
      if (installed == null) throw const FormatException('暂时无法读取当前版本，请稍后重试。');
      final now = _clock(), previous = await _previousCheck();
      if (!_current(generation)) return false;
      if (automatic &&
          previous != null &&
          !now.isBefore(previous) &&
          now.difference(previous) < const Duration(days: 1)) {
        return false;
      }
      await _recordCheck(now);
      if (!_current(generation)) return false;
      final response = await gateway.latest();
      if (!_current(generation)) return false;
      final candidate = parseAppUpdateRelease(response, installed!);
      if (candidate?.sha256 != available?.sha256 ||
          candidate?.versionCode != available?.versionCode) {
        downloadedPath = null;
        permissionPending = false;
      }
      available = candidate;
      if (!automatic) {
        message = candidate == null
            ? '当前没有适用于此版本的更新。'
            : '发现新版本 ${candidate.versionName}。';
      }
      return candidate != null;
    } catch (error) {
      if (_current(generation) && !automatic) {
        message = _errorMessage(error, '暂时无法检查更新，请联网后重试。');
      }
      return false;
    } finally {
      if (_current(generation)) {
        checking = false;
        _changed();
      }
    }
  }

  Future<void> download() async {
    if (_disposed || busy || available == null) return;
    final release = available!, generation = ++_generation;
    final completion = Completer<void>();
    _downloadCompletion = completion;
    downloading = true;
    permissionPending = false;
    downloadedPath = null;
    progress = 0;
    message = '';
    _changed();
    StreamSubscription<AppUpdateProgress>? subscription;
    try {
      if (!_current(generation)) return;
      subscription = gateway.progress.listen((event) {
        if (_current(generation) && downloading) {
          progress = event.fraction;
          _changed();
        }
      }, onError: (Object _) {});
      _progressSubscription = subscription;
      final path = await gateway.download(release);
      if (!_current(generation)) return;
      if (path.isEmpty) throw const FormatException('下载结果无效，请重新下载。');
      downloadedPath = path;
      progress = 1;
      message = '安装包已下载并通过校验。';
    } catch (error) {
      if (_current(generation)) {
        message = _errorMessage(error, '下载失败，请检查网络后重试。');
      }
    } finally {
      // 进度订阅的异步清理不阻塞安装；迟到进度由任务代次和下载状态共同隔离。
      unawaited(subscription?.cancel().catchError((Object _) {}));
      if (identical(_progressSubscription, subscription)) {
        _progressSubscription = null;
      }
      if (_current(generation)) {
        downloading = false;
        _changed();
      }
      if (identical(_downloadCompletion, completion)) {
        _downloadCompletion = null;
      }
      completion.complete();
    }
  }

  Future<void> cancelDownload() async {
    if (_disposed || !downloading || _cancelling) return;
    final completion = _downloadCompletion;
    ++_generation;
    _cancelling = true;
    downloading = false;
    progress = null;
    message = '已取消下载。';
    _changed();
    try {
      await gateway.cancel();
    } catch (_) {
      /* 迟到的下载结果已失效，不再进入安装。 */
    } finally {
      // 原生任务实际退出后才允许重试，避免旧任务进度混入新下载。
      await completion?.future;
      _cancelling = false;
      _changed();
    }
  }

  Future<bool> install() async {
    if (_disposed || busy || downloadedPath == null) return false;
    final generation = ++_generation;
    installing = true;
    permissionPending = false;
    message = '';
    _changed();
    try {
      final result = await gateway.install(downloadedPath!);
      if (!_current(generation)) return false;
      if (result == 'permissionRequired') {
        permissionPending = true;
        message = '请允许拾光匣安装应用，返回后继续安装。';
        return false;
      }
      if (result != 'installerOpened') {
        throw const FormatException('暂时无法打开系统安装界面。');
      }
      message = '已打开系统安装界面，请按提示完成升级。';
      return true;
    } catch (error) {
      if (_current(generation)) {
        permissionPending = false;
        if (error is PlatformException &&
            error.code == 'UPDATE_FOREGROUND_REQUIRED') {
          message = '安装包已就绪，请回到应用前台后点击“继续安装”。';
        } else {
          downloadedPath = null;
          progress = null;
          message = _errorMessage(error, '安装启动失败，请重新下载后重试。');
        }
      }
      return false;
    } finally {
      if (_current(generation)) {
        installing = false;
        _changed();
      }
    }
  }

  Future<void> resumeInstallation() async {
    if (_disposed || busy || !permissionPending || downloadedPath == null) {
      return;
    }
    _resuming = true;
    var allowed = false;
    try {
      allowed = await gateway.canInstall();
    } catch (_) {
      /* 授权状态读取失败时保留手动重试入口。 */
    } finally {
      _resuming = false;
    }
    if (!_disposed && allowed && permissionPending) await install();
  }

  String _errorMessage(Object error, String fallback) {
    if (error is FormatException && error.message.isNotEmpty) {
      return error.message;
    }
    if (error is PlatformException && error.message?.isNotEmpty == true) {
      return error.message!;
    }
    return fallback;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    unawaited(_progressSubscription?.cancel().catchError((Object _) {}));
    if (downloading) unawaited(gateway.cancel().catchError((Object _) {}));
    super.dispose();
  }
}
