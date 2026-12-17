import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/anime_detail.dart';
import '../models/episode_item.dart';
import '../models/json_value.dart';
import 'anilink_api.dart';
import 'download_preference.dart';
import 'download_store.dart';

/// 一条字幕轨（来自 `/api/media-files/{id}/subtitles`）。
///
/// 服务端把**内封**（MKV 里抽出来的）和**外挂**（同目录的 .ass/.srt）
/// 以及**上传**的字幕统一放在这张表里，靠 `sourceType` 区分。
/// 这就是「web 端有字幕列表接口」的来源。
@immutable
class SubtitleTrackInfo {
  const SubtitleTrackInfo({
    required this.id,
    required this.trackName,
    required this.format,
    this.language,
    this.sourceType,
    this.isExternal = false,
    this.timeOffsetMs = 0,
    this.fileSize = 0,
  });

  final int id;
  final String trackName;

  /// `ass` / `ssa` / `srt` / `vtt` / `sub`。
  final String format;
  final String? language;

  /// `EMBEDDED`（内封）/ `EXTERNAL`（外挂）/ `UPLOADED`（用户上传）。
  final String? sourceType;
  final bool isExternal;
  final int timeOffsetMs;
  final int fileSize;

  /// libass 能渲染的格式。SRT/VTT 交给 libass 也能显示（会按默认样式），
  /// 但排版效果不如原生 track，所以这里只把 ASS/SSA 标成「需 libass」。
  bool get isAssFormat => format == 'ass' || format == 'ssa';

  String get sourceLabel => switch (sourceType) {
    'EMBEDDED' => '内封',
    'EXTERNAL' => '外挂',
    'UPLOADED' => '上传',
    _ => isExternal ? '外挂' : '内封',
  };

  /// 展示名：`[桜都字幕组] Simplified Chinese · 内封`。
  String get displayName {
    final parts = <String>[
      if (trackName.trim().isNotEmpty) trackName.trim() else '字幕 $id',
      format.toUpperCase(),
      sourceLabel,
    ];
    return parts.join(' · ');
  }

  /// 复制一份并替换偏移量（上报成功后同步本地，避免再拉一次列表）。
  SubtitleTrackInfo copyWithTimeOffset(int offsetMs) => SubtitleTrackInfo(
    id: id,
    trackName: trackName,
    format: format,
    language: language,
    sourceType: sourceType,
    isExternal: isExternal,
    timeOffsetMs: offsetMs,
    fileSize: fileSize,
  );

  static const Set<String> _allowedFormats = {
    'ass',
    'ssa',
    'srt',
    'vtt',
    'sub',
    'sup',
  };

  static SubtitleTrackInfo? fromJson(Map<String, dynamic> json) {
    final id = asInt(json['id']);
    if (id == null) return null;
    final rawFormat = (json['subtitleFormat']?.toString() ?? 'ass')
        .trim()
        .toLowerCase();
    return SubtitleTrackInfo(
      id: id,
      trackName: json['trackName']?.toString() ?? '',
      format: _allowedFormats.contains(rawFormat) ? rawFormat : 'ass',
      language: asString(json['language']),
      sourceType: asString(json['sourceType']),
      isExternal: asBool(json['isExternal']),
      timeOffsetMs: asInt(json['timeOffset']) ?? 0,
      fileSize: asInt(json['fileSize']) ?? 0,
    );
  }
}

/// 下载任务的一句话状态（给 UI 显示）。
@immutable
class DownloadJob {
  const DownloadJob({
    required this.animeId,
    required this.animeTitle,
    required this.done,
    required this.total,
    this.currentLabel,
    this.currentBytes = 0,
    this.currentTotalBytes = 0,
    this.cancelled = false,
    this.failed,
  });

  final int animeId;
  final String animeTitle;

  /// 已完成的集数。
  final int done;
  final int total;

  /// 正在下的那一集的名字。
  final String? currentLabel;

  /// 当前文件已下载/总字节。
  final int currentBytes;
  final int currentTotalBytes;

  final bool cancelled;

  /// 失败原因（部分失败也会带，但不阻断其余集）。
  final String? failed;

  DownloadJob copyWith({
    int? done,
    int? total,
    String? currentLabel,
    int? currentBytes,
    int? currentTotalBytes,
    bool? cancelled,
    String? failed,
  }) {
    return DownloadJob(
      animeId: animeId,
      animeTitle: animeTitle,
      done: done ?? this.done,
      total: total ?? this.total,
      currentLabel: currentLabel ?? this.currentLabel,
      currentBytes: currentBytes ?? this.currentBytes,
      currentTotalBytes: currentTotalBytes ?? this.currentTotalBytes,
      cancelled: cancelled ?? this.cancelled,
      failed: failed ?? this.failed,
    );
  }

