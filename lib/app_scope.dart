import 'package:flutter/widgets.dart';

import 'data/anilink_api.dart';
import 'data/auth_manager.dart';
import 'data/credential_store.dart';
import 'data/download_manager.dart';
import 'data/download_store.dart';
import 'data/progress_reporter.dart';
import 'data/progress_store.dart';
import 'data/server_store.dart';
import 'data/settings_store.dart';
import 'data/site_info_store.dart';
import 'data/unread_store.dart';

/// 应用级依赖容器：由 `main` 构造一次，向下通过 [InheritedWidget] 暴露。
///
/// 为什么不用全局单例：依赖注入让「谁创建谁释放」边界清晰，
/// 也方便测试时替换为假实现。
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.progress,
    required this.auth,
    required this.servers,
    required this.credentials,
    required this.downloads,
    required this.downloadManager,
    required this.api,
    required this.siteInfo,
    required this.unread,
    required this.progressReporter,
    required super.child,
  });

  final SettingsStore settings;
  final ProgressStore progress;

  /// 播放进度上报器：在线直报 + 离线补报队列。
  ///
  /// 与 [progress]（纯本地）是两层：本机进度保证「同一台设备续播」，
  /// 上报器保证「服务端 / 其它设备知道看到哪儿」。
  final ProgressReporter progressReporter;

  /// 登录态与自动续签。
  final AuthManager auth;

  /// 多服务器配置。
  final ServerStore servers;

  /// 凭据（密码 / token）安全存储。
  final CredentialStore credentials;

  /// 下载中心的本地缓存索引（目录 + 元数据 + 已下载剧集）。
  final DownloadStore downloads;

  /// 下载执行器（拉视频/弹幕/字幕）。
  final DownloadManager downloadManager;

  final AniLinkApi api;

  /// 当前服务器的站点信息（站点名/描述）。
  final SiteInfoStore siteInfo;

  /// 未读消息数（首页铃铛的红点）。
  final UnreadStore unread;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found in widget tree');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      settings != oldWidget.settings ||
      progress != oldWidget.progress ||
      auth != oldWidget.auth ||
      servers != oldWidget.servers ||
      credentials != oldWidget.credentials ||
      downloads != oldWidget.downloads ||
      downloadManager != oldWidget.downloadManager ||
      api != oldWidget.api ||
      siteInfo != oldWidget.siteInfo ||
      unread != oldWidget.unread ||
      progressReporter != oldWidget.progressReporter;
}
