# 拾光匣 · MomentNest

<img src="assets/branding/momentnest-icon.png" alt="拾光匣图标" width="88" />

**把家庭照片收好，让成长有迹可循。**

![拾光匣：原图备份、成长相册、成长水印与本地整理](assets/promotion/momentnest-cream-apricot-poster.png)

宣传图使用 AI 生成的虚构照片与界面示意，展示当前功能；实际界面截图见下方「界面演示」。

拾光匣是一款面向家庭的本地照片与视频管理工具。它帮助你整理电脑图库、建立宝宝成长相册，并通过局域网将 Android 手机上的原文件备份到 Windows 电脑。

相册与人脸辅助整理在本机运行。手机和电脑各自维护宝宝记录，电脑连接用于原文件上传和备份核对；当前不提供宝宝相册跨设备同步或从电脑下载原文件。

## 平台与发布状态

| 平台 | 当前支持 |
|---|---|
| Windows x64 | Electron 桌面应用，提供安装向导和完整便携目录，无需安装 Node.js 或 Flutter |
| Android 8.0 / API 26 及以上 | Flutter 手机应用，APK 按版本、架构和签名类型区分 |
| iOS、macOS、Linux | 尚未提供经过验收的发行版本 |

**下载与开始使用：**[各平台正式安装包](https://github.com/YouHanHan/momentnest/releases) · [中文上手说明](docs/quick-start.md) · [问题与建议](https://github.com/YouHanHan/momentnest/issues/new/choose)。两端可能分开发行。Windows 常规安装选择最新 Windows 正式版的 `win32-x64-Setup.exe`，Android 选择符合手机架构的正式 `release.apk`。

[0.4.41 桌面实际运行演示](https://github.com/YouHanHan/momentnest/releases/download/v0.4.41/MomentNest-0.4.41-actual-demo.mp4)使用打包程序、独立演示图库与虚构档案，展示图库、原图预览、宝宝相册和成长水印。宣传图仍为 AI 合成示意。

源码仓库为 [YouHanHan/momentnest](https://github.com/YouHanHan/momentnest)，采用 [MIT 许可证](LICENSE)。安装包请从 Releases 已发布版本获取，GitHub 自动生成的 Source code ZIP 是开发源码，不包含可直接运行的 Windows 应用。源码版本以 [桌面配置](apps/desktop/package.json) 和 [手机配置](apps/mobile/pubspec.yaml) 为准，具体构建与设备验证见 [验收记录](docs/verification.md)。

## 可以做什么

- **管理家庭图库**：按月份浏览照片和视频，搜索、收藏、查看拍摄信息；支持已有目录索引与复制归档。
- **建立成长相册**：创建宝宝档案，明确选择参考人脸，使用本地模型辅助查找，并人工确认已加入、疑似和待核对照片。
- **保存成长水印副本**：叠加成长年龄和拍摄日期，单张或批量导出新的 JPEG；日常预览开关沿用本机设置。
- **传输完整原文件**：Android → Windows 局域网 HTTPS 上传，以完整 SHA-256 和大小核对，支持暂停、重试及断点接续。
- **核实备份状态**：区分当前照片库的有效保存回执、其他历史目录已有文件、未传入与需补传；以接收端确认保存为成功依据。
- **在应用内检查更新**：Windows 和 Android 每天首次启动时自动检查，也可在「设置 → 应用更新」手动检查。确认下载并校验通过后，Windows 可退出并打开安装向导，Android 由系统确认覆盖安装。

普通预览读取原文件，保留完整画面与比例；读取失败会明确提示。应用不提供删除照片或视频的能力，原文件、归档副本、水印副本和失败导出文件均保留。

Android 宝宝整理与上传核对的完整内容指纹改由原生工作线程计算，使用固定大小读块并检查读取前后的文件状态，减少逐张原图的 Dart 哈希开销。已有指纹、人脸缓存、暂停续传和人工归属继续复用，原图预览与识别模型保持现有质量。具体验证与性能测量范围见 [验收记录](docs/verification.md)。

## 界面演示

Windows 截图来自 0.4.41 打包程序的实际运行，使用 AI 生成的虚构宝宝照片、独立演示图库与虚构档案，通过真实 IPC 和本地数据库展示相册及成长水印。Android 截图来自当前界面代码与测试接口。图片不包含私人照片或配对信息，不代表物理手机安装或实际人脸识别准确率验收；早期截图生成方式见 [截图说明](docs/screenshots/README.md)。

Windows 家庭图库：

![Windows 家庭图库：AI 虚构宝宝示例照片](https://github.com/YouHanHan/momentnest/releases/download/v0.4.41/MomentNest-actual-library.png)

Windows 宝宝成长相册与水印：

![Windows 宝宝成长相册：AI 虚构宝宝示例照片](https://github.com/YouHanHan/momentnest/releases/download/v0.4.41/MomentNest-actual-growth.png)

Windows 原图与成长水印预览：

![Windows 原图与成长水印预览](https://github.com/YouHanHan/momentnest/releases/download/v0.4.41/MomentNest-actual-preview.png)

Android 相册与宝宝相册：

<img src="docs/screenshots/mobile-gallery-cream-apricot.png" alt="Android 相册" width="260" /> <img src="docs/screenshots/mobile-baby-cream-apricot.png" alt="Android 宝宝相册" width="260" />

## 第一次使用

1. 运行 Windows 安装程序，或解压完整便携目录并运行其中的 EXE。在电脑上登记照片库，并选择新照片保存位置。
2. 安装适合手机架构与现有签名身份的 APK，授权需要访问的相册。将手机和电脑连接到同一个 IPv4 子网的普通局域网。
3. 在电脑显示配对二维码，手机扫码或粘贴配对信息。选择照片或按月备份，核对目标与日期归档规则后开始上传；收到保存回执后才算完成。
4. 需要成长相册时，在各自设备建立宝宝档案并选定参考人脸。检查疑似与待核对结果，再制作需要的水印副本。

在手机内开始同步或人脸整理后，可切换应用或锁屏；运行期间由 Android 前台服务显示进度，并提供通知栏暂停入口。电脑接收时需保持运行。VPN、跨子网及仅移动数据环境会被拒绝；访客 Wi-Fi 或无线隔离可能阻止两端连接。详细操作见 [使用说明](docs/user-guide.md)。

## 安装身份与数据

MomentNest 使用独立 Android 应用标识 `dev.momentnest.app`、正式证书、平台通道和本机数据库。Windows 使用用户目录下的 `.momentnest`。首次使用重新登记照片库、建立宝宝档案并配对；原照片和视频可重新授权与索引。

当前 APK 按新应用安装，不承接其他应用身份的旧记录。正式版与调试版签名不同，后续升级使用相同渠道及证书。详见 [品牌与应用身份](docs/branding.md)。

旧版没有「应用更新」入口时，需先手动安装一次带此功能的版本。Windows 安装包目前未做代码签名。便携版更新会打开安装向导，保留原便携目录。Android 请沿用原签名渠道覆盖安装，首次更新可能需要允许拾光匣安装应用。正常升级保留本机档案、配对、任务和设置，不要卸载或清除数据。

## 当前限制

- 人脸查找是辅助结果，不能保证全部识别正确；人工加入和排除优先。
- 后台同步与人脸整理受 Android 配额、手机省电策略和可用网络限制；系统强制停止后保留已保存进度，打开应用后继续，不承诺永久保活。
- 不提供云账号、公网照片中转或宝宝相册跨设备同步。两端检查和下载更新需要访问 GitHub，离线不影响本地相册。
- 视频支持原文件传输和平台可解码的预览，当前不导出视频成长水印。
- HEIC 与特殊视频编码的预览受平台解码能力影响，失败时不会用缩略图代替原图。
- 单个网络传输文件上限为 2 GiB；历史目录匹配不代表当前目标库已经保存。
- 软件内没有完整的本机状态备份与还原入口；请妥善保留数据目录及手机应用数据。

## 从源码运行

桌面开发需要 Node.js 22.12 及以上版本，建议使用受支持的 LTS。Android 开发另需 Flutter、Android SDK 与 JDK。使用现有锁文件安装依赖，首次准备依赖和公开模型需要联网；发布程序的整理与识别使用包内模型。

```powershell
npm.cmd ci
npm.cmd run models:setup
npm.cmd run media:build -- -Python <Python可执行文件路径> -Jobs 2
npm.cmd run dev
```

桌面媒体工具首次需要 Python 3，从固定源码编译；编译器等工具只准备到项目缓存，内存较少时使用 `-Jobs 1`。手机开发先执行 `npm.cmd run mobile:deps`，再执行 `npm.cmd run mobile:dev`，不需要构建 Windows 媒体工具。模型版本、大小及 SHA-256 固定在仓库清单中，准备脚本不会自动更新模型或许可文件。环境基线、模块边界和首次构建检查见 [开发说明](docs/development.md)。

交付打包使用 `npm.cmd run desktop:package` 与 `npm.cmd run mobile:apk:all`，自动递增补丁版本。同轮调试和正式 APK 共用版本及构建号，保留旧包。Windows 默认核验本地从固定源码构建的媒体工具，也可通过 `--release-media` 复用已发布且通过核验的工具和源码，命令见 [二进制发行核查](docs/binary-distribution.md)。程序和对应源码 ZIP 应附在同一个 Release 中。

Windows 从 GitHub Releases 正式发行列表按安装包版本查找更新。Android 只读取 `releases/latest`，按架构、签名渠道和实际版本码选择 APK。单独发布 Windows 版时请勿将其设为 Latest，以免手机找不到 APK。若两端合并发行并设为 Latest，请同时附上当前 Android 正式包。两端均须沿用统一打包入口生成的文件名，并核对 GitHub 附件的 SHA-256 摘要。

## 文档

| 文档 | 用途 |
|---|---|
| [使用说明](docs/user-guide.md) | 相册、传输、成长整理及常见问题 |
| [开发说明](docs/development.md) | 环境、运行、测试、构建与签名 |
| [隐私与数据](docs/privacy.md) | 权限、数据位置、网络与保存边界 |
| [品牌与应用身份](docs/branding.md) | 两端标识、安装包命名与数据位置 |
| [GitHub 发布准备](docs/github-release.md) | 上传范围、仓库设置、发布资料与检查清单 |
| [产品设计](docs/product-design.md) / [接口说明](docs/api.md) | 行为约束与实现边界 |
| [更新记录](CHANGELOG.md) / [验收记录](docs/verification.md) | 变更与验证证据 |

## 授权与反馈

项目自有代码采用 [MIT 许可证](LICENSE)，允许使用、修改、商用和再分发，须保留版权与许可声明；软件按许可证中的「按原样」条款提供。第三方软件和模型适用各自的许可证，见 [第三方许可说明](THIRD_PARTY_NOTICES.md)。npm 的 `private` 配置只阻止 npm 发布，不决定 GitHub 可见性，也不限制 MIT 授予的权利。

欢迎通过 Issues 反馈或提交 Pull Request。请附平台、版本、复现步骤与脱敏日志，不要提交私人照片、人脸特征、配对二维码、令牌或签名文件。贡献与私密安全报告方式见 [贡献说明](CONTRIBUTING.md) 和 [安全说明](SECURITY.md)。

维护者可运行 `npm.cmd run opensource:check` 生成本地整备报告，核对源码与本地 Git 历史中的常见敏感信息、授权元数据及运行依赖许可缺口。报告的范围与人工待办见 [发布准备](docs/github-release.md)。

文档按当前应用行为维护，构建与设备验证见 [验收记录](docs/verification.md)。