  /// 0..1；整部番剧的进度（按集数）。
  double get progress => total <= 0 ? 0 : done / total;
}

/// 下载中心的核心：把「一部番剧的若干集」连同**弹幕 + 字幕**一起落到本地。
///
/// ## 设计要点
///
/// 1. **串行下载**：手机上并发下 12 集视频会把 IO 和网络都打满，
///    而且用户最关心的通常是最新一集——串行保证「先下的先能用」。
/// 2. **元数据先落盘**：视频下完之前就把 `anime.json` / `detail.json`
///    写进去，这样即使用户中途取消、或者下到一半断网，
///    下载中心里也已经有一条可以打开看剧集列表的离线条目。
/// 3. **弹幕与字幕跟着视频走**：一集下载成功后立刻拉弹幕与字幕，
///    失败只记日志不影响视频（视频是主体，弹幕是增强）。
/// 4. **可取消**：[cancel] 用一个 Set 记被取消的番剧 id，
///    下载循环每集开头检查一次，正在传的字节流也会中断。
class DownloadManager {
  DownloadManager({required this.store, required this.api});

  final DownloadStore store;

  /// 需要能随服务器切换而更新。
  AniLinkApi api;

  /// 正在下载的任务（animeId → job）。
  final Map<int, DownloadJob> _jobs = {};

  /// 任务完成后的延迟清理计时器。新任务开始前必须取消旧计时器，
  /// 否则旧任务会把同一番剧的新任务从 [_jobs] 里删掉。
  final Map<int, Timer> _jobClearTimers = {};

  /// 正在被取消的番剧 id。
  final Set<int> _cancelled = {};

  /// 正在执行批次的番剧 id。
  ///
  /// 用户完全可能「先点整部缓存，再单独点第 3 集」，或者反过来。
  /// 直接并发会打满 IO，所以同一部番剧的下载**串行**：
  /// 已经在跑就把新请求塞进 [_queue]，当前批次结束后接着跑。
  final Set<int> _running = {};

  /// 等待执行的批次（animeId → 待下载集）。
  final Map<int, List<_PendingEpisode>> _queue = {};

  /// 正在传输视频的集（videoId）。
  ///
  /// UI 用它给**具体某一集**画转圈——只靠 `job.currentLabel` 字符串匹配
  /// 太脆（同一番剧里集名可能重复）。
  final ValueNotifier<Set<String>> activeVideoIds = ValueNotifier(
    const <String>{},
  );

  /// 任务状态广播。UI 订阅它来显示进度条。
  final ValueNotifier<Map<int, DownloadJob>> jobs = ValueNotifier(
    const <int, DownloadJob>{},
  );

  final http.Client _client = http.Client();

  /// 这部番剧有没有在下载（含排队中）。
  bool isDownloading(int animeId) =>
      _running.contains(animeId) || (_queue[animeId]?.isNotEmpty ?? false);

  /// animeId → 本番剧正在传输的 videoId，避免取消时清掉别的番剧的转圈状态。
  final Map<int, Set<String>> _activeByAnime = {};

  /// 某一集是否正在下载。
  bool isEpisodeDownloading(String videoId) =>
      activeVideoIds.value.contains(videoId);

  DownloadJob? jobOf(int animeId) => _jobs[animeId];

  void _emit(int animeId, DownloadJob job) {
    // 新任务开始/更新时取消旧的收尾清理，避免旧计时器误删当前任务。
    _jobClearTimers.remove(animeId)?.cancel();
    _jobs[animeId] = job;
    jobs.value = Map<int, DownloadJob>.unmodifiable(_jobs);
  }

  void _scheduleJobClear(int animeId) {
    _jobClearTimers.remove(animeId)?.cancel();
    _jobClearTimers[animeId] = Timer(const Duration(seconds: 2), () {
      _jobClearTimers.remove(animeId);
      if (_running.contains(animeId) || isDownloading(animeId)) return;
      _jobs.remove(animeId);
      jobs.value = Map<int, DownloadJob>.unmodifiable(_jobs);
    });
  }

  void _markActive(String videoId, bool active, {required int animeId}) {
    final set = _activeByAnime.putIfAbsent(animeId, () => <String>{});
    if (active) {
      set.add(videoId);
    } else {
      set.remove(videoId);
      if (set.isEmpty) _activeByAnime.remove(animeId);
    }
    final union = <String>{};
    for (final ids in _activeByAnime.values) {
      union.addAll(ids);
    }
    activeVideoIds.value = Set<String>.unmodifiable(union);
  }

