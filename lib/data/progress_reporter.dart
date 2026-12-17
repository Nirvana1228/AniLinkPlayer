import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'anilink_api.dart';

/// 一条待上报的播放进度。
///
/// 与 `POST /api/play-history/progress` 的请求体一一对应，只是多带了
/// 一个 [capturedAt]，用于「同一集离线看了多次，只报最终态」。
@immutable
class PendingProgress {
  const PendingProgress({
    required this.videoId,
    required this.videoName,
    required this.progressSeconds,
    required this.durationSeconds,
    required this.capturedAt,
    this.animeId,
    this.animeTitle,
    this.episodeId,
    this.isCompleted = false,
    this.bangumiAnimeId,
    this.episodeNumber,
  });

  final String videoId;
  final String videoName;
  final String? animeId;
  final String? animeTitle;
  final String? episodeId;
  final int progressSeconds;
  final int durationSeconds;
  final bool isCompleted;

  /// 上报时间点（毫秒）。合并同一集时只保留最新一条。
  final int capturedAt;

  /// 需要同步到 Bangumi 时的番剧 id（数字形式）。
  final int? bangumiAnimeId;

  /// 需要同步到 Bangumi 时的集号（「5」这种纯数字串）。
  final String? episodeNumber;

  /// 合并键：同一集的多条记录只保留最新的一条。
  String get key => videoId;

