import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'app_scope.dart';
import 'data/anilink_api.dart';
import 'data/auth_manager.dart';
import 'data/credential_store.dart';
import 'data/download_manager.dart';
import 'data/download_store.dart';
import 'data/system_channel.dart';
import 'data/progress_reporter.dart';
import 'data/progress_store.dart';
import 'data/server_profile.dart';
import 'data/server_store.dart';
import 'data/settings_store.dart';
import 'data/site_info_store.dart';
import 'data/unread_store.dart';
import 'design/design_tokens.dart';
import 'pages/main_shell.dart';
import 'pages/server_list_page.dart';
import 'theme.dart';
import 'utils/diag_log.dart';
import 'utils/image_source.dart';
import 'utils/motion.dart';
import 'widgets/auth_refresh_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 必须在使用任何 media_kit API 之前初始化（加载 libmpv）。
  MediaKit.ensureInitialized();

  // 探测系统动态色彩与外部目录（失败不影响启动）。
  await SystemChannel.probe();

  // 启动诊断日志：release 包也能把字幕/播放的关键事件写到
  // /sdcard/Android/data/<包名>/files/anilink-diag.log，出问题时可直接取。
  await DiagLog.start();

  final servers = await ServerStore.load();
  final active = servers.startupServer;
  final settings = await SettingsStore.load();
  final progress = await ProgressStore.load(serverId: active?.id);
  final downloads = await DownloadStore.load(serverId: active?.id);
  final credentials = CredentialStore();

  final auth = AuthManager(servers: servers, credentials: credentials);
  // 冷启动恢复 token（只读本地，不发请求；真正失效会在首个 401 暴露）。
  await auth.restore();

  runApp(
    AniLinkPlayerDemo(
      settings: settings,
      progress: progress,
      servers: servers,
      downloads: downloads,
      credentials: credentials,
      auth: auth,
    ),
  );
}

class AniLinkPlayerDemo extends StatefulWidget {
  const AniLinkPlayerDemo({
    super.key,
    required this.settings,
    required this.progress,
    required this.servers,
    required this.downloads,
    required this.credentials,
    required this.auth,
  });

  final SettingsStore settings;
  final ProgressStore progress;
  final ServerStore servers;
  final DownloadStore downloads;
  final CredentialStore credentials;
  final AuthManager auth;

  @override
  State<AniLinkPlayerDemo> createState() => _AniLinkPlayerDemoState();
}

class _AniLinkPlayerDemoState extends State<AniLinkPlayerDemo> {
  late AniLinkApi _api;
  DownloadManager? _downloads;

  /// 播放进度上报器。整个 App 一份：离线积压队列要跨页面、跨服务器切换
  /// 保留下来，每次重建实例都重新读一遍偏好文件没有必要。
  late ProgressReporter _reporter;

  /// 站点信息与未读数可以是 null——它们依赖 `_api`，而 `_api` 又要先建。
  /// 用可空字段而不是 `late`，避免「首帧读 late 字段」的时序陷阱。
  SiteInfoStore? _siteInfo;
  UnreadStore? _unread;
  String? _builtForServerId;

  /// 上一次 build 时的界面风格。风格**切换**（MD3 ↔ 玻璃）时主题动画
  /// 归零，见 [build] 里的说明。
  UiStyle? _lastUiStyle;

  @override
  void initState() {
    super.initState();
    _buildClients();
    _reporter = _reporterOrNull!;
    // 服务器列表变化（切活动站/换地址）时重建客户端。
    widget.servers.addListener(_onServersChanged);
  }

  AniLinkApi _createApi(ServerProfile? server) {
    final serverId = server?.id;
    // 服务端 ECH / 代理方案会把封面下发成相对地址（/api/images/bgm?u=...），
    // 图片解码需要用服务器地址补全；与 API 客户端一起随服务器切换更新。
    imageBaseUrl = server?.baseUrl;
    return AniLinkApi(
      baseUrl: server?.baseUrl ?? 'http://127.0.0.1',
      serverId: serverId,
      tokenProvider: serverId == null
          ? null
          : () => widget.auth.tokenForServer(serverId),
      tokenHeaderProvider: serverId == null
          ? null
          : () => widget.auth.tokenHeaderFor(serverId),
      onUnauthorized: serverId == null
          ? null
          : () => widget.auth.handleUnauthorized(serverId: serverId),
    );
  }

  /// 建/重建 API 客户端与跟着服务器走的 store。
  void _buildClients() {
    final server = widget.servers.startupServer;
    _builtForServerId = server?.id;
    widget.progress.setServer(server?.id);
    _api = _createApi(server);

    _siteInfo?.dispose();
    _unread?.dispose();
    _siteInfo = SiteInfoStore(_api);
    _unread = UnreadStore(auth: widget.auth, api: _api);

    // 下载索引与下载器都跟着服务器隔离，避免相同 animeId 串站。
    unawaited(widget.downloads.switchServer(server?.id));
    if (_downloads == null) {
      _downloads = DownloadManager(store: widget.downloads, api: _api);
    } else {
      _downloads!.api = _api;
    }

    if (_reporterOrNull == null) {
      _reporterOrNull = ProgressReporter(api: _api);
    } else {
      _reporterOrNull!.api = _api;
    }
    unawaited(_reporterOrNull!.setServer(server?.id));
  }

