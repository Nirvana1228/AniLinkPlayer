import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/anime_detail.dart';
import '../models/episode_item.dart';
import '../utils/image_source.dart';
import 'system_channel.dart';

/// 一条已缓存的剧集。
///
/// 只存**离线可用的最小必要信息**：视频文件路径、弹幕 XML 路径、
/// 字幕文件路径、以及这一集的时长/分辨率等展示字段。
/// 不存整份 `raw-json`——那是几 MB 的 HTML/日文原名混合物，
/// 每集复制一份会把下载中心的表情打爆。
@immutable
class CachedEpisode {
  const CachedEpisode({
    required this.videoId,
    required this.episodeTitle,
    this.episodeId,
    this.fileName,
    this.videoPath,
    this.danmakuPath,
    this.subtitlePaths = const [],
    this.durationMs,
    this.width,
    this.height,
    this.sizeBytes = 0,
    this.danmakuBytes = 0,
    this.downloadedAt,
  });

  /// 媒体文件主键（服务端 `/api/v1/stream/id/{id}`）。
  final String videoId;

  /// 「第9话 驹絽与动物园」这类集名。
  final String episodeTitle;

  /// 弹幕库 id（发弹幕 / 拉弹幕用）。
  final int? episodeId;
  final String? fileName;

  /// 本地视频文件绝对路径；null 表示只缓存了元数据（未下视频）。
  final String? videoPath;

  /// 本地弹幕 XML 路径。
  final String? danmakuPath;

  /// 本地字幕文件路径列表（`<id>.ass` 等）。
  final List<String> subtitlePaths;

  final int? durationMs;
  final int? width;
  final int? height;

  /// 视频文件字节数（进度条/占用统计用）。
  final int sizeBytes;

  /// 弹幕 XML 字节数。
  final int danmakuBytes;

  final DateTime? downloadedAt;

  bool get hasVideo => videoPath != null;
  bool get hasDanmaku => danmakuPath != null;
  bool get hasSubtitles => subtitlePaths.isNotEmpty;

  CachedEpisode copyWith({
    String? videoPath,
    String? danmakuPath,
    List<String>? subtitlePaths,
    int? sizeBytes,
    int? danmakuBytes,
    DateTime? downloadedAt,
  }) {
    return CachedEpisode(
      videoId: videoId,
      episodeTitle: episodeTitle,
      episodeId: episodeId,
      fileName: fileName,
      videoPath: videoPath ?? this.videoPath,
      danmakuPath: danmakuPath ?? this.danmakuPath,
      subtitlePaths: subtitlePaths ?? this.subtitlePaths,
      durationMs: durationMs,
      width: width,
      height: height,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      danmakuBytes: danmakuBytes ?? this.danmakuBytes,
      downloadedAt: downloadedAt ?? this.downloadedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'episodeTitle': episodeTitle,
    'episodeId': episodeId,
    'fileName': fileName,
    'videoPath': videoPath,
    'danmakuPath': danmakuPath,
    'subtitlePaths': subtitlePaths,
    'durationMs': durationMs,
    'width': width,
    'height': height,
    'sizeBytes': sizeBytes,
    'danmakuBytes': danmakuBytes,
    'downloadedAt': downloadedAt?.toIso8601String(),
  };

  static CachedEpisode? fromJson(Map<String, dynamic> json) {
    final videoId = json['videoId']?.toString();
    if (videoId == null || videoId.isEmpty) return null;
    return CachedEpisode(
      videoId: videoId,
      episodeTitle: json['episodeTitle']?.toString() ?? '',
      episodeId: asIntLoose(json['episodeId']),
      fileName: json['fileName']?.toString(),
      videoPath: json['videoPath']?.toString(),
      danmakuPath: json['danmakuPath']?.toString(),
      subtitlePaths: [
        for (final path
            in (json['subtitlePaths'] is List)
                ? json['subtitlePaths'] as List
                : const [])
          if (path != null) path.toString(),
      ],
      durationMs: asIntLoose(json['durationMs']),
      width: asIntLoose(json['width']),
      height: asIntLoose(json['height']),
      sizeBytes: asIntLoose(json['sizeBytes']) ?? 0,
      danmakuBytes: asIntLoose(json['danmakuBytes']) ?? 0,
      downloadedAt: DateTime.tryParse(json['downloadedAt']?.toString() ?? '')
          ?.toLocal(),
    );
  }

  /// 转回播放页需要的 [EpisodeItem]。
  EpisodeItem toEpisodeItem({required String animeId, String? animeTitle}) {
    return EpisodeItem(
      id: videoId,
      animeId: animeId,
      episodeTitle: episodeTitle,
      animeTitle: animeTitle,
      episodeId: episodeId,
      fileName: fileName,
      duration: durationMs,
      width: width,
      height: height,
    );
  }

  static int? asIntLoose(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }
}

/// 一个已缓存的番剧（离线详情页的全部数据）。
///
/// 字段是 `AnimeDetail` 的**必要子集**：足够把详情页完整画出来，
/// 但不含预告片、相关作品、外部链接这些「在线才有意义」的东西。
@immutable
class CachedAnime {
  const CachedAnime({
    required this.animeId,
    required this.title,
    this.subtitle,
    this.coverUrl,
    this.summary,
    this.typeDescription,
    this.rating,
    this.season,
    this.totalEpisodes,
    this.tags = const [],
    this.metadata = const [],
    this.episodes = const [],
    this.cachedAt,
    this.detailJson,
  });