  /// 切换服务器时取消所有旧服务器的下载，避免写进新服务器目录。
  void cancelAll() {
    final ids = <int>{
      ..._jobs.keys,
      ..._queue.keys,
      ..._running,
      ..._activeByAnime.keys,
    };
    for (final id in ids) {
      _cancelled.add(id);
      _queue.remove(id);
      final job = _jobs[id];
      if (job != null && !job.cancelled) {
        _emit(id, job.copyWith(cancelled: true));
      }
    }
    _activeByAnime.clear();
    activeVideoIds.value = const <String>{};
  }

  /// 请求取消某部番剧的下载（当前文件会被中断，排队中的也一并清掉）。
  void cancel(int animeId) {
    _cancelled.add(animeId);
    _queue.remove(animeId);
    final job = _jobs[animeId];
    if (job != null) _emit(animeId, job.copyWith(cancelled: true));
    _activeByAnime.remove(animeId);
    final union = <String>{};
    for (final ids in _activeByAnime.values) {
      union.addAll(ids);
    }
    activeVideoIds.value = Set<String>.unmodifiable(union);
  }

  // ---------------------------------------------------------------------------
  // 主流程
  // ---------------------------------------------------------------------------

  /// 缓存一部番剧。[episodes] 为空表示「全部剧集」。
  ///
  /// [withDanmaku] / [withSubtitles] 控制是否连带缓存弹幕与字幕。
  /// [videoExtension] 来自服务端 fileName 的后缀，落盘时保留原后缀
  /// （mpv 对容器后缀敏感，`.mp4` 改成 `.mkv` 可能直接打不开）。
  /// 缓存一部番剧。[episodes] 为空表示「全部剧集」。
  ///
  /// [withDanmaku] / [withSubtitles] 控制是否连带缓存弹幕与字幕。
  /// [overwrite] 为 true 时连已下载的集也重下一遍（用户主动「更新」时用）。
  ///
  /// ## 同一部番剧的请求会排队，不会并发
  ///
  /// 用户很可能「先点整部缓存，再回头单独点第 3 集」。两批同时跑会把
  /// 网络与 IO 都打满，而且两批都会去写同一份 `index.json`。
  /// 所以正在跑的时候把新请求**追加进队列**，当前批次结束后接着跑。
  ///
  /// 返回值在「这一批真正跑完」时兑现（排队的批次要等前面跑完）。
  Future<void> cacheAnime({
    required int animeId,
    required String animeTitle,
    AnimeDetail? detail,
    required List<EpisodeItem> episodes,
    bool withDanmaku = true,
    bool withSubtitles = true,
    bool overwrite = false,
  }) async {
    // 切服时 cancelAll 会给正在跑的番剧打取消标记。旧批次尚未退出前
    // 不要往同一个队列里塞新服务器的任务，否则旧 finally 会把新任务
    // 一并清掉。
    while (_running.contains(animeId) && _cancelled.contains(animeId)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    // 先算出「实际要下哪几集」：已下载的跳过（overwrite 时全下）。
    final targets = overwrite
        ? episodes
        : episodes
              .where(
                (episode) =>
                    store
                        .byId(animeId)
                        ?.episodes
                        .firstWhere(
                          (e) => e.videoId == episode.id,
                          orElse: () => const CachedEpisode(
                            videoId: '',
                            episodeTitle: '',
                          ),
                        )
                        .hasVideo !=
                    true,
              )
              .toList(growable: false);

    if (targets.isEmpty) return;

    // 同一集已经在排队或下载时直接跳过，避免双击形成多个并发写任务。
    final queuedIds = <String>{
      ...?(_queue[animeId]?.map((p) => p.episode.id)),
      ...?(_activeByAnime[animeId]),
    };
    final pendingTargets = targets
        .where((episode) => !queuedIds.contains(episode.id))
        .toList(growable: false);
    if (pendingTargets.isEmpty) return;

    // 排队：把这一批挂到队列尾，然后等「排水」。
    for (final episode in pendingTargets) {
      final pending = _PendingEpisode(
        episode: episode,
        withDanmaku: withDanmaku,
        withSubtitles: withSubtitles,
        overwrite: overwrite,
      );
      _queue.putIfAbsent(animeId, () => []).add(pending);
    }
    // 上下文（标题 + 详情）总是用最新一次请求的：它们描述的是同一部番剧，
    // 后来的那份一定不比前面的旧。
    _queueContext[animeId] = _QueueContext(
      animeTitle: animeTitle,
      detail: detail ?? _queueContext[animeId]?.detail,
    );

    final completer = Completer<void>();
    _pendingCompleters.putIfAbsent(animeId, () => []).add(completer);

    unawaited(_drainQueue(animeId));
    return completer.future;
  }

  /// 队列里每批的上下文（标题/详情），用于写元数据。
  final Map<int, _QueueContext> _queueContext = {};

  /// 每个等待中的调用方。
  final Map<int, List<Completer<void>>> _pendingCompleters = {};

  /// 逐批排空某部番剧的下载队列。
  ///
  /// 全程只有一个 `_drainQueue` 在跑（用 [_running] 保证），
  /// 所以不需要锁：Dart 单线程 + 单飞标记就够了。
  Future<void> _drainQueue(int animeId) async {
    if (_running.contains(animeId)) return;
    _running.add(animeId);
    _cancelled.remove(animeId);

    try {
      while (true) {
        final batch = _queue[animeId];
        if (batch == null || batch.isEmpty) break;
        if (_cancelled.contains(animeId)) break;

        // 一次只取一集：这样后续新加的集能立刻插到当前集之后，
        // 而不是等整个「批次」跑完才轮到。
        final pending = batch.removeAt(0);
        final context = _queueContext[animeId];
        final animeTitle = context?.animeTitle ?? '';
        final detail = context?.detail;

        await _runOne(
          animeId: animeId,
          animeTitle: animeTitle,
          detail: detail,
          pending: pending,
        );
      }
    } finally {
      _running.remove(animeId);
      _queue.remove(animeId);
      _queueContext.remove(animeId);
      store.clearProgress(animeId);

      // 收尾：延迟清掉 job，兑现所有等待者。清理必须避开已经开始的
      // 下一批任务，否则会把新任务的状态删掉。
      _scheduleJobClear(animeId);

      for (final completer
          in _pendingCompleters.remove(animeId) ?? const <Completer<void>>[]) {
        if (!completer.isCompleted) completer.complete();
      }
      _cancelled.remove(animeId);
    }
  }

  /// 下载单集，并维护 job / 进度状态。
  Future<void> _runOne({
    required int animeId,
    required String animeTitle,
    required AnimeDetail? detail,
    required _PendingEpisode pending,
  }) async {
    final episode = pending.episode;

    // 第一批写一次元数据即可：已经有 detail 就跳过，
    // 避免下 11 集就把 raw-json 重写 11 遍（那是几 MB 的 JSON）。
    if (store.byId(animeId)?.detailJson == null || detail != null) {
      await _saveMetadata(
        animeId,
        animeTitle,
        detail,
        // 元数据里的「全部集数」要包含这次要下的所有集，
        // 否则下载中心只显示当前这一集。
        [
          for (final pending in _queue[animeId] ?? const <_PendingEpisode>[])
            pending.episode,
          episode,
        ],
      );
    }

    final total = (store.byId(animeId)?.episodes.length ?? 1);
    final done =
        store.byId(animeId)?.episodes.where((e) => e.hasVideo).length ?? 0;

    _emit(
      animeId,
      DownloadJob(
        animeId: animeId,
        animeTitle: animeTitle,
        done: done,
        total: total,
        currentLabel: episode.episodeTitle,
      ),
    );
    store.setProgress(animeId, done, total, label: episode.episodeTitle);

    try {
      await _downloadEpisode(
        animeId: animeId,
        animeTitle: animeTitle,
        episode: episode,
        withDanmaku: pending.withDanmaku,
        withSubtitles: pending.withSubtitles,
        overwrite: pending.overwrite,
      );
    } on _DownloadCancelled {
      // 取消是正常操作，不显示为失败。
    } on Object catch (error) {
      debugPrint('下载 ${episode.episodeTitle} 失败: $error');
      _emit(
        animeId,
        DownloadJob(
          animeId: animeId,
          animeTitle: animeTitle,
          done: done,
          total: total,
          currentLabel: episode.episodeTitle,
          failed: '$error',
        ),
      );
    }
  }

  /// 只补下载某一集（用户点单集「下载」用）。
  Future<void> cacheEpisode({
    required int animeId,
    required String animeTitle,
    required EpisodeItem episode,
    AnimeDetail? detail,
    bool withDanmaku = true,
    bool withSubtitles = true,
  }) {
    return cacheAnime(
      animeId: animeId,
      animeTitle: animeTitle,
      detail: detail,
      episodes: [episode],
      withDanmaku: withDanmaku,
      withSubtitles: withSubtitles,
      overwrite: true,
    );
  }

  /// 按用户勾选的集 + 偏好，批量缓存。
  ///
  /// ## 与 [cacheAnime] 的区别
  ///
  /// [cacheAnime] 吃的是「已经定好要下哪几个文件」的列表。这个方法吃的是
  /// **全部剧集** + 用户选中的**集号**，由它自己按 [DownloadPreference]
  /// 为每一集挑一个片源。
  ///
  /// 这样详情页不用关心「第 4 话有 3 个版本该下哪个」——那是偏好设置的
  /// 职责，且换偏好后行为应该自动跟着变。
  Future<void> cacheSelection({
    required int animeId,
    required String animeTitle,
    AnimeDetail? detail,
    required List<EpisodeItem> allEpisodes,
    required Set<int> selectedNumbers,
    required DownloadPreference preference,
    bool withDanmaku = true,
    bool withSubtitles = true,
    bool overwrite = false,
  }) async {
    final picked = pickPreferred(
      allEpisodes,
      preference,
      selectedNumbers: selectedNumbers,
    );
    if (picked.isEmpty) return;
    await cacheAnime(
      animeId: animeId,
      animeTitle: animeTitle,
      detail: detail,
      episodes: picked,
      withDanmaku: withDanmaku,
      withSubtitles: withSubtitles,
      overwrite: overwrite,
    );
  }

  /// 按集号分组后，每组用一个 [DownloadPreference] 挑出唯一片源。
  ///
  /// 返回列表按集号升序，保证「先下第 1 话」的直觉顺序。
  static List<EpisodeItem> pickPreferred(
    List<EpisodeItem> all,
    DownloadPreference preference, {
    Set<int>? selectedNumbers,
  }) {
    final groups = <int, List<EpisodeItem>>{};
    final order = <int>[];
    for (final item in all) {
      final number = AniLinkApi.episodeNumberFrom(item.episodeTitle);
      if (number == null) continue;
      if (selectedNumbers != null && !selectedNumbers.contains(number)) {
        continue;
      }
      final bucket = groups.putIfAbsent(number, () {
        order.add(number);
        return <EpisodeItem>[];
      });
      bucket.add(item);
    }
    order.sort();
    return [for (final number in order) ?preference.pick(groups[number]!)];
  }

  // ---------------------------------------------------------------------------
  // 元数据
  // ---------------------------------------------------------------------------

  Future<void> _saveMetadata(
    int animeId,
    String animeTitle,
    AnimeDetail? detail,
    List<EpisodeItem> episodes,
  ) async {
    await store.ensureAnimeDir(animeId);

    // 封面：离线时没有网络，必须本地留一份，否则下载中心一片灰块。
    String? coverPath;
    final coverUrl = detail?.imageUrl;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      try {
        final file = store.coverFile(animeId);
        if (!await file.exists()) {
          final response = await _client
              .get(Uri.parse(coverUrl))
              .timeout(const Duration(seconds: 20));
          if (response.statusCode == 200) {
            await file.writeAsBytes(response.bodyBytes, flush: true);
          }
        }
        if (await file.exists()) coverPath = file.path;
      } on Object catch (error) {
        debugPrint('缓存封面失败: $error');
      }
    }

    // raw-json 原文：离线详情页靠它重建完整的 AnimeDetail。
    //
    // 只在**还没存过**时拉一次：这是几十 KB 的聚合文档，下 12 集重拉
    // 12 遍纯属浪费带宽。后续批次只更新剧集表，detailJson 传 null 让
    // `upsertAnime` 保留已有的那份。
    Map<String, dynamic>? detailJson;
    if (detail != null && store.byId(animeId)?.detailJson == null) {
      try {
        final raw = await api.fetchAnimeRawJson(animeId);
        if (raw != null) {
          detailJson = raw;
          await store
              .detailFile(animeId)
              .writeAsString(jsonEncode(raw), flush: true);
        }
      } on Object catch (error) {
        debugPrint('缓存 raw-json 失败: $error');
      }
    }

    final existing = store.byId(animeId);
    // 按**剧集**去重：同一集有多个视频文件时只留一个（第一个）。
    //
    // 服务端媒体库里同一集常有多个片源（实测「第1话」有两个几乎相同的
    // mp4，第 4 话也有两个不同翻译的版本）。如果把 `_episodes` 原样
    // 全存进去，下载中心就会出现两行「第1话」，用户以为下重复了。
    // 想换版本的话，在详情页长按那一集单独选。
    final seenNumbers = <int>{};
    final deduped = <EpisodeItem>[];
    for (final episode in episodes) {
      final number = AniLinkApi.episodeNumberFrom(episode.episodeTitle) ?? -1;
      if (number >= 0 && !seenNumbers.add(number)) continue;
      deduped.add(episode);
    }

    final cachedEpisodes = [
      for (final episode in deduped)
        existing?.episodes.firstWhere(
              (e) => e.videoId == episode.id,
              orElse: () => _toCached(episode),
            ) ??
            _toCached(episode),
    ];

    await store.upsertAnime(
      CachedAnime(
        animeId: animeId,
        title: detail?.primaryTitle ?? animeTitle,
        subtitle: detail != null && detail.titles.length > 1
            ? detail.titles[1].title
            : null,
        coverUrl: coverPath,
        summary: detail?.summary,
        typeDescription: detail?.typeDescription,
        rating: detail?.rating,
        season: detail?.metaValue('放送开始'),
        totalEpisodes: detail?.metaValue('话数'),
        tags: [for (final tag in detail?.tags ?? const <AnimeTag>[]) tag.name],
        metadata: detail?.metadata ?? const [],
        episodes: cachedEpisodes,
        detailJson: detailJson,
        cachedAt: DateTime.now(),
      ),
    );
  }

