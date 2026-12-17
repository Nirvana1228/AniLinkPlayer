import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../models/catalog.dart';
import '../models/paged.dart';
import '../utils/motion.dart';
import '../widgets/poster_grid.dart';
import '../widgets/skeleton.dart';
import 'anime_detail_page.dart';

/// 发现页（对齐网页端 `Search.vue`）。
///
/// 网页端这一页是三个 Tab：**媒体库检索 / 番剧资料库 / 排行榜**
/// （第四个「猜你喜欢」需要绑定 Bangumi 并生成推荐，本项目暂不接入）。
///
/// ## 现在补齐了网页端剩下的两块
///
/// 「新番时间表」（网页端独立路由 `Schedule.vue`）与「猜你喜欢」
/// （`components/recommend/RecommendTab.vue`）都并入本页：
/// 手机上多一层底部导航没有意义，这五个都是「找片看」的入口。
///
/// ## 为什么重写而不是修补
///
/// 上一版的「搜索页」拉的是 `/api/v1/library`，那是**给 dandan 安卓端的
/// 兼容协议**：返回 8000+ 条媒体文件、字段是大驼峰 `Id/Name/Path`、
/// 不支持 `page`/`pageSize`/`keyword`，而且一次 4MB。它既不是番剧、
/// 也不支持搜索，页面自然「什么都没展示」。
///
/// 网页端真正用的是：
/// * 媒体库检索 → `GET /api/animes?page&pageSize&keyword`（服务端分页 + 搜索）
/// * 番剧资料库 → `GET /api/v2/bangumi/season/anime[/{y}/{m}]`
///                与 `GET /api/animes/search-dandan?keyword=`
/// * 排行榜     → `GET /api/bangumi/rank/subjects?sort&platform&year&...`
///
/// 三个都是番剧维度、都有分页或筛选，才能做出「搜索」该有的样子。
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, this.serverId, this.initialKeyword});

  final String? serverId;

  /// 从首页搜索按钮带进来的关键词（可空）。
  final String? initialKeyword;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('发现'),
        bottom: TabBar(
          controller: _tabs,
          // 5 个 Tab 在窄屏上一行放不下，改成可滚动，
          // 避免文字被压成两行或省略号。
          isScrollable: true,
          // MD3：可滚动 TabBar 必须显式贴左（`start`），
          // 默认居中会让首项在宽屏上从屏幕中间开始，看着像漏了一半。
          tabAlignment: TabAlignment.start,
          labelColor: theme.colorScheme.primary,
          unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
          labelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 3,
          indicatorColor: theme.colorScheme.primary,
          dividerColor: theme.dividerColor,
          splashBorderRadius: BorderRadius.circular(8),
          tabs: const [
            Tab(text: '媒体库检索'),
            Tab(text: '番剧资料库'),
            Tab(text: '排行榜'),
            Tab(text: '新番时间表'),
            Tab(text: '猜你喜欢'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          // TabBarView 的子页离开视野会被销毁重建，用 AutomaticKeepAlive
          // 保住各自的状态（搜索词、页码、滚动位置）。
          _KeepAlive(
            child: AnimeSearchTab(initialKeyword: widget.initialKeyword),
          ),
          const _KeepAlive(child: BangumiLibraryTab()),
          const _KeepAlive(child: BangumiRankTab()),
          const _KeepAlive(child: ScheduleTab()),
          const _KeepAlive(child: RecommendTab()),
        ],
      ),
    );
  }
}

class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

// ---------------------------------------------------------------------------
// Tab 1：媒体库检索（`/api/animes`，服务端分页 + keyword）
// ---------------------------------------------------------------------------

class AnimeSearchTab extends StatefulWidget {
  const AnimeSearchTab({super.key, this.initialKeyword});

  final String? initialKeyword;

  @override
  State<AnimeSearchTab> createState() => _AnimeSearchTabState();
}