  final int animeId;
  final String title;

  /// 副标题（多语言标题里的第二条）。
  final String? subtitle;

  /// 封面。**下载器写进来的是本地文件绝对路径**（`<animeId>/cover.jpg`），
  /// 不是远程 URL——字段名沿用旧名是为了兼容已经下好的缓存。
  /// 需要严格区分时用 [localCoverPath]。
  final String? coverUrl;
  final String? summary;
  final String? typeDescription;
  final double? rating;

  /// 「2026年10月」。
  final String? season;

  /// 「话数: 12」里的 12。
  final String? totalEpisodes;

  final List<String> tags;
  final List<String> metadata;
  final List<CachedEpisode> episodes;
  final DateTime? cachedAt;

  /// 完整的 `AnimeDetail` 原始 JSON。
  ///
  /// 离线打开详情页时用它重建 [AnimeDetail]，这样页面代码完全不用分叉
  /// （同一套渲染逻辑吃在线/离线两份数据）。体积约 20~60 KB/部，
  /// 相对视频文件可以忽略。
  final Map<String, dynamic>? detailJson;

  /// 已占用的磁盘空间。
  ///
  /// **只算真正下载完成的集**：`sizeBytes` 现在会预先填入服务端声明的
  /// 体积（给「需要多少空间」用），把它一起求和会让占用统计虚高。
  int get totalBytes => episodes
      .where((e) => e.hasVideo)
      .fold(0, (sum, e) => sum + e.sizeBytes + e.danmakuBytes);

  /// 全部剧集下载完预计需要多少空间（含尚未下载的集）。
  int get estimatedBytes => episodes.fold(
    0,
    (sum, e) => sum + (e.hasVideo ? e.sizeBytes + e.danmakuBytes : e.sizeBytes),
  );

  /// 落盘后的封面路径；没缓存封面或存的是远程 URL 时返回 null。
  String? get localCoverPath {
    final value = coverUrl;
    if (value == null || value.isEmpty) return null;
    return isLocalImageSource(value) ? localPathOf(value) : null;
  }

  int get downloadedCount => episodes.where((e) => e.hasVideo).length;

  bool get isComplete =>
      episodes.isNotEmpty && episodes.every((e) => e.hasVideo);