  static CachedEpisode _toCached(EpisodeItem episode) => CachedEpisode(
    videoId: episode.id,
    episodeTitle: episode.episodeTitle,
    episodeId: episode.episodeId,
    fileName: episode.fileName,
    durationMs: episode.duration,
    // 还没下载时先记服务端声明的体积，UI 能显示「需要多少空间」。
    sizeBytes: episode.sizeBytes ?? 0,
    width: episode.width,
    height: episode.height,
  );

  // ---------------------------------------------------------------------------
  // 单集：视频 + 弹幕 + 字幕
  // ---------------------------------------------------------------------------

  Future<void> _downloadEpisode({
    required int animeId,
    required String animeTitle,
    required EpisodeItem episode,
    required bool withDanmaku,
    required bool withSubtitles,
    bool overwrite = false,
  }) async {
    await store.ensureAnimeDir(animeId);

    final extension = _extensionOf(episode.fileName ?? episode.id);
    final videoFile = store.videoFile(animeId, episode.id, extension);
    final partial = File('${videoFile.path}.part');

    // 3) 视频（使用 Range 断点续传：中途取消/断网后能接着下）。
    //    活动集标记让 UI 能给**这一集**画转圈，而不是只显示整部进度。
    _markActive(episode.id, true, animeId: animeId);
    try {
      await _downloadFile(
        url: api.streamUrl(episode.id),
        target: videoFile,
        partial: partial,
        animeId: animeId,
        animeTitle: animeTitle,
        label: episode.episodeTitle,
        resume: true,
        overwrite: overwrite,
        expectedTotal: episode.sizeBytes,
      );
    } finally {
      _markActive(episode.id, false, animeId: animeId);
    }

    var result = _toCached(episode).copyWith(
      videoPath: videoFile.path,
      sizeBytes: await videoFile.length(),
      downloadedAt: DateTime.now(),
    );

    // 4) 弹幕。
    if (withDanmaku &&
        episode.episodeId != null &&
        !_cancelled.contains(animeId)) {
      try {
        final xml = await api.fetchDanmakuXml(episode.id);
        if (xml.trim().isNotEmpty) {
          final file = store.danmakuFile(animeId, episode.id);
          await file.writeAsString(xml, flush: true);
          result = result.copyWith(
            danmakuPath: file.path,
            danmakuBytes: await file.length(),
          );
        }
      } on Object catch (error) {
        debugPrint('缓存弹幕失败 ${episode.episodeTitle}: $error');
      }
    }

    // 5) 字幕（内封 + 外挂全都要）。
    if (withSubtitles && !_cancelled.contains(animeId)) {
      try {
        final tracks = await fetchSubtitleTracks(episode.id);
        final paths = <String>[];
        for (final track in tracks) {
          try {
            final file = store.subtitleFile(
              animeId,
              episode.id,
              '${track.id}',
              track.format,
            );
            if (await file.exists()) {
              paths.add(file.path);
              continue;
            }
            await _downloadFile(
              url: api.subtitleDownloadUrl(track.id),
              target: file,
              partial: File('${file.path}.part'),
              animeId: animeId,
              animeTitle: animeTitle,
              label: '${episode.episodeTitle} 字幕',
              resume: false,
              // 字幕很小（几十 KB~1 MB），不参与「当前集进度」的字节显示。
              quiet: true,
            );
            paths.add(file.path);
          } on Object catch (error) {
            debugPrint('缓存字幕 ${track.displayName} 失败: $error');
          }
        }
        if (paths.isNotEmpty) {
          result = result.copyWith(subtitlePaths: paths);
        }
      } on Object catch (error) {
        debugPrint('获取字幕列表失败: $error');
      }
    }

    if (_cancelled.contains(animeId)) throw const _DownloadCancelled();
    await store.updateEpisode(animeId, result);
  }

