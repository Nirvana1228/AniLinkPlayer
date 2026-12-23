# AniLink Player

AniLinkService 的 Flutter 客户端。面向自建 AniLinkService / NAS 媒体库，提供播放、字幕、弹幕、离线缓存、账号同步与 GitHub Release 更新。

## 支持平台

| 平台 | 状态 | 产物 |
|---|---|---|
| Android | 完整支持（原生通道最全） | 按 ABI 分包的签名 APK |
| Windows | 支持构建与播放 | `windows-x64.zip` |
| macOS | 支持构建与播放 | `macos.zip`（ad-hoc 未公证） |
| Linux | 支持构建（依赖系统 libmpv） | `linux-x64.tar.gz` |
| iOS / iPadOS 15+ | [安装与使用说明](doc/IOS.md) · 需自行签名 | `AniLinkPlayer-ios-unsigned.ipa` |

> iOS 支持亮度恢复、应用内音量、电量、系统字体、锁屏控制、后台播放及画中画。独立构建见 [iOS 工作流](.github/workflows/ios.yml)。

## 功能

- **播放器**：基于 `media_kit`（libmpv），支持 MKV/MP4/HEVC/AV1、硬件解码、多音轨、内封与外挂字幕（ASS/SSA 走 libass）、字幕时间轴偏移。
- **详情页续播**：右下角悬浮播放按钮自动选择续播剧集与版本，无需弹窗；当前剧集无播放历史时从头开始，离线时只选择已缓存剧集。
- **弹幕**：解析 B 站/弹弹 Play XML，Canvas 直绘；支持滚动/顶部/底部、字号、透明度、区域、速度、描边、海量模式与发送弹幕。
- **手势与全屏**：单击显隐控制栏、双击按左中右三区配置、长按加速、左右滑动快进、纵向亮度/音量、全屏横屏。
- **离线缓存**：按服务器隔离的下载中心，视频 + 弹幕 + 字幕缓存，支持断点续传、取消、校验与单集/整部刷新。
- **多服务器**：服务器增删改、默认站、活动站切换；认证状态、token、播放进度、缓存均按服务器隔离。
- **账号**：登录、自动续签（可选保存密码到 Keystore）、追番、历史、消息、我的弹幕。
- **界面**：MD3 与液态玻璃两套风格，适配手机/平板/横屏，支持浅色、深色与系统主题；正式应用图标覆盖 Android/Windows/iOS/macOS。
- **更新**：设置 → 关于可检查 GitHub 最新 Release、查看更新说明并下载当前平台架构安装包；检查与下载支持公共加速链路探测、自动回退和 SHA-256 校验。
- **本地缓存**：下载中心可更换缓存目录、恢复默认位置；服务器被删除后其已有缓存仍会显示并支持离线播放/删除。

## 环境要求

- Flutter ≥ 3.47.0（CI 固定 3.47.7）
- Dart ≥ 3.13.5
- Android：Java 17 + Android SDK
- Windows：Visual Studio 2022（Desktop development with C++）
- Linux：`clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libblkid-dev liblzma-dev libsecret-1-dev libsecret-1-0`
- iOS/macOS：Xcode + CocoaPods

## 构建与运行

```bash
flutter pub get
dart tool/check_version.dart
flutter analyze
flutter test
```

常用构建：

```bash
# Android（release 需配置签名）
flutter build apk --release --split-per-abi \
  --dart-define=GITHUB_REPO=owner/repo

flutter build windows --release --dart-define=GITHUB_REPO=owner/repo
flutter build macos --release --dart-define=GITHUB_REPO=owner/repo
flutter build linux --release --dart-define=GITHUB_REPO=owner/repo
flutter build ios --release --no-codesign --dart-define=GITHUB_REPO=owner/repo
```

Android release 签名参考 [`android/key.properties.example`](android/key.properties.example)；未配置时不会误用调试签名。

## 发布流水线

推送 `v*` tag（例如 `git tag v1.5.0 && git push origin v1.5.0`）触发 [`.github/workflows/release.yml`](.github/workflows/release.yml)：

1. 校验 tag、`pubspec.yaml` 版本与 `CHANGELOG.md` 章节完全一致；
2. 并行构建 Android（ABI 分包）、Windows、macOS、iOS（未签名 IPA）、Linux；
3. 生成 `SHA256SUMS.txt` 并发布 GitHub Release。

Android 签名需要在仓库 Secrets 中配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。完整步骤、资产命名与客户端更新协议见 [`doc/RELEASING.md`](doc/RELEASING.md)。

## 更新检查

- 更新源在构建时通过 `--dart-define=GITHUB_REPO=owner/repo` 注入；GitHub Actions 自动传入当前仓库，未注入时默认 `eventhorizonsky/AniLinkPlayer`。
- 客户端请求 GitHub `releases/latest`，比较 SemVer 后按平台/架构选择资产（Android `arm64-v8a`/`armeabi-v7a`/`x86_64`、Windows/macOS `.zip`、Linux `.tar.gz`/`.zip`、iOS `.ipa`/`.zip`）。
- Android 更新包通过 `FileProvider` 交给系统安装器；需要用户允许「安装未知应用」。
- 桌面平台下载后调用系统默认程序打开更新包；iOS 产物未签名，仅支持自备签名环境安装。

## 测试

```bash
flutter test
```

自动化测试覆盖 iOS 通道、后台策略、缓存路径迁移、设置布局，以及弹幕解析与调度、手势、弹幕输入、字幕脚本、设置解析、分页/模型、认证续签与登出、多服务器隔离、下载元数据合并与进度队列隔离、更新源加速与回退、榜单时间区间、弹窗关闭与状态栏主题匹配等。

## 配置与数据

- 服务器配置、设置、播放进度、待上报队列分别按版本化 key 存储；播放进度与待上报队列按服务器 id 命名空间隔离。
- 密码与 token 通过 `flutter_secure_storage` 保存（Android Keystore / iOS Keychain）；不要把 keystore、`local.properties`、`key.properties` 或诊断截图提交到仓库。
- iOS 的下载保存在应用内支持目录，Android 默认位于应用专属外部目录的 `anilink_downloads/<serverId>/` 下，可在下载中心查看与清空。
- 诊断日志默认仅在 debug 或显式 `--dart-define=ANILINK_DIAG=true` 时启用，写入应用缓存目录。

## 应用图标

图标沿用 AniLinkService 的视觉形象：原始素材为 [`doc/app_icon_source.png`](doc/app_icon_source.png)，已去除白色圆角方框并生成透明抠图 [`doc/app_icon_cutout.png`](doc/app_icon_cutout.png)；角色头部在自适应图标中留有安全边距，不会被裁切。生成结果位于 [`doc/app_icon_1024.png`](doc/app_icon_1024.png)、Android `mipmap-*`/`anydpi-v26`/`anydpi-v33`、Windows `app_icon.ico`、iOS/macOS `AppIcon.appiconset`、Linux `linux/runner/resources/app_icon.png`。修改设计后可运行：

```bash
python tool/generate_icons.py
```

## 许可证

本项目采用 [Apache License 2.0](LICENSE)。

## 致谢

界面与交互设计思路参考了开源项目 `open-ani/animeko`、`NeriPlayer` 的公开设计理念与交互约定；未复制其源代码或资源。另感谢 `media_kit`、`canvas_danmaku`、`liquid_glass_renderer` 等依赖的维护者。