  ProgressReporter? _reporterOrNull;

  void _onServersChanged() {
    final server = widget.servers.startupServer;
    final nextId = server?.id;
    final nextUrl = server?.baseUrl;
    if (nextId == _builtForServerId && nextUrl == _api.baseUrl) return;

    final old = _api;
    _downloads?.cancelAll();
    _buildClients();
    old.dispose();
    if (server != null) {
      unawaited(widget.auth.switchServer(server));
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.servers.removeListener(_onServersChanged);
    _siteInfo?.dispose();
    _unread?.dispose();
    _downloads?.dispose();
    _api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      settings: widget.settings,
      progress: widget.progress,
      auth: widget.auth,
      servers: widget.servers,
      credentials: widget.credentials,
      downloads: widget.downloads,
      downloadManager: _downloads!,
      api: _api,
      siteInfo: _siteInfo!,
      unread: _unread!,
      progressReporter: _reporter,
      // 主题变化时整棵树按新配色重建。这里同时监听 settings（主题色/模式）
      // 与系统壁纸取色（动态色彩），任一变化都重算 ThemeData。
      child: ValueListenableBuilder(
        valueListenable: widget.settings,
        builder: (context, settings, child) {
          final styleChanged = _lastUiStyle != settings.uiStyle;
          _lastUiStyle = settings.uiStyle;
          // 动态色彩：只在设备支持（Android 12+）且用户开了开关时启用。
          // 取不到系统色时回落成用户选的主题色，不会变成灰的。
          final dynamicLight =
              settings.useDynamicColor && SystemChannel.supportsDynamicColor
              ? SystemChannel.accentFor(Brightness.light)
              : null;
          final dynamicDark =
              settings.useDynamicColor && SystemChannel.supportsDynamicColor
              ? SystemChannel.accentFor(Brightness.dark)
              : null;

          return MaterialApp(
            title: 'AniLink Player',
            debugShowCheckedModeBanner: false,
            themeMode: settings.themeMode.mode,
            theme: buildTheme(
              brightness: Brightness.light,
              accent: settings.accent,
              uiStyle: settings.uiStyle,
              dynamicSeed: dynamicLight,
            ),
            darkTheme: buildTheme(
              brightness: Brightness.dark,
              accent: settings.accent,
              uiStyle: settings.uiStyle,
              dynamicSeed: dynamicDark,
              highContrastDark: settings.highContrastDark,
            ),
            // 换主题色（同一套风格内）时快速交叉淡入；
            // 切风格（MD3 ↔ 液态玻璃）时归零——两套色板差异太大，
            // 320ms 的交叉淡化会让全屏组件经历一个「发灰的中间态」，
            // 这就是切换闪烁的来源。瞬切 + 布局同步重建反而干净。
            themeAnimationDuration: styleChanged
                ? Duration.zero
                : const Duration(milliseconds: 200),
            themeAnimationCurve: AppMotion.emphasized,
            // 续签遮罩挂在 MaterialApp 之上，保证任何页面都能盖住。
            builder: (context, child) {
              // 全应用默认状态栏样式跟随当前明暗主题。首页等没有 AppBar
              // 的页面此前会继承系统默认的浅色图标，在浅色背景上完全看不清。
              final mode = settings.themeMode;
              final platformBrightness =
                  MediaQuery.maybePlatformBrightnessOf(context) ??
                  WidgetsBinding.instance.platformDispatcher.platformBrightness;
              final brightness = switch (mode) {
                AppThemeMode.light => Brightness.light,
                AppThemeMode.dark => Brightness.dark,
                AppThemeMode.system => platformBrightness,
              };
              final isDark = brightness == Brightness.dark;
              final overlayStyle = SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: isDark
                    ? Brightness.light
                    : Brightness.dark,
                statusBarBrightness: isDark
                    ? Brightness.dark
                    : Brightness.light,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
                systemNavigationBarIconBrightness: isDark
                    ? Brightness.light
                    : Brightness.dark,
                systemStatusBarContrastEnforced: false,
                systemNavigationBarContrastEnforced: false,
              );
              return AppDesign(
                // 设计 token 挂在 MaterialApp 的 builder 里而不是外面：
                // builder 在 Theme 之内，`AppSurface` 同时能读到 Theme
                // 与 token，两者不会出现「主题已换、圆角没换」的中间帧。
                tokens: tokensFor(settings.uiStyle),
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: overlayStyle,
                  child: AuthRefreshOverlay(
                    auth: widget.auth,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              );
            },
            home: const _AppRoot(),
          );
        },
      ),
    );
  }
}

/// 应用根页面：配置过服务器时直接进入服务器内的主框架，只有尚未配置
/// 任何服务器时才展示服务器管理页。这样首页/详情页返回不会退回管理页，
/// 管理服务器改为二级页面从首页菜单主动进入。
class _AppRoot extends StatelessWidget {
  const _AppRoot();

  @override
  Widget build(BuildContext context) {
    final servers = AppScope.of(context).servers;
    return ValueListenableBuilder<ServerState>(
      valueListenable: servers,
      builder: (context, state, _) {
        final active = state.activeServer;
        if (active == null) return const ServerListPage();
        return MainShell(
          key: ValueKey<String>('shell:${active.id}:${active.baseUrl}'),
          serverId: active.id,
        );
      },
    );
  }
}