  /// 拉某个媒体文件的可选字幕轨。
  ///
  /// 这是**网页端播放器用的接口**（`GET /api/media-files/{id}/subtitles`），
  /// 返回内封 + 外挂 + 上传三类，前端靠它建字幕菜单。
  Future<List<SubtitleTrackInfo>> fetchSubtitleTracks(String videoId) async {
    try {
      final raw = await api.fetchMediaSubtitles(videoId);
      return raw
          .map(SubtitleTrackInfo.fromJson)
          .whereType<SubtitleTrackInfo>()
          .where((track) => track.format.isNotEmpty)
          .toList(growable: false);
    } on Object catch (error) {
      debugPrint('获取字幕轨失败: $error');
      return const [];
    }
  }

  /// 流式下载到 [partial]，完成后 rename 到 [target]。
  ///
  /// 用 `.part` 中转而不是直接写目标文件：正在写的文件如果被
  /// 播放器/相册索引扫到，会当成损坏的媒体。改名是原子的。
  ///
  /// ## 总字节数从哪来
  ///
  /// 进度条顶部显示「已下载 / 总计」。以前只读 `response.contentLength`，
  /// 但这个值经常是空的，于是进度条永远停在「0 B / 0 B」：
  ///
  /// * 服务端若用 **chunked** 传输，`Content-Length` 根本不存在；
  /// * 断点续传发的是 `Range: bytes=N-`，就算有 `Content-Length`，
  ///   它也是**剩余部分**的长度，不是文件总长。
  ///
  /// 正确顺序：
  /// 1. `Content-Range: bytes 100-999/1000` 结尾的 `1000` 才是总长；
  /// 2. 没有 `Content-Range` 时，206 响应的 `Content-Length` 要加上起点；
  /// 3. 都没有再退回调用方给的 [expectedTotal]（服务端 media 表的 `size`）。
  Future<void> _downloadFile({
    required String url,
    required File target,
    required File partial,
    required int animeId,
    required String animeTitle,
    required String label,
    bool resume = true,
    bool quiet = false,
    bool overwrite = false,
    int? expectedTotal,
  }) async {
    if (!overwrite && await target.exists() && await target.length() > 0) {
      return;
    }
    if (overwrite && await partial.exists()) await partial.delete();

    await partial.parent.create(recursive: true);
    var startAt = 0;
    if (resume && await partial.exists()) {
      startAt = await partial.length();
    }

    // 请求阶段超时；下载流的取消/失败以显式异常表达。
    final request = http.Request('GET', Uri.parse(url));
    request.headers.addAll({'Accept': '*/*', ...api.authHeaders});
    if (startAt > 0) request.headers['Range'] = 'bytes=$startAt-';

    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 416 && startAt > 0) {
      await partial.delete();
      throw Exception('HTTP 416（续传范围无效，请重试）');
    }
    if (response.statusCode == 200 && startAt > 0) {
      // 服务端忽略了 Range 并返回整个文件：必须从头覆盖，不能 append。
      startAt = 0;
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      throw Exception('HTTP ${response.statusCode}');
    }
    if (response.statusCode == 206) {
      final startFromHeader = _parseRangeStart(
        response.headers['content-range'],
      );
      if (startFromHeader != null && startFromHeader != startAt) {
        await partial.delete();
        throw Exception('HTTP 206 范围与本地分片不一致');
      }
    }