  CachedAnime copyWith({
    List<CachedEpisode>? episodes,
    DateTime? cachedAt,
    Map<String, dynamic>? detailJson,
  }) {
    return CachedAnime(
      animeId: animeId,
      title: title,
      subtitle: subtitle,
      coverUrl: coverUrl,
      summary: summary,
      typeDescription: typeDescription,
      rating: rating,
      season: season,
      totalEpisodes: totalEpisodes,
      tags: tags,
      metadata: metadata,
      episodes: episodes ?? this.episodes,
      cachedAt: cachedAt ?? this.cachedAt,
      detailJson: detailJson ?? this.detailJson,
    );
  }

  Map<String, dynamic> toJson() => {
    'animeId': animeId,
    'title': title,
    'subtitle': subtitle,
    'coverUrl': coverUrl,
    'summary': summary,
    'typeDescription': typeDescription,
    'rating': rating,
    'season': season,
    'totalEpisodes': totalEpisodes,
    'tags': tags,
    'metadata': metadata,
    'episodes': episodes.map((e) => e.toJson()).toList(growable: false),
    'cachedAt': cachedAt?.toIso8601String(),
    'detailJson': detailJson,
  };

  static CachedAnime? fromJson(Map<String, dynamic> json) {
    final animeId = CachedEpisode.asIntLoose(json['animeId']);
    if (animeId == null) return null;
    final detailJson = json['detailJson'];
    return CachedAnime(
      animeId: animeId,
      title: json['title']?.toString() ?? '未知番剧',
      subtitle: json['subtitle']?.toString(),
      coverUrl: json['coverUrl']?.toString(),
      summary: json['summary']?.toString(),
      typeDescription: json['typeDescription']?.toString(),
      rating: (json['rating'] as num?)?.toDouble(),
      season: json['season']?.toString(),
      totalEpisodes: json['totalEpisodes']?.toString(),
      tags: [
        for (final tag
            in (json['tags'] is List) ? json['tags'] as List : const [])
          if (tag != null) tag.toString(),
      ],
      metadata: [
        for (final item
            in (json['metadata'] is List) ? json['metadata'] as List : const [])
          if (item != null) item.toString(),
      ],
      episodes: [
        for (final raw
            in (json['episodes'] is List) ? json['episodes'] as List : const [])
          if (raw is Map)
            ?CachedEpisode.fromJson(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            ),
      ],
      cachedAt: DateTime.tryParse(json['cachedAt']?.toString() ?? '')
          ?.toLocal(),
      detailJson: detailJson is Map
          ? detailJson.map((k, v) => MapEntry(k.toString(), v))
          : null,
    );
  }

