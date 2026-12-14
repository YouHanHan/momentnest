import 'dart:async';
import 'package:flutter/material.dart';
import 'app_update.dart';

/// 更新包仅在用户点击后下载，验证完成再交给系统确认安装。
class AppUpdateScreen extends StatefulWidget {
  const AppUpdateScreen({
    super.key,
    required this.controller,
    this.installationAllowed,
  });

  final AppUpdateController controller;
  final bool Function()? installationAllowed;

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen>
    with WidgetsBindingObserver {
  AppUpdateController get model => widget.controller;
  AppLifecycleState? _lifecycleState;
  bool get inForeground =>
      _lifecycleState == null || _lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    _lifecycleState = WidgetsBinding.instance.lifecycleState;
    WidgetsBinding.instance.addObserver(this);
    unawaited(model.check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    if (state == AppLifecycleState.resumed &&
        widget.installationAllowed?.call() != false) {
      unawaited(model.resumeInstallation());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> downloadAndInstall() async {
    await model.download();
    if (mounted && inForeground && model.downloadedPath != null) {
      await installUpdate();
    }
  }

  /// 覆盖安装会结束当前进程，先让用户暂停正在执行的媒体任务。
  Future<void> installUpdate() async {
    if (!inForeground) return;
    if (widget.installationAllowed?.call() == false) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先暂停同步或人脸整理，再继续安装更新。')));
      return;
    }
    await model.install();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      final installed = model.installed;
      final release = model.available;
      return Scaffold(
        appBar: AppBar(title: const Text('应用更新')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Icon(Icons.system_update_outlined, size: 48),
              const SizedBox(height: 16),
              const Text(
                '拾光匣',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                installed == null
                    ? '正在读取当前版本…'
                    : '当前版本 ${installed.versionName} · ${installed.channel == 'release' ? '正式版' : '调试版'}',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (release != null) ...[
                Text(
                  '发现新版本 ${release.versionName}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '安装包 ${(release.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                ),
                const SizedBox(height: 12),
                if (release.notes.isNotEmpty)
                  ExpansionTile(
                    title: const Text('更新说明'),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 12),
                    children: [Text(release.notes)],
                  ),
                const SizedBox(height: 20),
              ],
              if (model.checking) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 12),
                const Text('正在检查更新…'),
              ],
              if (model.downloading) ...[
                LinearProgressIndicator(value: model.progress),
                const SizedBox(height: 12),
                Text(
                  model.progress == null
                      ? '正在下载安装包…'
                      : '正在下载 ${(model.progress! * 100).toStringAsFixed(0)}%',
                ),
                TextButton(
                  key: const ValueKey('update-cancel'),
                  onPressed: model.cancelDownload,
                  child: const Text('取消下载'),
                ),
              ],
              if (model.message.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(model.message, key: const ValueKey('update-message')),
              ],
              const SizedBox(height: 16),
              if (release != null && !model.downloading)
                FilledButton.icon(
                  key: const ValueKey('update-install'),
                  onPressed: model.busy
                      ? null
                      : model.downloadedPath == null
                      ? downloadAndInstall
                      : installUpdate,
                  icon: const Icon(Icons.system_update_alt),
                  label: Text(
                    model.installing
                        ? '正在打开安装程序…'
                        : model.downloadedPath == null
                        ? '下载并安装'
                        : model.permissionPending
                        ? '授权并继续安装'
                        : '继续安装',
                  ),
                ),
              TextButton.icon(
                key: const ValueKey('update-check'),
                onPressed: model.busy ? null : () => model.check(),
                icon: const Icon(Icons.refresh),
                label: const Text('检查更新'),
              ),
              const SizedBox(height: 20),
              const Text('打开应用时每天自动检查一次。安装包从项目发布页下载，可能消耗移动数据。更新失败可重试，不影响相册使用。'),
              const SizedBox(height: 12),
              const Text(
                '安装前会验证文件完整性和应用签名。首次安装更新需允许“安装未知应用”，然后由系统确认覆盖安装。请沿用原签名渠道，不要卸载或清除应用数据。',
              ),
            ],
          ),
        ),
      );
    },
  );
}
