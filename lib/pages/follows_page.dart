import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/auth_manager.dart';
import '../models/paged.dart';
import '../models/user_profile.dart';
import '../utils/motion.dart';
import '../widgets/poster_grid.dart';
import '../widgets/skeleton.dart';
import 'anime_detail_page.dart';
import 'trending_board_page.dart';

/// 我的追番（对齐网页端 `Profile › Follows.vue`）。
///
/// 筛选条与网页端一致：活跃 / 全部 / 想看 / 在看 / 看过 / 搁置 / 抛弃。
/// 「活跃」走 `/follows/active/page`（后端按「有新剧集或最近更新」过滤），
/// 其余按状态走 `/follows/status/{status}/page`，全部走 `/follows`。
///
/// 状态修改与取消追番是**写操作**，本次开发未接（用户明确要求不做写操作），
/// 因此卡片上只展示状态，不提供切换菜单。
class FollowsPage extends StatefulWidget {
  const FollowsPage({super.key, this.embedded = false});

  /// 作为底部导航的 Tab 内嵌时不再画自己的 AppBar。
  final bool embedded;

  @override
  State<FollowsPage> createState() => _FollowsPageState();
}

class _FollowsPageState extends State<FollowsPage> {
  static const List<(String, String)> _filters = [
    ('active', '活跃'),
    ('', '全部'),
    ('wish', '想看'),
    ('watching', '在看'),
    ('watched', '看过'),
    ('on_hold', '搁置'),
    ('dropped', '抛弃'),
  ];

