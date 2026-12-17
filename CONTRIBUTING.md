# 贡献指南

## 开发前

1. 安装 Flutter 3.47.7 及以上、Dart 3.13.5 及以上。
2. 运行 `flutter pub get`。
3. 提交前运行：

```bash
dart format lib test tool
flutter analyze
flutter test
```

## 约定

- 新功能必须按服务器隔离任何本地持久化数据（键或目录包含 serverId）。
- 不要把密码、token、内网地址、诊断截图、APK 或 `local.properties` 提交进仓库。
- 不要复制第三方项目的源代码；引用设计理念时在 README/PR 中说明来源。
- 播放器/网络/下载相关改动需要补充对应的测试或说明手工验证步骤。
- 界面改动需同时检查 MD3 与液态玻璃两种风格、浅色与深色主题，以及窄屏/平板/横屏布局。
