import 'json_value.dart';

/// 番剧检索条目（对齐网页端 `Search.vue` 的「媒体库检索」）。
///
/// 数据来自 `GET /api/animes`——这是**网页端自己的**番剧列表接口，
/// 带 `keyword` 与服务端分页（`?page=1&pageSize=24&keyword=鬼灭`），
/// 与我们早先误用的 `/api/v1/library` 完全是两回事：
/// 后者是给 dandan 安卓端用的兼容协议，返回的是**媒体文件**列表
/// （8000+ 条、字段是 `Id/Name/Path` 大驼峰），既没有分页也不支持搜索。
///
/// 因此这里刻意不与 [AnimeItem] 合并：一个是「番剧」，一个是「视频文件」，
/// 语义、来源、字段命名都不相同。
class AnimeSearchItem {
  const AnimeSearchItem({
    required this.id,
    required this.animeId,
    required this.title,
    this.type,
    this.imageUrl,
    this.updatedAt,
  });

  /// 番剧记录主键（详情页路由用 `animeId`）。
  final String id;

  /// 番剧 id（`/api/animes/{id}/raw-json`）。
  final int animeId;
  final String title;

  /// 服务端原始类型串（`tvseries` / `movie` / `ova` …）。
  final String? type;
  final String? imageUrl;
  final DateTime? updatedAt;

  /// 类型的中文展示（对齐网页端 `formatAnimeType`）。
  String? get typeLabel => animeTypeLabel(type);

  static AnimeSearchItem? fromJson(Map<String, dynamic> json) {
    final animeId = asInt(json['animeId']);
    final title = asString(json['title']);
    if (animeId == null || animeId <= 0 || title == null) return null;
    return AnimeSearchItem(
      id: asString(json['id']) ?? '$animeId',
      animeId: animeId,
      title: title,
      type: asString(json['type']),
      imageUrl: asString(json['imageUrl']),
      updatedAt: asDateTime(json['updatedAt']),
    );
  }
}

/// 番剧类型 → 中文标签。
///
/// 与网页端 `utils/animeType.js` 保持同一套映射，避免同一个类型
/// 在网页显示「TV动画」、在客户端显示 `tvseries` 这种割裂。
String? animeTypeLabel(String? raw) {
  final value = asString(raw);
  if (value == null) return null;
  switch (value.toLowerCase()) {
    case 'tvseries':
      return 'TV动画';
    case 'tvspecial':
      return 'TV特别篇';
    case 'movie':
      return '剧场版';
    case 'ova':
      return 'OVA';
    case 'web':
      return 'WEB';
    case 'music':
      return '音乐';
    case 'jpmovie':
      return '日影';
    default:
      return value;
  }
}

/// 一个季度（`GET /api/v2/bangumi/season/anime`）。
class AnimeSeason {
  const AnimeSeason({
    required this.year,
    required this.month,
    required this.name,
  });

  final int year;
  final int month;
  final String name;

  String get label => name.isNotEmpty ? name : '$year年$month月';

  static AnimeSeason? fromJson(Map<String, dynamic> json) {
    final year = asInt(json['year']);
    final month = asInt(json['month']);
    if (year == null || month == null) return null;
    return AnimeSeason(
      year: year,
      month: month,
      name: asString(json['seasonName']) ?? '',
    );
  }
}

/// 番剧资料库条目（`/api/v2/bangumi/season/anime/{year}/{month}`
/// 与 `/api/animes/search-dandan` 共用）。
///
/// 这两个接口的字段几乎一样（都有 `animeId/animeTitle/imageUrl/rating`），
/// 差别在资料库多 `isOnAir/airDay`、弹弹搜索多 `typeDescription/episodeCount`。
class BangumiLibraryItem {
  const BangumiLibraryItem({
    required this.animeId,
    required this.title,
    this.bangumiId,
    this.imageUrl,
    this.type,
    this.typeDescription,
    this.rating,
    this.isOnAir = false,
    this.airDay,
    this.episodeCount,
    this.startDate,
  });

  final int animeId;
  final String title;
  final String? bangumiId;
  final String? imageUrl;
  final String? type;

  /// 中文类型描述（`TV动画` / `剧场版`）。
  final String? typeDescription;

  /// 0~10；null 表示暂无评分。
  final double? rating;
  final bool isOnAir;

  /// 1=周一 … 7=周日。
  final int? airDay;
  final int? episodeCount;
  final String? startDate;

  /// 类型展示：优先服务端给的中文描述。
  String? get typeLabel => typeDescription ?? animeTypeLabel(type);

  String? get airDayLabel {
    final day = airDay;
    if (day == null || day < 1 || day > 7) return null;
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return names[day - 1];
  }

  static BangumiLibraryItem? fromJson(Map<String, dynamic> json) {
    final animeId = asInt(json['animeId'] ?? json['bangumiId']);
    final title = asString(json['animeTitle'] ?? json['title']);
    if (animeId == null || animeId <= 0 || title == null) return null;
    final rating = asDouble(json['rating']);
    return BangumiLibraryItem(
      animeId: animeId,
      title: title,
      bangumiId: asString(json['bangumiId']),
      imageUrl: asString(json['imageUrl']),
      type: asString(json['type']),
      typeDescription: asString(json['typeDescription']),
      // 弹弹用 0 表示「暂无评分」，展示成 0.0 会误导。
      rating: (rating == null || rating <= 0) ? null : rating,
      isOnAir: asBool(json['isOnAir']),
      airDay: asInt(json['airDay']),
      episodeCount: asInt(json['episodeCount']),
      startDate: asString(json['startDate']),
    );
  }
}

