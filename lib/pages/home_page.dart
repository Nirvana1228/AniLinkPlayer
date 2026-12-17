import 'dart:async';

import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../app_scope.dart';
import '../data/auth_manager.dart';
import '../data/server_store.dart';
import '../data/download_store.dart';
import '../data/site_name_resolver.dart';
import '../data/server_profile.dart';
import '../models/anime_item.dart';
import '../models/paged.dart';
import '../models/trending.dart';
import '../models/user_profile.dart';
import '../utils/breakpoints.dart';
import '../utils/motion.dart';
import '../widgets/home/poster_row.dart';
import '../widgets/remote_image.dart';
import '../widgets/skeleton.dart';
import 'anime_detail_page.dart';
import 'discover_page.dart';
import 'downloads_page.dart';
import 'history_page.dart';
import 'message_center_page.dart';
import 'player_page.dart';
import 'server_list_page.dart';
import 'trending_board_page.dart';

/// 首页。
///
/// 结构：站点名（可切服务器）→ 横幅轮播 → 继续观看 → 本周热播榜 → 本季新番榜。
///
/// 「继续观看」用**服务端播放历史**而不是本地进度：它跨设备、自带
/// 番剧名/集名/封面，不需要再去媒体库反查标题。
///
/// ## 排序与历史页保持一致
///
/// 上一版首页自己按 `progressPercent` 过滤后 `.take(12)`，而历史页
/// 完全按服务端顺序（`lastPlayTime` 倒序）。同一批数据两个页面顺序不同，
/// 用户会觉得「首页那条不是最近看的」。现在首页**先按 lastPlayTime 排序
/// 再筛选**，与历史页取同一顺序，只是截断到 12 条。
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.serverId});

  final String? serverId;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  TrendingBoard? _hot;
  TrendingBoard? _newAnime;
  List<PlayHistoryItem> _history = const [];
  bool _loading = true;

  /// 登录态快照：变了就重取「继续观看」（未登录时它永远是空的）。
  bool _lastLoggedIn = false;
  AuthManager? _auth;
  ServerStore? _servers;
  String? _activeServerId;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    // 首帧就把站点信息与未读数拉起来，它们不阻塞主内容。
    unawaited(scope.siteInfo.load());
    unawaited(scope.unread.refresh());

    final auth = scope.auth;
    if (_auth != auth) {
      _auth?.removeListener(_onAuthChanged);
      _auth = auth;
      auth.addListener(_onAuthChanged);
    }
    _lastLoggedIn = auth.value.isLoggedIn;

    final servers = scope.servers;
    if (_servers != servers) {
      _servers?.removeListener(_onServersChanged);
      _servers = servers;
      _activeServerId = servers.startupServer?.id;
      servers.addListener(_onServersChanged);
    }
  }

  void _onAuthChanged() {
    final auth = _auth;
    if (auth == null) return;
    final loggedIn = auth.value.isLoggedIn;
    if (loggedIn == _lastLoggedIn) return;
    _lastLoggedIn = loggedIn;
    unawaited(_load());
  }

  void _onServersChanged() {
    final nextId = _servers?.startupServer?.id;
    if (nextId == _activeServerId) return;
    _activeServerId = nextId;
    // 等主框架重建 AppScope/API 后再加载，避免用旧客户端请求新服务器。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    _servers?.removeListener(_onServersChanged);
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    setState(() => _loading = true);

    final scope = AppScope.of(context);
    final api = scope.api;
    // 三个来源各自兜底：榜单挂了不该让「继续观看」也空，
    // 未登录时播放历史会 401，同样不该影响榜单。
    final results = await Future.wait<Object?>([
      api.fetchTrendingHot(),
      api.fetchTrendingNewAnime(),
      api
          .fetchPlayHistory(pageSize: 20)
          .then<Object?>((value) => value, onError: (Object _) => null),
    ]);
    if (!mounted || seq != _loadSeq) return;

    final history = results[2];
    final entries = history is Paged<PlayHistoryItem>
        ? history.items
        : const <PlayHistoryItem>[];

    setState(() {
      _hot = results[0] as TrendingBoard?;
      _newAnime = results[1] as TrendingBoard?;
      // **完全按播放历史来**，不排序、不过滤、不截断。
      //
      // 以前这里做了两件「聪明事」：先按 lastPlayTime 重排，再筛掉
      // 3% 以下和 99% 以上的。结果是同一个账号在「继续观看」看到 8 部、
      // 在「观看历史」看到 20 条，而且顺序还不一样——用户会立刻怀疑
      // 「这两个是不是存了两份数据」。
      //
      // 现在两边读同一份 `/api/play-history` 的同一页（20 条），
      // 服务端怎么给就怎么显示。要看完整列表就点「更多」进历史页翻页。
      _history = entries;
      _loading = false;
    });

    unawaited(scope.siteInfo.load());
    unawaited(scope.unread.refresh());

    // 首页数据能拉回来，说明网络确实通了——这是补报离线期间积压进度
    // 的最好时机（用户刚解锁屏幕/刚连上 Wi-Fi，通常就是这一下）。
    // 没积压时它直接返回，不发请求。
    unawaited(scope.progressReporter.flushPending());
  }

  /// 打开详情页，并把它那张封面的 Hero 分组一并带过去。
  ///
  /// [surface] 必须与**发起点击的卡片**用同一个分组名，否则两端的
  /// Hero tag 对不上，转场会静默退化成普通页面切换——
  /// 这正是「只有轮播的封面能看到位移」的原因：以前这里写死
  /// `'home-hero'`，而横向卡片用的是 `'home-row'`。
  Future<void> _openTrending(
    TrendingItem item, {
    String surface = 'home-hero',
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(
          animeId: item.animeId,
          // 首帧就要能画出的东西：转场终点（Hero）+ 标题。
          heroTag: heroTagFor(item.animeId, surface),
          fallbackTitle: item.animeTitle,
          fallbackCoverUrl: item.imageUrl,
        ),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openBoard(
    TrendingBoard board,
    String title,
    IconData icon,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TrendingBoardPage(board: board, title: title, icon: icon),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heroItems = _hot?.items.take(5).toList(growable: false) ?? const [];
    final scope = AppScope.of(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildAppBar(theme),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: _loading && _hot == null
                    // 首屏骨架：结构沿用真实首页，数据回来原地填色。
                    ? const HomeSkeleton()
                    : CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          // ---- 横幅轮播 ----
                          if (heroItems.isNotEmpty)
                            SliverToBoxAdapter(
                              child: HomeHeroCarousel(
                                items: heroItems,
                                onTap: (item) =>
                                    _openTrending(item, surface: 'home-hero'),
                              ),
                            ),

                          // ---- 继续观看 ----
                          if (_history.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: SectionHeader(
                                title: '继续观看',
                                icon: Icons.history_rounded,
                                onMore: () => unawaited(_openHistory()),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: windowSizeOf(context).isTabletLike
                                    ? 132
                                    : 118,
                                child: _buildContinueRow(theme),
                              ),
                            ),
                          ],

                          // ---- 离线缓存入口 ----
                          if (scope.downloads.animes.isNotEmpty)
                            SliverToBoxAdapter(
                              child: _buildOfflineEntry(theme, scope.downloads),
                            ),

                          // ---- 本周热播榜 ----
                          if (_hot != null && _hot!.items.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: SectionHeader(
                                title: _hot!.title,
                                icon: Icons.local_fire_department_rounded,
                                subtitle: _hot!.dateFrom == null
                                    ? null
                                    : '${_hot!.dateFrom} ~ ${_hot!.dateTo}',
                                onMore: () => unawaited(
                                  _openBoard(
                                    _hot!,
                                    _hot!.title,
                                    Icons.local_fire_department_rounded,
                                  ),
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: PosterRow(
                                items: _hot!.items,
                                onTap: (item) =>
                                    _openTrending(item, surface: 'home-hot'),
                                heroSurface: 'home-hot',
                              ),
                            ),
                          ],

                          // ---- 本季新番榜 ----
                          if (_newAnime != null &&
                              _newAnime!.items.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: SectionHeader(
                                title: _newAnime!.title,
                                icon: Icons.rocket_launch_rounded,
                                onMore: () => unawaited(
                                  _openBoard(
                                    _newAnime!,
                                    _newAnime!.title,
                                    Icons.rocket_launch_rounded,
                                  ),
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: PosterRow(
                                items: _newAnime!.items,
                                onTap: (item) =>
                                    _openTrending(item, surface: 'home-new'),
                                heroSurface: 'home-new',
                              ),
                            ),
                          ],

                          if ((_hot?.isEmpty ?? true) &&
                              (_newAnime?.isEmpty ?? true))
                            SliverToBoxAdapter(child: _buildEmpty(theme)),

                          SliverToBoxAdapter(
                            child: SizedBox(
                              height: 28 + MediaQuery.paddingOf(context).bottom,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 顶栏：站点名（可展开切服务器） + 搜索 + 消息铃铛。
  ///
  /// 不显示 IP：地址是配置信息，不是每次打开都该看到的噪音。
  /// 它被收进下拉列表里，「管理服务器」那一栏旁边就能看到。
  Widget _buildAppBar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 6),
      child: Row(
        children: [
          const Expanded(child: _SiteTitleButton()),
          IconButton(
            onPressed: () => unawaited(_openDiscover()),
            icon: const Icon(Icons.search_rounded),
            tooltip: '搜索与发现',
          ),
          _UnreadBellButton(
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MessageCenterPage(),
                ),
              );
              if (mounted) unawaited(AppScope.of(context).unread.refresh());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildContinueRow(ThemeData theme) {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(
        horizontal: pageHorizontalPadding(windowSizeOf(context)),
      ),
      itemCount: _history.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (context, index) => StaggeredFadeIn(
        index: index,
        child: _ContinueCard(
          entry: _history[index],
          onTap: () => unawaited(_resume(_history[index])),
        ),
      ),
    );
  }

  /// 离线缓存入口：有缓存时在首页顶部给一条，方便断网时直接进。
  Widget _buildOfflineEntry(ThemeData theme, DownloadStore store) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.24),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.download_for_offline_rounded,
                size: 19,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '下载中心',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${store.animes.length} 部已缓存 · 断网也能看',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 继续观看点进去：按历史里的 videoId 直接开播放页并接着上次的位置。
  Future<void> _resume(PlayHistoryItem entry) async {
    final videoId = entry.videoId;
    if (videoId == null || videoId.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这条记录没有可播放的视频')));
      return;
    }

    final item = AnimeItem(
      id: videoId,
      name: entry.videoName ?? entry.animeTitle,
      animeId: int.tryParse(entry.animeId ?? ''),
      animeTitle: entry.animeTitle,
      episodeTitle: entry.videoName,
      episodeId: int.tryParse(entry.episodeId ?? ''),
    );

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _PlayerLauncher(item: item, entry: entry),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openDiscover() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiscoverPage(serverId: widget.serverId),
      ),
    );
  }

  Future<void> _openHistory() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const HistoryPage()));
    if (mounted) unawaited(_load());
  }

  Widget _buildEmpty(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 32, 18, 32),
      child: Column(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 14),
          Text(
            '榜单加载失败',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '可以直接进「发现」浏览；下拉可重试',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: () => unawaited(_openDiscover()),
            child: const Text('打开发现'),
          ),
        ],
      ),
    );
  }
}