  /// 用缓存重建 [AnimeDetail]（离线详情页用）。
  ///
  /// ## 必须剥掉 `bangumi` 这一层
  ///
  /// 下载时存的是 `/api/animes/{id}/raw-json` 的 **`data` 原文**，
  /// 形如 `{bangumi: {animeTitle, titles, metadata, ...}, ...}`。
  /// 而 `AnimeDetail.fromJson` 要的是**内层**那个 `bangumi` 对象。
  ///
  /// 直接把外层塞进去的后果是：所有字段都读不到，标题变成
  /// 「未知番剧」、评分「暂无评分」、简介空白——离线详情页看起来
  /// 像缓存坏了，其实只是少剥了一层。
  AnimeDetail? toAnimeDetail() {
    final json = detailJson;
    if (json == null) return null;
    try {
      // 兼容两种形态：包了 `bangumi` 的（正常）与已经是内层的（旧缓存）。
      final inner = json['bangumi'];
      final payload = inner is Map
          ? inner.map((k, v) => MapEntry(k.toString(), v))
          : json;
      final detail = AnimeDetail.fromJson(payload);

      // 封面换成落盘的本地文件。
      //
      // raw-json 里的 `imageUrl` 是远程地址，断网时 `Image.network` 只会
      // 渲染成灰色占位——这正是「真离线下封面一片灰」的直接原因。
      // 下载器其实已经把封面存成 `cover.jpg` 了，把地址换成它即可，
      // 页面代码一行都不用分叉（`RemoteImage` 认本地路径）。
      final localCover = localCoverPath;
      if (localCover != null && File(localCover).existsSync()) {
        return detail.copyWith(imageUrl: localCover);
      }
      return detail;
    } on Object {
      return null;
    }
  }
}

/// 合并新旧缓存条目：保留已下载剧集和已有离线元数据。
///
/// 新一次下载可能只带剧集列表（没有 detailJson），此时不能把旧的
/// 封面、简介、raw-json 清掉。
@visibleForTesting
CachedAnime mergeCachedAnime(CachedAnime existing, CachedAnime incoming) {
  return CachedAnime(
    animeId: incoming.animeId,
    title: incoming.title,
    subtitle: incoming.subtitle ?? existing.subtitle,
    coverUrl: incoming.coverUrl ?? existing.coverUrl,
    summary: incoming.summary ?? existing.summary,
    typeDescription: incoming.typeDescription ?? existing.typeDescription,
    rating: incoming.rating ?? existing.rating,
    season: incoming.season ?? existing.season,
    totalEpisodes: incoming.totalEpisodes ?? existing.totalEpisodes,
    tags: incoming.tags.isEmpty ? existing.tags : incoming.tags,
    metadata: incoming.metadata.isEmpty ? existing.metadata : incoming.metadata,
    episodes: [
      for (final episode in incoming.episodes)
        existing.episodes.firstWhere(
          (old) => old.videoId == episode.videoId,
          orElse: () => episode,
        ),
      // 已经在本地、这次却没出现在新列表里的集：原样保留。
      for (final old in existing.episodes)
        if (!incoming.episodes.any((e) => e.videoId == old.videoId)) old,
    ],
    cachedAt: DateTime.now(),
    detailJson: incoming.detailJson ?? existing.detailJson,
  );
}

/// iOS 更新或重签后容器 UUID 可变。索引只保存文件名，读取旧版绝对
/// 路径时也只接受当前服务器及番剧的子文件，不改动原始详情 JSON。
void mapIosCachePaths(
  Map<String, dynamic> anime,
  String root, {
  required bool reading,
}) {
  final id = CachedEpisode.asIntLoose(anime['animeId']);
  if (id == null) return;
  final namespace = root.split('/').last;
  String? local(Object? value) {
    if (value is! String) return null;
    final path = localPathOf(value);
    final name = path.split('/').last;
    if (!RegExp(r'^[a-zA-Z0-9_-]+\.[a-zA-Z0-9_-]+$').hasMatch(name)) {
      return null;
    }
    if (path != name && !path.endsWith('/$namespace/$id/$name')) return null;
    return reading ? '$root/$id/$name' : name;
  }

  final cover = anime['coverUrl'];
  if (cover is String &&
      !cover.startsWith('https://') &&
      !cover.startsWith('http://') &&
      !cover.startsWith('/api/') &&
      !cover.startsWith('//')) {
    anime['coverUrl'] = local(cover);
  }
  final episodes = anime['episodes'];
  if (episodes is! List) return;
  for (final episode in episodes.whereType<Map>()) {
    episode['videoPath'] = local(episode['videoPath']);
    episode['danmakuPath'] = local(episode['danmakuPath']);
    final subtitles = episode['subtitlePaths'];
    if (subtitles is List) {
      episode['subtitlePaths'] = subtitles
          .map(local)
          .whereType<String>()
          .toList();
    }
  }
}

/// 下载中心的存储层。
///
/// ## 目录结构
///
/// ```text
/// <root>/
///   index.json                       全部番剧的索引（一条 CachedAnime 摘要）
///   <animeId>/
///     detail.json                    raw-json 原始 JSON
///     anime.json                     本条 CachedAnime 的完整快照
///     cover.jpg                      封面（离线时没有网络也能显示）
///     <videoId>.mp4                  视频
///     <videoId>.xml                  弹幕
///     <videoId>_<subtitleId>.ass     字幕
/// ```
///
/// **索引与内容分离**：`index.json` 只放摘要（标题/封面路径/集数/占用），
/// 打开下载中心时读这一个文件就能画完整个列表，不必逐个目录 stat。
///
/// ## 为什么用文件而不是数据库
///
/// 需求里明确要「用户可以手动指定目录」，而 Android 的 SAF 目录在
/// sqlite（sqflite）里是不可靠的——`getExternalFilesDirs` 与用户选的
/// tree uri 混用会让路径失效。整包 JSON + 普通文件永远能跟着目录走，
/// 用户把目录挪到 SD 卡或退到云盘同步目录，数据也还是完整的一坨。
class DownloadStore extends ChangeNotifier {
  DownloadStore._(this._base, this._serverId);

