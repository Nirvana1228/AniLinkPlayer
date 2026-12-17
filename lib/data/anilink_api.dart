import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/anime_detail.dart';
import '../models/anime_item.dart';
import '../models/bangumi_comment.dart';
import '../models/catalog.dart';
import '../models/episode_item.dart';
import '../models/json_value.dart';
import '../models/paged.dart';
import '../models/site_info.dart';
import '../models/trending.dart';
import '../models/user_profile.dart';

/// AniLinkService 客户端。
///
/// 只依赖免登录可访问的接口（NAS 部署实测全部可用）：
/// * `GET /api/v1/library`                  媒体库列表
/// * `GET /api/v1/stream/id/{id}`           视频流（支持 Range）
/// * `GET /api/v1/comment/id/{id}`          弹幕 XML
/// * `GET /api/animes/{animeId}/raw-json`   番剧元数据（简介/评分/标签/推荐）
/// * `GET /api/animes/{animeId}/episodes`   本地剧集列表
/// * `GET /api/bangumi/subjects/{id}/comments`  番剧吐槽箱
/// * `GET /api/bangumi/episodes/comments`       单集吐槽
///
/// 所有请求共享一个 [http.Client]，由 [dispose] 统一关闭，避免连接池泄漏。
class AniLinkApi {
  AniLinkApi({
    required String baseUrl,
    http.Client? client,
    String? Function()? tokenProvider,
    Future<String?> Function()? onUnauthorized,
    this.serverId,
    String? Function()? tokenHeaderProvider,
  }) : _baseUrl = _normalize(baseUrl),
       _client = client ?? http.Client(),
       // 命名参数无法直接赋值给私有字段。
       // ignore: prefer_initializing_formals
       _tokenProvider = tokenProvider,
       // ignore: prefer_initializing_formals
       _onUnauthorized = onUnauthorized,
       // ignore: prefer_initializing_formals
       _tokenHeaderProvider = tokenHeaderProvider;

  final String _baseUrl;
  final http.Client _client;

  /// 所属服务器 id（用于日志与跨站保护；无服务器上下文时为 null）。
  final String? serverId;

  final String? Function()? _tokenProvider;

  /// 401 时请求外部续签；返回新 token 或 null。
  final Future<String?> Function()? _onUnauthorized;

  final String? Function()? _tokenHeaderProvider;

  bool _disposed = false;

  /// 服务端下发的 token 头名。默认值 `ani-link-token`，登录响应里的
  /// `tokenName` 会覆盖它；按实例保存，绝不跨服务器共享。
  static const String tokenHeader = 'ani-link-token';

  String? _learnedTokenHeader;
  String? get learnedTokenHeader => _learnedTokenHeader;

  String get effectiveTokenHeader =>
      _tokenHeaderProvider?.call()?.trim().isNotEmpty == true
      ? _tokenHeaderProvider!.call()!.trim()
      : (_learnedTokenHeader ?? tokenHeader);

  Map<String, String> _headers({bool json = false, String? overrideToken}) {
    final headers = <String, String>{};
    if (json) headers['Content-Type'] = 'application/json';
    final token = overrideToken ?? _tokenProvider?.call();
    if (token != null && token.isNotEmpty) {
      headers[effectiveTokenHeader] = token;
    }
    return headers;
  }

  /// 供播放器/下载器等外部组件直连时使用。
  Map<String, String> get authHeaders => _headers();

  static bool _isSuccessStatus(int statusCode) =>
      statusCode >= 200 && statusCode < 300;

  bool _shouldRefresh(int statusCode, String? token) =>
      statusCode == 401 && token != null && token.isNotEmpty;

  static String _normalize(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return url;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  String get baseUrl => _baseUrl;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$_baseUrl$path').replace(queryParameters: query);

  /// 视频流地址（交给播放器直接请求，支持 Range seek）。
  String streamUrl(String mediaId) => '$_baseUrl/api/v1/stream/id/$mediaId';

  /// 弹幕 XML 地址。
  String danmakuUrl(String mediaId) =>
      '$_baseUrl/api/v1/comment/id/$mediaId?withRelated=true';

  /// 字幕文件下载地址（`GET /api/subtitles/{id}/download`）。
  ///
  /// 这是网页端播放器拉字幕用的地址：不带 token 也能取（实测 200），
  /// 所以下载中心可以在未登录状态下缓存字幕。
  String subtitleDownloadUrl(int subtitleId) =>
      '$_baseUrl/api/subtitles/$subtitleId/download';

  /// 把接口里的相对资源路径补成绝对地址。
  String resolveUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    if (path.startsWith('/')) return '$_baseUrl$path';
    return '$_baseUrl/$path';
  }