    final totalBytes = _resolveTotalBytes(
      response,
      startAt: startAt,
      expectedTotal: expectedTotal,
    );
    final appending = startAt > 0 && response.statusCode == 206;
    final sink = partial.openWrite(
      mode: appending ? FileMode.append : FileMode.write,
    );
    var received = appending ? startAt : 0;

    if (!quiet) {
      _emit(
        animeId,
        DownloadJob(
          animeId: animeId,
          animeTitle: animeTitle,
          done: _jobs[animeId]?.done ?? 0,
          total: _jobs[animeId]?.total ?? 1,
          currentLabel: label,
          currentBytes: received,
          currentTotalBytes: totalBytes,
        ),
      );
    }

    try {
      await for (final chunk in response.stream) {
        if (_cancelled.contains(animeId)) {
          await sink.flush();
          await sink.close();
          throw const _DownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        if (!quiet) {
          _emit(
            animeId,
            DownloadJob(
              animeId: animeId,
              animeTitle: animeTitle,
              done: _jobs[animeId]?.done ?? 0,
              total: _jobs[animeId]?.total ?? 1,
              currentLabel: label,
              currentBytes: received,
              currentTotalBytes: totalBytes,
            ),
          );
        }
      }
      await sink.flush();
      await sink.close();
    } on _DownloadCancelled {
      rethrow;
    } on Object {
      try {
        await sink.flush();
        await sink.close();
      } on Object {
        // 流关闭失败时保留 partial，下次可续传。
      }
      rethrow;
    }

    if (_cancelled.contains(animeId)) throw const _DownloadCancelled();
    if (received <= 0) {
      throw StateError('下载结果为空');
    }
    if (totalBytes > 0 && received != totalBytes) {
      throw StateError('下载不完整：$received/$totalBytes');
    }
    if (await target.exists()) await target.delete();
    await partial.rename(target.path);
  }