class _AnimeSearchTabState extends State<AnimeSearchTab> {
  static const int _pageSize = 24;

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  Paged<AnimeSearchItem> _page = Paged.empty();
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  /// 当前已生效的关键词（与输入框分开：输入过程中不请求）。
  String _applied = '';

  /// 请求序号，防止快速改词时过期响应覆盖新结果。
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialKeyword?.trim() ?? '';
    _input.text = initial;
    _applied = initial;
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_reload()));
  }

  @override
  void dispose() {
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
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .searchAnimes(keyword: _applied, page: 1, pageSize: _pageSize);
      if (!mounted || seq != _seq) return;
      setState(() {
        _page = page;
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

  Future<void> _loadMore() async {
    if (_loadingMore || !_page.hasMore || _loading) return;
    final seq = _seq;
    setState(() => _loadingMore = true);
    try {
      final next = await AppScope.of(context).api.searchAnimes(
        keyword: _applied,
        page: _page.page + 1,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      if (seq != _seq) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _page = _page.append(next);
        _loadingMore = false;
      });
    } on Object {
      if (!mounted) return;
      if (seq == _seq) setState(() => _loadingMore = false);
    }
  }

  void _submit() {
    final keyword = _input.text.trim();
    if (keyword == _applied) {
      unawaited(_reload());
      return;
    }
    _applied = keyword;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reload());
  }

  void _clear() {
    _input.clear();
    if (_applied.isEmpty) return;
    _applied = '';
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildSearchBar(context),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _input,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: '搜索番剧…',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _input.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        tooltip: '清空',
                        onPressed: _clear,
                      ),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _loading ? null : _submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            child: const Text('搜索'),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final theme = Theme.of(context);

    if (_loading) {
      return const PosterGridSkeleton(count: 9);
    }

    final error = _error;
    final items = _page.items;

    return RefreshIndicator(
      onRefresh: _reload,
      child: CustomScrollView(
        controller: _scroll,
        // 内容不足一屏时也要能下拉刷新。
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.cloud_off_rounded,
                title: '加载失败',
                hint: error,
                isError: true,
                onRetry: () => unawaited(_reload()),
              ),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: _applied.isEmpty
                    ? Icons.movie_filter_rounded
                    : Icons.search_off_rounded,
                title: _applied.isEmpty ? '番剧列表为空' : '没有找到匹配的番剧',
                hint: _applied.isEmpty ? '下拉重试' : '换个关键词试试，或去「番剧资料库」浏览',
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  _applied.isEmpty
                      ? '共 ${_page.total} 部番剧'
                      : '「$_applied」共 ${_page.total} 条结果',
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
                gridDelegate: adaptivePosterDelegate(context),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return PosterGridCard(
                    title: item.title,
                    imageUrl: item.imageUrl,
                    meta: item.typeLabel,
                    heroTag: heroTagFor(item.animeId, 'discover-library'),
                    onTap: () => unawaited(
                      _openDetail(
                        item.animeId,
                        title: item.title,
                        cover: item.imageUrl,
                        heroTag: heroTagFor(item.animeId, 'discover-library'),
                      ),
                    ),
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
          ],
        ],
      ),
    );
  }

  Future<void> _openDetail(
    int animeId, {
    String? title,
    String? cover,
    String? heroTag,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(
          animeId: animeId,
          heroTag: heroTag,
          fallbackTitle: title,
          fallbackCoverUrl: cover,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 2：番剧资料库（季度列表 + 弹弹番剧库搜索）
// ---------------------------------------------------------------------------

class BangumiLibraryTab extends StatefulWidget {
  const BangumiLibraryTab({super.key});

  @override
  State<BangumiLibraryTab> createState() => _BangumiLibraryTabState();
}

class _BangumiLibraryTabState extends State<BangumiLibraryTab> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  List<AnimeSeason> _seasons = const [];
  int? _year;
  int? _month;

  List<BangumiLibraryItem> _items = const [];
  bool _loading = true;
  String? _error;

  /// 搜索模式：有词就展示搜索结果，否则展示季度列表。
  String _keyword = '';
  bool _searching = false;
  String? _searchError;

  /// 请求序号，防止切季度/改词时旧响应覆盖新数据。
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_bootstrap()),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
      _searchError = null;
    });
    try {
      final seasons = await AppScope.of(context).api.fetchSeasons();
      if (!mounted || seq != _seq) return;
      if (seasons.isEmpty) {
        setState(() {
          _seasons = const [];
          _loading = false;
        });
        return;
      }
      // 默认选**当前季度**：服务端会把下一季（乃至 2027 年）的档期也列出来，
      // 直接取「最大年月」会落到还没开播的空季度上，用户一进来看到
      // 「该季度暂无番剧」会以为资料库坏了。
      final now = DateTime.now();
      final currentKey = now.year * 100 + now.month;
      int keyOf(AnimeSeason s) => s.year * 100 + s.month;

      // 不晚于本月的最近一季；都在未来时退回最早的一季。
      final past = seasons.where((s) => keyOf(s) <= currentKey).toList();
      final pick = past.isNotEmpty
          ? past.reduce((a, b) => keyOf(b) > keyOf(a) ? b : a)
          : seasons.reduce((a, b) => keyOf(b) < keyOf(a) ? b : a);
      setState(() {
        _seasons = seasons;
        _year = pick.year;
        _month = pick.month;
      });
      await _loadSeason(seq);
    } on Object catch (error) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  List<int> get _years {
    final values = _seasons.map((s) => s.year).toSet().toList()..sort();
    return values.reversed.toList(growable: false);
  }

  List<int> get _months {
    final year = _year;
    if (year == null) return const [];
    final values =
        _seasons
            .where((s) => s.year == year)
            .map((s) => s.month)
            .toSet()
            .toList()
          ..sort();
    return values;
  }

  Future<void> _loadSeason(int seq) async {
    final year = _year;
    final month = _month;
    if (year == null || month == null) return;

    setState(() => _loading = true);
    try {
      final items = await AppScope.of(context).api
          .fetchSeasonAnimes(year, month);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = items;
        _loading = false;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = const [];
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _selectSeason(int? year, int? month) {
    final seq = ++_seq;
    setState(() {
      if (year != null) _year = year;
      if (month != null) _month = month;
      // 切年份时月份可能不在新年份里，回退到该年第一个月。
      if (!_months.contains(_month)) {
        _month = _months.isEmpty ? null : _months.last;
      }
    });
    unawaited(_loadSeason(seq));
  }

  Future<void> _search() async {
    final keyword = _input.text.trim();
    if (keyword.length < 2) {
      setState(() {
        _keyword = '';
        _searchError = keyword.isEmpty ? null : '至少输入 2 个字符';
      });
      return;
    }
    final seq = ++_seq;
    setState(() {
      _keyword = keyword;
      _searching = true;
      _searchError = null;
    });
    try {
      final items = await AppScope.of(context).api.searchDandanAnimes(keyword);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = items;
        _searching = false;
      });
    } on Object catch (error) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = const [];
        _searchError = error.toString();
        _searching = false;
      });
    }
  }

  void _clearSearch() {
    _input.clear();
    final seq = ++_seq;
    setState(() {
      _keyword = '';
      _searchError = null;
    });
    unawaited(_loadSeason(seq));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildToolbar(context),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final theme = Theme.of(context);
    final searching = _keyword.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        children: [
          TextField(
            controller: _input,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => unawaited(_search()),
            decoration: InputDecoration(
              hintText: '搜索弹弹番剧库…（至少 2 个字）',
              prefixIcon: const Icon(Icons.storage_rounded, size: 20),
              suffixIcon: _input.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: '清空',
                      onPressed: _clearSearch,
                    ),
              isDense: true,
            ),
          ),
          if (!searching && _seasons.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  _SeasonDropdown<int>(
                    label: '年份',
                    value: _year,
                    items: _years,
                    labelOf: (y) => '$y',
                    onChanged: (y) => _selectSeason(y, null),
                  ),
                  const SizedBox(width: 8),
                  _SeasonDropdown<int>(
                    label: '月份',
                    value: _month,
                    items: _months,
                    labelOf: (m) => '$m月',
                    onChanged: (m) => _selectSeason(null, m),
                  ),
                  const Spacer(),
                  if (!_loading)
                    Text(
                      '${_items.length} 部',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          if (searching)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '「$_keyword」的搜索结果',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _clearSearch,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('返回季度浏览'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading || _searching) {
      return const PosterGridSkeleton(count: 9);
    }

    final error = _searchError ?? _error;
    final items = _items;

    return RefreshIndicator(
      onRefresh: () async {
        if (_keyword.isNotEmpty) {
          await _search();
        } else {
          final seq = ++_seq;
          await _loadSeason(seq);
        }
      },
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.cloud_off_rounded,
                title: '加载失败',
                hint: error,
                isError: true,
                onRetry: () =>
                    unawaited(_keyword.isNotEmpty ? _search() : _bootstrap()),
              ),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.videocam_off_rounded,
                title: _keyword.isNotEmpty ? '没有找到相关番剧' : '该季度暂无番剧',
                hint: _keyword.isNotEmpty ? '换个关键词试试' : null,
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 18),
              sliver: SliverGrid.builder(
                gridDelegate: adaptivePosterDelegate(context),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return PosterGridCard(
                    title: item.title,
                    imageUrl: item.imageUrl,
                    score: item.rating,
                    meta: item.isOnAir && item.airDayLabel != null
                        ? '${item.airDayLabel}更新'
                        : item.typeLabel,
                    heroTag: heroTagFor(item.animeId, 'discover-bangumi'),
                    onTap: () => unawaited(
                      _openDetail(
                        item.animeId,
                        title: item.title,
                        cover: item.imageUrl,
                        heroTag: heroTagFor(item.animeId, 'discover-bangumi'),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openDetail(
    int animeId, {
    String? title,
    String? cover,
    String? heroTag,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(
          animeId: animeId,
          heroTag: heroTag,
          fallbackTitle: title,
          fallbackCoverUrl: cover,
        ),
      ),
    );
  }
}

/// 紧凑的下拉选择器（年份/月份）。
class _SeasonDropdown<T> extends StatelessWidget {
  const _SeasonDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
  });

  final String label;
  final T? value;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value != null && items.contains(value) ? value : null,
          hint: Text(label, style: const TextStyle(fontSize: 12.5)),
          isDense: true,
          icon: Icon(
            Icons.expand_more_rounded,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurface),
          dropdownColor: theme.colorScheme.surfaceContainerHighest,
          items: [
            for (final item in items)
              DropdownMenuItem<T>(value: item, child: Text(labelOf(item))),
          ],
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 3：Bangumi 排行榜
// ---------------------------------------------------------------------------

class BangumiRankTab extends StatefulWidget {
  const BangumiRankTab({super.key});

  @override
  State<BangumiRankTab> createState() => _BangumiRankTabState();
}

class _BangumiRankTabState extends State<BangumiRankTab> {
  static const List<(String, String)> _sortOptions = [
    ('rank', '排名'),
    ('trends', '热度'),
    ('collects', '收藏'),
    ('date', '日期'),
    ('title', '名称'),
  ];

  static const List<String> _platformOptions = [
    '全部',
    'TV',
    'WEB',
    'OVA',
    '剧场版',
    '其他',
  ];

  static const List<String> _sourceOptions = [
    '全部',
    '原创',
    '漫画改',
    '游戏改',
    '小说改',
    '影视改',
  ];

  static const List<String> _tagOptions = [
    '全部',
    '科幻',
    '喜剧',
    '百合',
    '校园',
    '惊悚',
    '后宫',
    '机战',
    '悬疑',
    '恋爱',
    '奇幻',
    '推理',
    '运动',
    '耽美',
    '音乐',
    '战斗',
    '冒险',
    '萌系',
    '穿越',
    '玄幻',
    '乙女',
    '恐怖',
    '历史',
    '日常',
    '剧情',
    '武侠',
    '美食',
    '职场',
  ];

  static const List<String> _areaOptions = [
    '全部',
    '日本',
    '欧美',
    '美国',
    '中国',
    '法国',
    '韩国',
    '英国',
    '俄罗斯',
    '苏联',
    '香港',
    '台湾',
    '捷克',
  ];

  static const List<String> _targetOptions = [
    '全部',
    '子供向',
    '少年向',
    '少女向',
    '青年向',
    '女性向',
    'BL',
    'GL',
  ];

  final ScrollController _scroll = ScrollController();

  String _sort = 'rank';
  String _platform = '全部';
  String _source = '全部';
  String _tag = '全部';
  String _area = '全部';
  String _target = '全部';
  int? _year;
  int? _month;
  bool _expanded = false;

  Paged<BangumiRankItem> _page = Paged.empty();
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _seq = 0;

  bool get _showRankNo => _sort == 'rank';

  bool get _hasFilter =>
      _platform != '全部' ||
      _year != null ||
      _source != '全部' ||
      _tag != '全部' ||
      _area != '全部' ||
      _target != '全部';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_reload()));
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels + 600 < position.maxScrollExtent) return;
    unawaited(_loadMore());
  }

  Future<Paged<BangumiRankItem>> _fetch(int page) {
    return AppScope.of(context).api.fetchBangumiRank(
      sort: _sort,
      platform: _platform == '全部' ? null : _platform,
      year: _year,
      // 月份必须跟着年份走，否则后端会忽略。
      month: _year == null ? null : _month,
      source: _source == '全部' ? null : _source,
      tag: _tag == '全部' ? null : _tag,
      area: _area == '全部' ? null : _area,
      target: _target == '全部' ? null : _target,
      page: page,
    );
  }

  Future<void> _reload() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _fetch(1);
      if (!mounted || seq != _seq) return;
      setState(() {
        _page = page;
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

  Future<void> _loadMore() async {
    if (_loadingMore || !_page.hasMore || _loading) return;
    final seq = _seq;
    setState(() => _loadingMore = true);
    try {
      final next = await _fetch(_page.page + 1);
      if (!mounted) return;
      if (seq != _seq) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _page = _page.append(next);
        _loadingMore = false;
      });
    } on Object {
      if (!mounted) return;
      if (seq == _seq) setState(() => _loadingMore = false);
    }
  }

  void _applyFilter(VoidCallback mutate) {
    setState(mutate);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reload());
  }

  void _reset() {
    _applyFilter(() {
      _platform = '全部';
      _year = null;
      _month = null;
      _source = '全部';
      _tag = '全部';
      _area = '全部';
      _target = '全部';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildToolbar(context),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(
        children: [
          Row(
            children: [
              _SeasonDropdown<String>(
                label: '排序',
                value: _sort,
                items: [for (final option in _sortOptions) option.$1],
                labelOf: (value) =>
                    _sortOptions.firstWhere((option) => option.$1 == value).$2,
                onChanged: (value) => _applyFilter(() => _sort = value),
              ),
              const SizedBox(width: 8),
              _SeasonDropdown<String>(
                label: '类型',
                value: _platform,
                items: _platformOptions,
                labelOf: (value) => value,
                onChanged: (value) => _applyFilter(() => _platform = value),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded
                      ? Icons.filter_alt_rounded
                      : Icons.filter_alt_outlined,
                  size: 20,
                ),
                tooltip: _expanded ? '收起筛选' : '更多筛选',
                style: IconButton.styleFrom(
                  backgroundColor: _expanded
                      ? theme.colorScheme.primary.withValues(alpha: 0.18)
                      : theme.colorScheme.surfaceContainerHighest,
                  minimumSize: const Size(36, 34),
                  padding: EdgeInsets.zero,
                ),
              ),
              if (_hasFilter)
                IconButton(
                  onPressed: _reset,
                  icon: const Icon(Icons.restore_rounded, size: 19),
                  tooltip: '重置筛选',
                  style: IconButton.styleFrom(
                    minimumSize: const Size(36, 34),
                    padding: EdgeInsets.zero,
                  ),
                ),
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _FilterChipGroup(
                  label: '年份',
                  options: _yearOptions,
                  selected: _year?.toString() ?? '全部',
                  onSelected: (value) => _applyFilter(() {
                    _year = value == '全部' ? null : int.tryParse(value);
                    if (_year == null) _month = null;
                  }),
                ),
                if (_year != null)
                  _FilterChipGroup(
                    label: '月份',
                    options: ['全部', for (var m = 1; m <= 12; m++) '$m月'],
                    selected: _month == null ? '全部' : '$_month月',
                    onSelected: (value) => _applyFilter(() {
                      _month = value == '全部'
                          ? null
                          : int.tryParse(value.replaceAll('月', ''));
                    }),
                  ),
                _FilterChipGroup(
                  label: '来源',
                  options: _sourceOptions,
                  selected: _source,
                  onSelected: (value) => _applyFilter(() => _source = value),
                ),
                _FilterChipGroup(
                  label: '题材',
                  options: _tagOptions,
                  selected: _tag,
                  onSelected: (value) => _applyFilter(() => _tag = value),
                ),
                _FilterChipGroup(
                  label: '地区',
                  options: _areaOptions,
                  selected: _area,
                  onSelected: (value) => _applyFilter(() => _area = value),
                ),
                _FilterChipGroup(
                  label: '受众',
                  options: _targetOptions,
                  selected: _target,
                  onSelected: (value) => _applyFilter(() => _target = value),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 年份选项：今年往前到 1960（与网页端一致）。
  List<String> get _yearOptions {
    final current = DateTime.now().year;
    return ['全部', for (var year = current; year >= 1960; year--) '$year'];
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);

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
                title: '排行榜获取失败',
                hint: error,
                isError: true,
                onRetry: () => unawaited(_reload()),
              ),
            )
          else if (items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyBlock(
                icon: Icons.movie_filter_rounded,
                title: '没有符合条件的动画',
                hint: '换个筛选条件试试',
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '第 ${_page.page} / ${_page.totalPages} 页 · 数据来源 Bangumi',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              sliver: SliverGrid.builder(
                gridDelegate: adaptivePosterDelegate(context),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return PosterGridCard(
                    title: item.displayName,
                    imageUrl: item.cover,
                    meta: item.yearLabel,
                    score: item.score,
                    heroTag: heroTagFor(item.subjectId, 'discover-rank'),
                    badge: _showRankNo && item.rank != null
                        ? '#${item.rank}'
                        : null,
                    badgeColor: _showRankNo && (item.rank ?? 99) <= 3
                        ? const Color(0xFFE0544D)
                        : null,
                    onTap: () => unawaited(_openDetail(item)),
                  );
                },
              ),
            ),
            SliverToBoxAdapter(
              child: LoadMoreFooter(
                hasMore: _page.hasMore,
                loading: _loadingMore,
                loadedLabel: '— 已加载全部 ${_page.items.length} 部 —',
                onLoadMore: () => unawaited(_loadMore()),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 排行榜条目进详情。
  ///
  /// 先按 Bangumi 条目进（`bgmMode`）：它可能没被弹弹收录，
  /// 那样详情页只有元数据、没有本地剧集；若弹弹收录了同名番剧，
  /// 详情页会再按标题兜底查询并跳转（见 [AnimeDetailPage]）。
  Future<void> _openDetail(BangumiRankItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(
          bangumiSubjectId: item.subjectId,
          fallbackTitle: item.displayName,
          heroTag: heroTagFor(item.subjectId, 'discover-rank'),
          fallbackCoverUrl: item.cover,
        ),
      ),
    );
  }
}

/// 一组可横向滚动的筛选 chip。
class _FilterChipGroup extends StatelessWidget {
  const _FilterChipGroup({
    required this.label,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 32,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: options.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final option = options[index];
              final active = option == selected;
              return GestureDetector(
                onTap: () => onSelected(option),
                child: Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: active
                        ? theme.colorScheme.primary.withValues(alpha: 0.18)
                        : theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    option,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                      color: active
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 4：新番时间表（对齐网页端 `Schedule.vue`）
// ---------------------------------------------------------------------------

/// 按星期浏览当季新番。
///
/// 网页端是独立路由，客户端收进「发现」的 Tab：用户找新番的动作是
/// 「今天有什么能看」，和「搜一部番」在同一个心智里。
class ScheduleTab extends StatefulWidget {
  const ScheduleTab({super.key});

  @override
  State<ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends State<ScheduleTab> {
  List<ScheduleAnime> _items = const [];
  bool _loading = true;
  String? _error;

  /// 默认定位到**今天**（0=周日），比总是落在周日更贴合使用场景。
  late int _day = DateTime.now().weekday % 7;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await AppScope.of(context).api.fetchSchedule();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  List<ScheduleAnime> get _ofDay {
    final list = _items.where((item) => item.airDay == _day).toList();
    // 同一天按评分降序：观众通常先看质量高的。
    list.sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
    return list;
  }

  int _countOf(int day) => _items.where((item) => item.airDay == day).length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_loading) return const PosterGridSkeleton(count: 9);

    if (_error != null) {
      return EmptyBlock(
        icon: Icons.cloud_off_rounded,
        title: '新番数据加载失败',
        hint: _error,
        isError: true,
        onRetry: () => unawaited(_load()),
      );
    }

    final list = _ofDay;

    return Column(
      children: [
        // 星期切换条：可横滑，每个标签带当日番剧数量。
        SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            itemCount: 7,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (context, index) {
              final active = index == _day;
              final count = _countOf(index);
              final isToday = index == DateTime.now().weekday % 7;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ChoiceChip(
                  selected: active,
                  onSelected: (_) => setState(() => _day = index),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: Text(
                    ScheduleAnime.weekdayLabels[index],
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$count',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (isToday) ...[
                        const SizedBox(width: 4),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: list.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 80),
                      EmptyBlock(
                        icon: Icons.coffee_outlined,
                        title: '该日暂无新番',
                        hint: '下拉可重试',
                      ),
                    ],
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                    physics: const AlwaysScrollableScrollPhysics(),
                    gridDelegate: adaptivePosterDelegate(context),
                    itemCount: list.length,
                    itemBuilder: (context, index) {
                      final item = list[index];
                      return PosterGridCard(
                        title: item.title,
                        imageUrl: item.imageUrl,
                        score: item.rating,
                        meta: item.isOnAir ? '连载中' : '已完结',
                        heroTag: heroTagFor(item.animeId, 'discover-schedule'),
                        onTap: () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => AnimeDetailPage(
                                animeId: item.animeId,
                                heroTag: heroTagFor(
                                  item.animeId,
                                  'discover-schedule',
                                ),
                                fallbackTitle: item.title,
                                fallbackCoverUrl: item.imageUrl,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tab 5：猜你喜欢（对齐网页端 `RecommendTab.vue`）
// ---------------------------------------------------------------------------

/// 全站个性化推荐。
///
/// 算法在服务端（参考 czy0729/Bangumi 客户端，按 10 个维度加权评分，
/// 结果落库）。客户端只负责三件事：
/// 1. 展示已有结果；
/// 2. 没绑 Bangumi 时引导去绑（这一页没绑定完全用不了）；
/// 3. 「重新生成」——异步执行，进度靠轮询 `/status`。
class RecommendTab extends StatefulWidget {
  const RecommendTab({super.key});

  @override
  State<RecommendTab> createState() => _RecommendTabState();
}

class _RecommendTabState extends State<RecommendTab> {
  RecommendStatus? _status;
  List<RecommendAnime> _items = const [];
  bool _loading = true;
  bool _generating = false;
  String? _error;

  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = AppScope.of(context).api;
    try {
      final status = await api.fetchRecommendStatus();
      if (!mounted) return;

      var items = const <RecommendAnime>[];
      if (status?.hasResult == true) {
        items = await api.fetchRecommendResult();
      }
      if (!mounted) return;

      setState(() {
        _status = status;
        _items = items;
        _loading = false;
        _generating = status?.generating ?? false;
      });
      // 服务端正在生成 → 每 3 秒问一次进度。
      if (_generating) _startPolling();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted) return;
      final status = await AppScope.of(context).api.fetchRecommendStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        _generating = status?.generating ?? false;
      });
      if (_generating) return;
      _poll?.cancel();
      unawaited(_load());
    });
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    final ok = await AppScope.of(context).api.generateRecommend();
    if (!mounted) return;
    if (!ok) {
      setState(() => _generating = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('生成失败，请稍后重试')));
      return;
    }
    _startPolling();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_loading) return const PosterGridSkeleton(count: 9);

    if (_error != null) {
      return EmptyBlock(
        icon: Icons.cloud_off_rounded,
        title: '加载失败',
        hint: _error,
        isError: true,
        onRetry: () => unawaited(_load()),
      );
    }

    // 未绑定 Bangumi：推荐无从算起，直接给引导。
    if (_status?.bound != true) {
      return EmptyBlock(
        icon: Icons.link_off_rounded,
        title: '需要先绑定 Bangumi',
        hint:
            '猜你喜欢会根据你在 Bangumi 的收藏计算推荐。\n'
            '请在「我的」页完成绑定后再回来。',
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _generating ? '正在生成推荐…' : '共 ${_items.length} 部推荐',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    if (_status?.generatedAt != null && !_generating)
                      Text(
                        '基于 ${_status!.collectionCount} 条收藏 · '
                        '${_formatDate(_status!.generatedAt!)} 生成',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: _generating ? null : () => unawaited(_generate()),
                icon: _generating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(_generating ? '生成中' : '重新生成'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _items.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 70),
                      EmptyBlock(
                        icon: Icons.auto_awesome_outlined,
                        title: _generating ? '正在计算…' : '还没有推荐结果',
                        hint: _generating
                            ? '服务端正在按你的收藏计算，稍等一会儿。'
                            : '点右上角「重新生成」按当前收藏算一次。',
                      ),
                    ],
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                    physics: const AlwaysScrollableScrollPhysics(),
                    gridDelegate: adaptivePosterDelegate(context),
                    itemCount: _items.length,
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      return PosterGridCard(
                        title: item.displayName,
                        imageUrl: item.cover,
                        score: item.score,
                        meta: item.tags.take(2).join(' · '),
                        heroTag: heroTagFor(
                          item.subjectId,
                          'discover-recommend',
                        ),
                        onTap: () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => AnimeDetailPage(
                                bangumiSubjectId: item.subjectId,
                                heroTag: heroTagFor(
                                  item.subjectId,
                                  'discover-recommend',
                                ),
                                fallbackTitle: item.displayName,
                                fallbackCoverUrl: item.cover,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  static String _formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '$month-$day';
  }
}