/// Bangumi 排行榜条目（`GET /api/bangumi/rank/subjects`）。
class BangumiRankItem {
  const BangumiRankItem({
    required this.subjectId,
    required this.name,
    this.nameCn,
    this.cover,
    this.date,
    this.rank,
    this.score,
    this.votes,
  });

  final int subjectId;
  final String name;
  final String? nameCn;
  final String? cover;
  final String? date;
  final int? rank;
  final double? score;
  final int? votes;

  /// 展示名：中文名优先。
  String get displayName {
    final cn = nameCn;
    return (cn != null && cn.isNotEmpty) ? cn : name;
  }

  /// 年份（`date` 前四位）。
  String? get yearLabel {
    final value = date;
    if (value == null || value.length < 4) return null;
    return value.substring(0, 4);
  }

  static BangumiRankItem? fromJson(Map<String, dynamic> json) {
    final subjectId = asInt(json['subjectId']);
    final name = asString(json['name']) ?? asString(json['nameCn']);
    if (subjectId == null || subjectId <= 0 || name == null) return null;
    return BangumiRankItem(
      subjectId: subjectId,
      name: name,
      nameCn: asString(json['nameCn']),
      cover: asString(json['cover']),
      date: asString(json['date']),
      rank: asInt(json['rank']),
      score: asDouble(json['score']),
      votes: asInt(json['votes']),
    );
  }
}

/// 新番时间表条目（`GET /api/animes/shin/raw-json`）。
class ScheduleAnime {
  const ScheduleAnime({
    required this.animeId,
    required this.title,
    this.imageUrl,
    this.airDay,
    this.rating,
    this.isOnAir = true,
  });

  final int animeId;
  final String title;
  final String? imageUrl;

  /// 0=周日 … 6=周六；服务端偶发给 7，构造时已归一化。
  final int? airDay;
  final double? rating;
  final bool isOnAir;

  static const List<String> weekdayLabels = [
    '周日',
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
  ];

  String? get airDayLabel {
    final day = airDay;
    if (day == null || day < 0 || day > 6) return null;
    return weekdayLabels[day];
  }

  static ScheduleAnime? fromJson(Map<String, dynamic> json) {
    final animeId = asInt(json['animeId']);
    final title = asString(json['animeTitle'] ?? json['title']);
    if (animeId == null || animeId <= 0 || title == null) return null;

    var day = asInt(json['airDay']);
    // 服务端有时给 7 表示周日（弹弹的约定），统一折算成 0。
    if (day == 7) day = 0;
    // 越界值当作「未知」而不是硬塞进某个星期。
    if (day != null && (day < 0 || day > 6)) day = null;

    return ScheduleAnime(
      animeId: animeId,
      title: title,
      imageUrl: asString(json['imageUrl']),
      airDay: day,
      rating: asDouble(json['rating']),
      isOnAir: asBool(json['isOnAir'], fallback: true),
    );
  }
}

/// 猜你喜欢状态（`/api/bangumi/recommend/status`）。
class RecommendStatus {
  const RecommendStatus({
    required this.bound,
    required this.generating,
    required this.hasResult,
    this.generatedAt,
    this.collectionCount = 0,
    this.resultCount = 0,
  });

  /// 是否已绑定 Bangumi（没绑就用不了推荐）。
  final bool bound;

  /// 是否正在后台生成。
  final bool generating;

  /// 是否已有可展示的结果。
  final bool hasResult;
  final DateTime? generatedAt;

  /// 参与计算的收藏数。
  final int collectionCount;
  final int resultCount;

  static RecommendStatus? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final record = asMap(json['record']);
    return RecommendStatus(
      bound: asBool(json['bound']),
      generating: asBool(json['generating']),
      hasResult: asBool(record?['hasResult']),
      generatedAt: asDateTime(record?['generatedAt']),
      collectionCount: asInt(record?['collectionCount']) ?? 0,
      resultCount: asInt(record?['resultCount']) ?? 0,
    );
  }
}

/// 一条推荐结果（`/api/bangumi/recommend/result` 的 `list[]`）。
class RecommendAnime {
  const RecommendAnime({
    required this.subjectId,
    required this.name,
    this.nameCn,
    this.cover,
    this.score,
    this.rank,
    this.tags = const [],
  });

  /// Bangumi 条目 id（进详情时走 `bgmMode`）。
  final int subjectId;
  final String name;
  final String? nameCn;
  final String? cover;
  final double? score;
  final int? rank;
  final List<String> tags;

  String get displayName =>
      (nameCn?.trim().isNotEmpty ?? false) ? nameCn! : name;

  static RecommendAnime? fromJson(Map<String, dynamic> json) {
    final id = asInt(json['id']);
    if (id == null || id <= 0) return null;
    final name = asString(json['name']) ?? asString(json['nameCn']);
    if (name == null) return null;
    return RecommendAnime(
      subjectId: id,
      name: name,
      nameCn: asString(json['nameCn']),
      cover: asString(json['cover']),
      score: asDouble(json['score']),
      rank: asInt(json['rank']),
      tags: [
        for (final tag
            in (json['tags'] is List) ? json['tags'] as List : const [])
          if (tag != null) tag.toString(),
      ],
    );
  }
}