  static int? _parseRangeStart(String? contentRange) {
    if (contentRange == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(contentRange);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  /// 解析这次响应对应的**文件总字节数**。
  static int _resolveTotalBytes(
    http.StreamedResponse response, {
    required int startAt,
    int? expectedTotal,
  }) {
    final headers = response.headers;

    // 1) `Content-Range: bytes 0-499/1234` 里斜杠后面的才是总长。
    final contentRange = headers['content-range'];
    if (contentRange != null && contentRange.contains('/')) {
      final tail = contentRange.split('/').last.trim();
      final parsed = int.tryParse(tail);
      if (parsed != null && parsed > 0) return parsed;
    }

    // 2) 206 的 Content-Length 只是剩余量，必须加上起点。
    final length = response.contentLength;
    if (length != null && length > 0) {
      return response.statusCode == 206 ? startAt + length : length;
    }

    // 3) 服务端 media 表里的 size。
    if (expectedTotal != null && expectedTotal > 0) return expectedTotal;
    return 0;
  }

  /// 从文件名取后缀（不含点）；识别不出来时给 `.mp4`。
  ///
  /// 服务端不提供容器格式字段（`containerFormat` 是 ffmpeg 的
  /// `mov,mp4,m4a...` 这种复合串），只有 `fileName` 带真实后缀。
  static String _extensionOf(String name) {
    final index = name.lastIndexOf('.');
    if (index <= 0 || index == name.length - 1) return 'mp4';
    final ext = name.substring(index + 1).toLowerCase();
    // 只接受常见的容器后缀，其余当成没有后缀——防御服务端返回
    // 带奇怪后缀的文件名，写进磁盘后播放器不肯认。
    const allowed = {
      'mp4',
      'mkv',
      'webm',
      'avi',
      'flv',
      'mov',
      'm4v',
      'ts',
      'm2ts',
    };
    return allowed.contains(ext) ? ext : 'mp4';
  }

  /// 手动更新某一集的弹幕（下载中心里的「更新弹幕」按钮）。
  Future<bool> refreshDanmaku(int animeId, String videoId) async {
    try {
      final xml = await api.fetchDanmakuXml(videoId);
      if (xml.trim().isEmpty) return false;
      await store.replaceDanmaku(animeId, videoId, xml);
      return true;
    } on Object catch (error) {
      debugPrint('更新弹幕失败: $error');
      return false;
    }
  }

  /// 手动更新某一集的字幕（重新拉字幕列表并覆盖本地文件）。
  Future<int> refreshSubtitles(int animeId, String videoId) async {
    final tracks = await fetchSubtitleTracks(videoId);
    var updated = 0;
    final paths = <String>[];
    for (final track in tracks) {
      try {
        final file = store.subtitleFile(
          animeId,
          videoId,
          '${track.id}',
          track.format,
        );
        await _downloadFile(
          url: api.subtitleDownloadUrl(track.id),
          target: file,
          partial: File('${file.path}.part'),
          animeId: animeId,
          animeTitle: '',
          label: track.displayName,
          resume: false,
          quiet: true,
          overwrite: true,
        );
        paths.add(file.path);
        updated++;
      } on Object catch (error) {
        debugPrint('更新字幕失败: $error');
      }
    }

    final anime = store.byId(animeId);
    final episode = anime?.episodes.firstWhere(
      (e) => e.videoId == videoId,
      orElse: () => const CachedEpisode(videoId: '', episodeTitle: ''),
    );
    if (anime != null && episode != null && episode.videoId.isNotEmpty) {
      final merged = <String>{
        ...episode.subtitlePaths,
        ...paths,
      }.toList(growable: false);
      if (merged.isNotEmpty) {
        await store.updateEpisode(
          animeId,
          episode.copyWith(subtitlePaths: merged),
        );
      }
    }
    return updated;
  }

  void dispose() {
    cancelAll();
    for (final timer in _jobClearTimers.values) {
      timer.cancel();
    }
    _jobClearTimers.clear();
    _client.close();
  }
}

/// 队列里等着下载的一集（含这一批的选项）。
@immutable
class _PendingEpisode {
  const _PendingEpisode({
    required this.episode,
    required this.withDanmaku,
    required this.withSubtitles,
    this.overwrite = false,
  });

  final EpisodeItem episode;
  final bool withDanmaku;
  final bool withSubtitles;
  final bool overwrite;
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}

/// 一批下载的上下文（标题与详情），写元数据时要用。
@immutable
class _QueueContext {
  const _QueueContext({required this.animeTitle, this.detail});

  final String animeTitle;
  final AnimeDetail? detail;
}
