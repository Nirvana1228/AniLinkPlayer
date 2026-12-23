import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_scope.dart';
import '../utils/breakpoints.dart';
import '../data/anilink_api.dart';
import '../data/download_manager.dart';
import '../data/download_store.dart';
import '../data/danmaku_parser.dart';
import '../data/player_settings.dart';
import '../data/progress_reporter.dart';
import '../data/progress_store.dart';
import '../data/settings_store.dart';
import '../data/system_channel.dart';
import '../utils/diag_log.dart';
import '../design/app_sheet.dart';
import '../models/anime_detail.dart';
import '../models/anime_item.dart';
import '../models/bangumi_comment.dart';
import '../models/danmaku.dart';
import '../models/episode_item.dart';
import '../player/danmaku_dispatcher.dart';
import '../player/playback_controller.dart';
import '../player/subtitle_script.dart';
import '../widgets/danmaku_input_bar.dart';
import '../widgets/danmaku_settings.dart';
import '../widgets/danmaku_settings_sheet.dart';
import '../widgets/login_sheet.dart';
import '../widgets/player_gesture.dart';
import '../widgets/player_seek_bar.dart';
import '../widgets/player_settings_drawer.dart';
import '../widgets/send_danmaku_sheet.dart';
import '../widgets/stats_panel.dart';
import '../widgets/tabs/comment_tab.dart';
import '../widgets/tabs/detail_tab.dart';
import '../widgets/tabs/episodes_tab.dart';
import 'anime_detail_page.dart';
import 'player_settings_page.dart';

/// 在后台 isolate 中解析弹幕 XML（顶层函数，`compute` 要求可顶层传址）。
List<Danmaku> parseDanmakuInIsolate(String xml) =>
    const DanmakuParser().parse(xml);

/// 播放页布局模式。
enum PlayerLayout {
  /// 竖屏：上方播放器 + 下方 Tab 内容区（B 站/Ani 风格）。
  inline,

  /// 横屏全屏：播放器占满，无 Tab 区。
  fullscreen,
}