/// 站点名按钮：点开是服务器切换下拉。
///
/// 标题 = **站点名**（`/api/site/config` 的 `siteName`），比 IP 有辨识度。
/// 副标题 = 当前服务器的名字（用户自己起的，如「NAS」），但**不显示 IP**
/// ——那是排障信息，收进下拉里就够了。
class _SiteTitleButton extends StatelessWidget {
  const _SiteTitleButton();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = AppScope.of(context);

    return ValueListenableBuilder(
      valueListenable: scope.servers,
      builder: (context, servers, _) {
        final current = servers.activeServer;

        return ValueListenableBuilder(
          valueListenable: scope.siteInfo,
          builder: (context, site, _) {
            final title = site.hasName
                ? site.siteName
                : (current?.name.isNotEmpty == true
                      ? current!.name
                      : 'AniLink Player');

            return InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () =>
                  unawaited(_showServerMenu(context, current, site.siteName)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              fontSize: 22,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                    if (current != null &&
                        current.name.isNotEmpty &&
                        current.name != current.host)
                      Text(
                        current.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    else if (site.siteDescription != null)
                      Text(
                        site.siteDescription!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 服务器切换菜单：顶部是「管理服务器」，下面才是列表。
  Future<void> _showServerMenu(
    BuildContext context,
    ServerProfile? current,
    String siteName,
  ) async {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        // 顶圆角与底色由外层 `AppSheetBody` 统一处理；内层自绘会出现
        // 双圆角顶部。
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '切换服务器',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(_openServerManage(context));
                      },
                      icon: const Icon(Icons.settings_rounded, size: 17),
                      label: const Text('管理服务器'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: theme.dividerColor),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: [
                    for (final server in scope.servers.value.servers)
                      _serverTile(
                        context,
                        theme,
                        sheetContext,
                        server: server,
                        current: current,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 服务器行。
  ///
  /// 主标题用**站点名**而不是地址：地址在下一行已经有了，把 IP 顶到
  /// 主标题上等于让用户去认一串数字。站点名取不到时才退回服务器名。
  Widget _serverTile(
    BuildContext context,
    ThemeData theme,
    BuildContext sheetContext, {
    required ServerProfile server,
    required ServerProfile? current,
  }) {
    final scope = AppScope.of(context);

    return FutureBuilder<String?>(
      // 每台服务器都去问一次自己的站点名。用缓存（SiteInfoStore）
      // 只对当前服务器生效，所以这里直接查接口并做内存缓存，
      // 数量是个位数，不会造成压力。
      future: SiteNameResolver.resolve(server.baseUrl),
      builder: (context, snapshot) {
        final siteName = snapshot.data;
        final title = (siteName != null && siteName.trim().isNotEmpty)
            ? siteName
            : (server.name.isEmpty ? server.host : server.name);

        return ListTile(
          leading: Icon(
            server.id == current?.id
                ? Icons.radio_button_checked_rounded
                : Icons.radio_button_unchecked_rounded,
            color: server.id == current?.id
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
          ),
          title: Text(title, style: const TextStyle(fontSize: 14.5)),
          subtitle: Text(
            // 副标题：地址 + 服务器备注（如果有且不同于站点名）。
            server.name.isNotEmpty && server.name != title
                ? '${server.name} · ${server.displayUrl}'
                : server.displayUrl,
            style: const TextStyle(fontSize: 11),
          ),
          trailing: server.id == scope.servers.value.defaultServerId
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '默认',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                )
              : null,
          onTap: () {
            Navigator.of(sheetContext).pop();
            if (server.id == current?.id) return;
            unawaited(_switchTo(context, server));
          },
        );
      },
    );
  }

  Future<void> _switchTo(BuildContext context, ServerProfile server) async {
    await AppScope.of(context).servers.setDefault(server.id);
  }

  Future<void> _openServerManage(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ServerListPage(management: true),
      ),
    );
  }
}

/// 铃铛 + 未读角标。
class _UnreadBellButton extends StatelessWidget {
  const _UnreadBellButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ValueListenableBuilder<int>(
      valueListenable: AppScope.of(context).unread,
      builder: (context, unread, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            IconButton(
              onPressed: onTap,
              icon: Icon(
                unread > 0
                    ? Icons.notifications_rounded
                    : Icons.notifications_none_rounded,
              ),
              tooltip: unread > 0 ? '$unread 条未读消息' : '消息中心',
            ),
            if (unread > 0)
              Positioned(
                right: 5,
                top: 5,
                child: IgnorePointer(
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 16),
                    height: 16,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.error,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: theme.scaffoldBackgroundColor,
                        width: 1.4,
                      ),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onError,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 「继续观看」卡片：左侧标准 2:3 海报 + 右侧信息。
///
/// **没有外层背景框**：之前是 `surfaceContainerHighest` 的圆角块，
/// 横滑一排在深色背景上像一排卡片抽屉。现在去掉底色，只留海报和文字，
/// 与榜单海报行的视觉语言统一。
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry, required this.onTap});

  final PlayHistoryItem entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final size = windowSizeOf(context);
    // 宽屏卡片加宽：236dp 在平板上会让「继续观看」变成一排窄条。
    final cardWidth = switch (size) {
      WindowSizeClass.compact => 236.0,
      WindowSizeClass.medium => 268.0,
      WindowSizeClass.expanded => 300.0,
      WindowSizeClass.large => 320.0,
      WindowSizeClass.extraLarge => 340.0,
    };

    return SizedBox(
      width: cardWidth,
      child: TapScale(
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 72,
                height: 108,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RemoteImage(
                      url: entry.imageUrl,
                      fit: BoxFit.cover,
                      seed: entry.animeTitle.hashCode,
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(
                        value: entry.ratio,
                        minHeight: 3,
                        backgroundColor: Colors.black.withValues(alpha: 0.35),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.animeTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.32,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (entry.videoName != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      entry.videoName!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    '${entry.progressPercent}% · ${entry.progressLabel}',
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一个最小的播放页启动器。
class _PlayerLauncher extends StatelessWidget {
  const _PlayerLauncher({required this.item, required this.entry});

  final AnimeItem item;
  final PlayHistoryItem entry;

  @override
  Widget build(BuildContext context) {
    return PlayerPage(
      item: item,
      startAt: entry.progressSeconds > 5
          ? Duration(seconds: entry.progressSeconds)
          : null,
    );
  }
}