  static const int _pageSize = 24;

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  String _status = 'active';
  String _keyword = '';
  Paged<FollowItem> _page = Paged.empty();
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_reload()));
  }

  /// 登录态变化时重新拉取。
  ///
  /// 本页在 `IndexedStack` 里长期存活，未登录时首屏会撞上 401 并把错误
  /// 留在界面上；用户在「我的」里登录回来后，这一页如果不主动重取，
  /// 就会一直显示「加载追番失败」——看起来像登录没成功。
  bool _lastLoggedIn = false;
  AuthManager? _auth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = AppScope.of(context).auth;
    _auth = auth;
    _lastLoggedIn = auth.value.isLoggedIn;
    auth.removeListener(_onAuthChanged);
    auth.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    final auth = _auth;
    if (auth == null) return;
    final loggedIn = auth.value.isLoggedIn;
    if (loggedIn == _lastLoggedIn) return;
    _lastLoggedIn = loggedIn;
    unawaited(_reload());
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    _scroll.removeListener(_onScroll);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels + 600 < position.maxScrollExtent) return;
    unawaited(_loadMore());
  }

  Future<void> _reload() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api.fetchFollows(
        status: _status,
        keyword: _keyword,
        page: 1,
        pageSize: _pageSize,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        _page = _sorted(page);
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = error.toString();
        _page = Paged.empty();
        _loading = false;
      });
    }
  }

  /// 「活跃」视图按**剧集更新**排序。
  ///
  /// 用户点这个 Tab 的意图是「最近更新了哪几部要追」，不是「我的收藏夹」。
  /// 后端 `/follows/active/page` 按追番记录的 `updatedAt` 排——而改状态
  /// 也会刷新这个字段，于是「刚把某部改成在看」会把一部半年没更新的番
  /// 顶到第一，正好和用户想要的相反。
  ///
  /// 后端没有直接暴露「最近一集更新时间」，但给了 `unreadEpisodeCount`
  /// （有新集未看时 > 0），这是「最近更新过」最贴近的信号：
  /// 先按「有未看新集」分组，组内再按未看数量降序（一次更新多集的更靠前），
  /// 最后用 `updatedAt` 兜底。这样「刚更新的番」一定在最上面。
  Paged<FollowItem> _sorted(Paged<FollowItem> page) {
    if (_status != 'active') return page;
    final items = [...page.items];
    items.sort((a, b) {
      final aUnread = a.unreadEpisodeCount;
      final bUnread = b.unreadEpisodeCount;
      // 1. 有未看新集的一律在前。
      if ((aUnread > 0) != (bUnread > 0)) return aUnread > 0 ? -1 : 1;
      // 2. 都在同一组内：未看集多的更靠前（一次更新好几集）。
      if (aUnread != bUnread) return bUnread.compareTo(aUnread);
      // 3. 持平则按记录更新时间。
      final aTime = a.updatedAt;
      final bTime = b.updatedAt;
      if (aTime == null && bTime == null) return 0;
      if (aTime == null) return 1;
      if (bTime == null) return -1;
      return bTime.compareTo(aTime);
    });
    return Paged<FollowItem>(
      items: items,
      total: page.total,
      page: page.page,
      pageSize: page.pageSize,
      totalPages: page.totalPages,
      hasMore: page.hasMore,
    );
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_page.hasMore || _loading) return;
    final seq = _seq;
    setState(() => _loadingMore = true);
    try {
      final next = await AppScope.of(context).api.fetchFollows(
        status: _status,
        keyword: _keyword,
        page: _page.page + 1,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      if (seq != _seq) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _page = _page.append(_sorted(next));
        _loadingMore = false;
      });
    } on Object {
      if (!mounted) return;
      if (seq == _seq) setState(() => _loadingMore = false);
    }
  }

  void _applyStatus(String status) {
    if (_status == status) return;
    _status = status;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reload());
  }

  /// Hero 分组名。
  ///
  /// 本页同时存在于两处：底部导航的 `IndexedStack` 常驻实例，以及
  /// 「我的 → 我的追番」push 出来的独立实例。两棵子树若用**同一个
  /// Hero tag**（如 `hero:follows:1234`），从 push 实例返回时 Flutter
  /// 会把关闭路由的 Hero 飞向 tab 里那张卡的位置——观感是「列表
  /// 凭空向上滑了一下」。两组分开后转场只匹配本路由内部的卡。
  String get _heroSurface => widget.embedded ? 'follows' : 'follows-page';

  void _submitSearch() {
    _keyword = _input.text.trim();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final content = Column(
      children: [
        _buildToolbar(theme),
        Expanded(child: _buildBody(theme)),
      ],
    );

    if (widget.embedded) {
      return SafeArea(bottom: false, child: content);
    }
    return Scaffold(
      appBar: const SecondaryAppBar(title: '我的追番'),
      body: content,
    );
  }

  Widget _buildToolbar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(
        children: [
          if (widget.embedded)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
              child: Row(
                children: [
                  Text(
                    '我的追番',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const Spacer(),
                  if (!_loading)
                    Text(
                      '共 ${_page.total} 部',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final filter = _filters[index];
                // 用 MD3 的 `FilterChip` 而不是自绘胶囊：
                // 选中态/未选中态的底色、描边、水波纹、点击热区、
                // 无障碍语义全部由框架给，切到液态玻璃风格时
                // 圆角也会跟着 `chipTheme` 变成全圆。
                return FilterChip(
                  label: Text(filter.$2),
                  selected: filter.$1 == _status,
                  onSelected: (_) => _applyStatus(filter.$1),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelStyle: const TextStyle(fontSize: 12),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _input,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submitSearch(),
            decoration: InputDecoration(
              hintText: '搜索番剧…',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _input.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: '清空',
                      onPressed: () {
                        _input.clear();
                        _submitSearch();
                      },
                    ),
              filled: true,
              // MD3 的填充输入框用 `surfaceContainerHigh`，
              // 半透明白在浅色主题下是「什么都没有」。
              fillColor: theme.colorScheme.surfaceContainerHigh,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const PosterGridSkeleton(count: 9);
    }

    final error = _error;
    final items = _page.items;

    return RefreshIndicator(
      onRefresh: _reload,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.cloud_off_rounded,
                title: '加载追番失败',
                hint: error,
                isError: true,
                onRetry: () => unawaited(_reload()),
              ),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.bookmark_border_rounded,
                title: '还没有追番记录',
                hint: '在详情页追番后会出现在这里',
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '共 ${_page.total} 部',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverGrid.builder(
                // 列数按真实可用宽度自适应。以前写死 3 列，
                // 在 1138dp 横屏上每张海报 360dp 宽——一屏只看得见
                // 三张巨幅封面，和手机是两种观感。
                gridDelegate: adaptivePosterDelegate(context),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return PosterGridCard(
                    title: item.animeTitle,
                    imageUrl: item.imageUrl,
                    dimmed: item.isBgmOnly,
                    // 转场 tag 与 [_open] 里传给详情页的必须同一个分组。
                    heroTag: heroTagFor(
                      int.tryParse(item.animeId ?? '') ??
                          int.tryParse(item.bangumiSubjectId ?? '') ??
                          item.animeTitle.hashCode,
                      _heroSurface,
                    ),
                    badge: item.unreadEpisodeCount > 0
                        ? '${item.unreadEpisodeCount}'
                        : (item.isBgmOnly ? 'Bangumi' : null),
                    badgeColor: item.unreadEpisodeCount > 0
                        ? const Color(0xFFE53935)
                        : null,
                    meta: item.statusLabel,
                    onTap: () => unawaited(_open(item)),
                  );
                },
              ),
            ),
            SliverToBoxAdapter(
              child: LoadMoreFooter(
                hasMore: _page.hasMore,
                loading: _loadingMore,
                loadedLabel: '— 已加载全部 ${_page.total} 部 —',
                onLoadMore: () => unawaited(_loadMore()),
              ),
            ),
            // 底部让开浮动导航栏：`extendBody` 之后底栏压住的是**内容**，
            // 高度只体现在 `MediaQuery.padding.bottom` 上，滚动容器必须
            // 自己把这个值留出来，否则最后一排海报永远被玻璃盖住。
            SliverToBoxAdapter(
              child: SizedBox(
                height: 24 + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _open(FollowItem item) async {
    final animeId = int.tryParse(item.animeId ?? '');
    if (animeId != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailPage(
            animeId: animeId,
            heroTag: heroTagFor(animeId, _heroSurface),
            fallbackTitle: item.animeTitle,
            fallbackCoverUrl: item.imageUrl,
          ),
        ),
      );
      return;
    }
    // 只关联了 Bangumi、没有本地片源：进 Bangumi 详情的兜底模式。
    final subjectId = int.tryParse(item.bangumiSubjectId ?? '');
    if (subjectId != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailPage(
            bangumiSubjectId: subjectId,
            heroTag: heroTagFor(subjectId, _heroSurface),
            fallbackTitle: item.animeTitle,
            fallbackCoverUrl: item.imageUrl,
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('这条追番既没有片源也没有 Bangumi 关联')));
  }
}