  PendingProgress copyWith({
    int? progressSeconds,
    int? durationSeconds,
    bool? isCompleted,
    int? capturedAt,
    int? bangumiAnimeId,
    String? episodeNumber,
  }) {
    return PendingProgress(
      videoId: videoId,
      videoName: videoName,
      animeId: animeId,
      animeTitle: animeTitle,
      episodeId: episodeId,
      progressSeconds: progressSeconds ?? this.progressSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      isCompleted: isCompleted ?? this.isCompleted,
      capturedAt: capturedAt ?? this.capturedAt,
      bangumiAnimeId: bangumiAnimeId ?? this.bangumiAnimeId,
      episodeNumber: episodeNumber ?? this.episodeNumber,
    );
  }

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'videoName': videoName,
    'animeId': animeId,
    'animeTitle': animeTitle,
    'episodeId': episodeId,
    'progressSeconds': progressSeconds,
    'durationSeconds': durationSeconds,
    'isCompleted': isCompleted,
    'capturedAt': capturedAt,
    'bangumiAnimeId': bangumiAnimeId,
    'episodeNumber': episodeNumber,
  };

  static PendingProgress? fromJson(Map<String, dynamic> json) {
    final videoId = json['videoId']?.toString();
    if (videoId == null || videoId.isEmpty) return null;
    return PendingProgress(
      videoId: videoId,
      videoName: json['videoName']?.toString() ?? '',
      animeId: json['animeId']?.toString(),
      animeTitle: json['animeTitle']?.toString(),
      episodeId: json['episodeId']?.toString(),
      progressSeconds: (json['progressSeconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      isCompleted: json['isCompleted'] as bool? ?? false,
      capturedAt: (json['capturedAt'] as num?)?.toInt() ?? 0,
      bangumiAnimeId: (json['bangumiAnimeId'] as num?)?.toInt(),
      episodeNumber: json['episodeNumber']?.toString(),
    );
  }
}

/// Bangumi「看过」同步的独立 outbox。
///
/// 主播放进度和 Bangumi 同步是两条链路；主进度成功不代表 Bangumi
/// 同步成功。失败时不能把整条进度丢掉，也不能阻塞主进度上报。
@immutable
class _BangumiSync {
  const _BangumiSync({
    required this.animeId,
    required this.episodeNumber,
    required this.capturedAt,
  });

  final int animeId;
  final String episodeNumber;
  final int capturedAt;

  String get key => '$animeId:$episodeNumber';

  Map<String, dynamic> toJson() => {
    'animeId': animeId,
    'episodeNumber': episodeNumber,
    'capturedAt': capturedAt,
  };

  static _BangumiSync? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final animeId = (raw['animeId'] as num?)?.toInt();
    final episodeNumber = raw['episodeNumber']?.toString();
    if (animeId == null || episodeNumber == null || episodeNumber.isEmpty) {
      return null;
    }
    return _BangumiSync(
      animeId: animeId,
      episodeNumber: episodeNumber,
      capturedAt: (raw['capturedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 播放进度上报器：在线直报、离线入队、恢复联网后补报。
///
/// 所有公开操作先等待 [_pendingSwitch]，保证切换服务器时不会把旧
/// 服务器的队列写到新 key；发送完成后按 `capturedAt` 校验，只删除
/// 自己发送的那一版进度。
class ProgressReporter {
  ProgressReporter({required this.api});

  /// API 客户端。随服务器切换而更新（不同站的历史互不相通）。
  AniLinkApi api;

  /// 服务器命名空间；不同服务器的待上报队列互不混合。
  String _serverId = '';

  Future<void> setServer(String? serverId) {
    final next = (serverId ?? '').trim().replaceAll(
      RegExp(r'[^A-Za-z0-9_-]'),
      '_',
    );
    if (next == _serverId) return Future<void>.value();

    _pendingSwitch = _pendingSwitch.then((_) async {
      if (next == _serverId) return;

      // 先把旧服务器队列落盘，再切换命名空间。不能只清内存：
      // 在途的 report/flush 仍可能持有旧队列的引用。
      await _ensureLoaded();
      await _persist();

      _serverId = next;
      _queue.clear();
      _bangumiQueue.clear();
      _lastOnlineAt.clear();
      _loaded = false;
      _loading = null;
      _flushing = false;
      _epoch++;
      await _ensureLoaded();
    });
    return _pendingSwitch;
  }

  String get _queueKey => _serverId.isEmpty
      ? 'pending_progress_v1'
      : 'pending_progress_v2_$_serverId';

  String get _bangumiKey => _serverId.isEmpty
      ? 'pending_bangumi_v1'
      : 'pending_bangumi_v2_$_serverId';

  /// 在线直报的最小间隔；同一集在这段时间内只报一次。
  static const int minOnlineIntervalMs = 15000;

  /// 队列上限，防止长期离线把偏好文件撑爆。
  static const int maxEntries = 300;

  final Map<String, PendingProgress> _queue = {};
  final Map<String, _BangumiSync> _bangumiQueue = {};
  final Map<String, int> _lastOnlineAt = {};

  bool _loaded = false;
  bool _flushing = false;
  Future<void>? _loading;
  Future<void> _pendingSwitch = Future<void>.value();
  Future<void> _persistChain = Future<void>.value();
  int _epoch = 0;

  /// 待补报条数（UI 可用来提示「有 N 条进度待同步」）。
  int get pendingCount => _queue.length;
  bool get isFlushing => _flushing;

  Future<void> load() => _ensureLoaded();

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final pending = _loading;
    if (pending != null) {
      await pending;
      return;
    }
    final future = _load();
    _loading = future;
    try {
      await future;
    } finally {
      if (identical(_loading, future)) _loading = null;
    }
  }

  Future<void> _load() async {
    final epoch = _epoch;
    final queueKey = _queueKey;
    final bangumiKey = _bangumiKey;
    final prefs = await SharedPreferences.getInstance();
    if (epoch != _epoch) return;

    final raw = prefs.getString(queueKey);
    final loaded = <String, PendingProgress>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is! Map) continue;
            final item = PendingProgress.fromJson(
              entry.map((k, v) => MapEntry(k.toString(), v)),
            );
            if (item != null) loaded[item.key] = item;
          }
        }
      } on Object catch (error) {
        debugPrint('读取待上报进度失败: $error');
      }
    }

    final rawBangumi = prefs.getString(bangumiKey);
    final loadedBangumi = <String, _BangumiSync>{};
    if (rawBangumi != null && rawBangumi.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawBangumi);
        if (decoded is List) {
          for (final entry in decoded) {
            final item = _BangumiSync.fromJson(entry);
            if (item != null) loadedBangumi[item.key] = item;
          }
        }
      } on Object catch (error) {
        debugPrint('读取待同步 Bangumi 队列失败: $error');
      }
    }

    // 加载期间可能已经切服：旧结果不能写进新命名空间。
    if (epoch != _epoch) return;
    _queue
      ..clear()
      ..addAll(loaded);
    _bangumiQueue
      ..clear()
      ..addAll(loadedBangumi);
    _loaded = true;
  }

  Future<void> _persist() {
    final queueKey = _queueKey;
    final bangumiKey = _bangumiKey;
    final list = _queue.values.toList()
      ..sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
    final keep = list.length > maxEntries
        ? list.sublist(list.length - maxEntries)
        : list;
    if (list.length > maxEntries) {
      final dropped = list.take(list.length - maxEntries).map((e) => e.key);
      for (final key in dropped) {
        _queue.remove(key);
      }
    }
    final bangumiList = _bangumiQueue.values.toList()
      ..sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
    final payload = jsonEncode([for (final item in keep) item.toJson()]);
    final bangumiPayload = jsonEncode([
      for (final item in bangumiList) item.toJson(),
    ]);

    final task = _persistChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(queueKey, payload);
        await prefs.setString(bangumiKey, bangumiPayload);
      } on Object catch (error) {
        debugPrint('写入待上报进度失败: $error');
      }
    });
    _persistChain = task;
    return task;
  }

  /// 上报一条进度。
  ///
  /// [offline] 为 true 时只入队；[force] 跳过在线节流，用于暂停/退出/播完。
  Future<void> report(
    PendingProgress progress, {
    required bool offline,
    bool force = false,
  }) async {
    await _pendingSwitch;
    final epoch = _epoch;
    final requestApi = api;
    await _ensureLoaded();
    if (epoch != _epoch) return;

    final mustSend = force || progress.isCompleted;
    if (offline) {
      _merge(progress);
      await _persist();
      return;
    }

    final last = _lastOnlineAt[progress.key] ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final throttled = now - last < minOnlineIntervalMs;
    if (throttled && !mustSend) {
      _merge(progress);
      await _persist();
      return;
    }

    _lastOnlineAt[progress.key] = now;
    final ok = await _send(progress, requestApi, epoch);
    if (epoch != _epoch) return;

    if (ok) {
      // 发送期间用户可能产生了更新的进度；只删除自己发送的那一版。
      final current = _queue[progress.key];
      if (current != null && current.capturedAt == progress.capturedAt) {
        _queue.remove(progress.key);
      }
    } else {
      _merge(progress);
    }
    await _persist();
  }

  void _merge(PendingProgress progress) {
    final existing = _queue[progress.key];
    if (existing == null) {
      _queue[progress.key] = progress;
      return;
    }

    final newer = existing.capturedAt <= progress.capturedAt
        ? progress
        : existing;
    final older = identical(newer, progress) ? existing : progress;
    _queue[progress.key] = newer.copyWith(
      bangumiAnimeId: newer.bangumiAnimeId ?? older.bangumiAnimeId,
      episodeNumber: newer.episodeNumber ?? older.episodeNumber,
      isCompleted: existing.isCompleted || progress.isCompleted,
    );
  }

  /// 真正发一次主进度请求。返回是否成功（可移出队列）。
  Future<bool> _send(
    PendingProgress progress,
    AniLinkApi requestApi,
    int epoch,
  ) async {
    if (int.tryParse(progress.videoId) == null) {
      debugPrint('丢弃无效 videoId 的待上报进度: ${progress.videoId}');
      return true;
    }
    try {
      await requestApi.reportPlayProgress(
        videoId: progress.videoId,
        videoName: progress.videoName,
        animeId: progress.animeId,
        animeTitle: progress.animeTitle,
        episodeId: progress.episodeId,
        progressSeconds: progress.progressSeconds,
        durationSeconds: progress.durationSeconds,
        isCompleted: progress.isCompleted,
      );
    } on Object catch (error) {
      debugPrint('上报播放进度失败: $error');
      return false;
    }

    final animeId = progress.bangumiAnimeId;
    final number = progress.episodeNumber;
    if (epoch == _epoch &&
        progress.isCompleted &&
        animeId != null &&
        number != null) {
      final sync = _BangumiSync(
        animeId: animeId,
        episodeNumber: number,
        capturedAt: progress.capturedAt,
      );
      final existing = _bangumiQueue[sync.key];
      if (existing == null || existing.capturedAt <= sync.capturedAt) {
        _bangumiQueue[sync.key] = sync;
      }
    }
    return true;
  }

  /// 把离线积压的主进度和 Bangumi 同步分别补报。
  Future<void> flushPending() async {
    await _pendingSwitch;
    final epoch = _epoch;
    final requestApi = api;
    await _ensureLoaded();
    if (epoch != _epoch) return;
    if (_flushing) return;
    _flushing = true;
    try {
      final items = _queue.values.toList()
        ..sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
      for (final item in items) {
        if (epoch != _epoch) return;
        final current = _queue[item.key];
        if (current == null || current.capturedAt != item.capturedAt) continue;
        if (await _send(item, requestApi, epoch)) {
          if (epoch != _epoch) return;
          if (_queue[item.key]?.capturedAt == item.capturedAt) {
            _queue.remove(item.key);
          }
          await _persist();
        } else {
          // 一次失败通常意味着网络还是不通，后面的不用再试了。
          break;
        }
      }
      await _flushBangumi(epoch, requestApi);
    } finally {
      if (epoch == _epoch) _flushing = false;
    }
  }

  Future<void> _flushBangumi(int epoch, AniLinkApi requestApi) async {
    if (_bangumiQueue.isEmpty) return;
    final items = _bangumiQueue.values.toList()
      ..sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
    for (final item in items) {
      if (epoch != _epoch) return;
      try {
        await requestApi.syncEpisodeWatched(
          animeId: item.animeId,
          episodeNumber: item.episodeNumber,
        );
        if (epoch != _epoch) return;
        _bangumiQueue.remove(item.key);
        await _persist();
      } on Object catch (error) {
        debugPrint('同步 Bangumi 看过失败: $error');
        break;
      }
    }
  }
}
