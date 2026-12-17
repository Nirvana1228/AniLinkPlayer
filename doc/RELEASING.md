# Release 流程

项目采用 **SemVer 版本号 + `pubspec.yaml` 单一版本源 + Git tag 驱动发布**。

## 1. 准备版本

1. 修改 `pubspec.yaml` 的 `version: X.Y.Z+N`：
   - `X.Y.Z` 是用户可见版本（SemVer）；
   - `N` 是 Android `versionCode` / iOS `CFBundleVersion`，**必须递增**。
2. 在 `CHANGELOG.md` 顶部增加 `## X.Y.Z` 章节，写清新增/修复内容。
3. 本地检查：

```bash
dart tool/check_version.dart vX.Y.Z
flutter analyze
flutter test
```

## 2. 创建 Release

```bash
git commit -am "chore: release vX.Y.Z"
git tag vX.Y.Z
git push origin main --follow-tags
```

推送 `v*` tag 后，`.github/workflows/release.yml` 会：

1. 校验 tag、`pubspec.yaml` 版本、`CHANGELOG.md` 章节一致，并执行格式检查、`flutter analyze` 与全量测试，不一致或失败直接中止；
2. 并行构建 Android（`--split-per-abi` 并签名）、Windows、macOS、iOS（未签名 IPA）、Linux；
3. 统一生成 `SHA256SUMS.txt`，发布到 GitHub Release。

### 必须配置的 Secrets（Android 签名）

| Secret | 说明 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | 上传 keystore 的 Base64（`base64 -w 0 android/anilink-upload.jks`） |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | key alias |
| `ANDROID_KEY_PASSWORD` | key 密码 |

Windows/macOS 构建在 GitHub 托管 runner 上可直接产出；macOS 应用未做 Developer ID 签名/公证，iOS 产物为未签名 IPA（需要自备签名环境后方可安装）。如需正式商店分发，请追加对应 Apple 签名 Secrets 与签名配置。

## 3. 客户端更新

- 更新源通过构建参数注入，流水线自动传入当前仓库（默认 `eventhorizonsky/AniLinkPlayer`，可在 `lib/data/update_service.dart` 调整）：

```bash
flutter build apk --release --split-per-abi \
  --dart-define=GITHUB_REPO=owner/repo
```

- 检查更新与下载更新包默认支持 GitHub 直连 + 公共加速链路。可用构建参数覆盖镜像列表（逗号分隔，必须以 `/` 结尾或会被自动补全）：
  - `--dart-define=UPDATE_API_MIRRORS=https://gh-proxy.com/`
  - `--dart-define=UPDATE_ASSET_MIRRORS=https://gh-proxy.com/,https://ghfast.top/`
- 资产下载会并发探测各渠道 HEAD 响应耗时，优先使用最快且完整通过大小/SHA-256 校验的来源。

- 客户端读取最新的非 draft、非预发布 GitHub Release，比较 `tag_name` 去掉 `v` 后的 SemVer；
- 自动按平台/架构匹配资产名：
  - Android：`arm64-v8a` / `armeabi-v7a` / `x86_64` + `.apk`
  - Windows/macOS：含 `windows` / `macos` 的 `.zip`
  - Linux：含 `linux` 的 `.tar.gz` 或 `.zip`
  - iOS：含 `ios` 的 `.ipa` 或 `.zip`
- 手动入口：设置 → 关于 → 检查更新。Android 下载完成后通过 `FileProvider` 调起系统安装器；系统需要用户允许「安装未知应用」。