  /// 用户选择的缓存根目录（与服务器无关的父目录）。
  Directory _base;

  /// 当前服务器命名空间；实际数据在 `<base>/<serverId>/` 下。
  String _serverId;

  Directory get _root =>
      Directory('${_base.path}/${_serverId.isEmpty ? '_default' : _serverId}');

  bool _busy = false;

  final Map<int, CachedAnime> _anime = {};
  final Map<int, (int done, int total, String? label)> _progress = {};

  static const String _indexFileName = 'index.json';
  static const String _prefsKey = 'download_root_v2';

  Future<void> _writeChain = Future<void>.value();

  Directory get root => _root;
  bool get isBusy => _busy;

  /// 当前缓存所属的服务器命名空间（空串表示默认/本地命名空间）。
  String get serverId => _serverId;

  Directory get baseDirectory => _base;

  List<CachedAnime> get animes {
    final list = _anime.values.toList()
      ..sort(
        (a, b) => (b.cachedAt ?? DateTime(1970)).compareTo(
          a.cachedAt ?? DateTime(1970),
        ),
      );
    return list;
  }

  CachedAnime? byId(int animeId) => _anime[animeId];

  int get totalBytes => _anime.values.fold(0, (sum, a) => sum + a.totalBytes);

  (int done, int total, String? label)? progressOf(int animeId) =>
      _progress[animeId];

  static String _normalizeServerId(String? serverId) {
    final value = serverId?.trim() ?? '';
    if (value.isEmpty) return '';
    return value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  }