  /// 统一的 JSON 请求。返回 `data` 字段内容。
  ///
  /// 后端统一包一层 `{code, msg, data}`，这里统一拆包并做错误映射，
  /// 调用方不必重复写样板代码。
  ///
  /// 401 会触发一次自动续签并重放（见 [AuthManager]）。重放只做一次：
  /// 换了新 token 还是 401，说明问题不在 token 上（权限/接口不对），
  /// 继续重试只会把登录接口打成死循环。
  Future<Object?> _getData(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
  }) => _request(
    'GET',
    path,
    query: query,
    timeout: timeout,
    allowRefresh: allowRefresh,
  );

  Future<Object?> _postData(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
  }) => _request(
    'POST',
    path,
    body: body,
    timeout: timeout,
    allowRefresh: allowRefresh,
  );

  Future<Object?> _putData(
    String path, {
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
  }) => _request('PUT', path, timeout: timeout, allowRefresh: allowRefresh);

  Future<Object?> _deleteData(
    String path, {
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
  }) => _request('DELETE', path, timeout: timeout, allowRefresh: allowRefresh);

  Future<Object?> _getRaw(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
  }) => _request(
    'GET',
    path,
    query: query,
    timeout: timeout,
    allowRefresh: allowRefresh,
    rawJson: true,
  );

  /// 统一请求：每个调用最多续签并重放一次，重放时使用续签返回的 token。
  Future<Object?> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 30),
    bool allowRefresh = true,
    bool rawJson = false,
    bool decodeJson = true,
  }) async {
    var allow = allowRefresh;
    String? forcedToken;
    while (true) {
      final token = forcedToken ?? _tokenProvider?.call();
      final request = http.Request(method, _uri(path, query))
        ..headers.addAll(
          _headers(json: body != null, overrideToken: forcedToken),
        );
      if (body != null) request.body = jsonEncode(body);
      final streamed = await _client.send(request).timeout(timeout);

      if (_shouldRefresh(streamed.statusCode, token) && allow) {
        try {
          await streamed.stream.drain<void>();
        } on Object {
          // 丢弃旧响应体即可，避免连接被未消费内容占住。
        }
        final renewed = await _onUnauthorized?.call();
        if (renewed != null) {
          forcedToken = renewed;
          allow = false;
          continue;
        }
        throw AniLinkApiException(
          '请求 $path 失败：HTTP ${streamed.statusCode}',
          statusCode: streamed.statusCode,
        );
      }

      final response = await http.Response.fromStream(streamed)
          .timeout(timeout);
      if (!_isSuccessStatus(response.statusCode)) {
        throw AniLinkApiException(
          '请求 $path 失败：HTTP ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      if (response.statusCode == 204) return decodeJson ? null : '';
      final text = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (rawJson) return jsonDecode(text);
      if (!decodeJson) return text;
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const AniLinkApiException('响应格式异常');
      }
      final code = decoded['code'];
      if (code != null && code != 200) {
        final codeValue = code is num ? code.toInt() : int.tryParse('$code');
        throw AniLinkApiException(
          decoded['msg']?.toString() ?? '接口返回错误 $code',
          statusCode: codeValue,
        );
      }
      return decoded['data'];
    }
  }

  Future<List<AnimeItem>> fetchLibrary({
    bool allowRefresh = true,
    String? forcedToken,
  }) async {
    var allow = allowRefresh;
    var tokenOverride = forcedToken;
    while (true) {
      final token = tokenOverride ?? _tokenProvider?.call();
      final request = http.Request('GET', _uri('/api/v1/library'));
      request.headers.addAll(_headers(overrideToken: tokenOverride));
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));

      if (_shouldRefresh(response.statusCode, token) && allow) {
        try {
          await response.stream.drain<void>();
        } on Object {
          // 同上：续签前先释放旧响应流。
        }
        final renewed = await _onUnauthorized?.call();
        if (renewed != null) {
          tokenOverride = renewed;
          allow = false;
          continue;
        }
      }

      if (!_isSuccessStatus(response.statusCode)) {
        throw AniLinkApiException(
          '媒体库请求失败：HTTP ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }

      final buffer = StringBuffer();
      await for (final chunk
          in response.stream
              .transform(utf8.decoder)
              .timeout(const Duration(seconds: 30))) {
        buffer.write(chunk);
      }
      if (_disposed) throw const AniLinkApiException('客户端已释放');

      final decoded = jsonDecode(buffer.toString());
      if (decoded is! List) {
        throw const AniLinkApiException('媒体库返回格式异常');
      }
      final items = <AnimeItem>[];
      for (final raw in decoded) {
        if (raw is Map) {
          final item = AnimeItem.fromJson(
            raw.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (item.id.isNotEmpty) items.add(item);
        }
      }
      return items;
    }
  }

  Future<String> fetchDanmakuXml(
    String mediaId, {
    bool allowRefresh = true,
  }) async {
    final result = await _request(
      'GET',
      '/api/v1/comment/id/$mediaId',
      query: const {'withRelated': 'true'},
      timeout: const Duration(seconds: 20),
      allowRefresh: allowRefresh,
      decodeJson: false,
    );
    return result as String;
  }

  /// 探测服务是否可达（用于首页状态提示）。
  Future<bool> ping() async {
    try {
      final response = await _client
          .head(_uri('/api/v1/library'))
          .timeout(const Duration(seconds: 6));
      return response.statusCode == 200;
    } on Object {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 榜单（首页用）
  // ---------------------------------------------------------------------------

  /// 本周热播榜（全站）。
  ///
  /// 注意这个接口**不是**统一包一层 `{code,msg,data}`：它直接返回
  /// `{summary, bangumiList, ...}`，所以不能走 [_getData]。
  Future<TrendingBoard?> fetchTrendingHot() async {
    return _fetchTrendingBoard('/api/v2/trending/all/hot/week');
  }

  /// 本季新番热播榜。
  Future<TrendingBoard?> fetchTrendingNewAnime() async {
    return _fetchTrendingBoard('/api/v2/trending/new-anime/hot/current-season');
  }

  Future<TrendingBoard?> _fetchTrendingBoard(String path) async {
    try {
      final response = await _client
          .get(_uri(path), headers: _headers())
          .timeout(const Duration(seconds: 20));
      if (!_isSuccessStatus(response.statusCode)) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return TrendingBoard.fromJson(decoded);
    } on Object {
      // 榜单是「锦上添花」：拉不到就不显示这一栏，不该让首页报错。
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 番剧详情 / 剧集 / 评论
  // ---------------------------------------------------------------------------

  /// 拉取番剧元数据。无 `animeId` 时返回 `null`。
  Future<AnimeDetail?> fetchAnimeDetail(int? animeId) async {
    if (animeId == null) return null;
    final data = await _getData('/api/animes/$animeId/raw-json');
    if (data is! Map) return null;
    final bangumi = data['bangumi'];
    if (bangumi is! Map<String, dynamic>) return null;
    return AnimeDetail.fromJson(bangumi);
  }

  /// 拉取某个番剧在当前媒体库里的全部剧集，按集数升序。
  ///
  /// 注意 `page` 从 **1** 开始（服务端 `@RequestParam` 校验，传 0 会 400）。
  Future<List<EpisodeItem>> fetchEpisodes(int? animeId) async {
    if (animeId == null) return const [];
    const pageSize = 200;
    final items = <EpisodeItem>[];
    final seen = <String>{};
    var page = 1;
    // 服务端按页返回；长番（>200 集）不能只看第一页。
    while (page <= 100) {
      final data = await _getData(
        '/api/animes/$animeId/episodes',
        query: {'page': '$page', 'pageSize': '$pageSize'},
      );
      if (data is! Map) break;
      final content = data['content'];
      if (content is! List) break;

      for (final raw in content) {
        final map = asMap(raw);
        if (map == null) continue;
        final item = EpisodeItem.fromJson(map);
        if (item.id.isNotEmpty && seen.add(item.id)) items.add(item);
      }

      final totalPages = asInt(data['totalPages']);
      final hasMore = totalPages != null && totalPages > 0
          ? page < totalPages
          : content.length >= pageSize;
      if (!hasMore) break;
      page++;
    }
    items.sort(
      (a, b) =>
          _episodeNumber(a.episodeTitle)
              .compareTo(_episodeNumber(b.episodeTitle)),
    );
    return items;
  }

  /// 拉取某个番剧的「继续观看」记录（`/api/play-history/anime/{id}/resume`）。
  ///
  /// 需登录；未登录或没有记录时返回 null，由调用方回退到「从头播放」。
  Future<PlayHistoryItem?> fetchResumeFor(int animeId) async {
    final data = await _getData(
      '/api/play-history/anime/$animeId/resume',
      timeout: const Duration(seconds: 20),
    );
    final map = asMap(data);
    if (map == null) return null;
    // 后端可能直接返回记录本身，也可能包一层；两种都认。
    final record = asMap(map['record']) ?? map;
    if (record['videoId'] == null) return null;
    return PlayHistoryItem.fromJson(record);
  }

  /// 拉取番剧吐槽箱（可翻页）。
  ///
  /// 与 [fetchSubjectComments] 的区别：那个是一次性取 20 条给播放页的
  /// 小评论区用；这个返回 [Paged] 并支持 offset 翻页，详情页的评论区
  /// 需要「加载更多」。
  Future<Paged<BangumiComment>> fetchSubjectCommentsPage(
    String subjectId, {
    int limit = 20,
    int offset = 0,
  }) async {
    if (subjectId.isEmpty) return Paged.empty();
    try {
      final data = await _getData(
        '/api/bangumi/subjects/$subjectId/comments',
        query: {'limit': '$limit', 'offset': '$offset'},
        timeout: const Duration(seconds: 45),
      );
      final map = asMap(data);
      if (map == null) return Paged.empty();
      final list = asMapList(map['data']);
      final imageBase = map['imageBaseUrl']?.toString();

      final items = [
        for (final raw in list)
          BangumiComment.fromJson(raw, imageBaseUrl: imageBase),
      ];
      // Bangumi 的这个接口不返回总数，只能靠「这一页拿满了没有」判断。
      final hasMore = items.length >= limit;
      return Paged<BangumiComment>(
        items: items,
        // 估算值：已加载 + 至少还有一页。UI 只用来显示「已加载 X / 约 Y」。
        total: offset + items.length + (hasMore ? limit : 0),
        page: (offset ~/ limit) + 1,
        pageSize: limit,
        // 这个接口不返回总数，不能伪造 999；只表示「至少还有一页」。
        totalPages: (offset ~/ limit) + (hasMore ? 2 : 1),
        hasMore: hasMore,
      );
    } on Object {
      return Paged.empty();
    }
  }

  /// 拉取番剧吐槽箱（一次性，供播放页小评论区用）。
  ///
  /// 该接口走后端代理到 Bangumi，首次可能较慢，故给足超时；
  /// 失败时返回空列表而不是抛异常——评论区不该阻塞播放。
  Future<List<BangumiComment>> fetchSubjectComments(
    String? subjectId, {
    int limit = 20,
    int offset = 0,
  }) async {
    if (subjectId == null || subjectId.isEmpty) return const [];
    try {
      final data = await _getData(
        '/api/bangumi/subjects/$subjectId/comments',
        query: {'limit': '$limit', 'offset': '$offset'},
        timeout: const Duration(seconds: 45),
      );
      if (data is! Map) return const [];
      final list = data['data'];
      if (list is! List) return const [];
      final imageBase = data['imageBaseUrl']?.toString();
      return [
        for (final raw in list)
          if (raw is Map<String, dynamic>)
            BangumiComment.fromJson(raw, imageBaseUrl: imageBase),
      ];
    } on Object {
      return const [];
    }
  }

  /// 拉取单集吐槽（Bangumi）。
  ///
  /// [episodeNumber] 取本地剧集标题里的数字，如「第10话」→ 10。
  ///
  /// ## 为什么要客户端分页
  ///
  /// 后端 `/api/bangumi/episodes/comments` 转调 Bangumi 的
  /// `/p1/episodes/{id}/comments`，**不接受 limit/offset**，一次就把整集
  /// 的吐槽全返回（实测某集 91 KB、511 条），而 UI 只展示一屏。
  /// 一次解析 511 条并全部建 Widget 既慢又没必要，所以这里在客户端
  /// 切片：[offset]/[limit] 只解析并返回这一段。
  ///
  /// 注意切片发生在**解析之后但建模型之前**——原始 JSON 数组本来就是
  /// 排好序的（Bangumi 按时间倒序），切一段即可，不必全量转成对象。
  /// 返回 [Paged] 以便调用方知道还有没有下一页。
  Future<Paged<BangumiComment>> fetchEpisodeComments({
    int? animeId,
    int? episodeNumber,
    int offset = 0,
    int limit = 20,
  }) async {
    if (animeId == null || episodeNumber == null) return Paged.empty();

    final Object? data;
    try {
      data = await _getData(
        '/api/bangumi/episodes/comments',
        query: {'animeId': '$animeId', 'episodeNumber': '$episodeNumber'},
        timeout: const Duration(seconds: 45),
      );
    } on Object {
      return Paged.empty();
    }

    final map = asMap(data);
    if (map == null) return Paged.empty();
    final raw = map['comments'];
    if (raw is! List) return Paged.empty();

    final total = raw.length;
    final start = offset.clamp(0, total);
    final end = (start + limit).clamp(start, total);

    final imageBase = map['imageBaseUrl']?.toString();
    final items = <BangumiComment>[];
    for (var i = start; i < end; i++) {
      final entry = asMap(raw[i]);
      if (entry == null) continue;
      items.add(BangumiComment.fromJson(entry, imageBaseUrl: imageBase));
    }

    return Paged<BangumiComment>(
      items: items,
      total: total,
      page: (start ~/ (limit <= 0 ? 1 : limit)) + 1,
      pageSize: limit,
      totalPages: limit <= 0 ? 1 : ((total + limit - 1) ~/ limit),
      hasMore: end < total,
    );
  }

  /// 从「第10话 王者，逆袭。」这类标题里解出集数。
  static int? episodeNumberFrom(String title) {
    final match = RegExp(r'第\s*(\d+)\s*[话話集]').firstMatch(title);
    if (match != null) return int.tryParse(match.group(1)!);
    // 兜底：标题里第一个独立数字（如「07 透明」）。
    final loose = RegExp(r'(?:^|\s)(\d{1,3})(?:\s|$)').firstMatch(title);
    return loose != null ? int.tryParse(loose.group(1)!) : null;
  }

  static int _episodeNumber(String title) =>
      episodeNumberFrom(title) ?? 1 << 20;

  // ---------------------------------------------------------------------------
  // 番剧检索 / 资料库 / 排行榜（对齐网页端 Search.vue）
  // ---------------------------------------------------------------------------

  /// 番剧列表检索（网页端「媒体库检索」那一栏）。
  ///
  /// `GET /api/animes?page=1&pageSize=24&keyword=鬼灭`，**服务端分页**，
  /// 返回 `{code,msg,data:{content,totalElements,totalPages,...}}`。
  ///
  /// 这个接口才是网页端搜索用的；`/api/v1/library` 是给 dandan 安卓端
  /// 的兼容协议（媒体文件列表、无分页、无搜索），不能拿来做搜索页。
  Future<Paged<AnimeSearchItem>> searchAnimes({
    String keyword = '',
    int page = 1,
    int pageSize = 24,
  }) async {
    final query = <String, String>{'page': '$page', 'pageSize': '$pageSize'};
    final trimmed = keyword.trim();
    if (trimmed.isNotEmpty) query['keyword'] = trimmed;

    final data = await _getData('/api/animes', query: query);
    return Paged.fromJson<AnimeSearchItem>(
      data,
      AnimeSearchItem.fromJson,
      fallbackPageSize: pageSize,
    );
  }

  /// 季度列表（资料库的年份/月份选择器）。
  ///
  /// 返回体是裸的 `{seasons:[...]}`，没有 code 包装。
  Future<List<AnimeSeason>> fetchSeasons() async {
    final raw = await _getRaw('/api/v2/bangumi/season/anime');
    final map = asMap(raw);
    final list = asMapList(map?['seasons'] ?? raw);
    return [for (final entry in list) ?AnimeSeason.fromJson(entry)];
  }

  /// 某季度的番剧列表（资料库）。
  ///
  /// 注意这个接口**不包 `{code,msg,data}`**：直接返回 `{bangumiList:[...]}`。
  /// 用 [_getData] 会拿到 `decoded['data']`（= null），
  /// 表现为「该季度暂无番剧」——明明服务端有 155 部。
  Future<List<BangumiLibraryItem>> fetchSeasonAnimes(
    int year,
    int month,
  ) async {
    final raw = await _getRaw('/api/v2/bangumi/season/anime/$year/$month');
    final map = asMap(raw);
    if (map == null) return const [];

    // 兼容两种形状：裸 `{bangumiList:[...]}` 与包了一层 `{data:{bangumiList}}`。
    final list = asMapList(map['bangumiList']).isNotEmpty
        ? asMapList(map['bangumiList'])
        : asMapList(asMap(map['data'])?['bangumiList']);

    return [for (final entry in list) ?BangumiLibraryItem.fromJson(entry)];
  }

  /// 搜索弹弹番剧库（`/api/animes/search-dandan?keyword=`）。
  ///
  /// 网页端要求关键词 ≥2 字（1 个字会返回上万条，且结果没什么意义）。
  Future<List<BangumiLibraryItem>> searchDandanAnimes(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.length < 2) return const [];
    final data = await _getData(
      '/api/animes/search-dandan',
      query: {'keyword': trimmed},
    );
    final map = asMap(data);
    if (map == null) return const [];
    return [
      for (final entry in asMapList(map['animes']))
        ?BangumiLibraryItem.fromJson(entry),
    ];
  }

  // ---------------------------------------------------------------------------
  // 新番时间表 / 猜你喜欢（网页端 Schedule.vue 与 RecommendTab.vue）
  // ---------------------------------------------------------------------------

  /// 当季新番时间表（`GET /api/animes/shin/raw-json`）。
  ///
  /// 返回 `{code,msg,data:{bangumiList:[{animeId,animeTitle,imageUrl,
  /// airDay,rating,isOnAir,...}]}}`。`airDay` 是 0=周日 … 6=周六，
  /// 服务端偶尔给 7（同样代表周日），调用方需要归一化。
  Future<List<ScheduleAnime>> fetchSchedule() async {
    final data = await _getData(
      '/api/animes/shin/raw-json',
      timeout: const Duration(seconds: 25),
    );
    final map = asMap(data);
    if (map == null) return const [];
    return [
      for (final entry in asMapList(map['bangumiList']))
        ?ScheduleAnime.fromJson(entry),
    ];
  }

  /// 猜你喜欢状态（需绑定 Bangumi）。
  ///
  /// `GET /api/bangumi/recommend/status` →
  /// `{bound, generating, progress, record:{hasResult, generatedAt,
  /// collectionCount, resultCount, dimensions}}`
  Future<RecommendStatus?> fetchRecommendStatus() async {
    final data = await _getData('/api/bangumi/recommend/status');
    return RecommendStatus.fromJson(asMap(data));
  }

  /// 猜你喜欢结果（`GET /api/bangumi/recommend/result`）。
  Future<List<RecommendAnime>> fetchRecommendResult() async {
    final data = await _getData(
      '/api/bangumi/recommend/result',
      timeout: const Duration(seconds: 30),
    );
    final map = asMap(data);
    if (map == null) return const [];
    return [
      for (final entry in asMapList(map['list']))
        ?RecommendAnime.fromJson(entry),
    ];
  }

  /// 触发一次推荐生成（写操作，需绑定 Bangumi）。
  Future<bool> generateRecommend() async {
    try {
      await _postData('/api/bangumi/recommend/generate', const {});
      return true;
    } on Object {
      return false;
    }
  }

  /// Bangumi 排行榜（`/api/bangumi/rank/subjects`）。
  ///
  /// 支持 sort/platform/year/month/source/tag/area/target 组合筛选；
  /// 空串或 null 表示「全部」，不下发该参数。
  Future<Paged<BangumiRankItem>> fetchBangumiRank({
    String sort = 'rank',
    String? platform,
    int? year,
    int? month,
    String? source,
    String? tag,
    String? area,
    String? target,
    int page = 1,
  }) async {
    final query = <String, String>{'sort': sort, 'page': '$page'};
    void put(String key, String? value) {
      if (value == null || value.isEmpty) return;
      query[key] = value;
    }

    put('platform', platform);
    put('year', year?.toString());
    put('month', month?.toString());
    put('source', source);
    put('tag', tag);
    put('area', area);
    put('target', target);

    final data = await _getData(
      '/api/bangumi/rank/subjects',
      query: query,
      timeout: const Duration(seconds: 45),
    );
    return Paged.fromJson<BangumiRankItem>(data, BangumiRankItem.fromJson);
  }

  /// Bangumi 条目详情（`/api/animes/bangumi/{subjectId}/raw-json`）。
  ///
  /// 排行榜点进去时用：该条目不一定是弹弹收录的番剧，
  /// 但 raw-json 依然返回完整 bangumi 元数据（可能没有本地剧集）。
  Future<AnimeDetail?> fetchBangumiSubjectDetail(int subjectId) async {
    final data = await _getData('/api/animes/bangumi/$subjectId/raw-json');
    final map = asMap(data);
    final bangumi = asMap(map?['bangumi']);
    if (bangumi == null) return null;
    return AnimeDetail.fromJson(bangumi);
  }

  // ---------------------------------------------------------------------------
  // 个人中心（对齐网页端 Profile.vue / Follows.vue / History.vue）
  // ---------------------------------------------------------------------------

  /// 当前用户信息。未登录会抛 [AniLinkApiException]（401）。
  Future<UserInfo?> fetchCurrentUser() async {
    final data = await _postData('/api/auth/currentUser', const {});
    return UserInfo.fromJson(data);
  }

  /// 单条消息标记已读（`PUT /api/messages/{id}/read`）。
  ///
  /// 点开消息详情时调用。网页端就是「点进去才标已读」，而不是
  /// 「列表一刷就全标」——后者会让用户永远看不到未读红点。
  Future<void> markMessageRead(String messageId) async {
    await _putData('/api/messages/$messageId/read');
  }

  /// 按集标记相关消息已读（`PUT /api/messages/read-by-episode/{episodeId}`）。
  ///
  /// 用户从消息点进某一集播放后，这一集相关的所有更新提醒都不必再看了。
  Future<void> markEpisodeMessagesRead(String episodeId) async {
    await _putData('/api/messages/read-by-episode/$episodeId');
  }

  /// 删除单条消息。
  Future<void> deleteMessage(String messageId) async {
    await _deleteData('/api/messages/$messageId');
  }

  /// 追番列表。
  ///
  /// [status] 为空表示「全部」，传 `active` 走 `/follows/active/page`
  /// （后端按「有新剧集/更新过」过滤），其余按状态走
  /// `/follows/status/{status}/page`。
  Future<Paged<FollowItem>> fetchFollows({
    String status = 'active',
    String keyword = '',
    int page = 1,
    int pageSize = 24,
  }) async {
    final query = <String, String>{'page': '$page', 'pageSize': '$pageSize'};
    final trimmed = keyword.trim();
    if (trimmed.isNotEmpty) query['keyword'] = trimmed;

    final path = switch (status) {
      'active' => '/api/follows/active/page',
      '' => '/api/follows',
      _ => '/api/follows/status/$status/page',
    };

    final data = await _getData(path, query: query);
    return Paged.fromJson<FollowItem>(
      data,
      FollowItem.fromJson,
      fallbackPageSize: pageSize,
    );
  }

  /// 服务端播放历史（跨设备）。
  ///
  /// 比本地 `ProgressStore` 更完整：自带番剧名/封面/集名，
  /// 「继续观看」用它不必再去媒体库反查标题。
  Future<Paged<PlayHistoryItem>> fetchPlayHistory({
    int page = 1,
    int pageSize = 20,
  }) async {
    final data = await _getData(
      '/api/play-history',
      query: {'page': '$page', 'pageSize': '$pageSize'},
    );
    return Paged.fromJson<PlayHistoryItem>(
      data,
      PlayHistoryItem.fromJson,
      fallbackPageSize: pageSize,
    );
  }

  /// 上报播放进度（`POST /api/play-history/progress`）。
  ///
  /// 这是网页端播放器**每次心跳**都会打的接口，也是「继续观看」与
  /// 跨设备进度同步的唯一数据来源。以前客户端只把进度写进本机
  /// `ProgressStore`，服务端完全不知道用户在手机上看到哪儿了——
  /// 网页端打开同一部番，进度条永远停在第 1 集开头。
  ///
  /// [episodeId] 是弹幕库 id（服务端用它关联单集吐槽），不是视频 id。
  Future<void> reportPlayProgress({
    required String videoId,
    required String videoName,
    String? animeId,
    String? animeTitle,
    String? episodeId,
    required int progressSeconds,
    required int durationSeconds,
    bool isCompleted = false,
  }) async {
    final numericVideoId = int.tryParse(videoId);
    if (numericVideoId == null) {
      throw AniLinkApiException('videoId 不是数字：$videoId');
    }
    await _postData('/api/play-history/progress', {
      'videoId': numericVideoId,
      'videoName': videoName,
      if (animeId != null) 'animeId': int.tryParse(animeId),
      'animeTitle': ?animeTitle,
      'episodeId': ?episodeId,
      'progressSeconds': progressSeconds,
      'durationSeconds': durationSeconds,
      'isCompleted': isCompleted,
    }, timeout: const Duration(seconds: 12));
  }

  /// 把「这一集看完了」同步到 Bangumi（`POST /api/bangumi/sync/episode-watched`）。
  ///
  /// 与 [reportPlayProgress] 是**两条独立的链路**：前者写本站的播放历史，
  /// 后者写 Bangumi 账号的「看过」标记。网页端两个都会打，所以这里也要
  /// 两个都打，否则用户在 Bangumi 的进度会和本站对不上。
  /// 服务端是异步执行、立即返回，失败不影响播放。
  Future<void> syncEpisodeWatched({
    required int animeId,
    required String episodeNumber,
  }) async {
    await _postWithQuery('/api/bangumi/sync/episode-watched', {
      'animeId': '$animeId',
      'episodeNumber': episodeNumber,
    });
  }

  /// 带 query 参数的推送（Bangumi 同步接口用的是 query 而不是 JSON body）。
  Future<void> _postWithQuery(
    String path,
    Map<String, String> query, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await _request('POST', path, query: query, timeout: timeout);
  }

  /// 我发过的弹幕。
  Future<Paged<DanmakuRecord>> fetchMyDanmakuRecords({
    int page = 1,
    int pageSize = 20,
  }) async {
    final data = await _getData(
      '/api/v2/danmaku-records/mine',
      query: {'page': '$page', 'pageSize': '$pageSize'},
    );
    return Paged.fromJson<DanmakuRecord>(
      data,
      DanmakuRecord.fromJson,
      fallbackPageSize: pageSize,
    );
  }

  /// 站点信息（`GET /api/site/config`）。
  ///
  /// 免登录可访问，返回 `{code,msg,data:{siteName,siteDescription,siteUrl,...}}`。
  /// 站点名用于首页标题，比裸地址有辨识度。
  Future<SiteInfo?> fetchSiteInfo() async {
    try {
      final data = await _getData(
        '/api/site/config',
        timeout: const Duration(seconds: 12),
      );
      return SiteInfo.fromJson(data);
    } on Object {
      // 站点配置拿不到不该影响首页：标题回退成服务器名即可。
      return null;
    }
  }

  /// 未读消息数。
  Future<int?> fetchUnreadCount() async {
    try {
      final data = await _getData('/api/messages/unread-count');
      return asInt(asMap(data)?['unreadCount']);
    } on Object {
      return null;
    }
  }

  /// 站内消息列表。
  ///
  /// [type] 为空表示全部；`episode_update` / `system` 走
  /// `/api/messages/type/{type}`（网页端消息中心的分页筛选就是这么做的）。
  Future<Paged<SiteMessage>> fetchMessages({
    int page = 1,
    int pageSize = 20,
    String type = '',
  }) async {
    final query = {'page': '$page', 'pageSize': '$pageSize'};
    final path = type.trim().isEmpty
        ? '/api/messages'
        : '/api/messages/type/${type.trim()}';
    final data = await _getData(path, query: query);
    return Paged.fromJson<SiteMessage>(
      data,
      SiteMessage.fromJson,
      fallbackPageSize: pageSize,
    );
  }

  /// 一键全部已读（写操作，需登录）。
  Future<void> markAllMessagesRead() async {
    await _putData('/api/messages/mark-all-read');
  }

  // ---------------------------------------------------------------------------
  // 字幕（对齐网页端 `useSubtitleTracks` 的 fetchSubtitles）
  // ---------------------------------------------------------------------------

  /// 某个媒体文件的字幕轨列表。
  ///
  /// `GET /api/media-files/{id}/subtitles` → `{code,msg,data:[{id,trackName,
  /// subtitleFormat,language,sourceType,isExternal,timeOffset,...}]}`
  ///
  /// **这是网页端播放器字幕菜单的数据源**：服务端会把
  /// 「MKV 内封抽出来的」「同目录外挂 .ass/.srt」「用户上传的」三类
  /// 统一放进这张表，用 `sourceType` 区分。之前客户端只认 libmpv 自己
  /// 报的内封轨道，所以外挂字幕完全看不到。
  ///
  /// 每条带 **`timeOffset`（毫秒）**：网页端调过字幕偏移后存在这里，
  /// 换设备/换浏览器打开同一条字幕仍然是调过的版本。
  Future<List<Map<String, dynamic>>> fetchMediaSubtitles(String videoId) async {
    final data = await _getData(
      '/api/media-files/$videoId/subtitles',
      timeout: const Duration(seconds: 20),
    );
    return asMapList(data);
  }

  /// 上报一条字幕的时间偏移量（毫秒），对齐网页端行为。
  ///
  /// `PUT /api/subtitles/{id}/offset?offset=<毫秒>`（参数在 query，无请求体），
  /// 返回更新后的字幕 DTO。网页端就是靠它在服务端记录「这条字幕整体
  /// 晚了几百毫秒」，所以 App 调整后必须回传，否则两端看到的偏移不一致。
  ///
  /// 未登录会 401；调用方应容忍失败（离线/没登录时偏移只在本地生效）。
  Future<int?> setSubtitleTimeOffset(int subtitleId, int offsetMs) async {
    final data = await _putData(
      '/api/subtitles/$subtitleId/offset?offset=$offsetMs',
      timeout: const Duration(seconds: 15),
    );
    final map = asMap(data);
    return asInt(map?['timeOffset']);
  }

  /// 番剧 raw-json 原文（下载中心缓存离线详情用）。
  ///
  /// 返回**整个 data 对象**（含 `bangumi` 键），而不是解析后的模型：
  /// 离线时要用它原样重建 `AnimeDetail`，多存一层键更省事。
  Future<Map<String, dynamic>?> fetchAnimeRawJson(int animeId) async {
    try {
      final data = await _getData(
        '/api/animes/$animeId/raw-json',
        timeout: const Duration(seconds: 30),
      );
      return asMap(data);
    } on Object {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 追番写操作（详情页的「追番 / 改状态 / 取消追番」）
  // ---------------------------------------------------------------------------

  /// 查某部番剧的追番状态。未追番返回 null。
  Future<FollowStatus?> fetchFollowStatus(int animeId) async {
    try {
      final raw = await _getRaw('/api/follows/$animeId');
      final map = asMap(raw);
      final data = asMap(map?['data']);
      if (data == null) return null;
      return FollowStatus.fromValue(asString(data['status']));
    } on Object {
      return null;
    }
  }

  /// 追番 / 改状态（`POST /api/follows`，同番剧重复调用即更新）。
  Future<bool> followAnime({
    required int animeId,
    required FollowStatus status,
    String? animeTitle,
    String? imageUrl,
    String? bangumiSubjectId,
  }) async {
    try {
      await _postData('/api/follows', {
        'animeId': animeId,
        'status': status.value,
        'animeTitle': ?animeTitle,
        'imageUrl': ?imageUrl,
        'bangumiSubjectId': ?bangumiSubjectId,
      });
      return true;
    } on Object {
      return false;
    }
  }

  /// 取消追番（`DELETE /api/follows/{animeId}`）。
  Future<bool> unfollowAnime(int animeId) async {
    try {
      await _deleteData('/api/follows/$animeId');
      return true;
    } on Object {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 登录 / 发送弹幕
  // ---------------------------------------------------------------------------

  /// 登录并返回 token。失败抛 [AniLinkApiException]。
  ///
  /// 顺手记录服务端下发的 `tokenName`：它是鉴权头的**真实名字**，
  /// 比客户端硬编码的常量可靠（服务端改配置时不必重新发版）。
  Future<String> login(String account, String password) async {
    final data = await _postData('/api/auth/login', {
      'account': account,
      'password': password,
    });
    if (data is! Map) throw const AniLinkApiException('登录响应格式异常');
    final header = data['tokenName']?.toString().trim();
    if (header != null && header.isNotEmpty) _learnedTokenHeader = header;
    final token = data['tokenValue']?.toString();
    if (token == null || token.isEmpty) {
      throw const AniLinkApiException('登录未返回 token');
    }
    return token;
  }

  /// 发送弹幕（需登录）。
  ///
  /// [episodeId] 是**弹幕库 ID**（本地剧集的 episodeId，不是媒体文件 id）。
  /// [position] 为视频内时间点。
  Future<bool> sendDanmaku({
    required int episodeId,
    required Duration position,
    required String comment,
    required int mode,
    required int color,
    int? animeId,
    String? animeTitle,
    int? videoId,
    String? episodeTitle,
  }) async {
    // 只提交有值的上下文字段，避免把 null 传给后端。
    final body = <String, dynamic>{
      'time': position.inMilliseconds / 1000.0,
      'mode': mode,
      'color': color,
      'comment': comment,
    };
    if (animeId != null) body['animeId'] = animeId;
    if (animeTitle != null) body['animeTitle'] = animeTitle;
    if (videoId != null) body['videoId'] = videoId;
    if (episodeTitle != null) body['episodeTitle'] = episodeTitle;

    await _postData('/api/v2/comment/$episodeId/app', body);
    return true;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _client.close();
  }
}

class AniLinkApiException implements Exception {
  const AniLinkApiException(this.message, {this.statusCode});

  final String message;

  /// HTTP 状态码或服务端业务 code；网络/解析错误时为 null。
  final int? statusCode;

  @override
  String toString() => message;
}

/// 供调试面板使用的设备网络提示。
Future<String> localIpAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLinkLocal: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (!address.isLoopback) return address.address;
      }
    }
  } on Object {
    // 忽略：仅用于展示。
  }
  return 'unknown';
}
