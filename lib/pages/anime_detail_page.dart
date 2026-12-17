import 'dart:async';

import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_scope.dart';
import '../data/anilink_api.dart';
import '../data/download_store.dart';
import '../data/settings_store.dart';
import '../models/anime_detail.dart';
import '../models/anime_item.dart';
import '../models/bangumi_comment.dart';
import '../models/episode_item.dart';
import '../models/user_profile.dart';
import '../utils/breakpoints.dart';
import '../utils/cover_palette.dart';
import '../utils/motion.dart';
import '../widgets/blurred_backdrop.dart';
import '../widgets/episode_picker_sheet.dart';
import '../widgets/remote_image.dart';
import '../widgets/tabs/comment_tab.dart';
import 'downloads_page.dart';
import 'player_page.dart';
import 'trending_board_page.dart';

/// 番剧详情页
///
/// ## 在线/离线双数据源
///
/// [animeId] 有在线`raw-json + episodes`
/// [offlineCache] 有直接用下载中心里缓存JSON 与本地剧集，
/// 一个网络请求都不发。两条路径最后都归纳成同一[AnimeDetail]
/// 与同一`List<EpisodeItem>`，所以下面的 UI 代码完全不分叉
///
/// ## 布局顺序
///
/// 1. **头部**：模糊封+ 海报 + 标题/评分/标签，右上角只有「在 Bangumi 打开」；
/// 2. **追番按钮 + 播放按钮**
/// 3. **分集 / 评论* Tab
/// 4. 选集（横向缩略图）→ 简标签 预告制作信息 相关作品 外部资料库
///
/// 评论区的分页滚加载与页面共用一条滚动轴：之前把评论区塞进固520dp
/// `SizedBox` 里，页面滚到底时「加载更多」被压在屏幕下沿之外
/// 用户必须把手指停在那个小框里使劲往上推才看得到
class AnimeDetailPage extends StatefulWidget {
  const AnimeDetailPage({
    super.key,
    this.animeId,
    this.bangumiSubjectId,
    this.fallbackTitle,
    this.heroTag,
    this.offlineCache,
    this.fallbackCache,
    this.fallbackCoverUrl,
  }) : assert(
         animeId != null || bangumiSubjectId != null || offlineCache != null,
         'animeId / bangumiSubjectId / offlineCache 至少要有一个',
       );

  final int? animeId;
  final int? bangumiSubjectId;
  final String? fallbackTitle;

  /// 上一级卡片的封面地址
  ///
  /// ## 为什么详情页需要「上一级的封面
  ///
  /// 共享元素转场（Hero）要*两端同时存在**tag Hero 才能起飞
  /// 详情页的数据是异步拉的，首帧只有骨架——如果封面非要等接口返回
  /// 才画，转场就会退化成普通页面切换
  ///
  /// 用户在实际使用中看到的现象正是如此：**返回**时有封面飞到列表
  /// 进入时没有——因为返回那一刻详情页已经加载完了
  ///
  /// 所以把封面地址从列表项一起带进来，首帧就能画出真正的封面
  /// 标题同理（[fallbackTitle]）。数据到了以后无缝替换成完整信息
  final String? fallbackCoverUrl;

  /// 上一页封面所用的 Hero tag；为空表示不做共享元素转场
  final String? heroTag;

  /// 离线模式：下载中心里的缓存条目
  final CachedAnime? offlineCache;

  /// 在线打开，但**请求失败*用来兜底的缓存条目
  ///
  /// [offlineCache] 的区别是「先试网络」：播放页里点「查看完整详情
  /// 的用户可能正在线、也可能断着网，同一个入口不该要求调用方先判断
  /// 拿不到网络数据就自动退化成离线视图，而不是甩一个「详情加载失败」
  final CachedAnime? fallbackCache;

  @override
  State<AnimeDetailPage> createState() => _AnimeDetailPageState();
}