  static Future<Directory> _resolveBase() async {
    if (SystemChannel.isIOS) {
      final base = await defaultBaseRoot();
      await base.create(recursive: true);
      await SystemChannel.excludeDownloadsFromBackup();
      return base;
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    var base = await defaultBaseRoot();
    if (saved != null && saved.isNotEmpty) {
      final candidate = Directory(saved);
      if (await candidate.exists()) base = candidate;
    }
    await base.create(recursive: true);
    return base;
  }

  static Future<DownloadStore> load({String? serverId}) async {
    final base = await _resolveBase();
    final store = DownloadStore._(base, _normalizeServerId(serverId));
    await store._readIndex();
    return store;
  }

  /// 扫描缓存根目录下所有服务器命名空间。
  ///
  /// 服务器被删除后其命名空间不再出现在服务器列表中，但磁盘上的
  /// 视频/弹幕/字幕仍然可播放、可删除。下载中心用这个入口把「已删除
  /// 服务器留下的缓存」和其它服务器的缓存一起展示，避免变成不可见
  /// 的孤儿文件。传入 [excludeServerId] 跳过当前已由 `AppScope.downloads`
  /// 持有的命名空间。
  static Future<List<DownloadStore>> loadAllNamespaces({
    String? excludeServerId,
  }) async {
    final base = await _resolveBase();
    final exclude = _normalizeServerId(excludeServerId);
    final stores = <DownloadStore>[];
    try {
      await for (final entity in base.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final dirName = entity.uri.pathSegments.lastWhere(
          (segment) => segment.isNotEmpty,
        );
        final namespace = dirName == '_default' ? '' : dirName;
        if (namespace == exclude) continue;
        final store = DownloadStore._(base, namespace);
        await store._readIndex();
        if (store._anime.isNotEmpty) stores.add(store);
      }
    } on Object catch (error) {
      debugPrint('扫描下载命名空间失败: $error');
    }
    return stores;
  }

  /// 默认的父目录（实际每个服务器取其下 `<serverId>/` 子目录）。
  static Future<Directory> defaultBaseRoot() async {
    if (!SystemChannel.isIOS) {
      try {
        final base = await getExternalStorageDirectory();
        if (base != null) {
          return Directory('${base.path}/anilink_downloads');
        }
      } on Object {
        // 无外部存储的机型回落到内部支持目录。
      }
    }
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/anilink_downloads');
  }

  /// 切换服务器命名空间并重载该服务器的索引。
  Future<void> switchServer(String? serverId) async {
    final next = _normalizeServerId(serverId);
    if (next == _serverId) return;
    // 正在迁移缓存目录时不能静默放弃切服，否则 API 已切到新服务器、
    // 下载索引却还停在旧命名空间。等迁移结束再切。
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (next == _serverId) return;
    _serverId = next;
    _progress.clear();
    await _readIndex();
    notifyListeners();
  }

  /// 供下拉刷新使用：重新读取索引并通知 UI。
  Future<void> reload() async {
    await _readIndex();
    notifyListeners();
  }

  Future<void> changeRoot(String path, {bool moveExisting = true}) async {
    if (_busy) return;
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed.contains('://')) {
      throw ArgumentError.value(path, 'path', '必须是本机文件系统路径');
    }
    final nextBase = Directory(trimmed);
    if (nextBase.path == _base.path) return;

    _busy = true;
    notifyListeners();
    try {
      await nextBase.create(recursive: true);
      if (moveExisting) {
        // 移动整个父目录，保留所有服务器的缓存，而不是只搬当前服务器。
        await _moveDirectory(_base, nextBase);
      }
      _base = nextBase;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, nextBase.path);
      await _readIndex();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  static Future<void> _moveDirectory(Directory from, Directory to) async {
    if (!await from.exists()) return;
    await to.create(recursive: true);
    final entries = await from.list().toList();
    for (final entity in entries) {
      final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final target = '${to.path}/$name';
      try {
        await entity.rename(target);
      } on FileSystemException {
        if (entity is File) {
          await entity.copy(target);
          await entity.delete();
        } else if (entity is Directory) {
          await _copyDirectory(entity, Directory(target));
          await entity.delete(recursive: true);
        }
      }
    }
  }

  static Future<void> _copyDirectory(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final entity in from.list()) {
      final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (entity is File) {
        await entity.copy('${to.path}/$name');
      } else if (entity is Directory) {
        await _copyDirectory(entity, Directory('${to.path}/$name'));
      }
    }
  }

  File get _indexFile => File('${_root.path}/$_indexFileName');

  Future<void> _readIndex() async {
    _anime.clear();
    try {
      if (!await _indexFile.exists()) return;
      final raw = await _indexFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final list = decoded['animes'];
      if (list is! List) return;
      for (final entry in list) {
        if (entry is! Map) continue;
        final data = entry.map((k, v) => MapEntry(k.toString(), v));
        if (SystemChannel.isIOS) {
          mapIosCachePaths(data, _root.path, reading: true);
        }
        final anime = CachedAnime.fromJson(data);
        if (anime != null) _anime[anime.animeId] = anime;
      }
    } on Object catch (error) {
      debugPrint('读取下载索引失败: $error');
    }
  }