/// 播放页：播放器 + 详情/评论/分集。
///
/// 交互约定对齐 参考播放器：
/// * 单击切换控制栏、双击播放暂停、长按临时加速；
/// * 提示条出现后自动消失；
/// * 全屏下返回键只是退出全屏，不离开页面；
/// * 弹幕默认铺满整个播放区域（含黑边）；
/// * 长短视频控件分层：小窗只留必要项，全屏给全量。
class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.item,
    this.startAt,
    this.localVideoPath,
    this.localDanmakuPath,
    this.localSubtitlePaths = const [],
    this.offlineCache,
  });

  final AnimeItem item;
  final Duration? startAt;

  /// 离线播放用的本地视频文件路径。
  ///
  /// 非空时播放器**不请求流地址**，直接 open 本地文件——这样断网也能播，
  /// 而且 seek 是本地文件级的，比走 HTTP Range 快得多。
  final String? localVideoPath;

  /// 本地弹幕 XML 路径（离线）。
  final String? localDanmakuPath;

  /// 本地字幕文件路径列表（离线）。
  final List<String> localSubtitlePaths;

  /// 下载中心/详情页传入的完整离线缓存（可能属于已删除的服务器，
  /// 不在当前活动服务器的 DownloadStore 中）。
  final CachedAnime? offlineCache;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const Duration _dispatchInterval = Duration(milliseconds: 40);
  static const double _inlineAspectRatio = 16 / 9;

  late final PlaybackController _controller;
  final DanmakuDispatcher _dispatcher = DanmakuDispatcher();
  final GlobalKey<PlayerHudState> _hudStateKey = GlobalKey<PlayerHudState>();

  late ProgressStore _progressStore;
  late SettingsStore _settingsStore;
  late AniLinkApi _api;
  bool _dependenciesReady = false;

  // ---- 内容数据 ----
  late EpisodeItem _current;
  AnimeDetail? _detail;
  List<EpisodeItem> _episodes = const [];
  List<BangumiComment> _subjectComments = const [];
  List<BangumiComment> _episodeComments = const [];
  Set<String> _watchedEpisodeIds = const {};
  bool _detailLoading = true;
  bool _subjectCommentsLoading = false;
  bool _episodeCommentsLoading = false;

  /// 单集评论分页：后端一次返回整集（可达 500+ 条），客户端按页取。
  static const int _commentPageSize = 20;
  int _episodeCommentTotal = 0;
  bool _episodeCommentHasMore = false;
  bool _episodeCommentsMoreLoading = false;

  /// 单集评论请求序号；换集/刷新时递增，晚到的旧响应直接丢弃。
  int _episodeCommentSeq = 0;

  // ---- 播放状态 ----
  DanmakuController<void>? _danmaku;
  Timer? _dispatchTimer;
  Timer? _progressSaveTimer;
  Timer? _controlsHideTimer;
  List<Danmaku> _danmakuItems = const [];
  DanmakuDensity _density = DanmakuDensity.empty;
  int _lastSavedSecond = -1;
  int _lastDispatchPosition = -1;
  int? _lastNextRemainingSeconds;

  /// 长按加速前的原始倍速；null 表示当前没在加速。
  double? _speedBeforeFastSkip;
  double? _longPressBaseRate;
  int _danmakuSeq = 0;
  int _subtitleSeq = 0;
  String? _initError;
  Timer? _danmakuPersistTimer;
  DanmakuSettings? _pendingDanmakuSettings;
  bool _brightnessAdjusted = false;

  // ---- UI 状态 ----
  bool _controlsVisible = true;
  bool _danmakuLoading = false;
  String? _danmakuError;
  bool _disposed = false;
  bool _fullscreen = false;
  bool _showStats = false;
  int _tabIndex = 0;
  bool _switchingEpisode = false;

  /// 弹幕输入框是否处于编辑态。
  ///
  /// 编辑期间必须**阻止控制栏自动隐藏**，否则用户打字打到一半整排
  /// 控件（连同输入框）就淡出了；同时冻结画面手势，避免打字时误触。
  bool _editingDanmaku = false;

  /// 是否因为「开始编辑弹幕」而主动暂停。
  ///
  /// 只暂停「本来在播」的情况，并在编辑结束后据此决定要不要恢复，
  /// 避免把用户自己按下的暂停给覆盖掉（对齐 参考播放器 的
  /// `pauseVideoOnEditDanmaku` 语义：编辑时暂停，编辑结束恢复）。
  bool _pausedForDanmakuEdit = false;

  /// 是否正处在「发送/登录」流程中。
  ///
  /// 登录面板会抢走输入框焦点，此时若立即恢复播放，就会出现
  /// 「用户正在输密码、视频在背后放」——所以把恢复动作推迟到流程收尾。
  bool _danmakuFlowActive = false;

  /// 弹幕草稿与颜色由播放页持有。
  ///
  /// 竖屏和全屏是两棵不同的子树、各有一个输入条；控制器放在这里，
  /// 切全屏/退出全屏时用户打了一半的弹幕才不会丢。
  final TextEditingController _danmakuDraft = TextEditingController();
  Color _danmakuColor = danmakuColorPresets.first;

  String get _mediaId => _current.id;

  /// 当前这一集是否有本地文件可播。
  bool get _isOffline =>
      widget.localVideoPath != null && widget.localVideoPath!.isNotEmpty;

  /// 本番剧的离线缓存（下载中心里那条记录）。
  ///
  /// 离线时播放页需要的**全部上下文**都在这里：详情、剧集列表、
  /// 每一集的视频/弹幕/字幕路径。以前只把「当前这一集的视频路径」
  /// 从入口传进来，换集、详情、分集就全瞎了——真断网后表现为
  /// 「暂无番剧详情」「该番剧在媒体库中暂无剧集」，看起来像数据没了，
  /// 其实只是没去读缓存。
  CachedAnime? _cache;

  /// videoId → 本地缓存条目（换集/弹幕/字幕按集查）。
  Map<String, CachedEpisode> _localEpisodes = const {};

  /// 剧集列表是否**只能**来自缓存（服务端没给出数据）。
  ///
  /// 用来区分两种「有本地缓存」的处境：
  /// * 在线 + 有缓存 → 剧集表来自服务端，没缓存的集照样能在线播放；
  /// * 离线 + 有缓存 → 剧集表来自缓存，没本地文件的集点了就是黑屏。
  /// 只有后者需要把「未缓存」标出来。
  bool _episodesFromCacheOnly = false;

  /// 从下载中心索引里取本番剧的缓存（同步，冷启动时已加载完毕）。
  ///
  /// 如果调用方显式传入了 `offlineCache`（例如缓存来自已经删除的服务器），
  /// 优先使用它，不能只查当前活动服务器的 store。
  void _loadLocalCache() {
    final provided = widget.offlineCache;
    if (provided != null) {
      _cache = provided;
      _localEpisodes = {
        for (final episode in provided.episodes) episode.videoId: episode,
      };
      return;
    }
    final animeId = widget.item.animeId;
    if (animeId == null) return;
    final cache = AppScope.of(context).downloads.byId(animeId);
    if (cache == null) return;
    _cache = cache;
    _localEpisodes = {
      for (final episode in cache.episodes) episode.videoId: episode,
    };
  }

  /// 某一集缓存的本地视频路径（没有则 null）。
  String? _localVideoFor(String videoId) {
    final path = _localEpisodes[videoId]?.videoPath;
    return (path == null || path.isEmpty) ? null : path;
  }

  /// 某一集缓存的本地弹幕路径（没有则 null）。
  String? _localDanmakuFor(String videoId) {
    final cached = _localEpisodes[videoId]?.danmakuPath;
    if (cached != null && cached.isNotEmpty) return cached;
    // 入口项可能只有构造参数里的路径（下载中心直接点播时）。
    if (videoId == widget.item.id && widget.localDanmakuPath != null) {
      return widget.localDanmakuPath;
    }
    return null;
  }

  /// 某一集缓存的本地字幕文件（没有则空列表）。
  List<String> _localSubtitlesFor(String videoId) {
    final cached = _localEpisodes[videoId]?.subtitlePaths;
    if (cached != null && cached.isNotEmpty) return cached;
    if (videoId == widget.item.id) return widget.localSubtitlePaths;
    return const [];
  }

  /// 当前集的播放源地址。
  ///
  /// 优先级：入口传入的本地文件 → 下载中心里该集的本地文件 → 服务端流。
  /// 换集时如果没有本地文件（下载中心里只缓存了部分集），自动回落到在线。
  String _sourceFor(String videoId) {
    if (videoId == widget.item.id && _isOffline) return widget.localVideoPath!;
    final local = _localVideoFor(videoId);
    if (local != null) return local;
    return _api.streamUrl(videoId);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 用入口项构造初始剧集，保证首帧就有标题可显示。
    _current = EpisodeItem(
      id: widget.item.id,
      animeId: widget.item.animeId?.toString() ?? '',
      episodeTitle: widget.item.episodeTitle ?? widget.item.name,
      animeTitle: widget.item.animeTitle,
      episodeId: widget.item.episodeId,
      fileName: widget.item.name,
      duration: widget.item.duration,
    );

    _controller = PlaybackController(streamUrl: '', onError: _onPlayerError);
    _controller.playing.addListener(_onPlayingChanged);
    // 片头/片尾这两块 UI 只依赖「当前位置」，用位置心跳驱动。
    _controller.position.addListener(_onPositionTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dependenciesReady) return;
    _dependenciesReady = true;

    final scope = AppScope.of(context);
    _progressStore = scope.progress;
    _settingsStore = scope.settings;
    _api = scope.api;

    // 必须早于下面那次 `_sourceFor`：离线时首帧的播放源要靠缓存解析出来。
    _loadLocalCache();

    final settings = _settingsStore.value;
    _showStats = settings.showStatsByDefault;
    _controller.setHttpHeaders(_api.authHeaders);
    _controller.replaceStreamUrl(_sourceFor(_mediaId));
    _controller.setFit(settings.player.videoFit);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrap(settings));
    });
  }

  bool _iosSession = false;
  bool _iosPip = false;
  int _nowPlayingSecond = -1;

  Future<void> _onPlaybackCommand(MethodCall call) async {
    if (_disposed || _controller.videoController == null) return;
    switch (call.method) {
      case 'play':
        await _controller.play();
      case 'pause':
        await _controller.pause();
      case 'toggle':
        await _controller.playOrPause();
      case 'seek':
      case 'skip':
        final seconds = call.arguments;
        if (seconds is! num || !seconds.isFinite) return;
        final time = Duration(milliseconds: (seconds * 1000).round());
        await _onSeek(
          call.method == 'seek' ? time : _controller.position.value + time,
        );
    }
  }

  void _publishPlayback({bool force = false}) {
    if (!_iosSession || _disposed) return;
    final position = _controller.position.value;
    if (!force && _nowPlayingSecond == position.inSeconds) return;
    _nowPlayingSecond = position.inSeconds;
    unawaited(
      SystemChannel.updatePlayback(
        title: _titleLine(),
        playing: _controller.playing.value,
        position: position,
        duration: _controller.duration.value,
        rate: _controller.rate,
      ),
    );
  }

  Future<void> _bootstrap(AppSettings settings) async {
    if (_disposed) return;

    // 内容与播放并行启动：内容失败不影响播放。
    unawaited(_loadContent());

    // 续播点必须在 initialize 之前定下来：media_kit 的 `start` 参数
    // 是交给 demuxer 直接定位的，播起来之后再 seek 会先出一帧开头。
    final startAt = await _resolveStartAt();
    if (_disposed) return;

    try {
      if (SystemChannel.isIOS) {
        _iosSession = await SystemChannel.openPlayback(_onPlaybackCommand);
        if (_disposed) return;
      }
      await _controller.initialize(
        startAt: startAt,
        playerSettings: _settingsStore.value.player,
      );
      if (_disposed) {
        await _controller.release();
        return;
      }
      if (!mounted) return;
      if (_initError != null) setState(() => _initError = null);
      await _controller.setRate(settings.playbackRate.clamp(0.25, 4.0));
    } on Object catch (error) {
      if (!mounted || _disposed) return;
      _iosSession = false;
      unawaited(SystemChannel.closePlayback());
      setState(() => _initError = error.toString());
      return;
    }
    if (!mounted) return;

    _publishPlayback(force: true);
    _startProgressSaver();
    _scheduleControlsHide();
    _startStatusClock();
    unawaited(_loadChapters());
    unawaited(_applySystemPreferences());

    // 弹幕与字幕并行加载，避免慢接口阻塞字幕。
    if (settings.danmaku.enabled) {
      unawaited(_loadDanmaku(_api));
    }
    unawaited(_loadSubtitleTracks());
  }

  Future<void> _retryInitialize() async {
    if (_disposed || _initError == null) return;
    setState(() => _initError = null);
    _controller.replaceStreamUrl(_sourceFor(_mediaId));
    await _bootstrap(_settingsStore.value);
  }

  /// 决定这一集从哪里开始播。
  ///
  /// ## 唯一权威是**服务端播放历史**
  ///
  /// 网页端和 App 必须看到同一个进度，否则「手机上看到 12:30，
  /// 打开网页还是第 1 集开头」。所以这里的取值顺序是：
  ///
  /// 1. 入口显式传入的 [PlayerPage.startAt]（从历史/继续观看点进来时
  ///    已经有准确值，不再多发一次请求）；
  /// 2. `GET /api/play-history/anime/{id}/resume` —— 网页端同款接口；
  /// 3. 本地 `ProgressStore`，**仅当服务端不可达时**兜底。
  ///
  /// 第 3 步只是离线兜底：以前它是第一优先级，于是出现「服务端显示
  /// 第 3 集 40%、点进去却从第 5 集的位置开始」这种串集现象——
  /// 因为本地存的 key 是 mediaId，而首页那张卡来自另一条记录。
  Future<Duration?> _resolveStartAt() async {
    // 「自动续播」关掉时，除了入口显式带进来的位置之外一律从头播。
    // 以前这个开关只是个摆设：`_resolveStartAt` 无论设置如何都会去问
    // 服务端/本地进度，用户关掉它照样从 12:30 开始。
    if (!_settingsStore.value.autoResume) {
      final explicitOnly = widget.startAt;
      return explicitOnly != null && explicitOnly > const Duration(seconds: 5)
          ? explicitOnly
          : null;
    }

    final explicit = widget.startAt;
    if (explicit != null && explicit > const Duration(seconds: 5)) {
      return explicit;
    }

    final animeId = widget.item.animeId;
    var serverAnswered = false;
    if (animeId != null) {
      try {
        final resume = await _api.fetchResumeFor(animeId);
        serverAnswered = true;
        // 历史里的 videoId 必须是**当前这一集**，否则用户点第 3 集
        // 却从第 5 集的位置开始，这是最刺眼的串集 bug。
        if (resume != null && resume.videoId == _mediaId) {
          final at = Duration(seconds: resume.progressSeconds);
          final total = Duration(seconds: resume.durationSeconds);
          final nearStart = at <= const Duration(seconds: 5);
          final nearEnd =
              total > Duration.zero && at >= total - const Duration(seconds: 8);
          if (!nearStart && !nearEnd) return at;
        }
      } on Object {
        // 服务端不可达：落到本地兜底。
      }
    }

    // 服务端答了但没给可用续播点（别的集 / 已看完 / 从头）→ 从头播，
    // 不要拿本地旧进度去覆盖服务端的结果。
    if (serverAnswered) return null;

    final local = _progressStore.get(_mediaId);
    if (local == null || !local.resumable) return null;
    return Duration(milliseconds: local.positionMs);
  }

  // ---------------------------------------------------------------------------
  // 内容加载
  // ---------------------------------------------------------------------------

  /// 一次性拉取详情 + 剧集，再按需拉评论。
  ///
  /// 两个请求各自 `.catchError` 兜底，而不是 `Future.wait` 裸并发：
  /// 任一接口失败不该让另一份数据一起丢掉。
  ///
  /// ## 请求失败要回落到下载中心的缓存
  ///
  /// 离线时这两个接口必然失败，以前就是「详情 Tab 暂无番剧详情 +
  /// 分集 Tab 该番剧在媒体库中暂无剧集」——明明 9 集都躺在本地，
  /// 却一集都点不到。缓存里有 `detailJson` 和完整剧集表，
  /// 拿来重建一份就行。
  Future<void> _loadContent() async {
    final animeId = widget.item.animeId;
    if (animeId == null) {
      if (mounted) setState(() => _detailLoading = false);
      return;
    }

    // 先把缓存画出来，再去请求。
    //
    // 断网时这两个请求不会立刻失败：Wi-Fi 还连着但路由不通的情况下要
    // 等满 30 秒超时。这半分钟里分集与详情全是空的，用户会以为缓存丢了。
    // 缓存里有数据就先用，服务端回来后再覆盖——顺序反过来体验最差。
    final cache = _cache;
    if (cache != null) {
      final cachedEpisodes = _episodesFromCache(cache, animeId);
      if (cachedEpisodes.isNotEmpty) {
        setState(() {
          _detail = cache.toAnimeDetail();
          _episodes = cachedEpisodes;
          _detailLoading = false;
          _watchedEpisodeIds = _computeWatched(cachedEpisodes);
        });
        _episodesFromCacheOnly = true;
      }
    }

    final results = await Future.wait<Object?>([
      _api.fetchAnimeDetail(animeId).catchError((Object _) => null),
      _api
          .fetchEpisodes(animeId)
          .catchError((Object _) => const <EpisodeItem>[]),
    ]);
    if (_disposed || !mounted) return;

    var detail = results[0] as AnimeDetail?;
    var episodes = results[1] as List<EpisodeItem>;

    if (cache != null) {
      // 任一为空都补齐：部分服务器会返回 200 但空列表。
      detail ??= cache.toAnimeDetail();
      if (episodes.isEmpty) {
        episodes = _episodesFromCache(cache, animeId);
        _episodesFromCacheOnly = true;
      } else {
        // 服务端给出了完整剧集表：没缓存的集也能拉流播放，
        // 不再把任何一集标成「未缓存」。
        _episodesFromCacheOnly = false;
      }
    }

    // 用 Bangumi 剧集表补齐集名与播出日期。
    //
    // 本地媒体库的 `episodeTitle` 实测只有「第1话」这几个字，网页端显示的
    // 却是「第1话 雄小鬼也有洞呢…／会长要让梅同学娶回家」加右侧的「10-04」。
    // 那两样都在 `raw-json` 的 `bangumi.episodes` 里，按集号能对上。
    if (detail != null) {
      episodes = EpisodeItem.withBangumiInfo(episodes, detail.episodes);
    }

    setState(() {
      _detail = detail;
      _episodes = episodes;
      _detailLoading = false;
      _watchedEpisodeIds = _computeWatched(episodes);
    });

    // 「已看」标记也以服务端播放历史为准：本地 `ProgressStore` 只知道
    // 这台设备看过什么，换机/清数据后整季会全部变回「未看」。
    unawaited(_refreshWatchedFromServer(episodes));
  }

  /// 用服务端播放历史重建「已看」集合。
  ///
  /// 后端没有「按番剧取全部进度」的接口，但播放历史本身就是一个
  /// 按时间倒序的分页列表；拉一页 100 条足够覆盖用户近期看过的番，
  /// 再按 animeId 筛出本番的记录即可。失败就保持本地推断的结果。
  Future<void> _refreshWatchedFromServer(List<EpisodeItem> episodes) async {
    if (_disposed || episodes.isEmpty) return;
    final animeId = widget.item.animeId;
    if (animeId == null) return;

    try {
      final page = await _api.fetchPlayHistory(pageSize: 100);
      if (_disposed || !mounted) return;
      final watched = <String>{
        // 保留本地已经判定为看完的（离线场景下服务端没有记录）。
        ..._watchedEpisodeIds,
      };
      final known = episodes.map((e) => e.id).toSet();
      for (final entry in page.items) {
        final videoId = entry.videoId;
        if (videoId == null || !known.contains(videoId)) continue;
        if (int.tryParse(entry.animeId ?? '') != animeId) continue;
        if (entry.isCompleted || entry.progressPercent >= 92) {
          watched.add(videoId);
        } else {
          watched.remove(videoId);
        }
      }
      if (setEquals(watched, _watchedEpisodeIds)) return;
      setState(() => _watchedEpisodeIds = watched);
    } on Object {
      // 服务端不可达：保持本地推断。
    }
  }

  /// 离线时「没有本地文件、点了也播不了」的集。
  ///
  /// 只在剧集表来自缓存时才有意义：在线时没缓存的集照样能拉流播放。
  Set<String> get _unavailableEpisodeIds {
    if (!_episodesFromCacheOnly) return const {};
    return {
      for (final episode in _episodes)
        if (_localVideoFor(episode.id) == null) episode.id,
    };
  }

  /// 用缓存里的剧集表重建 [EpisodeItem] 列表。
  ///
  /// 只保留**本地有视频文件**的集：离线时给用户一列点不动的集
  /// 没有任何意义，还不如老实显示「离线可看的就是这 9 集」。
  /// 一旦联网重新进入，接口返回的完整列表会覆盖掉它。
  List<EpisodeItem> _episodesFromCache(CachedAnime cache, int animeId) {
    final playable = cache.episodes.where((e) => e.hasVideo).toList();
    final source = playable.isEmpty ? cache.episodes : playable;
    return [
      for (final episode in source)
        episode.toEpisodeItem(animeId: '$animeId', animeTitle: cache.title),
    ];
  }

  /// 从本地进度推断「已看」：看到 92% 以上视为看完。
  Set<String> _computeWatched(List<EpisodeItem> episodes) {
    final watched = <String>{};
    for (final episode in episodes) {
      final progress = _progressStore.get(episode.id);
      if (progress != null && progress.ratio >= 0.92) {
        watched.add(episode.id);
      }
    }
    return watched;
  }

  Future<void> _loadSubjectComments() async {
    if (_disposed || _subjectCommentsLoading) return;
    final subjectId = _subjectIdFromDetail();
    if (subjectId == null) return;

    setState(() => _subjectCommentsLoading = true);
    final comments = await _api.fetchSubjectComments(subjectId);
    if (_disposed || !mounted) return;
    setState(() {
      _subjectComments = comments;
      _subjectCommentsLoading = false;
    });
  }

  /// 加载单集评论的**第一页**。
  ///
  /// 后端这个接口一次返回整集所有吐槽（实测 91 KB / 511 条），
  /// 而 UI 一屏只看得见五六条。全量解析并建 Widget 纯属浪费，
  /// 所以按页取，滚到底再 [loadMoreEpisodeComments]。
  Future<void> _loadEpisodeComments({bool force = false}) async {
    if (_disposed) return;
    if (_episodeCommentsLoading && !force) return;
    final seq = ++_episodeCommentSeq;
    final episodeId = _current.id;
    final animeId = widget.item.animeId;
    final number = AniLinkApi.episodeNumberFrom(_current.episodeTitle);

    setState(() {
      _episodeCommentsLoading = true;
      if (force) {
        _episodeComments = const [];
        _episodeCommentTotal = 0;
        _episodeCommentHasMore = true;
      }
    });
    final page = await _api.fetchEpisodeComments(
      animeId: animeId,
      episodeNumber: number,
      offset: 0,
      limit: _commentPageSize,
    );
    if (_disposed ||
        !mounted ||
        seq != _episodeCommentSeq ||
        episodeId != _current.id) {
      return;
    }
    setState(() {
      _episodeComments = page.items;
      _episodeCommentTotal = page.total;
      _episodeCommentHasMore = page.hasMore;
      _episodeCommentsLoading = false;
    });
  }

  /// 追加下一页单集评论（滚到底触发）。
  Future<void> _loadMoreEpisodeComments() async {
    if (_disposed || _episodeCommentsMoreLoading) return;
    if (!_episodeCommentHasMore) return;
    final seq = ++_episodeCommentSeq;
    final episodeId = _current.id;
    final animeId = widget.item.animeId;
    final number = AniLinkApi.episodeNumberFrom(_current.episodeTitle);
    final offset = _episodeComments.length;

    setState(() => _episodeCommentsMoreLoading = true);
    final page = await _api.fetchEpisodeComments(
      animeId: animeId,
      episodeNumber: number,
      offset: offset,
      limit: _commentPageSize,
    );
    if (_disposed ||
        !mounted ||
        seq != _episodeCommentSeq ||
        episodeId != _current.id) {
      return;
    }
    setState(() {
      // 换集后 offset 可能已经不对了：按 id 去重更稳。
      final seen = _episodeComments.map((c) => c.id).toSet();
      _episodeComments = [
        ..._episodeComments,
        ...page.items.where((c) => !seen.contains(c.id)),
      ];
      _episodeCommentTotal = page.total;
      _episodeCommentHasMore = page.hasMore && page.items.isNotEmpty;
      _episodeCommentsMoreLoading = false;
    });
  }

  /// 从 `bangumiUrl`（`https://bangumi.tv/subject/520559`）里解出 subjectId。
  String? _subjectIdFromDetail() {
    final url = _detail?.bangumiUrl;
    if (url == null) return null;
    final match = RegExp(r'/subject/(\d+)').firstMatch(url);
    return match?.group(1);
  }

  // ---------------------------------------------------------------------------
  // 字幕（服务端字幕列表：内封 + 外挂 + 上传）
  // ---------------------------------------------------------------------------

  /// 当前媒体文件的服务端字幕轨。
  ///
  /// ## 为什么这一步之前是缺的
  ///
  /// libmpv 自己会报「这个 MKV 里有几条内封字幕」，所以以前只做了
  /// mpv 侧轨道切换。但服务端还有**外挂字幕**（同目录的 .ass/.srt）
  /// 和**抽取出来的内封**——它们在 mpv 的轨道列表里根本不存在，
  /// 用户自然一个都选不到。网页端正是靠 `/api/media-files/{id}/subtitles`
  /// 拿到完整列表的。
  List<SubtitleTrackInfo> _serverSubtitles = const [];

  /// 当前选中的服务端字幕 id；-1 = 未选/不适用。
  int _selectedServerSubtitleId = -1;

  /// 用户**显式关闭**过字幕（点过「关闭字幕」或选了 mpv 轨道）。
  ///
  /// 为什么不能只靠 `_selectedServerSubtitleId == -1` 判断：-1 同时
  /// 表示「还没选过」（此时 `_loadSubtitleTracks` 要自动挂第一条）
  /// 和「用户主动关了」（此时**绝不能**自动挂回）——两个语义挤在
  /// 一个值里，就会出现用户截图里「关了又自己回来」。
  bool _subtitleExplicitlyOff = false;

  Future<void> _loadSubtitleTracks() async {
    if (_disposed) return;
    final seq = ++_subtitleSeq;
    final mediaId = _mediaId;
    final scope = AppScope.of(context);

    final local = _localSubtitlesFor(mediaId);
    if (local.isNotEmpty && !_subtitleExplicitlyOff) {
      await _attachLocalSubtitles(paths: local);
    }

    // 即使有本地字幕也要继续拉服务端轨道：用户可能想在内嵌、外挂、
    // 上传字幕之间切换，不能因为有缓存就把整个菜单隐藏。
    final tracks = await scope.downloadManager.fetchSubtitleTracks(mediaId);
    if (_disposed || !mounted || seq != _subtitleSeq || mediaId != _mediaId) {
      return;
    }
    setState(() {
      _serverSubtitles = tracks;
    });
    if (local.isEmpty &&
        tracks.isNotEmpty &&
        _selectedServerSubtitleId < 0 &&
        !_subtitleExplicitlyOff) {
      unawaited(_selectServerSubtitle(tracks.first));
    }
  }

  /// 挂载一条服务端字幕（下载后交给 libmpv 当作外部字幕文件）。
  ///
  /// 为什么不直接把 `/api/subtitles/{id}/download` 的 URL 丢给 mpv：
  /// 那个响应带 `Content-Disposition: attachment`，mpv 的 http 读取器
  /// 会把它当成非法媒体；而且 ASS 依赖同目录的资源解析（字体子集注释）。
  /// 先落到缓存目录再 open 最稳，也顺便让「换集回来」时不需要重新下载。
  Future<void> _selectServerSubtitle(
    SubtitleTrackInfo track, {
    int? offsetOverrideMs,
    bool announce = true,
  }) async {
    if (_disposed) return;
    final mediaId = _mediaId;
    final previousId = _selectedServerSubtitleId;
    try {
      // **采纳服务端记录的偏移**：网页端调过这条字幕的偏移后会存进
      // `timeOffset`，这里挂载时立刻套用，两端看到的时间轴才对得上。
      // 用户本次播放里手动调过的话，手动值优先。
      //
      // 偏移交给 mpv 的 `sub-delay`：服务端正数 = 字幕提前，mpv 正数 =
      // 字幕延后，所以取负。不要重写字幕文件，避免破坏原时间轴。
      final manual = _manualSubtitleDelays[track.id];
      final offsetMs =
          offsetOverrideMs ??
          (manual == null ? track.timeOffsetMs : (manual * 1000).round());
      final file = await _cacheSubtitleFile(track);
      if (_disposed || !mounted || mediaId != _mediaId) return;
      await _controller.loadExternalSubtitle(
        Uri.file(file.path).toString(),
        title: track.displayName,
      );
      await _controller.applySubtitleDelay(-offsetMs / 1000);
      if (!mounted || mediaId != _mediaId) return;
      setState(() {
        _selectedServerSubtitleId = track.id;
        _subtitleExplicitlyOff = false;
        _subtitleOffsetSeconds = offsetMs / 1000.0;
      });
      if (announce) {
        _showHud('字幕：${track.trackName}', icon: Icons.subtitles_rounded);
      } else {
        _showHud(
          offsetMs == 0
              ? '字幕偏移 0.0s'
              : '字幕偏移 ${offsetMs > 0 ? '+' : ''}${(offsetMs / 1000).toStringAsFixed(1)}s',
          icon: Icons.subtitles_rounded,
        );
      }
    } on Object catch (error) {
      if (mounted &&
          mediaId == _mediaId &&
          _selectedServerSubtitleId != previousId) {
        setState(() => _selectedServerSubtitleId = previousId);
      }
      if (mounted) _onPlayerError('加载字幕失败：$error');
    }
  }

  /// 把服务端字幕落到本地缓存目录并返回文件。
  ///
  /// 下载失败抛异常（调用方回退选中状态并提示），而不是静默返回 null
  /// ——静默失败就是「字幕切了没反应、重开面板选框又跳回去」的来源之一。
  Future<File> _cacheSubtitleFile(SubtitleTrackInfo track) async {
    final api = _api;
    final dir = await getTemporaryDirectory();
    String safe(String value) =>
        value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    const allowedFormats = {'ass', 'ssa', 'srt', 'vtt', 'sub', 'sup'};
    final format = allowedFormats.contains(track.format) ? track.format : 'ass';
    final scope = '${safe(api.serverId ?? 'default')}_${safe(_mediaId)}';
    final file = File(
      '${dir.path}/anilink_subtitles/$scope/${track.id}.$format',
    );
    if (await file.exists() && await file.length() > 0) {
      // 旧缓存可能是修复逻辑上线前写下的「无头 ASS」，这里补一次。
      if (await SubtitleScript.repairFile(file)) {
        debugPrint('subtitle: 已为缓存文件补写 [Script Info] ${file.path}');
      }
      return file;
    }

    await file.parent.create(recursive: true);
    final response = await http
        .get(
          Uri.parse(api.subtitleDownloadUrl(track.id)),
          headers: api.authHeaders,
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    await file.writeAsBytes(response.bodyBytes, flush: true);
    // 让 mpv 的 lavf 认得出这个文件（见 SubtitleScript 的注释）。
    if (await SubtitleScript.repairFile(file)) {
      debugPrint('subtitle: 已为新下载文件补写 [Script Info] ${file.path}');
    }
    return file;
  }

  /// 离线播放：把本地字幕文件挂上去。
  ///
  /// [paths] 不传时用入口项的那一批；换集后调用要显式传新一集的字幕，
  /// 否则会一直挂着上一集的字幕。
  Future<void> _attachLocalSubtitles({List<String>? paths}) async {
    final candidates = paths ?? _localSubtitlesFor(_mediaId);
    if (candidates.isEmpty || _disposed) return;
    // 优先挂 ASS（libass 能渲染完整排版）。
    final sorted = [...candidates]
      ..sort((a, b) {
        final aAss =
            a.toLowerCase().endsWith('.ass') ||
            a.toLowerCase().endsWith('.ssa');
        final bAss =
            b.toLowerCase().endsWith('.ass') ||
            b.toLowerCase().endsWith('.ssa');
        if (aAss == bAss) return a.compareTo(b);
        return aAss ? -1 : 1;
      });
    try {
      // 逆序挂载：最后挂的是 sorted.first（优先 ASS），它会被 mpv 选中。      // 其余轨道也加入 track-list，用户可在字幕面板里切换。
      for (final path in sorted.reversed) {
        // 本地外挂字幕同样可能缺 `[Script Info]`，先修一次再挂。
        if (!path.startsWith('content://')) {
          if (await SubtitleScript.repairFile(File(path))) {
            debugPrint('subtitle: 已为本地文件补写 [Script Info] $path');
          }
        }
        await _controller.loadExternalSubtitle(
          Uri.file(path).toString(),
          title: path.split('/').last,
        );
      }
      await _controller.applySubtitleDelay(-_subtitleOffsetSeconds);
    } on Object catch (error) {
      debugPrint('挂载本地字幕失败: $error');
      if (mounted) _onPlayerError('本地字幕无法加载：$error');
    }
  }

  // ---------------------------------------------------------------------------
  // 弹幕
  // ---------------------------------------------------------------------------

  Future<void> _loadDanmaku(AniLinkApi api) async {
    if (!mounted || _disposed) return;
    final seq = ++_danmakuSeq;
    final targetMediaId = _mediaId;
    setState(() {
      _danmakuLoading = true;
      _danmakuError = null;
    });

    try {
      final localXml = _localDanmakuFor(targetMediaId);
      final xml = await (localXml != null
          ? File(localXml).readAsString().then<String>(
              (value) => value,
              onError: (Object _) => api.fetchDanmakuXml(targetMediaId),
            )
          : api.fetchDanmakuXml(targetMediaId));
      if (_disposed || !mounted) return;
      if (seq != _danmakuSeq || targetMediaId != _mediaId) return;

      final items = await compute(parseDanmakuInIsolate, xml);
      if (_disposed ||
          !mounted ||
          seq != _danmakuSeq ||
          targetMediaId != _mediaId) {
        return;
      }

      _danmakuItems = items;
      _dispatcher.replace(items);
      _dispatcher.seekTo(_controller.position.value.inMilliseconds);

      final durationMs = _controller.duration.value.inMilliseconds;
      setState(() {
        _density = DanmakuDensity.fromTimes(
          items.map((item) => item.timeMs).toList(growable: false),
          durationMs: durationMs > 0 ? durationMs : (_current.duration ?? 0),
        );
        _danmakuLoading = false;
      });
    } on Object catch (error) {
      if (!mounted || seq != _danmakuSeq || targetMediaId != _mediaId) return;
      setState(() {
        _danmakuError = error.toString();
        _danmakuLoading = false;
      });
    }
  }

  void _startDispatcher() {
    _dispatchTimer?.cancel();
    _dispatchTimer = Timer.periodic(_dispatchInterval, (_) => _dispatchTick());
  }

  void _stopDispatcher() {
    _dispatchTimer?.cancel();
    _dispatchTimer = null;
  }

  void _dispatchTick() {
    if (_disposed) return;
    final danmaku = _danmaku;
    if (danmaku == null) return;

    final positionMs = _controller.position.value.inMilliseconds;
    if (positionMs == _lastDispatchPosition) return;
    _lastDispatchPosition = positionMs;

    for (final item in _dispatcher.advance(positionMs)) {
      danmaku.addDanmaku(toContentItem(item));
    }
  }

  void _onPlayingChanged() {
    if (_disposed) return;
    _publishPlayback(force: true);
    final playing = _controller.playing.value;
    final danmaku = _danmaku;

    if (playing) {
      danmaku?.resume();
      if (_danmaku != null) _startDispatcher();
      _scheduleControlsHide();
    } else {
      danmaku?.pause();
      _stopDispatcher();
      // 暂停是「用户要离开一下」的强信号：把进度立刻落地并上报，
      // 不等下一个 5 秒心跳。否则用户暂停后立刻切后台/杀掉，
      // 最后那点进度就丢了。
      unawaited(_saveProgress(force: true));
    }
  }

  void _resetDanmakuForSeek() {
    _lastDispatchPosition = -1;
    _dispatcher.seekTo(_controller.position.value.inMilliseconds);
    _danmaku?.clear();
  }

  // ---------------------------------------------------------------------------
  // 切换剧集
  // ---------------------------------------------------------------------------

  Future<void> _switchEpisode(EpisodeItem episode) async {
    if (_disposed || episode.id == _current.id || _switchingEpisode) return;

    // 剧集表来自缓存、而这一集又没有本地文件：点了只会黑屏。
    if (_episodesFromCacheOnly && _localVideoFor(episode.id) == null) {
      _showHud('该集未缓存', icon: Icons.cloud_off_rounded);
      return;
    }

    // 换集前先把当前进度落盘；保存会自行捕获换集前的媒体信息，不阻塞切换。
    unawaited(_saveProgress());

    setState(() {
      _switchingEpisode = true;
      _current = episode;
      _danmakuItems = const [];
      _density = DanmakuDensity.empty;
      _episodeComments = const [];
      _episodeCommentsLoading = false;
      _episodeCommentsMoreLoading = false;
      _episodeCommentHasMore = false;
      _episodeCommentTotal = 0;
      _episodeCommentSeq++;
      _danmakuError = null;
      _danmakuLoading = false;
      _danmakuSeq++;
      _subtitleSeq++;
      _lastDispatchPosition = -1;
      _autoNextFired = false;
      _autoNextCancelled = false;
      _introSkipped = false;
      _showIntroButton = false;
      _showNextEpisode = false;
      _chapters = const [];
    });

    _stopDispatcher();
    _danmaku?.clear();
    _dispatcher.replace(const []);

    try {
      await _controller.openMedia(_sourceFor(episode.id));
      if (_disposed || !mounted) return;

      _resetDanmakuForSeek();
      _lastSavedSecond = -1;
      unawaited(_loadChapters());

      final settings = _settingsStore.value;
      if (settings.danmaku.enabled) {
        unawaited(_loadDanmaku(_api));
      }
      _serverSubtitles = const [];
      _selectedServerSubtitleId = -1;
      _subtitleExplicitlyOff = false;
      _manualSubtitleDelays.clear();
      _subtitleOffsetSeconds = 0;
      _subtitleOffsetDebounce?.cancel();
      unawaited(_loadSubtitleTracks());
      if (_tabIndex == 1) {
        unawaited(_loadEpisodeComments());
      }
    } on Object catch (error) {
      if (mounted) _onPlayerError('切换剧集失败：$error');
    } finally {
      if (mounted) setState(() => _switchingEpisode = false);
    }
  }

  /// 播放下一集。
  Future<void> _playNextEpisode() async {
    final next = _nextEpisode();
    if (next == null) {
      _showHud('已经是最后一集', icon: Icons.info_outline_rounded);
      return;
    }
    await _switchEpisode(next);
  }

  EpisodeItem? _nextEpisode() {
    if (_episodes.isEmpty) return null;
    final index = _episodes.indexWhere((e) => e.id == _current.id);
    if (index < 0 || index + 1 >= _episodes.length) return null;
    return _episodes[index + 1];
  }

  // ---------------------------------------------------------------------------
  // 交互
  // ---------------------------------------------------------------------------

  void _onPlayerError(String message) {
    if (!mounted || _disposed) return;

    // 网络类错误（后台太久、Wi-Fi 切换、DNS 失效）：
    // mpv 不会自己重连，但它报出来的字样很有特征。这类错误**静默重连**
    // 比甩一条 SnackBar 给用户有用得多——用户什么也没做错。
    final lower = message.toLowerCase();
    final isNetworkUrl = _controller.streamUrl.startsWith('http');
    final isNetwork =
        isNetworkUrl &&
        (lower.contains('cannot resolve host') ||
            lower.contains('failed to open') ||
            lower.contains('connection reset') ||
            lower.contains('timed out') ||
            lower.contains('network is unreachable'));

    if (isNetwork) {
      _networkRecovering ??= _recoverFromNetworkError(message);
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 进行中的网络恢复；用它去重——mpv 一次断流会连报好几条错误。
  Future<void>? _networkRecovering;

  Future<void> _recoverFromNetworkError(String reason) async {
    try {
      // 给网络一点时间恢复（切 Wi-Fi / 后台唤醒时 DNS 还没就绪），
      // 立刻重连往往还是失败。
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted || _disposed) return;

      final wasPlaying = _controller.playing.value;
      final previousSid = await _controller.currentSubtitleId();
      final previousAid = await _controller.currentAudioId();
      if (!mounted || _disposed) return;
      final ok = await _controller.reconnect();
      if (!mounted || _disposed) return;
      if (!ok) {
        _onNetworkErrorNotice('网络恢复失败，请检查连接');
        return;
      }

      _resetDanmakuForSeek();
      await _reloadSubtitleAfterReconnect(
        previousSid: previousSid,
        previousAid: previousAid,
      );
      if (!mounted || _disposed) return;
      if (!wasPlaying) await _controller.pause();
    } finally {
      _networkRecovering = null;
    }
  }

  void _onNetworkErrorNotice(String message) {
    if (!mounted || _disposed) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showHud(
    String text, {
    IconData icon = Icons.play_arrow_rounded,
    Duration duration = const Duration(milliseconds: 900),
  }) {
    _hudStateKey.currentState?.show(text, icon: icon, duration: duration);
  }

  void _toggleControls() {
    // 正在输入弹幕时单击画面不切控制栏：
    // 输入框就在控制栏里，切走等于把用户正在打的字藏起来。
    if (_editingDanmaku) return;
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleControlsHide();
    } else {
      _controlsHideTimer?.cancel();
    }
  }

  void _scheduleControlsHide() {
    _controlsHideTimer?.cancel();
    // 正在编辑弹幕时绝不隐藏控制栏：输入框就在控制栏里。
    if (_editingDanmaku) return;
    if (!_controller.playing.value) return;
    _controlsHideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_controlsVisible || _disposed) return;
      setState(() => _controlsVisible = false);
    });
  }

  Future<void> _onGesture(PlayerGestureEvent event) async {
    // 输入弹幕期间，画面上的手势分两种处理：
    //
    // * **单击** → 收起键盘。这是「我想继续看，不想发了」最自然的动作。
    //   之前这里直接 return，单击被完全吞掉，于是用户点了画面、
    //   点了控制栏、点了任何地方都没反应，视频还停在「因编辑而暂停」
    //   的状态上——只能按系统返回键才出得来。
    // * **其余手势**（双击、长按加速）→ 继续屏蔽。此刻手指应该由
    //   键盘/输入框接管，误触会静音或把视频播起来。
    if (_editingDanmaku) {
      if (event.gesture == PlayerGesture.singleTap) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      return;
    }

    final player = _settingsStore.value.player;

    switch (event.gesture) {
      case PlayerGesture.singleTap:
        _toggleControls();
      case PlayerGesture.doubleTap:
        // 双击的行为按**区域**取配置（参考播放器 允许左/中/右各配一项）。
        await _onDoubleTap(player.doubleTapAt(event.xFraction), player);
      case PlayerGesture.longPressStart:
        await _onFastSkipStart(player.longPressSpeed);
      case PlayerGesture.longPressEnd:
        await _onFastSkipEnd();
      case PlayerGesture.none:
        break;
    }
  }

  /// 按配置执行双击动作。
  Future<void> _onDoubleTap(
    DoubleTapAction action,
    PlayerSettings player,
  ) async {
    switch (action) {
      case DoubleTapAction.playPause:
        await _controller.playOrPause();
        final playing = _controller.playing.value;
        _showHud(
          playing ? '播放' : '暂停',
          icon: playing ? Icons.play_arrow_rounded : Icons.pause_rounded,
          duration: const Duration(milliseconds: 600),
        );
      case DoubleTapAction.seekForward:
        final seconds = player.seekForwardSeconds;
        await _controller.seekBy(Duration(seconds: seconds));
        _resetDanmakuForSeek();
        _showHud('前进 $seconds 秒', icon: Icons.forward_10_rounded);
      case DoubleTapAction.seekBackward:
        final seconds = player.seekBackwardSeconds;
        await _controller.seekBy(Duration(seconds: -seconds));
        _resetDanmakuForSeek();
        _showHud('后退 $seconds 秒', icon: Icons.replay_10_rounded);
      case DoubleTapAction.none:
        break;
    }
  }

  /// 长按加速：记住原速 → 提到配置倍率 → 提示常驻（松手才消失）。
  Future<void> _onFastSkipStart(double speed) async {
    if (_speedBeforeFastSkip != null) return;
    _speedBeforeFastSkip = _controller.rate;
    _longPressBaseRate = speed;
    await _controller.setRate(speed);
    _hudStateKey.currentState?.showPersistent(
      '${speed.toStringAsFixed(1)}x 快进中',
      icon: Icons.fast_forward_rounded,
    );
  }

  /// 松手恢复原速。
  Future<void> _onFastSkipEnd() async {
    final original = _speedBeforeFastSkip;
    if (original == null) return;
    _speedBeforeFastSkip = null;
    _longPressBaseRate = null;
    await _controller.setRate(original);
    _hudStateKey.currentState?.hide();
  }

  Future<void> _onSeek(Duration target) async {
    await _controller.seek(target);
    _resetDanmakuForSeek();
  }

  /// 进入/退出全屏。
  ///
  /// 用**目标状态**而不是 toggle，避免状态不同步时反向操作。
  Future<void> _setFullscreen(bool fullscreen) async {
    if (_fullscreen == fullscreen) return;
    setState(() => _fullscreen = fullscreen);
    if (fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _onTabChanged(int index) {
    setState(() => _tabIndex = index);
    if (index == 1) {
      if (_subjectComments.isEmpty && !_subjectCommentsLoading) {
        unawaited(_loadSubjectComments());
      }
      if (_episodeComments.isEmpty && !_episodeCommentsLoading) {
        unawaited(_loadEpisodeComments());
      }
    }
  }

  /// 详情 / 评论 / 分集 的 MD3 Tab 控制器。
  ///
  /// 自己维护 int 的做法（上一版）做不出两件事：
  /// * 指示器**跟着手指滑**的过渡态——那必须由 [TabController] 驱动；
  /// * 左右滑动切 Tab 的位移动画。
  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  )..addListener(_onTabControllerChanged);

  void _onTabControllerChanged() {
    if (_tabController.indexIsChanging) return;
    final next = _tabController.index;
    if (next == _tabIndex) return;
    _onTabChanged(next);
  }

  /// 手势切 Tab（左滑→下一个，右滑→上一个）。
  void _swipeTabs(double velocity) {
    if (velocity.abs() < 260) return;
    final next = (_tabIndex + (velocity < 0 ? 1 : -1)).clamp(0, 2);
    if (next == _tabIndex) return;
    _tabController.animateTo(next);
  }

  /// 打开「字幕与音轨」面板。
  ///
  /// 轨道选择与延迟是**按当前视频**的临时操作，不属于持久化设置，
  /// 因此单独成面板，不进右侧设置抽屉（抽屉里都是会跨视频保留的偏好）。
  ///
  /// **全屏下直接开**（横屏走右侧浮层）：切字幕要看画面确认对不对得上，
  /// 退出全屏再切等于把「边看边调」的闭环打断。
  ///
  /// 字幕选择通过 [showTrackSheet] 的 `onPicked` **即时提交**——面板
  /// 可能以拖拽关闭（返回 null），不能依赖 route 返回值；result 分支
  /// 只处理速度与延迟这类「确认后统一应用」的项。`_applyingSubtitleId`
  /// 保证同一字幕不会被重复挂载（onPicked 与 pop result 双通道幂等）。
  int? _applyingSubtitleId;

  Future<void> _openTrackPanel() async {
    var tracks = _controller.tracks.value;
    // media_kit 在 `open()`（含换集与重连）时会先把 tracks 重置为空
    // 再等 mpv 的 track-list 事件回填；事件偶发迟到时这里读到空表，
    // 面板就成了「只有关闭字幕」。等一拍重读一次。
    if (tracks.subtitle.length <= 2) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (_disposed || !mounted) return;
      tracks = _controller.tracks.value;
    }
    // 读 mpv `track-list` 的原始字段（external / selected /
    // external-filename）：这是「哪条是内嵌、哪条是我们挂的外挂、
    // 当前到底在播哪条」的唯一权威。media_kit 的 Tracks 丢了这几个
    // 字段，靠它推出来的选中态必然是错的。
    final mpvSubtitleTracks = await _controller.probeSubtitleTracks();
    if (_disposed || !mounted) return;
    final result = await showTrackSheet(
      context,
      tracks: tracks,
      currentRate: _settingsStore.value.playbackRate,
      subtitleDelay: _subtitleOffsetSeconds,
      serverSubtitles: _serverSubtitles,
      selectedServerSubtitleId: _selectedServerSubtitleId,
      mpvSubtitleTracks: mpvSubtitleTracks,
      onPicked: (picked) {
        // 点选即应用（面板随后自行关闭）。结果两端互斥：面板按
        // 单一来源返回，serverSubtitleId 与 subtitleTrackId 至多
        // 一个非 null。
        if (picked.serverSubtitleId != null) {
          unawaited(_applyPickedSubtitle(picked.serverSubtitleId!));
        } else if (picked.subtitleTrackId != null) {
          unawaited(_applyPickedMpvTrack(picked.subtitleTrackId!));
        }
      },
      onSubtitleDelayChanged: _onSubtitleDelayChanged,
      onAudioPicked: (id) => unawaited(_controller.selectAudioTrackId(id)),
      onRateChanged: (rate) {
        if (_disposed) return;
        unawaited(
          _settingsStore.update(
            _settingsStore.value.copyWith(playbackRate: rate),
          ),
        );
        unawaited(_controller.setRate(rate));
      },
    );
    if (_disposed || !mounted) return;

    if (result != null && result.rate != null) {
      final rate = result.rate!;
      if ((_settingsStore.value.playbackRate - rate).abs() > 0.001) {
        await _settingsStore.update(
          _settingsStore.value.copyWith(playbackRate: rate),
        );
        if (_disposed) return;
        await _controller.setRate(rate);
      }
    }

    // 延迟已经在滑杆上**实时应用并上报**（见 [_onSubtitleDelayChanged]），
    // 所以这里不再重复 apply，也不再弹 HUD：以前每关一次面板都会弹一条
    // 「字幕延迟 0.0s」，哪怕用户只是换了个字幕轨。
  }

  /// 用户拖动字幕偏移滑杆：立即应用到 mpv，防抖后上报服务端。
  ///
  /// 正数 = 字幕提前（与服务端/网页端一致）；mpv `sub-delay` 正数 =
  /// 字幕延后，所以这里取负。不要再重写字幕文件。
  void _onSubtitleDelayChanged(double seconds) {
    final serverId = _selectedServerSubtitleId;
    _subtitleOffsetSeconds = seconds;
    unawaited(_controller.applySubtitleDelay(-seconds));
    if (serverId < 0) return;
    if (_manualSubtitleDelays[serverId] == seconds) return;
    _manualSubtitleDelays[serverId] = seconds;

    _subtitleOffsetDebounce?.cancel();
    _subtitleOffsetDebounce = Timer(const Duration(milliseconds: 320), () {
      if (_disposed || _selectedServerSubtitleId != serverId) return;
      unawaited(_reportSubtitleOffset(serverId, (seconds * 1000).round()));
    });
  }

  Timer? _subtitleOffsetDebounce;

  /// 当前生效的字幕偏移（秒，正数 = 字幕整体提前，与网页端同义）。
  double _subtitleOffsetSeconds = 0;

  /// 用户手动调过的字幕偏移（按服务端字幕 id 记），优先级高于服务端值。
  ///
  /// 存在内存里就够：跨集/跨会话的正确值由服务端 `timeOffset` 承担，
  /// 这里只解决「同一次播放里切走再切回，偏移别被重置」。
  final Map<int, double> _manualSubtitleDelays = <int, double>{};

  /// 把字幕偏移上报给服务端（失败不打扰用户）。
  Future<void> _reportSubtitleOffset(int subtitleId, int offsetMs) async {
    try {
      await _api.setSubtitleTimeOffset(subtitleId, offsetMs);
      // 同步更新本地字幕表里的 timeOffset：换集回来重新挂载时
      // 直接用新值，不用等服务端再拉一遍列表。
      if (!mounted) return;
      setState(() {
        _serverSubtitles = [
          for (final t in _serverSubtitles)
            t.id == subtitleId ? t.copyWithTimeOffset(offsetMs) : t,
        ];
      });
    } on Object {
      // 401（未登录）/ 离线：偏移只在本地本次会话生效。
    }
  }

  /// 应用一次点选的服务端字幕（幂等：同一 id 不重复挂载）。
  Future<void> _applyPickedSubtitle(int serverId) async {
    if (serverId == _applyingSubtitleId) return;
    if (serverId == -1) {
      _applyingSubtitleId = null;
      await _controller.selectSubtitleTrack(SubtitleTrack.no());
      if (!mounted) return;
      setState(() {
        _selectedServerSubtitleId = -1;
        // 显式关闭：阻止 _loadSubtitleTracks 的「自动挂第一条」
        // 把字幕偷偷挂回来（用户截图「关了还在显示」的根源之一）。
        _subtitleExplicitlyOff = true;
      });
      return;
    }
    final track = _serverSubtitles.firstWhere(
      (t) => t.id == serverId,
      orElse: () => _serverSubtitles.first,
    );
    _applyingSubtitleId = serverId;
    await _selectServerSubtitle(track);
    _applyingSubtitleId = null;
  }

  /// 应用一次点选的 mpv 容器内字幕轨（幂等）。
  ///
  /// 按 **mpv 轨道 id** 直接切（`sid` 属性），不走 media_kit 的
  /// `setSubtitleTrack`：后者需要手里有一条 `SubtitleTrack`，而面板里
  /// 的轨道来自 `track-list` 真值，外挂轨道极可能不在 media_kit 缓存
  /// 的那份列表里——按 id 切换才不受缓存滞后影响。
  Future<void> _applyPickedMpvTrack(String id) async {
    _applyingSubtitleId = null;
    if (id == 'no' || id == 'auto') {
      await _controller.selectSubtitleTrack(SubtitleTrack.no());
    } else {
      await _controller.selectSubtitleTrackId(id);
    }
    if (!mounted) return;
    // 服务端字幕标记清零：当前生效的已不是服务端字幕。
    // 偏移同样清零：文件级的平移只对那份重写过的字幕有意义，
    // 换到内嵌轨后留着一个「看不见的偏移值」会让面板继续显示它。
    unawaited(_controller.applySubtitleDelay(0));
    setState(() {
      _selectedServerSubtitleId = -1;
      _subtitleOffsetSeconds = 0;
      // 显式选择：无论是关闭还是内嵌轨道，都不再自动挂服务端字幕。
      _subtitleExplicitlyOff = true;
    });
  }

  /// 打开「更多播放器设置」。
  ///
  /// ## 为什么是侧边浮层而不是整页
  ///
  /// 整页会盖满屏幕，横屏下还得先退出全屏、转回竖屏才看得成——而这里
  /// 每一项都是**热生效**的（缓存、解码、缩放、字幕样式、deband），
  /// 用户改完就想立刻看画面。侧边浮层左边画面完整可见，改一项看一眼，
  /// 这才是「边看边调」的闭环。
  ///
  /// 浮层宽度：横屏取 420dp（和抽屉同宽，左边仍留出完整 16:9 画面），
  /// 竖屏取屏宽 92%（手机上侧栏没法太窄，否则滑杆只剩 100dp）。
  Future<void> _openAdvancedSettingsSheet() async {
    final current = _settingsStore.value;
    // 先读一次 libass 真实可用的字体族名，再打开浮层：
    // 字体下拉必须列「真正能用的族名」，不能拿文件名糊弄。
    final fonts = await _controller.availableSubtitleFonts();
    if (_disposed || !mounted) return;

    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = width >= 900 ? 420.0 : width * 0.92;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭播放器设置',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, _) {
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: panelWidth,
            height: double.infinity,
            child: PlayerSettingsSheet(
              settings: current.player,
              availableFonts: fonts,
              onChanged: (next) {
                if (_disposed) return;
                unawaited(
                  _settingsStore.update(
                    _settingsStore.value.copyWith(player: next),
                  ),
                );
                unawaited(_controller.applySettings(next));
                _notifyCacheChange(current.player, next);
              },
            ),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
    if (_disposed || !mounted) return;
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  /// 打开播放器设置（侧边抽屉，对齐 参考播放器 的 `VideoSideSheets`）。
  ///
  /// **全屏下直接打开**：横屏时抽屉只占右半侧，左侧画面完整可见。
  /// 以前这里会先强制退出全屏，用户在全屏调字幕/缩放时会先被踢回竖屏
  /// 小窗——完全没法看效果。
  Future<void> _openPlayerSettingsDrawer() async {
    // 字体下拉要真实族名：先读一次 mpv `sub-fonts` 再弹抽屉。
    final fonts = await _controller.availableSubtitleFonts();
    if (_disposed || !mounted) return;
    await showGeneralDialog<PlayerSettings>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭设置',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, _) {
        return Align(
          alignment: Alignment.centerRight,
          child: PlayerSettingsDrawer(
            settings: _settingsStore.value.player,
            availableFonts: fonts,
            // 改一项立刻落盘并热应用：抽屉的价值就在于「边看边调」。
            onChanged: (next) {
              if (_disposed) return;
              unawaited(
                _settingsStore.update(
                  _settingsStore.value.copyWith(player: next),
                ),
              );
              unawaited(_controller.applySettings(next));
            },
            onOpenPlayerSettings: () {
              // 先关抽屉再开浮层：两层面板叠着会让返回栈混乱，
              // 用户按返回时不知道该退哪一层。
              Navigator.of(dialogContext).pop();
              unawaited(_openAdvancedSettingsSheet());
            },
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, _, child) {
        // 从右侧滑出：与 Drawer 的方向一致。
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );

    if (_disposed || !mounted) return;
    _showHud('设置已应用', icon: Icons.check_circle_rounded);
  }

  /// 把设置变更应用到正在运行的播放器。
  ///
  /// 分两类处理：
  /// * **能热改的**（解码方式、缩放算法、字幕样式、deband…）立刻下发 mpv 属性，
  ///   用户改完马上看到效果——这正是右侧抽屉的价值；
  /// * **只能起播时生效的**（缓冲大小/时长）提示「下一集生效」，
  ///   因为 mpv 的解复用缓冲在实例创建时确定，播放中改需要重建播放器（会黑屏）。
  void _notifyCacheChange(PlayerSettings before, PlayerSettings after) {
    final needsRestart =
        before.cacheSizeMb != after.cacheSizeMb ||
        before.cacheTimeSeconds != after.cacheTimeSeconds ||
        before.useLibass != after.useLibass ||
        before.gpuNextRendering != after.gpuNextRendering;
    if (needsRestart) {
      _showHud('该项需重新进入播放页后生效', icon: Icons.info_outline_rounded);
    }
  }

  /// 弹幕独立设置面板（第 7 项拆分出来的入口）。
  ///
  /// 弹幕相关项（开关/样式/密度/发送模式）都在这里，不再塞进通用设置里，
  /// 与「正在调什么就进哪个入口」的心智一致。
  ///
  /// **全屏下直接打开**（横屏走侧边浮层）：调字号/透明度/密度必须看着
  /// 画面调，底部弹层会把画面糊掉。
  Future<void> _openDanmakuSettings() async {
    final current = _settingsStore.value;
    _pendingDanmakuSettings = null;
    final updated = await showDanmakuSettingsDialog(
      context,
      settings: current.danmaku,
      danmakuCount: _danmakuItems.length,
      onChanged: (next) {
        if (_disposed) return;
        _danmaku?.updateOption(next.toOption());
        _pendingDanmakuSettings = next;
        _danmakuPersistTimer?.cancel();
        _danmakuPersistTimer = Timer(const Duration(milliseconds: 220), () {
          if (_disposed) return;
          unawaited(
            _settingsStore.update(_settingsStore.value.copyWith(danmaku: next)),
          );
        });
      },
    );
    _danmakuPersistTimer?.cancel();
    final target = updated ?? _pendingDanmakuSettings;
    _pendingDanmakuSettings = null;
    if (target == null || _disposed || !mounted) return;

    await _settingsStore.update(_settingsStore.value.copyWith(danmaku: target));
    if (_disposed || !mounted) return;
    _danmaku?.updateOption(target.toOption());
    if (!target.enabled) {
      _danmaku?.clear();
      _stopDispatcher();
    } else if (_danmakuItems.isEmpty && _danmakuError == null) {
      await _loadDanmaku(_api);
    } else {
      _onPlayingChanged();
    }
  }

  /// 点击右上角解码状态胶囊 → 切换解码方式。
  ///
  /// 把「诊断信息」和「解码切换」合到一个控件上：用户看到「硬解」想换软解，
  /// 视线本来就落在这个胶囊上，不必再去设置里翻。长按则打开完整诊断面板。
  ///
  /// 用**右侧面板**而不是底部弹层：横屏全屏下底部弹层会把画面下半截糊住，
  /// 而切解码正是需要盯着画面看花屏/绿屏有没有消失的操作。
  Future<void> _onDecoderChipTap() async {
    final current = _settingsStore.value;
    final picked = await showDecoderPanel(
      context,
      current: current.player.hwDec.effective,
    );
    if (picked == null || picked == current.player.hwDec.effective) return;

    final next = current.copyWith(
      player: current.player.copyWith(hwDec: picked),
    );
    await _settingsStore.update(next);
    if (_disposed || !mounted) return;
    await _controller.setHwDec(picked);
    _showHud('解码方式：${picked.label}');
  }

  /// 确认已登录：没登录就弹登录面板，登录成功返回 true。
  ///
  /// 未登录时发送弹幕必然被后端 `@SaCheckLogin` 拒绝，与其让用户先
  /// 打完字再看到 401，不如在**点发送的瞬间**就要求登录。
  Future<bool> _ensureLoggedIn() async {
    final auth = AppScope.of(context).auth;
    if (auth.value.isLoggedIn) return true;
    final loggedIn = await showLoginSheet(context);
    if (_disposed || !mounted) return false;
    final ok = loggedIn == true && AppScope.of(context).auth.value.isLoggedIn;
    if (ok) _controller.setHttpHeaders(_api.authHeaders);
    return ok;
  }

  /// 控制栏内嵌输入框的发送路径。
  ///
  /// 返回 true 表示已成功提交（控件据此清空输入框）。
  /// 失败（含未登录后放弃登录）都返回 false，输入内容保留。
  Future<bool> _sendDanmakuFromBar(String text, Color color) async {
    final episodeId = _current.episodeId;
    if (episodeId == null) {
      _showHud('该剧集未匹配弹幕库，无法发送', icon: Icons.info_outline_rounded);
      return false;
    }

    _danmakuFlowActive = true;
    try {
      // 未登录则在此处弹登录面板；登录成功才继续发。
      if (!await _ensureLoggedIn()) return false;
      if (_disposed || !mounted) return false;

      final ok = await _api.sendDanmaku(
        episodeId: episodeId,
        position: _controller.position.value,
        comment: text,
        mode: DanmakuSendMode.scroll.value,
        color: color.toARGB32() & 0xFFFFFF,
        animeId: widget.item.animeId,
        animeTitle: _current.animeTitle,
        videoId: int.tryParse(_current.id),
        episodeTitle: _current.episodeTitle,
      );
      if (ok && mounted) {
        _showHud('弹幕已发送', icon: Icons.check_circle_rounded);
      }
      return ok;
    } on Object catch (error) {
      if (mounted) _onPlayerError('发送失败：$error');
      return false;
    } finally {
      _danmakuFlowActive = false;
      // 流程收尾后再决定是否恢复播放，避免登录期间视频在背后继续放。
      await _resumeAfterDanmakuEdit();
    }
  }

  /// 输入框焦点变化：编辑时暂停并按需恢复，且冻结控制栏自动隐藏。
  Future<void> _onDanmakuEditingChanged(bool editing) async {
    if (_disposed || _editingDanmaku == editing) return;
    _editingDanmaku = editing;

    if (editing) {
      _controlsHideTimer?.cancel();
      // 只暂停「本来在播」的情况，用户手动暂停的不动。
      if (_controller.playing.value) {
        _pausedForDanmakuEdit = true;
        await _controller.pause();
      }
      return;
    }

    // 登录/发送流程借用焦点期间不恢复，等流程结束再说。
    if (_danmakuFlowActive) return;
    await _resumeAfterDanmakuEdit();
  }

  /// 恢复「因编辑弹幕而暂停」的播放。用户自己暂停的不受影响。
  Future<void> _resumeAfterDanmakuEdit() async {
    if (!_pausedForDanmakuEdit) return;
    if (_disposed || !mounted) return;
    // 又回到了编辑态（或还在流程里）：交给下一次收尾处理。
    if (_editingDanmaku || _danmakuFlowActive) return;

    _pausedForDanmakuEdit = false;
    await _controller.play();
    if (mounted) _scheduleControlsHide();
  }

  // ---------------------------------------------------------------------------
  // 进度持久化
  // ---------------------------------------------------------------------------

  void _startProgressSaver() {
    _progressSaveTimer?.cancel();
    _progressSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final second = _controller.position.value.inSeconds;
      if (second == _lastSavedSecond) return;
      _lastSavedSecond = second;
      unawaited(_saveProgress());
    });
  }

  Future<void> _saveProgress({bool force = false}) async {
    if (_disposed) return;
    final position = _controller.position.value;
    final duration = _controller.duration.value;
    if (duration <= Duration.zero) return;

    final mediaId = _mediaId;
    final current = _current;
    final detail = _detail;
    final reporter = AppScope.of(context).progressReporter;
    final offline = _isOffline || _episodesFromCacheOnly;
    final now = DateTime.now().millisecondsSinceEpoch;

    await _progressStore.put(
      PlayProgress(
        mediaId: mediaId,
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAt: now,
      ),
    );
    if (_disposed) return;

    await _reportProgressToServer(
      reporter,
      mediaId: mediaId,
      current: current,
      detail: detail,
      offline: offline,
      position: position,
      duration: duration,
      now: now,
      force: force,
    );
  }

  Future<void> _reportProgressToServer(
    ProgressReporter reporter, {
    required String mediaId,
    required EpisodeItem current,
    required AnimeDetail? detail,
    required bool offline,
    required Duration position,
    required Duration duration,
    required int now,
    required bool force,
  }) async {
    final animeId = widget.item.animeId;
    final ratio = duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    final completed = ratio >= 0.92;
    final episodeNumber = AniLinkApi.episodeNumberFrom(current.episodeTitle);
    final numericAnimeId = animeId;

    await reporter.report(
      PendingProgress(
        videoId: mediaId,
        videoName: current.fileName ?? current.episodeTitle,
        animeId: animeId?.toString(),
        animeTitle: detail?.primaryTitle ?? current.animeTitle,
        episodeId: current.episodeId?.toString(),
        progressSeconds: position.inSeconds,
        durationSeconds: duration.inSeconds,
        isCompleted: completed,
        capturedAt: now,
        bangumiAnimeId: completed ? numericAnimeId : null,
        episodeNumber: completed ? episodeNumber?.toString() : null,
      ),
      offline: offline,
      force: force,
    );
  }

  // ---------------------------------------------------------------------------
  // 生命周期
  // ---------------------------------------------------------------------------

  /// 记录切到后台的时间，用于判断回来时是否值得重连。
  DateTime? _backgroundedAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _backgroundedAt ??= DateTime.now();
      unawaited(_saveProgress(force: true));
      _onBackgrounded(state);
      return;
    }

    if (state != AppLifecycleState.resumed) return;

    // 回到前台：如果后台待了一段时间，mpv 的 HTTP 连接早就断了，
    // 内部缓存的 DNS 也失效，继续读会报 `tcp: cannot resolve host`
    // 或 `Failed to open ...`。此时主动重连一次，比让用户看到
    // 一条报错、再手动暂停/播放要好。
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since == null) return;
    // 连续播放和本地文件无需重开流，避免回到前台时跳回或中断声音。
    if (SystemChannel.isIOS &&
        (_controller.playing.value ||
            !RegExp(r'^https?://').hasMatch(_controller.streamUrl))) {
      return;
    }
    if (DateTime.now().difference(since) < const Duration(seconds: 20)) return;
    if (_controller.isDisposed) return;

    unawaited(_reconnectAfterBackground());
  }

  /// 「播放中返回桌面行为」的执行点。
  ///
  /// 这个设置项（[PlayerSettings.backgroundAction]）以前完全没有读者：
  /// 用户选「暂停」「继续播放」「画中画」，三种行为实际一模一样——
  /// 视频在后台继续跑（mpv 不随 Activity 暂停）。
  ///
  /// 只处理 `paused`：`inactive` 在锁屏、下拉通知栏、权限弹窗时也会来，
  /// 那些场景贸然暂停会显得「一拉通知栏就停」。
  void _onBackgrounded(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) return;
    final player = _settingsStore.value.player;
    if (SystemChannel.isIOS) {
      if (!_iosSession || !player.iosBackgroundPlayback) {
        unawaited(_controller.pause());
      } else if (player.backgroundAction ==
          BackgroundPlaybackAction.pictureInPicture) {
        // 让系统处理自动小窗。用户禁用自动进入或系统拒绝时回退到暂停。
        unawaited(_checkPipAfterTransition());
      }
      return;
    }
    switch (player.backgroundAction) {
      case BackgroundPlaybackAction.pause:
        unawaited(_controller.pause());
      case BackgroundPlaybackAction.keepPlaying:
      case BackgroundPlaybackAction.none:
        // 什么都不做：mpv 的播放线程不受 Activity 生命周期影响。
        break;
      case BackgroundPlaybackAction.pictureInPicture:
        if (player.pictureInPicture) {
          // 真正进小窗由原生 `onUserLeaveHint` 完成（只有「用户主动离开」
          // 才该弹小窗）；这里再兜一次，覆盖从最近任务切走的情形。
          unawaited(SystemChannel.enterPip());
        } else {
          unawaited(_controller.pause());
        }
    }
  }

  Future<void> _checkPipAfterTransition() async {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (_disposed || await SystemChannel.pipActive() == true) return;
    if (!_disposed &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
      await _controller.pause();
    }
  }

  /// 后台回来后的静默重连。
  ///
  /// 保留当前位置重开流，并清掉弹幕游标（重连后位置可能略偏，
  /// 游标按新位置重新对齐，避免一次性喷出几十条旧弹幕）。
  Future<void> _reconnectAfterBackground() async {
    if (!mounted || _disposed) return;
    final wasPlaying = _controller.playing.value;
    final at = _controller.position.value;
    final previousSid = await _controller.currentSubtitleId();
    final previousAid = await _controller.currentAudioId();
    if (!mounted || _disposed) return;

    final ok = await _controller.reconnect(at: at);
    if (!mounted || _disposed) return;
    if (!ok) {
      _showHud('重新连接失败', icon: Icons.wifi_off_rounded);
      return;
    }

    _resetDanmakuForSeek();
    await _reloadSubtitleAfterReconnect(
      previousSid: previousSid,
      previousAid: previousAid,
    );
    if (!mounted || _disposed) return;
    if (!wasPlaying) await _controller.pause();
    _showHud(
      '已重新连接',
      icon: Icons.wifi_protected_setup_rounded,
      duration: const Duration(milliseconds: 900),
    );
  }

  Future<void> _reloadSubtitleAfterReconnect({
    String? previousSid,
    String? previousAid,
  }) async {
    if (previousAid != null && previousAid != 'no') {
      await _controller.selectAudioTrackId(previousAid);
    }

    final id = _selectedServerSubtitleId;
    if (id >= 0) {
      for (final track in _serverSubtitles) {
        if (track.id == id) {
          await _selectServerSubtitle(
            track,
            offsetOverrideMs: (_subtitleOffsetSeconds * 1000).round(),
            announce: false,
          );
          return;
        }
      }
    }

    // 之前选的是内嵌轨/关闭：重连后 mpv 的轨道表已重建，先确认
    // previousSid 仍指向内嵌轨，避免把本地外挂轨当成内嵌轨恢复。
    if (_subtitleExplicitlyOff && previousSid != null) {
      if (previousSid == 'no') {
        await _controller.selectSubtitleTrack(SubtitleTrack.no());
        return;
      }
      final tracks = await _controller.probeSubtitleTracks();
      for (final track in tracks) {
        if (track.id == previousSid && !track.external) {
          await _controller.selectSubtitleTrackId(previousSid);
          await _controller.applySubtitleDelay(-_subtitleOffsetSeconds);
          return;
        }
      }
    }

    final local = _localSubtitlesFor(_mediaId);
    if (local.isNotEmpty) {
      await _attachLocalSubtitles(paths: local);
      return;
    }

    if (previousSid != null && previousSid != 'no') {
      await _controller.selectSubtitleTrackId(previousSid);
      await _controller.applySubtitleDelay(-_subtitleOffsetSeconds);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _tabController
      ..removeListener(_onTabControllerChanged)
      ..dispose();

    _controlsHideTimer?.cancel();
    _progressSaveTimer?.cancel();
    _dispatchTimer?.cancel();
    _subtitleOffsetDebounce?.cancel();
    _danmakuPersistTimer?.cancel();
    _clockTimer?.cancel();
    _controller.position.removeListener(_onPositionTick);
    // 记忆亮度：离开前把用户调出来的值落盘（开关关着时 _persistBrightness
    // 自己会直接返回）。
    unawaited(_persistBrightness());
    // 高刷新率锁定与窗口亮度都是**本窗口**的临时覆盖，退出播放页必须还原，
    // 否则整个 App 会一直被迫跑最高刷新率、原亮度也被改掉。
    unawaited(SystemChannel.setHighRefreshRate(false));
    unawaited(SystemChannel.setBrightness(null));
    unawaited(SystemChannel.setPipArmed(false));
    unawaited(SystemChannel.closePlayback());
    _controller.playing.removeListener(_onPlayingChanged);

    final position = _controller.position.value;
    final duration = _controller.duration.value;
    if (duration > Duration.zero) {
      unawaited(
        _progressStore.put(
          PlayProgress(
            mediaId: _mediaId,
            positionMs: position.inMilliseconds,
            durationMs: duration.inMilliseconds,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
      );
    }

    unawaited(_controller.release());

    _danmakuDraft.dispose();

    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  /// 状态栏/导航栏图标是否该用白色。
  ///
  /// 只有「画面铺满屏幕」时才需要白图标（全屏时上下是黑渐变）；
  /// 其余情况页面底色跟随主题，浅色主题下必须用深色图标。
  bool get _statusBarIconsLight {
    if (_fullscreen) return true;
    return Theme.of(context).brightness == Brightness.dark;
  }

  @override
  Widget build(BuildContext context) {
    // 播放页**跟随全局主题**，不再做局部深色覆盖。
    //
    // 这里原先有一个「播放页始终使用深色主题」的开关 + 一层 `Theme` 覆盖，
    // 结果是：白天（浅色主题）进播放页，右栏、Tab、弹幕输入条全变成黑的，
    // 整个 App 像被挖了一个洞。而且那个开关的值会**持久化**——用户哪怕
    // 把主题切成浅色，播放页依然是夜间，看起来就像「白天模式不生效」。
    //
    // 现在只保留一条规则：画面区是黑的（视频本身需要），其余部分用主题色。
    // 深色模式下播放页自然是深的，浅色模式下自然是浅的。
    //
    // 全屏时拦截返回：只退出全屏，不离开页面。
    final page = PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // didPop == false 说明被 canPop 拦下了，此时退出全屏。
        unawaited(_setFullscreen(false));
      },
      // 状态栏整体按「暗色背景」处理。
      //
      // 播放页的顶部永远是黑的——全屏是黑画面，内嵌是视频上方的黑边，
      // 双栏是画面区的黑底。状态栏夹在中间，如果还跟着页面主题走
      // （浅色模式下是米白 + 深色图标），就会在黑底上切出一条亮带，
      // 这也是为什么系统图标必须固定成白色。
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // 状态栏图标色**跟着页面底色走**。
        //
        // 以前这里写死成「白图标 + 暗色状态栏」：理由是播放页顶部永远是黑。
        // 但白天模式（浅色主题、未强制深色）下播放页顶部其实是页面底色，
        // 白图标压在米白上等于消失。现在只有两种情况要白图标：
        // 全屏（画面铺满、上下是黑渐变）或用户显式开了「播放页始终深色」。
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: _statusBarIconsLight
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: _statusBarIconsLight
              ? Brightness.dark
              : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: _statusBarIconsLight
              ? Brightness.light
              : Brightness.dark,
        ),
        child: Scaffold(
          // 底色跟随主题，而不是写死黑。
          //
          // 播放页里真正必须是黑的只有**画面区**（视频 + 黑边），
          // 那是 `_buildPlayerArea` 自己的 `ColoredBox`。把整个 Scaffold
          // 刷黑会连带顶栏、Tab、右栏一起变黑——浅色主题下就是一块黑板。
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          body: ValueListenableBuilder<AppSettings>(
            valueListenable: _settingsStore,
            builder: (context, settings, _) {
              if (_fullscreen) {
                return _buildPlayerArea(
                  settings,
                  layout: PlayerLayout.fullscreen,
                );
              }

              // ---- 平板双栏 ----
              //
              // 840dp 起：左边画面（居中保持 16:9），右边分集/评论/详情。
              //
              // 为什么不是「画面铺满、Tab 抽屉化」：平板横屏下 16:9 画面
              // 本身就能占满高度，横向还剩 1/3 的空白。把 Tab 放进去
              // 是**白拿**一屏信息——用户可以边看边挑下一集，
              // 不用退出播放页再进详情页。
              if (windowSizeOf(context).useTwoPane) {
                return SafeArea(
                  bottom: false,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: ColoredBox(
                          color: Colors.black,
                          child: Column(
                            children: [
                              Expanded(
                                // 显式算 16:9 尺寸，而不是靠 `AspectRatio`
                                // 在 Center 里自己推。
                                //
                                // `AspectRatio` 在**宽松约束**下会优先用
                                // maxWidth 反推高度，但一旦外层把高度也
                                // 收紧（这里的 Expanded + Column），它可能
                                // 直接接受父级尺寸，于是画面区变成整个
                                // 左栏（1150×1290），视频在里面被 `cover`
                                // 裁成放大的中间一块。
                                // 手动算「宽高都塞得下的最大 16:9」最稳。
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    var width = constraints.maxWidth;
                                    var height = width / _inlineAspectRatio;
                                    if (height > constraints.maxHeight) {
                                      height = constraints.maxHeight;
                                      width = height * _inlineAspectRatio;
                                    }
                                    return Center(
                                      child: SizedBox(
                                        width: width,
                                        height: height,
                                        child: _buildPlayerArea(
                                          settings,
                                          layout: PlayerLayout.inline,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // 弹幕输入条贴着画面下沿：它是「对着画面说话」，
                              // 离画面越近越直觉，不该挪到右栏去。
                              //
                              // `onVideo: true`：它坐在**纯黑**的左栏里（播放器
                              // 上方/下方的黑底），不是页面底色，所以文字要用
                              // 白色系——用主题色的话浅色主题下会变成黑字黑底。
                              _buildInlineDanmakuInput(onVideo: true),
                            ],
                          ),
                        ),
                      ),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: Theme.of(context).dividerColor,
                      ),
                      SizedBox(
                        // 右栏宽度：屏宽的 32%，钳在 340~460dp。
                        // 再窄选集卡片会挤成两列，再宽画面就吃亏了。
                        width: (MediaQuery.sizeOf(context).width * 0.32).clamp(
                          340.0,
                          460.0,
                        ),
                        // 右栏自己铺 surface 色：左栏是纯黑（画面需要），
                        // 不铺的话右栏会继承 Scaffold 的底色，与内容区之间
                        // 少一层明确的「面板」边界。
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.surface,
                          child: _buildTabArea(settings),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    // 保持结构稳定：`AspectRatio` 在有高度约束时会自己按比例
                    // 收缩，所以键盘顶上来不需要换控件、也不会溢出；
                    // 换控件会让下面的输入条被重建，正在打的弹幕会丢。
                    AspectRatio(
                      aspectRatio: _inlineAspectRatio,
                      child: _buildPlayerArea(
                        settings,
                        layout: PlayerLayout.inline,
                      ),
                    ),
                    // 播放器以下的部分铺 surface 色：上面那块是纯黑画面区，
                    // 下半个屏幕必须明确切换到「页面」语义（弹幕输入条 + Tab），
                    // 否则深浅两种主题下都会糊成一片。
                    Expanded(
                      child: ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                        child: Column(
                          children: [
                            // 发弹幕入口紧贴播放器下沿、Tab 栏上方。
                            _buildInlineDanmakuInput(),
                            Expanded(child: _buildTabArea(settings)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );

    return page;
  }

  /// 播放器区域：视频 + 弹幕 + 手势 + HUD + 控制层 + 诊断面板。
  Widget _buildPlayerArea(
    AppSettings settings, {
    required PlayerLayout layout,
  }) {
    final fullscreen = layout == PlayerLayout.fullscreen;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: _buildVideo()),
          Positioned.fill(child: _buildDanmaku(settings)),
          Positioned.fill(child: _buildGestureLayer()),
          Positioned.fill(
            child: _buildControls(settings, fullscreen: fullscreen),
          ),
          // 跳过片头 / 下一集：这两颗胶囊必须**可点**（不是 HUD 那种
          // 纯提示），所以放在控制层之后、HUD 之前，且不吃手势层的事件。
          Positioned.fill(child: _buildPlaybackChips()),
          // HUD 必须排在控制层**之后**（z 轴更靠上）。
          //
          // 之前的顺序是 HUD 在前、控制层在后，于是暂停时弹出的
          // 「已暂停」提示会被底部控制栏压住——底部栏本身有渐变遮罩，
          // 提示正好落在它下面，看起来就像被裁掉了一半。
          // 提示是用户操作的即时反馈，层级必须高于所有常驻控件。
          Positioned.fill(
            child: IgnorePointer(
              child: PlayerHud(
                key: _hudStateKey,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          if (_switchingEpisode)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x66000000),
                child: Center(
                  child: SizedBox(
                    width: 30,
                    height: 30,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              ),
            ),
          if (_initError != null)
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xB3000000),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.white,
                          size: 36,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '播放器初始化失败',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _initError!,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => unawaited(_retryInitialize()),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (_showStats)
            Positioned(
              top: MediaQuery.of(context).padding.top + 56,
              left: 12,
              right: 12,
              child: Align(
                alignment: Alignment.topRight,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (MediaQuery.of(context).size.width - 24).clamp(
                      0.0,
                      320.0,
                    ),
                  ),
                  child: StatsPanel(
                    stats: _controller.stats,
                    danmakuCount: _danmakuItems.length,
                    danmakuCursor: _dispatcher.cursor,
                    onRefresh: () => unawaited(_controller.refreshStats()),
                    onClose: () => setState(() => _showStats = false),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVideo() {
    // 渲染控制器在原生侧就绪前为 null：此时先画占位，
    // 避免 Video 组件因空控制器抛 LateInitializationError。
    return ValueListenableBuilder<VideoController?>(
      valueListenable: _controller.videoControllerNotifier,
      builder: (context, videoController, _) {
        if (videoController == null) {
          return const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
          );
        }
        return Video(
          controller: videoController,
          controls: NoVideoControls,
          // iOS 由页面统一决定暂停、继续或画中画。
          pauseUponEnteringBackgroundMode: !SystemChannel.isIOS,
          fit: _controller.fit.fit,
          fill: Colors.black,
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            style: TextStyle(
              fontSize: 22,
              height: 1.35,
              color: Colors.white,
              backgroundColor: Color(0x99000000),
              fontWeight: FontWeight.w600,
            ),
            padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
          ),
        );
      },
    );
  }

  /// 弹幕层。
  ///
  /// 与 参考播放器 一致：弹幕宿主铺满**整个播放器区域**，
  /// 因此宽画幅视频在竖屏下的上下黑边里也会出现弹幕。
  /// 若用户想要「只在画面内」，可在弹幕微调页关掉「铺满整个播放区域」。
  Widget _buildDanmaku(AppSettings settings) {
    if (!settings.danmaku.enabled) return const SizedBox.shrink();

    final danmaku = DanmakuScreen<void>(
      createdController: (controller) {
        if (_disposed) return;
        _danmaku = controller;
        controller.updateOption(settings.danmaku.toOption());
        _dispatcher.seekTo(_controller.position.value.inMilliseconds);
        if (_controller.playing.value) _startDispatcher();
      },
      option: settings.danmaku.toOption(),
    );

    if (settings.danmaku.showInFullArea) {
      // 铺满播放器区域：黑边也弹幕。
      return ClipRect(child: IgnorePointer(child: danmaku));
    }

    // 仅画面内：按视频宽高比约束弹幕层。
    return ValueListenableBuilder<double?>(
      valueListenable: _controller.videoAspect,
      builder: (context, aspect, _) {
        if (aspect == null) return const SizedBox.shrink();
        return Center(
          child: AspectRatio(
            aspectRatio: aspect,
            child: ClipRect(child: IgnorePointer(child: danmaku)),
          ),
        );
      },
    );
  }

  Widget _buildGestureLayer() {
    return PlayerGestureLayer(
      settings: _settingsStore.value.player,
      position: _controller.position.value,
      duration: _controller.duration.value,
      onGesture: (event) => unawaited(_onGesture(event)),
      onSeekPreview: (target) => _showHud(
        _formatDuration(target),
        icon: Icons.fast_forward_rounded,
        duration: const Duration(milliseconds: 500),
      ),
      onSeekCommit: (target) => unawaited(_onSeek(target)),
      onVerticalStart: _onVerticalStart,
      onVerticalUpdate: _onVerticalUpdate,
      onVerticalEnd: _onVerticalEnd,
      onSpeedAdjust: _onLongPressSpeedAdjust,
      child: const SizedBox.expand(),
    );
  }

  /// 手势调亮度/音量的起始值。
  ///
  /// 亮度从 [_gestureBrightness] 起算（首次为 0.5，之后保留上次值）；
  /// 音量从**当前系统媒体音量**起算，这样手势是「在现有基础上加减」
  /// 而不是每次把音量重置到某个固定值。
  double _gestureBrightness = 0.5;
  double _gestureVolumeStart = 1.0;

  void _onVerticalStart(bool isLeft) {
    if (isLeft) {
      _gestureBrightness = _brightnessValue;
    } else if (SystemChannel.isIOS) {
      _gestureVolumeStart = _controller.volume / 100;
    } else {
      // 起算值必须是系统音量：以前从 `_controller.volume`（mpv 的内部
      // 增益，固定 100）起算，每一下拖动都会把音量拽到 100% 再往下减，
      // 手感完全不对。
      unawaited(_primeSystemVolume());
    }
  }

  /// 长按中上下滑动调倍速（`longPressSwipeToAdjustSpeed`）。
  ///
  /// [fraction] 是**相对长按起点**的归一化位移（整屏高度 = 1.0），
  /// 倍率跨度给 4.0x：从长按倍率（默认 3.0x）往下滑到最低 0.25x，
  /// 往上滑到 8x，一屏内就能覆盖全部常用区间。
  void _onLongPressSpeedAdjust(double fraction) {
    final base = _longPressBaseRate ?? _controller.rate;
    final next = (base + fraction * 4.0).clamp(0.25, 8.0);
    if ((next - _controller.rate).abs() < 0.01) return;
    unawaited(_controller.setRate(next));
    _hudStateKey.currentState?.showPersistent(
      '${next.toStringAsFixed(2)}x',
      icon: Icons.speed_rounded,
    );
  }

  Future<void> _primeSystemVolume() async {
    final current = await SystemChannel.systemVolume();
    if (current != null) _gestureVolumeStart = current;
  }

  void _onVerticalUpdate(bool isLeft, double deltaFraction) {
    // 诊断：手势调到什么值只有 HUD 一闪而过，出问题时无从回溯。
    // 这行日志在 logcat 里可 grep `gesture-vertical` 确认链路。
    debugPrint(
      'gesture-vertical ${isLeft ? 'brightness' : 'volume'} '
      'delta=${deltaFraction.toStringAsFixed(3)}',
    );
    if (isLeft) {
      final next = (_gestureBrightness + deltaFraction).clamp(0.05, 1.0);
      _gestureBrightness = next;
      _brightnessValue = next;
      _brightnessAdjusted = true;
      // 立即应用：亮度是硬件层属性，不需要等松手。
      unawaited(SystemChannel.setBrightness(next));
      _showHud(
        '亮度 ${(next * 100).round()}%',
        icon: Icons.brightness_6_rounded,
        duration: const Duration(milliseconds: 1600),
      );
      return;
    }

    final next = (_gestureVolumeStart + deltaFraction).clamp(0.0, 1.0);
    _gestureVolumeStart = next;
    // iOS 手势只改变播放器音量，系统音量由设备按键控制。
    if (SystemChannel.isIOS) {
      unawaited(_controller.setVolume(next * 100));
    } else {
      // 调整的是**系统媒体音量**（STREAM_MUSIC）。
      // mpv 的 `volume` 只是应用内增益，改它不会动系统音量档位——
      // 用户拖完手柄，音量键档位、其他 App 的提示音、蓝牙绝对音量
      // 全都还是旧值，这就是「音量手势好像没调系统」的根因。
      unawaited(SystemChannel.setSystemVolume(next));
    }
    _showHud(
      next <= 0
          ? '静音'
          : '${SystemChannel.isIOS ? "播放音量" : "音量"} ${(next * 100).round()}%',
      icon: next <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      duration: const Duration(milliseconds: 1600),
    );
  }

  void _onVerticalEnd() {
    // 亮度只是本窗口的临时覆盖值，离开播放页时会在 dispose 里还原系统亮度；
    // 但「记忆亮度」打开时要把这次的值落盘，下次进播放页再恢复。
    unawaited(_persistBrightness());
  }

  /// 当前窗口亮度（0..1），供手势起算。
  double _brightnessValue = 0.5;

  // ---------------------------------------------------------------------------
  // 控制栏状态区：系统时间 / 剩余电量 / 缓冲速度
  // ---------------------------------------------------------------------------
  //
  // 这三项在设置页里一直存在（`showSystemTime` / `showBattery` /
  // `showBufferSpeed`），但**没有任何代码读过它们**：开关翻来翻去，控制栏
  // 永远只有解码胶囊。这里把它们真正接上。
  //
  // 数据来源各不相同：
  // * 系统时间 —— Flutter 自己就有，但要**定时刷新**，否则打开播放页那一刻
  //   的时间会一直挂到退出；
  // * 电量 —— 只能走原生（`BatteryManager` 的粘性广播），见 [SystemChannel.battery]；
  // * 缓冲速度 —— mpv 的 `cache-speed`，已经随 [PlaybackStats] 每 2 秒采一次。
  Timer? _clockTimer;
  String _clockText = '';
  ({int level, bool charging})? _battery;

  void _startStatusClock() {
    _clockTimer?.cancel();
    // 20 秒：分钟级信息，20 秒的误差最多让「分钟」晚跳 20 秒，
    // 但省掉了每秒一次 setState 带来的整棵树重建。
    _clockTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(_refreshStatusChips()),
    );
    unawaited(_refreshStatusChips());
  }

  Future<void> _refreshStatusChips() async {
    if (_disposed || !mounted) return;
    final player = _settingsStore.value.player;
    var clock = '';
    if (player.showSystemTime) {
      final now = TimeOfDay.now();
      clock =
          '${now.hour.toString().padLeft(2, '0')}:'
          '${now.minute.toString().padLeft(2, '0')}';
    }
    final battery = player.showBattery ? await SystemChannel.battery() : null;
    if (_disposed || !mounted) return;
    if (clock == _clockText &&
        battery?.level == _battery?.level &&
        battery?.charging == _battery?.charging) {
      return;
    }
    setState(() {
      _clockText = clock;
      _battery = battery;
    });
  }

  /// 控制栏右侧的状态小字（时间 / 电量 / 缓冲速度）。
  ///
  /// 全空时返回 `SizedBox.shrink()`，不占位——否则顶栏会凭空多出一段间距。
  Widget _statusCluster(PlayerSettings player) {
    final chips = <Widget>[];
    if (player.showBufferSpeed) {
      chips.add(
        ValueListenableBuilder(
          valueListenable: _controller.stats,
          builder: (context, stats, _) {
            final speed = stats.cacheSpeedBps;
            if (speed == null || speed <= 0) return const SizedBox.shrink();
            return _statusText(_formatSpeed(speed));
          },
        ),
      );
    }
    if (player.showSystemTime && _clockText.isNotEmpty) {
      chips.add(_statusText(_clockText));
    }
    final battery = _battery;
    if (player.showBattery && battery != null) {
      final low = battery.level <= 15;
      const white = Colors.white;
      final color = low ? const Color(0xFFFF8A80) : white;
      chips.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              battery.charging
                  ? Icons.battery_charging_full_rounded
                  : low
                  ? Icons.battery_alert_rounded
                  : Icons.battery_full_rounded,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 2),
            Text(
              '${battery.level}%',
              style: TextStyle(
                fontSize: 11,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          chips[i],
        ],
      ],
    );
  }

  Widget _statusText(String text) {
    // 顶栏永远是「压在暗色渐变/黑画面上的白色字」：这里不能跟随主题
    // 文字色，否则浅色主题下是黑字压黑底，等于消失。
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: Colors.white,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }

  /// 缓冲速度的可读写法：`1.2 MB/s` / `860 KB/s`。
  static String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond >= 1024 * 1024) {
      return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bytesPerSecond >= 1024) {
      return '${(bytesPerSecond / 1024).round()} KB/s';
    }
    return '${bytesPerSecond.round()} B/s';
  }

  // ---------------------------------------------------------------------------
  // 跳过片头 / 下一集
  // ---------------------------------------------------------------------------

  /// 片头按钮是否可见；[autoSkipIntro] 打开时只跳一次。
  bool _showIntroButton = false;
  bool _introSkipped = false;

  /// 临近结束时的「下一集」胶囊；[autoNextCancelled] 由用户点「取消」置位。
  bool _showNextEpisode = false;
  bool _autoNextFired = false;
  bool _autoNextCancelled = false;

  /// 播放位置心跳：片头/片尾这两块 UI 都只依赖「当前位置」，
  /// 用位置变化驱动比挂定时器更准（暂停时也不会继续倒数）。
  ///
  /// 只在**可见性真的翻转**时 setState，否则这里每秒会触发 4~5 次整页重建。
  void _onPositionTick() {
    if (_disposed || !mounted) return;
    _publishPlayback();
    final player = _settingsStore.value.player;
    final position = _controller.position.value;
    final duration = _controller.duration.value;

    var introButton = false;
    final intro = Duration(seconds: player.clientSkipIntroSeconds);
    if (!_introSkipped && intro > Duration.zero && position < intro) {
      if (player.autoSkipIntro) {
        _introSkipped = true;
        unawaited(_onSeek(intro));
        _showHud('已跳过片头', icon: Icons.skip_next_rounded);
        return;
      }
      introButton = player.showSkipIntroButton;
    } else if (position >= intro) {
      _introSkipped = true;
    }

    var nextEpisode = false;
    final window = Duration(seconds: player.showNextEpisodeSeconds);
    if (duration > Duration.zero && window > Duration.zero) {
      final remaining = duration - position;
      nextEpisode = remaining <= window && !_autoNextCancelled;
      if (remaining <= const Duration(milliseconds: 200) &&
          !_autoNextFired &&
          !_autoNextCancelled) {
        _autoNextFired = true;
        nextEpisode = false;
        unawaited(_playNextEpisode());
      }
    }

    final remaining = duration > Duration.zero
        ? duration - position
        : Duration.zero;
    final remainingSeconds = nextEpisode ? remaining.inSeconds : null;
    final remainingChanged =
        remainingSeconds != null &&
        remainingSeconds != _lastNextRemainingSeconds;
    _lastNextRemainingSeconds = remainingSeconds;

    if (introButton != _showIntroButton ||
        nextEpisode != _showNextEpisode ||
        remainingChanged) {
      setState(() {
        _showIntroButton = introButton;
        _showNextEpisode = nextEpisode;
      });
    }
  }

  /// 片头/片尾两颗胶囊（压在画面下沿上方，与控制栏同一层语义）。
  Widget _buildPlaybackChips() {
    if (!_showIntroButton && !_showNextEpisode) {
      return const SizedBox.shrink();
    }
    final duration = _controller.duration.value;
    final position = _controller.position.value;
    final remainingSeconds = (duration - position).inSeconds.clamp(0, 9999);
    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 16, bottom: 78),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (_showNextEpisode)
              _playbackChip(
                label: '下一集 · $remainingSeconds 秒',
                icon: Icons.skip_next_rounded,
                onTap: () => unawaited(_playNextEpisode()),
                onCancel: () {
                  setState(() {
                    _autoNextCancelled = true;
                    _showNextEpisode = false;
                  });
                },
              ),
            if (_showIntroButton) ...[
              const SizedBox(height: 8),
              _playbackChip(
                label: '跳过片头',
                icon: Icons.fast_forward_rounded,
                onTap: () {
                  setState(() => _showIntroButton = false);
                  unawaited(
                    _onSeek(
                      Duration(
                        seconds:
                            _settingsStore.value.player.clientSkipIntroSeconds,
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _playbackChip({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    VoidCallback? onCancel,
  }) {
    return Material(
      color: Colors.black.withValues(alpha: 0.72),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 8, onCancel == null ? 12 : 4, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              if (onCancel != null)
                IconButton(
                  onPressed: onCancel,
                  icon: const Icon(Icons.close_rounded, size: 15),
                  color: Colors.white70,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: '取消自动播放',
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 章节
  // ---------------------------------------------------------------------------

  /// 本章节的章节表（来自 mpv `chapter-list`；空 = 这条片子没有章节）。
  List<MpvChapter> _chapters = const [];

  Future<void> _loadChapters() async {
    final mediaId = _mediaId;
    final chapters = await _controller.chapterList();
    if (_disposed || !mounted || mediaId != _mediaId) return;
    setState(() => _chapters = chapters);
  }

  /// 章节按钮（没有章节 / 设置关着时返回空列表）。
  ///
  /// 返回列表而不是 `Widget?`：两个底部栏都是 `Row` 的子项列表，
  /// 直接展开最省事，也不用在调用处写条件分支。
  List<Widget> _chapterButtons() {
    if (_chapters.isEmpty) return const [];
    if (!_settingsStore.value.player.showChapterButton) return const [];
    return [
      _compactIconButton(
        icon: Icons.bookmarks_outlined,
        tooltip: '章节（${_chapters.length}）',
        size: 19,
        onTap: () => unawaited(_openChapterSheet()),
      ),
    ];
  }

  Future<void> _openChapterSheet() async {
    if (_chapters.isEmpty) return;
    final picked = await showAppSheet<int>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var i = 0; i < _chapters.length; i++)
              ListTile(
                leading: const Icon(Icons.bookmark_border_rounded, size: 20),
                title: Text(_chapters[i].displayLabel),
                trailing: Text(_formatDuration(_chapters[i].time)),
                onTap: () => Navigator.of(sheetContext).pop(i),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || _disposed) return;
    await _onSeek(_chapters[picked].time);
  }

  // ---------------------------------------------------------------------------
  // 播放页的系统级偏好：默认横屏 / 高刷新率 / 记忆亮度 / 后台行为
  // ---------------------------------------------------------------------------

  /// 应用「只在播放页生效」的那几项设置。
  ///
  /// 每一项以前都只是设置页里的一个开关，没有任何执行点：
  /// * [PlayerSettings.defaultLandscape] → 进入播放页直接全屏横屏；
  /// * [PlayerSettings.forceHighRefreshRate] → 锁定本窗口最高刷新率；
  /// * [PlayerSettings.rememberBrightness] → 恢复上次手势调出来的亮度；
  /// * [PlayerSettings.backgroundAction] + [PlayerSettings.pictureInPicture]
  ///   → 返回桌面时暂停 / 继续 / 进小窗。
  Future<void> _applySystemPreferences() async {
    if (_disposed) return;
    final player = _settingsStore.value.player;
    final isCompactWindow = windowSizeOf(context).isCompact;

    if (player.forceHighRefreshRate) {
      final hz = await SystemChannel.setHighRefreshRate(true);
      if (hz > 0) DiagLog.add('player', '刷新率锁定到 ${hz.toStringAsFixed(0)}Hz');
    }

    if (SystemChannel.isIOS) {
      final brightness = await SystemChannel.brightness();
      if (_disposed) return;
      if (brightness != null && !_brightnessAdjusted) {
        _brightnessValue = brightness;
      }
    }
    if (player.rememberBrightness) {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_brightnessKey);
      if (_disposed) return;
      if (saved != null && !_brightnessAdjusted) {
        _brightnessValue = saved.clamp(0.05, 1.0);
        _gestureBrightness = _brightnessValue;
        await SystemChannel.setBrightness(_brightnessValue);
      }
    }

    if (player.pictureInPicture &&
        player.backgroundAction == BackgroundPlaybackAction.pictureInPicture) {
      final supported = await SystemChannel.isPipSupported();
      if (_disposed) return;
      if (supported && (!SystemChannel.isIOS || _iosSession)) {
        await SystemChannel.setPipArmed(true);
        if (_disposed) return;
        if (SystemChannel.isIOS) setState(() => _iosPip = true);
      }
    }

    // 默认横屏只适用于手机：平板要保持双栏/横竖屏自由，桌面不能一进
    // 播放页就丢掉右侧选集。
    final isPhone =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) &&
        isCompactWindow;
    if (player.defaultLandscape && !_fullscreen && isPhone) {
      await _setFullscreen(true);
    }
  }

  static const String _brightnessKey = 'player_last_brightness';

  SharedPreferences? _prefs;

  Future<void> _persistBrightness() async {
    if (!_brightnessAdjusted) return;
    if (!_settingsStore.value.player.rememberBrightness) return;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.setDouble(_brightnessKey, _brightnessValue);
  }

  Widget _buildControls(AppSettings settings, {required bool fullscreen}) {
    final visible = _controlsVisible;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: fullscreen
            ? _buildFullscreenControls(settings)
            : _buildInlineControls(settings),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 竖屏（小窗）控制层：极简
  // ---------------------------------------------------------------------------

  Widget _buildInlineControls(AppSettings settings) {
    return Column(
      children: [
        _buildInlineTopBar(settings.player),
        const Spacer(),
        _buildInlineBottomBar(settings),
      ],
    );
  }

  Widget _pipButton() => IconButton(
    tooltip: '进入画中画',
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 21),
    onPressed: () async {
      if (!await SystemChannel.enterPip() && !_disposed) {
        _showHud('画中画暂不可用', icon: Icons.info_outline_rounded);
      }
    },
  );

  Widget _buildInlineTopBar(PlayerSettings player) {
    return Container(
      padding: const EdgeInsets.only(left: 4, right: 8, top: 2, bottom: 14),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 22),
            visualDensity: VisualDensity.compact,
            tooltip: '返回',
          ),
          Expanded(
            // 标题本身就是「进完整详情」的入口：播放中想看全部分集/评论区，
            // 视线最先落在这里，比在别处塞一个「查看完整详情」按钮更直觉。
            child: _detailTitleButton(
              label: _titleLine(),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          // 系统时间 / 电量 / 缓冲速度：设置项关着时这里是零宽度。
          if (_iosPip) _pipButton(),
          _statusCluster(player),
          _statusDot(),
        ],
      ),
    );
  }

  String _titleLine() {
    final anime = _current.animeTitle ?? widget.item.animeTitle;
    final label = _episodeShortLabel();
    return anime == null || anime.isEmpty ? label : '$anime · $label';
  }

  /// 可点的标题（进完整番剧详情）。
  ///
  /// ## 视觉引导
  ///
  /// 一个纯文字标题没人会去点，所以三件事一起做：
  /// * 文字右侧挂一个 `chevron_right`——「这里还有下一页」的通用符号；
  /// * 按下时有水波纹（`InkWell`），手指一碰就知道是控件；
  /// * `Tooltip`/无障碍语义写明「查看完整详情」。
  ///
  /// 没有关联番剧（纯本地文件）时退化成不可点的纯文字——
  /// 点了弹一句「无法打开详情」比没有这个入口更糟。
  Widget _detailTitleButton({
    required String label,
    String? subtitle,
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w600,
  }) {
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: fontWeight,
            color: Colors.white,
          ),
        ),
        if (subtitle != null && subtitle.isNotEmpty) ...[
          const SizedBox(height: 1),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.62),
            ),
          ),
        ],
      ],
    );

    if (widget.item.animeId == null && _detail == null) return column;

    return Tooltip(
      message: '查看完整详情',
      child: InkWell(
        onTap: () => unawaited(_openDetailPage()),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 3, 2, 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: column),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 17,
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusDot() {
    return ValueListenableBuilder(
      valueListenable: _controller.stats,
      builder: (context, stats, _) {
        final hardware = stats.isHardwareDecoding;
        final color = hardware
            ? const Color(0xFF7FE3C4)
            : const Color(0xFFFFB86B);
        return Tooltip(
          message: hardware ? '硬件解码' : '软件解码',
          child: Icon(
            hardware ? Icons.bolt_rounded : Icons.memory_rounded,
            size: 15,
            color: color,
          ),
        );
      },
    );
  }

  /// 小窗底部栏：进度 + 播放/暂停 + 下一集 + 弹幕开关 + 全屏。
  ///
  /// 遮罩控件（进度条、按钮）**不在视频画面上悬浮叠加**，
  /// 而是紧贴画面下沿排布，避免压住画面与弹幕。
  Widget _buildInlineBottomBar(AppSettings settings) {
    return Container(
      padding: const EdgeInsets.only(left: 8, right: 4, bottom: 2, top: 16),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<Duration>(
            valueListenable: _controller.position,
            builder: (context, position, _) {
              return ValueListenableBuilder<Duration>(
                valueListenable: _controller.duration,
                builder: (context, duration, _) {
                  return ValueListenableBuilder<Duration>(
                    valueListenable: _controller.buffered,
                    builder: (context, buffered, _) {
                      return PlayerSeekBar(
                        position: position,
                        duration: duration,
                        buffered: buffered,
                        density: _density,
                        barHeight: 28,
                        onSeek: (target) => unawaited(_onSeek(target)),
                        onSeekStart: () => _controlsHideTimer?.cancel(),
                        onSeekEnd: _scheduleControlsHide,
                      );
                    },
                  );
                },
              );
            },
          ),
          Row(
            children: [
              // 播放 / 暂停
              ValueListenableBuilder(
                valueListenable: _controller.playing,
                builder: (context, playing, _) {
                  return _compactIconButton(
                    icon: playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    tooltip: playing ? '暂停' : '播放',
                    size: 26,
                    onTap: () => unawaited(_controller.playOrPause()),
                  );
                },
              ),
              // 下一集（小窗也保留，方便连着看）
              _compactIconButton(
                icon: Icons.skip_next_rounded,
                tooltip: '下一集',
                size: 23,
                onTap: () => unawaited(_playNextEpisode()),
              ),
              const SizedBox(width: 4),
              ValueListenableBuilder<Duration>(
                valueListenable: _controller.position,
                builder: (context, position, _) {
                  return ValueListenableBuilder<Duration>(
                    valueListenable: _controller.duration,
                    builder: (context, duration, _) {
                      return Text(
                        '${_formatDuration(position)} / '
                        '${_formatDuration(duration)}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.85),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      );
                    },
                  );
                },
              ),
              const Spacer(),
              if (_danmakuLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6),
                  ),
                ),
              // 字幕与音轨入口（第 6 项）：切字幕要看画面确认，
              // 小窗同样需要——之前只有全屏栏有这个按钮，
              // 竖屏小窗下用户找不到字幕切换入口。
              ..._chapterButtons(),
              _compactIconButton(
                icon: Icons.closed_caption_rounded,
                tooltip: '字幕与音轨',
                size: 19,
                onTap: () => unawaited(_openTrackPanel()),
              ),
              // 弹幕独立入口（第 7 项）：点图标看/改弹幕设置，
              // 长按则是快捷开关，两个动作不互相抢占。
              _compactIconButton(
                icon: settings.danmaku.enabled
                    ? Icons.subtitles_rounded
                    : Icons.subtitles_off_rounded,
                tooltip: '弹幕设置',
                size: 19,
                color: settings.danmaku.enabled ? null : Colors.white54,
                onTap: () => unawaited(_openDanmakuSettings()),
              ),
              _compactIconButton(
                icon: Icons.tune_rounded,
                tooltip: '播放器设置',
                size: 19,
                onTap: () => unawaited(_openPlayerSettingsDrawer()),
              ),
              _compactIconButton(
                icon: Icons.fullscreen_rounded,
                tooltip: '全屏',
                size: 20,
                onTap: () => unawaited(_setFullscreen(true)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 全屏控制层
  // ---------------------------------------------------------------------------

  Widget _buildFullscreenControls(AppSettings settings) {
    // 输入弹幕时把顶栏与中央按钮 offstage 掉：键盘会占掉半个横屏高度，
    // 这两个区域此时既够不着也没意义，留着只会挤到溢出。
    //
    // 注意这里**不能**改结构（比如整体换成 `Align`）：一旦
    // `_buildFullscreenBottomBar` 在树里的位置变了，它内部的
    // `DanmakuInputBar` 元素就会被销毁重建，用户正在打的字会丢。
    // Offstage 只切换可见性，元素保留，输入内容与焦点都在。
    return Column(
      children: [
        Offstage(offstage: _editingDanmaku, child: _buildFullscreenTopBar()),
        const Spacer(),
        Offstage(
          offstage: _editingDanmaku,
          child: _buildCenterControls(settings),
        ),
        const Spacer(),
        _buildFullscreenBottomBar(settings),
      ],
    );
  }

  Widget _buildFullscreenTopBar() {
    final insets = MediaQuery.of(context).padding;
    final safeTop = insets.top > 0 ? insets.top : 8.0;

    return Container(
      padding: EdgeInsets.only(
        top: safeTop + 6,
        left: insets.left + 6,
        right: insets.right + 6,
        bottom: 10,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            // 全屏下返回 = 退出全屏（由 PopScope + 这个按钮共同保证）。
            onPressed: () => unawaited(_setFullscreen(false)),
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: '退出全屏',
          ),
          Expanded(
            // 全屏顶栏同样：标题 + 集名整块可点，进完整详情。
            child: _detailTitleButton(
              label: _current.animeTitle ?? widget.item.name,
              subtitle: _current.episodeTitle,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          // 系统时间 / 电量 / 缓冲速度。
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _statusCluster(_settingsStore.value.player),
          ),
          if (_iosPip) _pipButton(),
          _fullscreenStatusChip(),
        ],
      ),
    );
  }

  /// 右上角的解码状态胶囊。
  ///
  /// 第 7 项要求「软硬解图标可用于设置」：它原本只是个只读标识，
  /// 现在**点击即切解码方式**、长按打开完整诊断面板。理由是用户的
  /// 视线本来就落在这里——看到「硬解」想换软解，不必再去设置里翻。
  Widget _fullscreenStatusChip() {
    return ValueListenableBuilder(
      valueListenable: _controller.stats,
      builder: (context, stats, _) {
        final hardware = stats.isHardwareDecoding;
        final color = hardware
            ? const Color(0xFF7FE3C4)
            : const Color(0xFFFFB86B);
        return Tooltip(
          message: '点击切换解码方式 · 长按查看诊断',
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => unawaited(_onDecoderChipTap()),
            onLongPress: () => setState(() => _showStats = !_showStats),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hardware ? Icons.bolt_rounded : Icons.memory_rounded,
                    size: 13,
                    color: color,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    hardware ? '硬解' : '软解',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 14,
                    color: color.withValues(alpha: 0.8),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCenterControls(AppSettings settings) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _roundButton(
          icon: Icons.replay_10_rounded,
          size: 52,
          onTap: () async {
            await _controller.seekBy(const Duration(seconds: -10));
            _resetDanmakuForSeek();
          },
        ),
        const SizedBox(width: 24),
        ValueListenableBuilder(
          valueListenable: _controller.buffering,
          builder: (context, buffering, _) {
            if (buffering) {
              return const SizedBox(
                width: 64,
                height: 64,
                child: Center(
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              );
            }
            return ValueListenableBuilder(
              valueListenable: _controller.playing,
              builder: (context, playing, _) {
                return _roundButton(
                  icon: playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: 64,
                  filled: true,
                  onTap: () => unawaited(_controller.playOrPause()),
                );
              },
            );
          },
        ),
        const SizedBox(width: 24),
        _roundButton(
          icon: Icons.forward_10_rounded,
          size: 52,
          onTap: () async {
            await _controller.seekBy(const Duration(seconds: 10));
            _resetDanmakuForSeek();
          },
        ),
      ],
    );
  }

  Widget _roundButton({
    required IconData icon,
    required double size,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: filled
          ? theme.colorScheme.primary
          : Colors.black.withValues(alpha: 0.38),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: size * 0.52,
            color: filled ? theme.colorScheme.onPrimary : Colors.white,
          ),
        ),
      ),
    );
  }

  /// 全屏底部栏。
  ///
  /// 排布对齐 参考播放器 的 `PlayerControllerBar`：
  /// * 上一行：进度时间 + 进度条；
  /// * 下一行：`startActions`（播放/暂停、下一集）｜中间槽位（弹幕输入框）
  ///   ｜`endActions`（弹幕开关、设置、诊断、退出全屏）。
  ///
  /// 旧版本把暂停/下一集都塞在右侧，左下角只剩一个时间文本，
  /// 于是「左下有进度、右下有下一集」——按钮语义和位置完全对不上。
  Widget _buildFullscreenBottomBar(AppSettings settings) {
    final insets = MediaQuery.of(context).padding;
    return Container(
      padding: EdgeInsets.only(
        left: insets.left + 12,
        right: insets.right + 12,
        bottom: (insets.bottom > 0 ? insets.bottom : 8) + 2,
        top: 4,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xE6000000), Color(0x00000000)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ValueListenableBuilder<Duration>(
                valueListenable: _controller.position,
                builder: (context, position, _) {
                  return ValueListenableBuilder<Duration>(
                    valueListenable: _controller.duration,
                    builder: (context, duration, _) {
                      return Text(
                        '${_formatDuration(position)} / '
                        '${_formatDuration(duration)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.82),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      );
                    },
                  );
                },
              ),
              const Spacer(),
              if (_danmakuLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.7),
                  ),
                ),
              if (_danmakuError != null)
                _compactIconButton(
                  icon: Icons.error_outline_rounded,
                  tooltip: '弹幕加载失败，点击重试',
                  color: Theme.of(context).colorScheme.error,
                  onTap: () => unawaited(_loadDanmaku(_api)),
                ),
            ],
          ),
          ValueListenableBuilder<Duration>(
            valueListenable: _controller.position,
            builder: (context, position, _) {
              return ValueListenableBuilder<Duration>(
                valueListenable: _controller.duration,
                builder: (context, duration, _) {
                  return ValueListenableBuilder<Duration>(
                    valueListenable: _controller.buffered,
                    builder: (context, buffered, _) {
                      return PlayerSeekBar(
                        position: position,
                        duration: duration,
                        buffered: buffered,
                        density: _density,
                        onSeek: (target) => unawaited(_onSeek(target)),
                        onSeekStart: () => _controlsHideTimer?.cancel(),
                        onSeekEnd: _scheduleControlsHide,
                      );
                    },
                  );
                },
              );
            },
          ),
          Row(
            children: [
              // ---- 左下角：播放/暂停 + 下一集 ----
              ValueListenableBuilder(
                valueListenable: _controller.playing,
                builder: (context, playing, _) {
                  return _compactIconButton(
                    icon: playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    tooltip: playing ? '暂停' : '播放',
                    size: 26,
                    onTap: () => unawaited(_controller.playOrPause()),
                  );
                },
              ),
              _compactIconButton(
                icon: Icons.skip_next_rounded,
                tooltip: '下一集',
                size: 23,
                onTap: () => unawaited(_playNextEpisode()),
              ),
              const SizedBox(width: 8),
              // ---- 中间槽位：直接发弹幕 ----
              Expanded(
                child: DanmakuInputBar(
                  compact: true,
                  enabled: _current.episodeId != null,
                  textController: _danmakuDraft,
                  color: _danmakuColor,
                  onColorChanged: (value) =>
                      setState(() => _danmakuColor = value),
                  onSend: _sendDanmakuFromBar,
                  onEditingChanged: (editing) =>
                      unawaited(_onDanmakuEditingChanged(editing)),
                ),
              ),
              const SizedBox(width: 8),
              // ---- 右下角：章节 / 字幕音轨 / 弹幕设置 / 播放器设置 / 诊断 / 退出全屏 ----
              // 章节按钮只在「这条片源真的有章节」且设置里开着时出现
              // （见 `_chapterButtonIfAny`）。
              ..._chapterButtons(),
              _compactIconButton(
                icon: Icons.closed_caption_rounded,
                tooltip: '字幕与音轨',
                onTap: () => unawaited(_openTrackPanel()),
              ),
              _compactIconButton(
                icon: settings.danmaku.enabled
                    ? Icons.subtitles_rounded
                    : Icons.subtitles_off_rounded,
                tooltip: '弹幕设置',
                color: settings.danmaku.enabled ? null : Colors.white54,
                onTap: () => unawaited(_openDanmakuSettings()),
              ),
              _compactIconButton(
                icon: Icons.tune_rounded,
                tooltip: '播放器设置',
                onTap: () => unawaited(_openPlayerSettingsDrawer()),
              ),
              _compactIconButton(
                icon: Icons.insights_rounded,
                tooltip: '解码与流畅度诊断',
                color: _showStats
                    ? Theme.of(context).colorScheme.primary
                    : null,
                onTap: () => setState(() => _showStats = !_showStats),
              ),
              _compactIconButton(
                icon: Icons.fullscreen_exit_rounded,
                tooltip: '退出全屏',
                onTap: () => unawaited(_setFullscreen(false)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 底部栏图标按钮：固定命中区，比默认 [IconButton] 省横向空间。
  ///
  /// 命中区 44dp：Android 无障碍最小值，全屏下横排 6 个也不易误触。
  Widget _compactIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? color,
    double size = 21,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: size, color: color ?? Colors.white),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 下方 Tab 内容区
  // ---------------------------------------------------------------------------

  /// 竖屏 / 平板下的弹幕输入条：位于播放器与 Tab 栏之间。
  ///
  /// 未登录时不预先拦截，而是**点发送才弹登录**——
  /// 登录面板会盖住输入内容，先拦会让用户白点一次。
  ///
  /// `onVideo: false`：这一条贴在页面背景上（不是压在画面上），
  /// 取色要跟主题走。之前硬编码白色，浅色主题下整条几乎看不见。
  /// 发弹幕入口条。
  ///
  /// [onVideo] 决定它坐在什么底色上：
  /// * true  → 双栏布局里贴着画面下沿，父级是纯黑的播放器栏，
  ///           文字/描边必须走白色系；
  /// * false → 单栏布局里在页面底色的内容区上方，跟随主题配色。
  Widget _buildInlineDanmakuInput({bool onVideo = false}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      color: onVideo ? Colors.black : Theme.of(context).colorScheme.surface,
      child: DanmakuInputBar(
        enabled: _current.episodeId != null,
        textController: _danmakuDraft,
        color: _danmakuColor,
        onVideo: onVideo,
        onColorChanged: (value) => setState(() => _danmakuColor = value),
        onSend: _sendDanmakuFromBar,
        onEditingChanged: (editing) =>
            unawaited(_onDanmakuEditingChanged(editing)),
      ),
    );
  }

  Widget _buildTabArea(AppSettings settings) {
    final commentCount = _subjectComments.length + _episodeComments.length;
    final theme = Theme.of(context);

    return Column(
      children: [
        // MD3 文本型 TabBar：等分三格、贴底下划线、指示器随滑动同步位移。
        TabBar(
          controller: _tabController,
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
          tabAlignment: TabAlignment.fill,
          tabs: [
            const Tab(text: '详情'),
            Tab(text: commentCount > 0 ? '评论 $commentCount' : '评论'),
            Tab(text: _episodes.isEmpty ? '分集' : '分集 ${_episodes.length}'),
          ],
        ),
        Expanded(
          child: GestureDetector(
            // 左右滑动切 Tab：与滚动方向正交，不会抢纵向手势。
            // 阈値 260 是为了区分「滑一下」与「按着挪」。
            onHorizontalDragEnd: (details) =>
                _swipeTabs(details.primaryVelocity ?? 0),
            child: IndexedStack(
              index: _tabIndex,
              children: [
                _detailTab(),
                _commentArea(),
                EpisodesTab(
                  episodes: _episodes,
                  currentEpisodeId: _current.id,
                  watchedEpisodeIds: _watchedEpisodeIds,
                  unavailableEpisodeIds: _unavailableEpisodeIds,
                  onSelectEpisode: (episode) =>
                      unawaited(_switchEpisode(episode)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _detailTab() {
    if (_detailLoading) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      );
    }
    var detail = _detail;
    // 离线时「相关推荐」整块拿掉。
    //
    // 它的缩略图全在服务端，断网时是一排灰块；点进去还要再拉一次
    // 详情接口，必然失败。留着一块「看得见、点不动」的区域，
    // 比少一块更让人困惑。
    if (detail != null && _episodesFromCacheOnly) {
      detail = detail.copyWith(similars: const []);
    }
    return DetailTab(
      detail: detail,
      // 详情 Tab 只是「当前这一集的番剧信息」摘要，完整的详情页（分集全览、
      // 评论区、制作信息、相关作品）在独立页面里。给一个明确入口，
      // 否则用户想看全集或追番只能先退出播放页再重新搜一遍。
      onOpenDetailPage: _openDetailPage,
    );
  }

  bool get _isPhoneDevice {
    if (kIsWeb) return false;
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.android && platform != TargetPlatform.iOS) {
      return false;
    }
    // 横屏时不能用当前宽度判断是不是手机：手机横屏宽度也可能接近
    // 平板，但最短边仍在手机范围。
    return MediaQuery.sizeOf(context).shortestSide < 600;
  }

  /// 打开完整的番剧详情页。
  Future<void> _openDetailPage() async {
    final animeId = widget.item.animeId ?? int.tryParse(_detail?.animeId ?? '');
    if (animeId == null) {
      _showHud('该视频没有关联番剧，无法打开详情', icon: Icons.info_outline_rounded);
      return;
    }
    // 播放中进详情页：先暂停，避免用户在详情页翻了半天回来发现已经播完一集。
    final wasPlaying = _controller.playing.value;
    if (wasPlaying) await _controller.pause();
    if (!mounted || _disposed) return;

    // 手机横屏全屏时，详情页本身是竖屏布局；先切回竖屏再进入，
    // 避免用户进入一个横着的详情页。平板/桌面维持当前横屏双栏。
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final rotateToPortrait = _isPhoneDevice && isLandscape;
    final wasFullscreen = _fullscreen;
    if (rotateToPortrait) {
      if (_fullscreen) setState(() => _fullscreen = false);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      final deadline = DateTime.now().add(const Duration(milliseconds: 700));
      while (mounted &&
          !_disposed &&
          MediaQuery.orientationOf(context) != Orientation.portrait &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      if (!mounted || _disposed) return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(
          animeId: animeId,
          // 手上可能没有网络：详情页拿不到在线数据时会自己退化成
          // 缓存视图，而不是甩一个「详情加载失败」。
          fallbackCache: _cache,
        ),
      ),
    );
    if (!mounted || _disposed) return;
    if (rotateToPortrait) {
      if (wasFullscreen) {
        await _setFullscreen(true);
      } else {
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      }
    }
    if (!mounted || _disposed) return;
    // 回来时让用户自己决定继续播——详情页里可能已经点播了别的集。
    if (wasPlaying && !_controller.playing.value) {
      unawaited(_controller.play());
    }
  }

  Widget _commentArea() {
    final merged = <BangumiComment>[..._episodeComments, ..._subjectComments];
    final loading = _subjectCommentsLoading || _episodeCommentsLoading;

    return CommentTab(
      comments: merged,
      mode: _episodeComments.isNotEmpty
          ? CommentMode.episode
          : CommentMode.subject,
      episodeLabel: _episodeShortLabel(),
      loading: loading,
      // 离线时评论区是空的，别用「来做第一个」骗用户去发一条必然失败的吐槽。
      emptyHint: _episodesFromCacheOnly ? '离线模式下不展示在线评论' : null,
      // 滚动到底时继续取下一页单集评论（楼中楼不分页，随首页一起给）。
      hasMore: _episodeCommentHasMore,
      loadingMore: _episodeCommentsMoreLoading,
      total: _episodeCommentTotal,
      onLoadMore: () => unawaited(_loadMoreEpisodeComments()),
      onRefresh: () {
        unawaited(_loadSubjectComments());
        unawaited(_loadEpisodeComments(force: true));
      },
    );
  }

  String _episodeShortLabel() {
    final match = RegExp(r'第\s*(\d+)\s*[话話集]')
        .firstMatch(_current.episodeTitle);
    return match != null ? '第${match.group(1)}话' : _current.episodeTitle;
  }

  static String _formatDuration(Duration value) {
    final total = value.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }
}

/// 播放器侧边 TabBar（已被 MD3 `TabBar` 取代，保留此注释说明迁移原因）。
///
/// 旧实现是手写的 `Row` + `AnimatedContainer` 下划线：
/// * 下划线只有「宽度 0 → 26」的缩放，**不会随手指滑动而位移**，
///   所以左右滑动切 Tab 时无法给出连续反馈；
/// * 每个 Tab 是 `InkWell`，点击态是矩形水波纹，与 MD3 的
///   `primary` 指示器 + 状态层不是一套语言；
/// * 计数（`分集 11`）挤在标签右侧，字号与颜色各写一遍。
///
/// 现在统一用 `TabBar` + `TabController`（见 [_PlayerPageState._tabController]）。