class _AnimeDetailPageState extends State<AnimeDetailPage>
    with SingleTickerProviderStateMixin {
  AnimeDetail? _detail;
  List<EpisodeItem> _episodes = const [];
  PlayHistoryItem? _resume;
  bool _loading = true;
  String? _error;

  /// 内容区当Tab = 分集 = 评论
  int _sectionTab = 0;

  /// 评论分页状态
  List<BangumiComment> _comments = const [];
  int _commentTotal = 0;
  bool _commentHasMore = false;
  bool _commentsLoading = false;
  bool _commentsMoreLoading = false;
  bool _commentsLoaded = false;

  static const int _commentPageSize = 20;

  /// 追番状态（null = 未追番）
  FollowStatus? _followStatus;
  bool _followLoading = false;

  /// 封面取色（详情页动态主渐变背景用）
  CoverPalette? _palette;

  /// 已缓存的下载条目（从下载中心进来时非空）
  CachedAnime? _cache;

  /// 页面滚动控制器：评论「加载更多」要靠它判断是否到底
  final ScrollController _scroll = ScrollController();

  bool get _bgmMode => widget.animeId == null && widget.offlineCache == null;

  /// 运行期是否已经退化成离线视图（网络失败后用了 [fallbackCache]）
  bool _fellBackToCache = false;

  bool get _offline => widget.offlineCache != null || _fellBackToCache;

  int? get _animeId =>
      widget.animeId ??
      widget.offlineCache?.animeId ??
      int.tryParse(_detail?.animeId ?? '');

  /// 分集 / 评论MD3 Tab 控制器
  ///
  /// 用真[TabController] 而不是自己维护一int
  /// * [TabBar] 的指示器动画（滑动时那个会跟着走的药丸/下划线）
  ///   是控制器驱动的，手写 `AnimatedContainer` 永远做不出「拖到一
  ///   指示器跟着走」的效果
  /// * 左右滑动切页也要`animateTo`，否则手势和点击会打架
  late final TabController _sectionController = TabController(
    length: 2,
    vsync: this,
  )..addListener(_onSectionControllerChanged);

  void _onSectionControllerChanged() {
    // 动画过程index 会先变，此时不切换内容，等落位
    if (_sectionController.indexIsChanging) return;
    final next = _sectionController.index;
    if (next == _sectionTab) return;
    setState(() => _sectionTab = next);
    if (next == 1) unawaited(_loadComments());
  }

  /// 手势/点击共用的切 Tab 入口
  void _goSection(int index) {
    if (index < 0 || index > 1) return;
    if (index == _sectionController.index) return;
    _sectionController.animateTo(index);
  }

  @override
  void initState() {
    super.initState();
    _cache = widget.offlineCache;
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _sectionController
      ..removeListener(_onSectionControllerChanged)
      ..dispose();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    // 评论区在2 Tab 时也要能「滚到底加载下一页」
    if (_sectionTab != 1) return;
    if (!_commentHasMore || _commentsMoreLoading) return;
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels + 500 < position.maxScrollExtent) return;
    unawaited(_loadMoreComments());
  }

  Future<void> _load() async {
    if (!mounted) return;

    // 有兜底缓存就先画出来
    //
    // 断网时请求不会立刻失败（Wi-Fi 连着但路由不通要等满超时），
    // 这期间页面不能一直空着——用户手上明明有这部番的 9 集缓存
    final fallback = widget.fallbackCache;
    if (fallback != null && _cache == null) {
      _fellBackToCache = true;
      _cache = fallback;
      final preview = fallback.toAnimeDetail() ?? _detailFromCache(fallback);
      setState(() {
        _detail = preview;
        _episodes = _episodesFromCache(fallback);
        _loading = false;
        _error = null;
      });
      unawaited(_extractPalette(preview.imageUrl));
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    // 离线：直接从缓存重建，不发任何请求
    final cached = _cache;
    if (widget.offlineCache != null && cached != null) {
      final detail = cached.toAnimeDetail() ?? _detailFromCache(cached);
      setState(() {
        _detail = detail;
        _episodes = _episodesFromCache(cached);
        _loading = false;
      });
      unawaited(_extractPalette(detail.imageUrl));
      return;
    }

    final scope = AppScope.of(context);
    final api = scope.api;
    final animeId = widget.animeId;
    final subjectId = widget.bangumiSubjectId;

    final results = await Future.wait<Object?>([
      animeId != null
          ? api
                .fetchAnimeDetail(animeId)
                .then<Object?>((value) => value, onError: (Object _) => null)
          : api
                .fetchBangumiSubjectDetail(subjectId!)
                .then<Object?>((value) => value, onError: (Object _) => null),
      animeId != null
          ? api
                .fetchEpisodes(animeId)
                .then<Object?>(
                  (value) => value,
                  onError: (Object _) => const <EpisodeItem>[],
                )
          : Future<Object?>.value(const <EpisodeItem>[]),
      // 续播进度（需要登录，失败就当没有）
      animeId != null && scope.auth.value.isLoggedIn
          ? api
                .fetchResumeFor(animeId)
                .then<Object?>((value) => value, onError: (Object _) => null)
          : Future<Object?>.value(null),
      // 追番状态（需登录）
      animeId != null && scope.auth.value.isLoggedIn
          ? api
                .fetchFollowStatus(animeId)
                .then<Object?>((value) => value, onError: (Object _) => null)
          : Future<Object?>.value(null),
    ]);
    if (!mounted) return;

    var detail = results[0] as AnimeDetail?;
    var episodes = results[1] as List<EpisodeItem>;

    if (detail != null) {
      // 这次网络通了：退出离线视图（预告片、评论区重新可用）
      _fellBackToCache = false;
    } else if (fallback != null) {
      // 网络失败但本地有缓存 退化成离线视图，而不是一个「加载失败」空页
      //
      // 这条路径覆盖的是「从下载中心点进播放页、再点查看完整详情」：
      // 用户手上明明9 集缓存的番剧，断网后点进详情却什么都不显示，
      // 是比「少几个在线模块」糟糕得多的体验
      _fellBackToCache = true;
      _cache = fallback;
      detail = fallback.toAnimeDetail() ?? _detailFromCache(fallback);
      if (episodes.isEmpty) episodes = _episodesFromCache(fallback);
    }

    setState(() {
      _detail = detail;
      _episodes = episodes;
      _resume = results[2] as PlayHistoryItem?;
      _followStatus = results[3] as FollowStatus?;
      _loading = false;
      if (detail == null) _error = '详情加载失败';
    });

    if (detail != null) unawaited(_extractPalette(detail.imageUrl));
  }

  /// 用缓存里的剧集表重建 [EpisodeItem] 列表
  List<EpisodeItem> _episodesFromCache(CachedAnime cache) => [
    for (final episode in cache.episodes)
      episode.toEpisodeItem(
        animeId: '${cache.animeId}',
        animeTitle: cache.title,
      ),
  ];

  /// 从缓存条目兜底构[AnimeDetail]（`detail.json` 丢失时）
  AnimeDetail _detailFromCache(CachedAnime cache) {
    return AnimeDetail(
      animeId: '${cache.animeId}',
      title: cache.title,
      typeDescription: cache.typeDescription,
      summary: cache.summary,
      imageUrl: cache.coverUrl,
      rating: cache.rating,
      metadata: cache.metadata,
      tags: [for (final tag in cache.tags) AnimeTag(name: tag, count: 0)],
      titles: [
        AnimeTitle(language: '主标题', title: cache.title),
        if (cache.subtitle != null)
          AnimeTitle(language: '别名', title: cache.subtitle!),
      ],
    );
  }

  Future<void> _extractPalette(String? imageUrl) async {
    final settings = AppScope.of(context).settings.value;
    if (!settings.detailDynamicTheme && !settings.detailDynamicGradient) return;
    final palette = await extractCoverPalette(imageUrl);
    if (!mounted) return;
    setState(() => _palette = palette);
  }

  // ---------------------------------------------------------------------------
  // 追番（写操作
  // ---------------------------------------------------------------------------

  Future<void> _toggleFollow() async {
    final animeId = _animeId;
    if (animeId == null || _followLoading) return;

    final scope = AppScope.of(context);
    if (!scope.auth.value.isLoggedIn) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先登录后再追番')));
      return;
    }

    // 已追弹状态选择（改状/ 取消）
    if (_followStatus != null) {
      final picked = await _pickFollowStatus(current: _followStatus!);
      if (picked == null || !mounted) return;
      if (picked == _followStatus) return;

      setState(() => _followLoading = true);
      final ok = picked == FollowStatus.dropped
          ? await scope.api.unfollowAnime(animeId)
          : await scope.api.followAnime(animeId: animeId, status: picked);
      if (!mounted) return;
      setState(() {
        _followLoading = false;
        if (ok && picked != FollowStatus.dropped) _followStatus = picked;
      });
      if (ok && picked == FollowStatus.dropped) {
        // 取消追番后状态置空，按钮回到「追番」
        setState(() => _followStatus = null);
      }
      if (!ok) _toast('操作失败，请稍后重试');
      return;
    }

    // 未追选一个初始状态
    final picked = await _pickFollowStatus(current: FollowStatus.watching);
    if (picked == null || !mounted || picked == FollowStatus.dropped) return;

    setState(() => _followLoading = true);
    final ok = await scope.api.followAnime(
      animeId: animeId,
      status: picked,
      animeTitle: _detail?.primaryTitle ?? widget.fallbackTitle,
      imageUrl: _detail?.imageUrl,
      bangumiSubjectId: _subjectId,
    );
    if (!mounted) return;
    setState(() {
      _followLoading = false;
      if (ok) _followStatus = picked;
    });
    _toast(ok ? '已加入「${picked.label}」' : '追番失败，请稍后重试');
  }

  Future<FollowStatus?> _pickFollowStatus({
    required FollowStatus current,
  }) async {
    return showAppSheet<FollowStatus>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Text(
                      '追番状态',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (current != FollowStatus.dropped)
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.of(sheetContext)
                                .pop(FollowStatus.dropped),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('取消追番'),
                        style: TextButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
              ),
              for (final status in FollowStatus.values)
                ListTile(
                  leading: Icon(
                    status == current
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: status == current
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    status.label,
                    style: const TextStyle(fontSize: 14.5),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(status),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 下载
  // ---------------------------------------------------------------------------

  /// 缓存选集：弹窗勾选集数，按偏好每集取一个片源
  ///
  /// ## 为什么不再是「缓存整季」一刀
  ///
  /// 番剧 124 集、每300 MB 起。用户经常只想补最近几集，或者先
  /// 一集看画质。整季一把梭 = 一4 GB 起步，反悔还得去下载中心逐集取消
  ///
  /// 默认全选：绝大多数情况用户就是要整季，这该是默认值而不是每次勾 12 个框
  ///
  /// 多片源不再「取第一个」（那是按服务端返回顺序瞎猜），改为
  /// **下载偏好**挑：最高清晰度 / 优先 1080p / 最小体+ 编码偏好
  Future<void> _downloadAll() async {
    final animeId = _animeId;
    if (animeId == null) return;
    if (_episodes.isEmpty) {
      _toast('这部番剧还没有可下载的剧集');
      return;
    }

    final scope = AppScope.of(context);
    final cachedEpisodes = scope.downloads.byId(animeId)?.episodes ?? const [];
    final cachedNumbers = <int>{
      for (final episode in cachedEpisodes)
        if (episode.hasVideo)
          if (AniLinkApi.episodeNumberFrom(episode.episodeTitle) != null)
            AniLinkApi.episodeNumberFrom(episode.episodeTitle)!,
    };
    final cachedIds = <String>{
      for (final episode in cachedEpisodes)
        if (episode.hasVideo) episode.videoId,
    };

    final preference = scope.settings.value.download;
    final selected = await showEpisodePickerSheet(
      context,
      preference: preference,
      options: [
        for (final group in _groups)
          EpisodePickOption(
            number: group.number,
            title: (group.title ?? '').isEmpty
                ? '第 ${group.number} 话'
                : group.title!,
            versions: group.items,
            cachedNumbers: cachedNumbers,
            cachedVideoIds: cachedIds,
          ),
      ],
    );
    if (selected == null || selected.isEmpty || !mounted) return;

    final title = _detail?.primaryTitle ?? widget.fallbackTitle ?? '番剧';
    unawaited(
      scope.downloadManager.cacheSelection(
        animeId: animeId,
        animeTitle: title,
        detail: _detail,
        allEpisodes: _episodes,
        selectedNumbers: selected,
        preference: preference,
      ),
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已加入下载队列（${selected.length} 集），可在「下载中心」查看进度'),
        action: SnackBarAction(
          label: '去看看',
          onPressed: () {
            if (!mounted) return;
            unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
              ),
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 评论（分页）
  // ---------------------------------------------------------------------------

  Future<void> _loadComments({bool force = false}) async {
    if (_commentsLoading) return;
    if (_commentsLoaded && !force) return;

    final subjectId = _subjectId;
    if (subjectId == null) return;

    setState(() {
      _commentsLoading = true;
      if (force) {
        _comments = const [];
        _commentTotal = 0;
        _commentHasMore = true;
        _commentsLoaded = false;
      }
    });

    final page = await AppScope.of(context).api.fetchSubjectCommentsPage(
      subjectId,
      limit: _commentPageSize,
      offset: 0,
    );
    if (!mounted) return;
    setState(() {
      _comments = page.items;
      _commentTotal = page.total;
      _commentHasMore = page.hasMore;
      _commentsLoading = false;
      _commentsLoaded = true;
    });
  }

  Future<void> _loadMoreComments() async {
    if (_commentsMoreLoading || !_commentHasMore) return;
    final subjectId = _subjectId;
    if (subjectId == null) return;

    setState(() => _commentsMoreLoading = true);
    final page = await AppScope.of(context).api.fetchSubjectCommentsPage(
      subjectId,
      limit: _commentPageSize,
      offset: _comments.length,
    );
    if (!mounted) return;
    setState(() {
      final seen = _comments.map((c) => c.id).toSet();
      _comments = [
        ..._comments,
        ...page.items.where((c) => !seen.contains(c.id)),
      ];
      _commentTotal = page.total;
      _commentHasMore = page.hasMore && page.items.isNotEmpty;
      _commentsMoreLoading = false;
    });
  }

  // ---------------------------------------------------------------------------
  // 播放
  // ---------------------------------------------------------------------------

  Future<void> _playFromStart() async {
    final target = _firstPlayable();
    if (target == null) {
      _toast('这部番剧在本地媒体库里还没有可播放的剧集');
      return;
    }
    await _openPlayer(target);
  }

  /// 悬浮按钮的播放入口：自动选好剧集，不弹版本/选集面板。
  ///
  /// 当前剧集以服务端续播记录的 videoId 为准；若它没有可用进度（未看过、
  /// 接近开头或已经看完），仍然播这一集，但从头开始。没有续播记录时
  /// 自动选第一集可播剧集。离线模式只选已经缓存了视频的剧集。
  Future<void> _continuePlay() async {
    final target = _continueTarget();
    if (target == null) {
      _toast('这部番剧在本地媒体库里还没有可播放的剧集');
      return;
    }
    await _openPlayer(target, startAt: _resumeFor(target));
  }

  EpisodeItem? _continueTarget() {
    final resume = _resume;
    final resumeId = resume?.videoId;
    if (resumeId != null) {
      for (final episode in _episodes) {
        if (episode.id != resumeId) continue;
        if (!_offline || _isCachedEpisode(episode)) return episode;
        break;
      }
    }
    return _firstPlayable();
  }

  bool _isCachedEpisode(EpisodeItem episode) {
    final cached = _cache;
    if (cached == null) return false;
    return cached.episodes.any(
      (entry) => entry.videoId == episode.id && entry.hasVideo,
    );
  }

  /// 离线模式下第一 = 第一个真的下下来了视频的剧集
  EpisodeItem? _firstPlayable() {
    if (_episodes.isEmpty) return null;
    if (!_offline) return _episodes.first;
    for (final episode in _episodes) {
      if (_isCachedEpisode(episode)) return episode;
    }
    return null;
  }

  Future<void> _openPlayer(EpisodeItem episode, {Duration? startAt}) async {
    final item = _toAnimeItem(episode);
    if (item == null) return;

    final cached = _offline
        ? _cache?.episodes.firstWhere(
            (e) => e.videoId == episode.id,
            orElse: () => const CachedEpisode(videoId: '', episodeTitle: ''),
          )
        : null;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(
          item: item,
          startAt: startAt,
          // 离线播放：把本地路径交给播放器，它就不会再去请求流地址
          localVideoPath: cached?.hasVideo == true ? cached!.videoPath : null,
          localDanmakuPath: cached?.danmakuPath,
          localSubtitlePaths: cached?.subtitlePaths ?? const [],
        ),
      ),
    );
    if (mounted && !_offline) unawaited(_load());
  }

  AnimeItem? _toAnimeItem(EpisodeItem episode) {
    final detail = _detail;
    final animeId = _animeId;
    return AnimeItem(
      id: episode.id,
      name: episode.fileName ?? episode.episodeTitle,
      animeId: animeId,
      animeTitle: detail?.primaryTitle ?? episode.animeTitle,
      episodeTitle: episode.episodeTitle,
      episodeId: episode.episodeId,
      duration: episode.duration,
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Bamgumi / 外部资料库打开链接
  ///
  /// 之前这里只弹了个 SnackBar URL 打印出来——等于「链接点了无效」
  /// 现在真的交给系统浏览器（`url_launcher`），失败时提示原因
  Future<void> _openExternal(String? url, {String? label}) async {
    final trimmed = url?.trim();
    if (trimmed == null || trimmed.isEmpty) return;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) {
      _toast('链接格式不正确');
      return;
    }
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) _toast('没有可打开该链接的应用');
    } on Object catch (error) {
      _toast('打开链接失败：$error');
    }
  }

  Future<void> _searchSource(String title) async {
    final api = AppScope.of(context).api;
    try {
      final matches = await api.searchDandanAnimes(title);
      if (!mounted) return;
      if (matches.isEmpty) {
        _toast('弹弹番剧库里没有匹配到该条目');
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailPage(animeId: matches.first.animeId),
        ),
      );
    } on Object catch (error) {
      _toast('搜索失败：$error');
    }
  }

  String? get _subjectId {
    final url = _detail?.bangumiUrl;
    if (url == null) return null;
    final match = RegExp(r'/subject/(\d+)').firstMatch(url);
    return match?.group(1);
  }

  bool get _hasComments => _subjectId != null && !_offline;

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // 详情页不AppBar：头部信息卡自己带返回按钮，页面顶部
    // 通栏的模糊封面，加一AppBar 会把它劈成两半
    //
    // 状态栏样式必须显式给「浅色图标」：头部是一张压了暗遮罩的模糊封
    // （见 `forceDarkScrim`），浅色主题下如果沿用系统默认的深色图标
    // 时间/电量会直接消失在暗背景里。高斯模糊一直铺到屏幕最顶端
    // 正是为了让状态栏区域也属于这张图，而不是一条色带
    final continueTarget = !_loading && _detail != null
        ? _continueTarget()
        : null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        extendBodyBehindAppBar: true,
        body: _loading
            // 加载*不是**纯骨架：不画头部的话，Hero 在这一帧就不存在，
            // 从列表进来的共享元素转场会直接失效
            ? _buildLoadingShell(context)
            : _error != null && _detail == null
            ? _buildError(context)
            : RefreshIndicator(onRefresh: _load, child: _buildContent(context)),
        floatingActionButton: continueTarget == null
            ? null
            : _buildContinueFab(context, continueTarget),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      ),
    );
  }

  Widget _buildContinueFab(BuildContext context, EpisodeItem target) {
    final theme = Theme.of(context);
    final hasResume = _resumeFor(target) != null;
    final label = hasResume ? '继续播放' : (_offline ? '离线播放' : '开始观看');
    return FloatingActionButton.extended(
      heroTag: null,
      onPressed: () => unawaited(_continuePlay()),
      tooltip: hasResume ? '继续播放当前剧集' : '从头开始播放',
      icon: const Icon(Icons.play_arrow_rounded, size: 22),
      label: Text(label),
      backgroundColor: theme.colorScheme.primary,
      foregroundColor: theme.colorScheme.onPrimary,
      elevation: 4,
    );
  }

  /// 加载中的首屏：用上一级带来的封面与标题先把头部画出来
  ///
  /// 两件事同时发生：
  /// 1. **Hero 就位** —转场有终点，封面会从列表「长」到详情页头部；
  /// 2. **标题立即可读** —用户点进来的瞬间就知道点对了，不必等接口
  ///
  /// 下面的选集/简介位置留给骨架条，等数据到了原地替换
  Widget _buildLoadingShell(BuildContext context) {
    final theme = Theme.of(context);
    final cover = widget.fallbackCoverUrl;
    final title = widget.fallbackTitle;
    final topInset = MediaQuery.paddingOf(context).top;

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Stack(
          children: [
            Positioned.fill(
              child: BlurredBackdrop(
                imageUrl: cover,
                blur: 1.0,
                forceDarkScrim: true,
                fadeBottom: false,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, topInset + 8, 16, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTopActions(theme),
                  const SizedBox(height: 18),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPoster(cover),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 6),
                            Text(
                              title ?? '',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 19,
                                height: 1.25,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                shadows: [
                                  Shadow(color: Colors.black54, blurRadius: 8),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            const _HeaderSkeletonLine(width: 120),
                            const SizedBox(height: 8),
                            const _HeaderSkeletonLine(width: 88),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildContent(BuildContext context) {
    final detail = _detail!;
    final theme = Theme.of(context);
    final cover = detail.imageUrl;
    final settings = AppScope.of(context).settings.value;
    final size = windowSizeOf(context);

    // ---- 平板双栏 ----
    //
    // 840dp 起左右分栏：左栏固定放「海+ 信息 + 播放/追番」，
    // 右栏放「选集 + 简+ 标签 + …」
    //
    // 为什么这样分：详情页的信息是**两层**的——上层是「这部番是什么
    // （海报、标题、评分、简介），下层是「我要看哪一集」。手机上只能
    // 上下堆叠，滚到选集时上面的信息就看不见了；平板上左右并排，
    // 用户可以一边看简介一边挑集，两件事互不遮挡
    //
    // 左栏单独可滚（长简长标签列表不会溢出），右栏独立滚
    // 评论分页仍然[_scroll] 驱动——它绑在右栏上
    if (size.useTwoPane) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.36).clamp(
              340.0,
              460.0,
            ),
            child: _buildLeftPane(theme, detail, cover),
          ),
          VerticalDivider(width: 1, thickness: 1, color: theme.dividerColor),
          Expanded(
            child: _swipeableSection(
              CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  // 右栏是独立滚动区，没AppBar 帮它避让状态栏
                  // 这里手动补一段顶部留白，否则 Tab 会压在时电量上
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.paddingOf(context).top + 10,
                    ),
                  ),
                  ..._contentSlivers(theme, detail, settings),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return _swipeableSection(
      CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // 头部（模糊背+ 海报 + 信息）与操作按钮（播追番*共用同一
          // 背景**：分成两sliver 时，背景会在头部底边被硬切一刀
          // 看起来像画了根分割线。合并后渐隐在按钮行下面自然淡出
          SliverToBoxAdapter(child: _buildHeaderStack(theme, detail, cover)),
          ..._contentSlivers(theme, detail, settings),
        ],
      ),
    );
  }

  /// 顶部的返/ 首页 / Bangumi 按钮行
  ///
  /// 单栏头部与平板左栏用的是同一行，抽出来避免两处各写一遍—
  /// 加载中的首屏也要它，三处的按钮顺序和圆钮尺寸必须一致，
  /// 否则「加载中」和「加载完」之间会看到按钮跳一下
  Widget _buildTopActions(ThemeData theme) {
    final bangumiUrl = _detail?.bangumiUrl;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _roundIcon(Icons.arrow_back_rounded, '返回', () {
          Navigator.of(context).maybePop();
        }),
        _roundIcon(Icons.home_outlined, '回到首页', () {
          popToHome(context);
        }),
        const Spacer(),
        if (_offline)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _offlineBadge(theme),
          ),
        if (bangumiUrl != null && !_offline)
          _roundIcon(
            Icons.open_in_new_rounded,
            '在 Bangumi 打开',
            () => unawaited(_openExternal(bangumiUrl, label: 'Bangumi')),
          ),
      ],
    );
  }

  ///
  /// [GestureDetector] 的横向拖拽而不`TabBarView`：这一页的内容
  /// 一`CustomScrollView`（分+ 简+ 标签 + 制作信息全在同一
  /// 滚动流里），`TabBarView` 就得把整条流拆成两个独立滚动区，
  /// 评论区的「滚到底加载更多」也会跟着碎掉
  ///
  /// 横向手势与纵向滚动天然不冲突（方向不同），所以这样包一层是安全的：
  /// 往下滚不受影响，往左滑才切 Tab
  Widget _swipeableSection(Widget child) {
    if (_offline) return child;
    return GestureDetector(
      // 只认「滑出去」不认「按住移动」：阈值要够高
      // 手指横向划着看海报时不会误切 Tab
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity.abs() < 260) return;
        // 往左滑（负速度）→ 下一Tab
        _goSection(velocity < 0 ? _sectionTab + 1 : _sectionTab - 1);
      },
      child: child,
    );
  }

  /// 内容sliver（双栏时只放右栏，单栏时接在头部之后）
  List<Widget> _contentSlivers(
    ThemeData theme,
    AnimeDetail detail,
    AppSettings settings,
  ) {
    return [
      SliverToBoxAdapter(child: _buildSectionTabs(theme)),
      if (_sectionTab == 0) ...[
        if (_episodes.isNotEmpty)
          SliverToBoxAdapter(child: _buildEpisodeStrip(theme))
        else
          SliverToBoxAdapter(child: _buildNoEpisodes(theme)),
        if (detail.summary != null)
          SliverToBoxAdapter(child: _buildSummary(theme, detail)),
        if (detail.tags.isNotEmpty)
          SliverToBoxAdapter(child: _buildTags(theme, detail)),
        // 预告片与相关作品**只在在线时展*
        //
        // 它们的缩略图与点击目标都在服务端：离线时缩略图全是灰色占位，
        // 点开是一个打不开的外链或一个加载不出来的详情页。留一
        // 「看得见、用不了」的灰块，比不展示更糟
        if (!_offline && detail.trailers.isNotEmpty)
          SliverToBoxAdapter(child: _buildTrailers(theme, detail)),
        if (detail.metadata.isNotEmpty)
          SliverToBoxAdapter(child: _buildMetadata(theme, detail)),
        if (!_offline && detail.relateds.isNotEmpty)
          SliverToBoxAdapter(child: _buildRelated(theme, detail)),
        if (detail.onlineDatabases.isNotEmpty)
          SliverToBoxAdapter(child: _buildExternalLinks(theme, detail)),
      ] else
        // 评论区直接铺进页面的滚动流（不再套固定高度的框）
        // 「加载更多」按钮才能真正滚到屏幕里
        SliverToBoxAdapter(child: _buildComments(theme)),
      SliverToBoxAdapter(
        child: SizedBox(height: _continueTarget() != null ? 104 : 32),
      ),
    ];
  }

  /// 平板左栏：模糊背+ 海报 + 信息 + 操作按钮，独立滚动
  ///
  /// 顶部的返首页/Bangumi 按钮**留在这一栏里**而不是做成全局 AppBar
  /// 双栏时它们属于「这一部番的操作」，跟左栏内容一起滚走更自然
  /// 也让右栏保持通栏（选集/评论需要宽度）
  Widget _buildLeftPane(ThemeData theme, AnimeDetail detail, String? cover) {
    final topInset = MediaQuery.paddingOf(context).top;
    final settings = AppScope.of(context).settings.value;
    final usePalette =
        (settings.detailDynamicGradient || settings.detailDynamicTheme) &&
        _palette != null;
    final tint = usePalette
        ? _palette!.primary.withValues(
            alpha: settings.detailDynamicGradient ? 0.22 : 0.14,
          )
        : null;

    return Stack(
      children: [
        Positioned.fill(
          child: BlurredBackdrop(
            imageUrl: cover,
            blur: 1.0,
            tint: tint,
            // 左栏是「图上压白字」，需要暗底
            forceDarkScrim: true,
            // 左栏是通高的侧栏，内容在它内部独立滚动
            // 不需要向页面背景色渐隐——渐隐会在栏底留一条浅色边
            // 看起来像栏被截断了
            fadeBottom: false,
          ),
        ),
        Column(
          children: [
            // 工具按钮行
            Padding(
              padding: EdgeInsets.fromLTRB(4, topInset + 4, 4, 0),
              child: _buildTopActions(theme),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 海报放大一些：左栏比手机宽16dp 会显得小气
                    _buildPoster(cover, width: 150, height: 225),
                    const SizedBox(height: 14),
                    _buildInfo(theme, detail),
                    const SizedBox(height: 16),
                    _buildActionRow(theme),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---- 头部 ----

  /// 头部整块：模糊背+ 信息+ 操作按钮*共用一层背*
  ///
  /// ## 为什么合成一Stack，而不是两sliver 各画各的
  ///
  /// 之前`_buildHero`（自BlurredBackdrop）与 `_buildActionRow`
  /// 两个 sliver。背景层只覆盖信息卡那一块，到按钮行*突然结束**
  /// 在明亮的封面底色上形成一条齐整的横向色差边——用户会以为
  /// 画了`Divider`
  ///
  /// 现在背景铺满「信息卡 + 按钮行」的整个高度，渐隐在按钮下方
  /// 才收尾，与页面背景同色，看不出边界
  Widget _buildHeaderStack(ThemeData theme, AnimeDetail detail, String? cover) {
    final topInset = MediaQuery.of(context).padding.top;
    final settings = AppScope.of(context).settings.value;
    final usePalette =
        (settings.detailDynamicGradient || settings.detailDynamicTheme) &&
        _palette != null;
    final tint = usePalette
        ? _palette!.primary.withValues(
            alpha: settings.detailDynamicGradient ? 0.22 : 0.14,
          )
        : null;

    return Stack(
      children: [
        Positioned.fill(
          child: BlurredBackdrop(
            imageUrl: cover,
            // 1.0 而不是之前的 28/30：sigma 由容器短边算出（见组件注释）
            blur: 1.0,
            tint: tint,
            // 头部压的*白字**（标评分/连载信息），必须压在暗底上
            // 不强制的话浅色主题会压白，白字直接消失
            forceDarkScrim: true,
          ),
        ),

        // 内容列：信息操作按钮。Padding 让按钮行与信息卡之间
        // 保持原间距，但两者都压在同一个背景上
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, topInset + 50, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildPoster(cover),
                  const SizedBox(width: 14),
                  Expanded(child: _buildInfo(theme, detail)),
                ],
              ),
            ),
            _buildActionRow(theme),
            // 底部留白：让渐隐平尾"部分有空间展开
            // 否则按钮行紧贴背景边缘，又会出现一条硬边
            const SizedBox(height: 8),
          ],
        ),

        // 工具按钮：返/ 回首/ Bangumi 打开
        // 分享按钮已移除（用户明确不要）
        Positioned(
          top: topInset + 4,
          left: 4,
          right: 4,
          child: _buildTopActions(theme),
        ),
      ],
    );
  }

  Widget _offlineBadge(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.download_done_rounded,
            size: 12,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Text(
            '离线',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPoster(
    String? cover, {
    double width = 116,
    double height = 174,
  }) {
    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            cover == null
                ? ColoredBox(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                  )
                : RemoteImage(url: cover, fit: BoxFit.cover),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x44000000)],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final tag = widget.heroTag;
    if (tag == null || _offline) return poster;
    return Hero(tag: tag, child: poster);
  }

  Widget _buildInfo(ThemeData theme, AnimeDetail detail) {
    final season = detail.metaValue('放送开始');
    final totalEpisodes = detail.metaValue('话数');
    final progress = _episodes.isNotEmpty && totalEpisodes != null
        ? '连载中 ${_groups.length.toString().padLeft(2, '0')} · 共 $totalEpisodes 话'
        : (totalEpisodes != null ? '共 $totalEpisodes 话' : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          detail.primaryTitle,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 19,
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
          ),
        ),
        const SizedBox(height: 9),
        if (season != null)
          Container(
            margin: const EdgeInsets.only(bottom: 7),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.30),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withValues(alpha: 0.30)),
            ),
            child: Text(
              season,
              style: const TextStyle(fontSize: 11.5, color: Colors.white),
            ),
          ),
        if (progress != null)
          Text(
            progress,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.86),
              shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
            ),
          ),
        if (detail.typeDescription != null) ...[
          const SizedBox(height: 5),
          Text(
            detail.typeDescription!,
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.70),
              shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
            ),
          ),
        ],
        const SizedBox(height: 11),
        _buildRatingRow(theme, detail),
      ],
    );
  }

  Widget _buildRatingRow(ThemeData theme, AnimeDetail detail) {
    final rating = detail.rating;
    if (rating == null || rating <= 0) {
      return Text(
        '暂无评分',
        style: TextStyle(
          fontSize: 12,
          color: Colors.white.withValues(alpha: 0.62),
          shadows: const [Shadow(color: Colors.black54, blurRadius: 6)],
        ),
      );
    }

    final stars = rating / 2;
    final votes = detail.metaValue('评分人数');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          rating.toStringAsFixed(1),
          style: TextStyle(
            fontSize: 26,
            height: 1,
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.primary,
            shadows: const [Shadow(color: Colors.black87, blurRadius: 10)],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  for (var i = 1; i <= 5; i++)
                    Icon(
                      stars >= i
                          ? Icons.star_rounded
                          : (stars >= i - 0.5
                                ? Icons.star_half_rounded
                                : Icons.star_border_rounded),
                      size: 14,
                      color: const Color(0xFFFBBF24),
                    ),
                ],
              ),
              if (votes != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '$votes 人评分',
                    style: const TextStyle(
                      fontSize: 10,
                      color: Colors.white70,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _roundIcon(IconData icon, String tooltip, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Material(
        color: Colors.black.withValues(alpha: 0.38),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          onPressed: onTap,
          icon: Icon(icon, size: 20, color: Colors.white),
          tooltip: tooltip,
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }

  // ---- 追番 + 播放 ----

  Widget _buildActionRow(ThemeData theme) {
    final target = _continueTarget();
    final hasResume = target != null && _resumeFor(target) != null;
    final follow = _followStatus;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
      child: Row(
        children: [
          if (hasResume && !_offline) ...[
            OutlinedButton(
              onPressed: () => unawaited(_playFromStart()),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                // 压在模糊封面背景上，用半透明 + 白字保证可读性
                foregroundColor: Colors.white,
                backgroundColor: Colors.black.withValues(alpha: 0.30),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.34)),
              ),
              child: const Text('从头', style: TextStyle(fontSize: 13)),
            ),
            const SizedBox(width: 8),
          ],
          // 播放主入口已移到右下角悬浮按钮；这里只保留追番/下载入口
          Expanded(
            child: _offline
                ? OutlinedButton.icon(
                    onPressed: () => unawaited(
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DownloadsPage(),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.folder_rounded, size: 18),
                    label: const Text('下载中心', style: TextStyle(fontSize: 13)),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.black.withValues(alpha: 0.30),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.34),
                      ),
                    ),
                  )
                : _followButton(theme, follow),
          ),
        ],
      ),
    );
  }

  Widget _followButton(ThemeData theme, FollowStatus? status) {
    final active = status != null;
    return SizedBox(
      height: 44,
      child: OutlinedButton.icon(
        onPressed: _followLoading ? null : () => unawaited(_toggleFollow()),
        icon: _followLoading
            ? const SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            : Icon(
                active
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_outline_rounded,
                size: 18,
              ),
        label: Text(
          active ? status.label : '追番',
          style: const TextStyle(fontSize: 13),
        ),
        style: OutlinedButton.styleFrom(
          // 压在同一层模糊背景上，用主题+ 半透明底保证可见性
          foregroundColor: active ? theme.colorScheme.primary : Colors.white,
          backgroundColor: active
              ? theme.colorScheme.primary.withValues(alpha: 0.14)
              : Colors.black.withValues(alpha: 0.30),
          side: BorderSide(
            color: active
                ? theme.colorScheme.primary
                : Colors.white.withValues(alpha: 0.34),
            width: active ? 1.4 : 1,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 44),
        ),
      ),
    );
  }

  // ---- 选集（横向缩略图----

  Widget _buildEpisodeStrip(ThemeData theme) {
    final groups = _groups;
    final cover = _detail?.imageUrl;
    final scope = AppScope.of(context);
    final manager = scope.downloadManager;

    return ListenableBuilder(
      // 订阅缓存索引与下载活动集：下完一正在下一集，
      // 选集卡片上的角标要立刻跟着变
      listenable: Listenable.merge([
        scope.downloads,
        manager.activeVideoIds,
        manager.jobs,
      ]),
      builder: (context, _) {
        final cachedIds =
            (_animeId == null
                ? null
                : scope.downloads
                      .byId(_animeId!)
                      ?.episodes
                      .where((e) => e.hasVideo)
                      .map((e) => e.videoId)
                      .toSet()) ??
            const <String>{};

        // 已缓存集数按**剧集**统计，不是按视频文件
        // 一集有多个片源时，按文件数算会得出「已缓存 11/9」这种荒谬数字
        final cachedGroups = groups
            .where((g) => g.items.any((e) => cachedIds.contains(e.id)))
            .length;

        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.grid_view_rounded,
                      size: 17,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '选集',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (cachedGroups > 0)
                      Text(
                        '已缓存 $cachedGroups/${groups.length}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    const Spacer(),
                    Text(
                      '共 ${groups.length} 集',
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (!_offline)
                      IconButton(
                        onPressed: () => unawaited(_downloadAll()),
                        icon: const Icon(Icons.download_rounded, size: 19),
                        tooltip: '缓存整部番剧',
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ),
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: groups.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    final downloaded = group.items.any(
                      (e) => cachedIds.contains(e.id),
                    );
                    final downloading = group.items.any(
                      (e) => manager.isEpisodeDownloading(e.id),
                    );
                    return _EpisodeCard(
                      group: group,
                      cover: cover,
                      current:
                          _currentEpisodeId != null &&
                          group.items.any((e) => e.id == _currentEpisodeId),
                      downloaded: downloaded,
                      downloading: downloading,
                      onTap: () => unawaited(_onEpisodeTap(group)),
                      // 长按单集下载：不用点进版本选择面板再找按钮
                      // 也不占卡片上宝贵的视觉空间
                      onLongPress: _offline || downloaded
                          ? null
                          : () => unawaited(_downloadGroup(group)),
                    );
                  },
                ),
              ),
              if (!_offline)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                  child: Text(
                    '长按某一集可单独缓存（含该集弹幕与字幕）',
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 只缓存某一集（连同它的弹幕与字幕）
  ///
  /// 一集有多个版本时，先让用户选版本——不同版本体积差别可能几倍
  Future<void> _downloadGroup(_EpisodeGroup group) async {
    final animeId = _animeId;
    if (animeId == null) return;

    final EpisodeItem episode;
    if (group.items.length == 1) {
      episode = group.items.first;
    } else {
      final picked = await _pickVersion(group);
      if (picked == null || !mounted) return;
      episode = picked;
    }

    final scope = AppScope.of(context);
    unawaited(
      scope.downloadManager.cacheEpisode(
        animeId: animeId,
        animeTitle: _detail?.primaryTitle ?? widget.fallbackTitle ?? '番剧',
        episode: episode,
        detail: _detail,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('第 ${group.number} 话已加入下载队列'),
          duration: const Duration(milliseconds: 1600),
        ),
      );
  }

  // ---- 标签 ----

  Widget _buildTags(ThemeData theme, AnimeDetail detail) {
    return _sectionBlock(
      theme,
      title: '标签',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final tag in detail.tags.take(20))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Text(
                  tag.count > 0 ? '${tag.name} ${tag.count}' : tag.name,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---- Tab ----

  /// Tab 指示器用**下划*（Material secondary 样式），不用胶囊
  ///
  /// 上一版是一26×2.5 的小矩形悬在文字下方正中，既不像 Tab 也不
  /// Chip。Material 规范里文本型 Tab 的指示器是「与标签文字等宽、贴底
  /// 2dp 高」的下划线，这里照这个做
  Widget _buildSectionTabs(ThemeData theme) {
    // 离线时评论区不可用，只剩一Tab，MD3 TabBar 在单 Tab
    // 既没有切换意义也占高度——直接不画
    if (_offline) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: TabBar(
        controller: _sectionController,
        // 两个 Tab 均分宽度（MD3 固定 Tab 的默认行为）
        // 不要在这么少的项数上`isScrollable`：两张标签挤在左边
        // 右边一大片空白，看起来像没做完
        tabs: const [
          Tab(text: '分集'),
          Tab(text: '评论区'),
        ],
        labelColor: theme.colorScheme.primary,
        unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
        labelStyle: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
        ),
        // MD3 的下划线指示器：与标签同宽、贴底dp 圆头
        indicatorSize: TabBarIndicatorSize.label,
        indicatorWeight: 3,
        indicatorColor: theme.colorScheme.primary,
        dividerColor: theme.dividerColor,
        splashBorderRadius: BorderRadius.circular(8),
        // 未选中态也要有最小高度，避免两个 Tab 高度不一致时跳一下
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      ),
    );
  }

  // ---- 分集 ----

  /// 按真实集数聚合：同一集有多个规格080p/720p）时合成一行
  ///
  /// ## 集名Bangumi 的剧集表为准
  ///
  /// 服务`episodes` 表里`episodeTitle` *媒体文件匹配到的弹幕库集*
  /// 质量和完整度参差不齐：实测同一部番里，1 集可能只有「第1话
  /// 三个字，2 集却是「第2驹絽现身！！／七大不可思议与深夜委託／
  /// 救世主小绽」——卡片上就是「第1话」和一大串标题混排，看起来像取错了
  ///
  /// `raw-json` 里的 `bangumi.episodes` Bangumi 整理过的剧集表，
  /// 每集都有规范标题（网页端 `EpisodeListSection` 用的就是它）
  /// 所以这里以它为主，本地文件名为辅
  List<_EpisodeGroup> get _groups {
    // Bangumi 剧集表：集号 标题 / 播出日期
    final remoteTitles = <String, String>{};
    final remoteDates = <String, String>{};
    for (final episode in _detail?.episodes ?? const <RemoteEpisode>[]) {
      final number = episode.episodeNumber.trim();
      if (number.isEmpty) continue;
      final title = episode.title.trim();
      if (title.isNotEmpty) remoteTitles[number] = title;
      final air = episode.airDate;
      if (air != null) {
        remoteDates[number] = '${air.month}/${air.day}';
      }
    }

    final map = <int, List<EpisodeItem>>{};
    for (final episode in _episodes) {
      final number = AniLinkApi.episodeNumberFrom(episode.episodeTitle) ?? 0;
      map.putIfAbsent(number, () => []).add(episode);
    }
    final numbers = map.keys.toList()..sort();

    final groups = <_EpisodeGroup>[];
    for (final number in numbers) {
      final items = map[number]!;
      // 优先 Bangumi 标题；没有就退回本地文件名的集名
      final raw = remoteTitles['$number'] ?? items.first.episodeTitle;
      // 「第2驹絽现身！！」→「驹絽现身！！」
      // 卡片上已经用大字显示集号了，标题里再带一次「第N话」是重复信息
      // 只有集号没有标题时（「第1话」），剥完是空串，卡片会自己
      // 回落成「第 N 话」，两集就都是同一个格式了
      groups.add(
        _EpisodeGroup(
          number: number,
          items: items,
          title: _stripEpisodePrefix(raw),
          airDate: remoteDates['$number'],
        ),
      );
    }
    return groups;
  }

  /// 「第2驹絽现身！！」→「驹絽现身！！」；没有前缀就原样返回
  static String _stripEpisodePrefix(String title) {
    final stripped = title.replaceFirst(RegExp(r'^第\s*\d+\s*[话話集]\s*'), '');
    return stripped.trim();
  }

  String? get _currentEpisodeId => _resume?.videoId;

  Future<void> _onEpisodeTap(_EpisodeGroup group) async {
    if (group.items.length == 1) {
      await _openPlayer(
        group.items.first,
        startAt: _resumeFor(group.items.first),
      );
      return;
    }

    final picked = await _pickVersion(group);
    if (picked != null) {
      await _openPlayer(picked, startAt: _resumeFor(picked));
    }
  }

  /// 一集有多个视频文件时，让用户选一个版本
  ///
  /// 抽成独立方法是因为它现在有两个调用方：播放（点卡片）
  /// 单集下载（长按卡片）。两处要的是同一个面板
  Future<EpisodeItem?> _pickVersion(_EpisodeGroup group) {
    return showAppSheet<EpisodeItem>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择版本 · 第 ${group.number} 话',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '同一集有 ${group.items.length} 个视频文件',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final item in group.items)
                ListTile(
                  leading: Icon(
                    Icons.movie_outlined,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    item.fileName ?? item.episodeTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  subtitle: _versionDetail(item) == null
                      ? null
                      : Text(
                          _versionDetail(item)!,
                          style: const TextStyle(fontSize: 11),
                        ),
                  onTap: () => Navigator.of(sheetContext).pop(item),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 这一集是否有可续播的播放历史；没有则返回 null（从头开始）。
  Duration? _resumeFor(EpisodeItem episode) {
    final resume = _resume;
    if (resume == null || resume.videoId != episode.id) return null;
    if (resume.progressSeconds <= 5) return null;
    final total = resume.durationSeconds;
    if (total > 0 && resume.progressSeconds >= total - 8) return null;
    return Duration(seconds: resume.progressSeconds);
  }

  String? _versionDetail(EpisodeItem item) {
    final parts = <String>[];
    if (item.width != null && item.height != null) {
      parts.add('${item.width}x${item.height}');
    }
    if (item.videoCodec != null) parts.add(item.videoCodec!.toUpperCase());
    return parts.isEmpty ? null : parts.join(' · ');
  }

  // ---- 评论 ----

  Widget _buildComments(ThemeData theme) {
    if (!_hasComments) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Text(
          _offline ? '离线模式下不展示在线评论' : '该番剧没有关联 Bangumi 条目',
          style: TextStyle(
            fontSize: 12.5,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    // 交给外层滚动：评论列表跟着页面一起滚，不再套固定高度
    // `shrinkWrap` 让它在页面里自然撑开，避免「页面滚 + 内层滚」两层滚动条
    return CommentTab(
      comments: _comments,
      mode: CommentMode.subject,
      loading: _commentsLoading,
      hasMore: _commentHasMore,
      loadingMore: _commentsMoreLoading,
      total: _commentTotal,
      onLoadMore: () => unawaited(_loadMoreComments()),
      onRefresh: () => unawaited(_loadComments(force: true)),
      embedded: true,
    );
  }

  // ---- 其余信息----

  Widget _buildNoEpisodes(ThemeData theme) {
    final title = _detail?.primaryTitle ?? widget.fallbackTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _bgmMode ? '该条目尚未收录片源' : '这部番剧在本地媒体库里暂无剧集',
            style: TextStyle(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (title != null && title.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => unawaited(_searchSource(title)),
              icon: const Icon(Icons.travel_explore_rounded, size: 18),
              label: Text('按「$title」搜索片源'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummary(ThemeData theme, AnimeDetail detail) {
    return _sectionBlock(
      theme,
      title: '简介',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: _ExpandableText(text: detail.summary!),
      ),
    );
  }

  Widget _buildTrailers(ThemeData theme, AnimeDetail detail) {
    return _sectionBlock(
      theme,
      title: '预告片',
      child: SizedBox(
        height: 128,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: detail.trailers.length,
          separatorBuilder: (_, _) => const SizedBox(width: 9),
          itemBuilder: (context, index) {
            final trailer = detail.trailers[index];
            return GestureDetector(
              // 预告片点开是真的跳转（之前它只是个不可点的 Image）
              onTap: () => unawaited(_openExternal(trailer.url)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  width: 176,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RemoteImage(url: trailer.imageUrl),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xCC000000)],
                            ),
                          ),
                          child: Text(
                            trailer.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const Center(
                        child: Icon(
                          Icons.play_circle_fill_rounded,
                          size: 30,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildMetadata(ThemeData theme, AnimeDetail detail) {
    const skip = ['中文名', '话数', '别名', '放送开始'];
    final rows = <Widget>[];
    for (final entry in detail.metadata) {
      final index = entry.indexOf(':');
      if (index <= 0) continue;
      final key = entry.substring(0, index).trim();
      final value = entry.substring(index + 1).trim();
      if (value.isEmpty) continue;
      if (skip.any((prefix) => key.startsWith(prefix))) continue;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 74,
                child: Text(
                  key,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  style: const TextStyle(fontSize: 12, height: 1.45),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    return _sectionBlock(
      theme,
      title: '制作信息',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        ),
      ),
    );
  }

  Widget _buildRelated(ThemeData theme, AnimeDetail detail) {
    return _sectionBlock(
      theme,
      title: '相关作品',
      child: SizedBox(
        height: 122,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: detail.relateds.length,
          separatorBuilder: (_, _) => const SizedBox(width: 9),
          itemBuilder: (context, index) {
            final related = detail.relateds[index];
            final id = int.tryParse(related.animeId);
            final rawTitle = related.title?.trim();
            final label = (rawTitle != null && rawTitle.isNotEmpty)
                ? rawTitle
                : related.relation;
            return Semantics(
              button: id != null,
              label: label,
              child: Tooltip(
                message: label,
                child: GestureDetector(
                  onTap: id == null
                      ? null
                      : () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => AnimeDetailPage(animeId: id),
                            ),
                          ),
                        ),
                  child: SizedBox(
                    width: 68,
                    child: Column(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 56,
                            height: 74,
                            child: RemoteImage(url: related.imageUrl),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            height: 1.2,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 外部资料库：**可点**，走系统浏览器
  ///
  /// 上一版把 URL 忽略掉、只弹了SnackBar 把地址念一遍——用户点
  /// 「Bangumi / MAL / AniDB」什么都不会发生，看起来就是坏的
  Widget _buildExternalLinks(ThemeData theme, AnimeDetail detail) {
    return _sectionBlock(
      theme,
      title: '外部资料库',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final link in detail.onlineDatabases)
              InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () =>
                    unawaited(_openExternal(link.url, label: link.name)),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        link.name,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 11,
                        color: theme.colorScheme.primary.withValues(alpha: 0.8),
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

  Widget _sectionBlock(
    ThemeData theme, {
    required String title,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }

  // ---- 错误 ----

  Widget _buildError(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 46,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.6,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _error ?? '加载失败',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => unawaited(_load()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一集（可能含多个视频文件）的聚合视图
class _EpisodeGroup {
  _EpisodeGroup({
    required this.number,
    required this.items,
    this.title,
    this.airDate,
  });

  final int number;
  final List<EpisodeItem> items;

  /// 集名（优Bangumi 剧集表）
  final String? title;

  /// 播出日期 `M/D`
  final String? airDate;
}

/// 加载中的头部占位条（标题下方的元信息位置）
///
/// 用半透明白而不是主题色：它压在模糊封面上，主题色在浅色封面
/// 会糊成一团看不清的色块
class _HeaderSkeletonLine extends StatelessWidget {
  const _HeaderSkeletonLine({required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: SizedBox(width: width, height: 11),
    );
  }
}

/// 可展开/收起的长文本（简介）
class _ExpandableText extends StatefulWidget {
  const _ExpandableText({required this.text});

  final String text;

  @override
  State<_ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<_ExpandableText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final collapsible = widget.text.length > 220;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: AppMotion.medium,
          curve: AppMotion.enter,
          alignment: Alignment.topCenter,
          child: Text(
            _normalize(widget.text),
            maxLines: _expanded || !collapsible ? null : 5,
            overflow: _expanded || !collapsible
                ? TextOverflow.clip
                : TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.72,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (collapsible)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                minimumSize: const Size(0, 30),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _expanded ? '收起' : '展开全部',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 17,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  static String _normalize(String raw) {
    var text = raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }
}

/// 选集卡片（横向滚动条里的一格）
class _EpisodeCard extends StatelessWidget {
  const _EpisodeCard({
    required this.group,
    required this.cover,
    required this.current,
    required this.onTap,
    this.downloaded = false,
    this.downloading = false,
    this.onLongPress,
  });

  final _EpisodeGroup group;
  final String? cover;
  final bool current;

  /// 这一集已缓存到本地
  final bool downloaded;

  /// 这一集正在下载
  final bool downloading;

  final VoidCallback onTap;

  /// 长按：单独缓存这一集
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = group.title;
    final multiple = group.items.length > 1;

    return TapScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: 132,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RemoteImage(url: cover, fit: BoxFit.cover),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xCC000000), Color(0x99000000)],
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        group.number.toString().padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: current
                              ? theme.colorScheme.primary
                              : Colors.white.withValues(alpha: 0.92),
                          shadows: const [
                            Shadow(color: Colors.black54, blurRadius: 6),
                          ],
                        ),
                      ),
                    ),
                    if (current)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: theme.colorScheme.primary,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    if (multiple)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${group.items.length}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    // 右下角状态：下载中（转圈 已缓存（对勾）
                    if (downloading)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      )
                    else if (downloaded)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Icon(
                          Icons.download_done_rounded,
                          size: 14,
                          color: theme.colorScheme.primary,
                          shadows: const [
                            Shadow(color: Colors.black, blurRadius: 4),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              // 没有集名时回落成「第 N 话」：这样既保证每张卡都有标题
              // 也和剥掉前缀的那些卡保持同一种格式
              title == null || title.isEmpty ? '第 ${group.number} 话' : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.2,
                color: current
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