  /// 原子写：临时文件 + rename，并按调用顺序串行，避免并发写坏索引。
  Future<void> _writeIndex() {
    final file = _indexFile;
    final payload = jsonEncode({
      'version': 1,
      'animes': _anime.values
          .map((anime) {
            final data = anime.toJson();
            if (SystemChannel.isIOS) {
              mapIosCachePaths(data, _root.path, reading: false);
            }
            return data;
          })
          .toList(growable: false),
    });
    final task = _writeChain.then((_) async {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(payload, flush: true);
      try {
        await temp.rename(file.path);
      } on FileSystemException {
        // Windows 等平台在目标存在时可能拒绝 rename；仅在失败后删除，
        // 避免崩溃窗口里出现“目标已删、临时文件未改名”的空档。
        if (await file.exists()) await file.delete();
        await temp.rename(file.path);
      }
    });
    _writeChain = task.catchError((Object error, StackTrace stack) {
      debugPrint('写入下载索引失败: $error');
    });
    return task;
  }

  static String _safeSegment(String value, String name) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(trimmed)) {
      throw ArgumentError.value(value, name, '非法文件标识');
    }
    return trimmed;
  }

  static const Set<String> _subtitleFormats = {
    'ass',
    'ssa',
    'srt',
    'vtt',
    'sub',
    'sup',
  };

  Directory animeDir(int animeId) => Directory('${_root.path}/$animeId');

  File videoFile(int animeId, String videoId, String extension) => File(
    '${animeDir(animeId).path}/${_safeSegment(videoId, 'videoId')}.'
    '${_safeSegment(extension.toLowerCase(), 'extension')}',
  );

  File danmakuFile(int animeId, String videoId) =>
      File('${animeDir(animeId).path}/${_safeSegment(videoId, 'videoId')}.xml');

  File subtitleFile(
    int animeId,
    String videoId,
    String subtitleId,
    String format,
  ) {
    final ext = format.trim().toLowerCase();
    final safeFormat = _subtitleFormats.contains(ext) ? ext : 'ass';
    return File(
      '${animeDir(animeId).path}/${_safeSegment(videoId, 'videoId')}_'
      '${_safeSegment(subtitleId, 'subtitleId')}.$safeFormat',
    );
  }

  File coverFile(int animeId) => File('${animeDir(animeId).path}/cover.jpg');

  File detailFile(int animeId) => File('${animeDir(animeId).path}/detail.json');

  Future<void> ensureAnimeDir(int animeId) =>
      animeDir(animeId).create(recursive: true);

  // ---------------------------------------------------------------------------
  // 写入
  // ---------------------------------------------------------------------------

  /// 保存/更新一部番剧的缓存条目（保留已有剧集的下载状态）。
  ///
  /// ## 必须把「不在新列表里」的旧剧集也留下
  ///
  /// 调用方（下载器）每次只传「这一批还剩的集 + 当前这一集」，因为它
  /// 是按队列逐集推进的。如果这里直接用传入的列表替换，**已经下完的集
  /// 会被从索引里抹掉**——表现就是「整季下完只剩最后一集」，
  /// 而磁盘上的 mp4 明明都在。所以合并方向是「新列表为准 + 旧列表补齐」。
  Future<void> upsertAnime(CachedAnime anime) async {
    final existing = _anime[anime.animeId];
    _anime[anime.animeId] = existing == null
        ? anime.copyWith(cachedAt: DateTime.now())
        : mergeCachedAnime(existing, anime);
    await _writeIndex();
    notifyListeners();
  }

  /// 更新单集缓存状态。
  Future<void> updateEpisode(int animeId, CachedEpisode episode) async {
    final anime = _anime[animeId];
    if (anime == null) return;
    final list = [...anime.episodes];
    final index = list.indexWhere((e) => e.videoId == episode.videoId);
    if (index >= 0) {
      list[index] = episode;
    } else {
      list.add(episode);
    }
    _anime[animeId] = anime.copyWith(episodes: list);
    await _writeIndex();
    notifyListeners();
  }

  /// 删除一部番剧的全部缓存。
  Future<void> removeAnime(int animeId) async {
    _anime.remove(animeId);
    await _writeIndex();
    try {
      final dir = animeDir(animeId);
      if (await dir.exists()) await dir.delete(recursive: true);
    } on Object catch (error) {
      debugPrint('删除缓存目录失败: $error');
    }
    notifyListeners();
  }

  /// 只删某一集（视频 + 弹幕 + 字幕），保留番剧条目。
  Future<void> removeEpisode(int animeId, String videoId) async {
    final anime = _anime[animeId];
    if (anime == null) return;
    final target = anime.episodes.firstWhere(
      (e) => e.videoId == videoId,
      orElse: () => const CachedEpisode(videoId: '', episodeTitle: ''),
    );
    if (target.videoId.isEmpty) return;

    for (final path in [
      target.videoPath,
      target.danmakuPath,
      ...target.subtitlePaths,
    ]) {
      if (path == null) continue;
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } on Object catch (error) {
        debugPrint('删除缓存文件失败 $path: $error');
      }
    }

    final list = anime.episodes
        .map(
          (e) => e.videoId == videoId
              ? CachedEpisode(
                  videoId: e.videoId,
                  episodeTitle: e.episodeTitle,
                  episodeId: e.episodeId,
                  fileName: e.fileName,
                  durationMs: e.durationMs,
                  width: e.width,
                  height: e.height,
                )
              : e,
        )
        .toList(growable: false);
    _anime[animeId] = anime.copyWith(episodes: list);
    await _writeIndex();
    notifyListeners();
  }

  /// 更新某一集的弹幕（「手动更新弹幕」用）。
  Future<void> replaceDanmaku(int animeId, String videoId, String xml) async {
    final anime = _anime[animeId];
    if (anime == null) return;
    final file = danmakuFile(animeId, videoId);
    await file.parent.create(recursive: true);
    await file.writeAsString(xml, flush: true);
    final bytes = await file.length();

    final index = anime.episodes.indexWhere((e) => e.videoId == videoId);
    if (index < 0) return;
    final list = [...anime.episodes];
    list[index] = list[index].copyWith(
      danmakuPath: file.path,
      danmakuBytes: bytes,
    );
    _anime[animeId] = anime.copyWith(episodes: list);
    await _writeIndex();
    notifyListeners();
  }

  /// 设置某一集的下载进度标签（下载中的临时状态，不落盘）。
  void setProgress(int animeId, int done, int total, {String? label}) {
    _progress[animeId] = (done, total, label);
    notifyListeners();
  }

  void clearProgress(int animeId) {
    _progress.remove(animeId);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // 读取（播放器用）
  // ---------------------------------------------------------------------------

  /// 找一集已缓存且**视频文件确实存在**的记录。
  ///
  /// 只查索引不够：用户可能在文件管理器里删了视频，索引还留着记录。
  /// 播放入口不能因此播一个不存在的文件。
  Future<CachedEpisode?> findPlayableEpisode(
    int animeId,
    String videoId,
  ) async {
    final anime = _anime[animeId];
    if (anime == null) return null;
    for (final episode in anime.episodes) {
      if (episode.videoId != videoId) continue;
      final path = episode.videoPath;
      if (path == null) return null;
      if (await File(path).exists()) return episode;
      return null;
    }
    return null;
  }
}

/// 下载中心展示的一条缓存及其所属命名空间。
@immutable
class DownloadEntry {
  const DownloadEntry({required this.store, required this.anime});

  final DownloadStore store;
  final CachedAnime anime;

  String get key => '${store.serverId}:${anime.animeId}';
  int get animeId => anime.animeId;
}
