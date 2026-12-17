/// 番剧详情（来自 `/api/animes/{animeId}/raw-json` 的 `data.bangumi`）。
///
/// 该接口聚合了弹弹 + Bangumi + AniDB 的元数据，字段很多且都是原始命名，
/// 这里只抽出播放页真正要展示的部分，其余保持忽略，避免过度耦合。
class AnimeDetail {
  const AnimeDetail({
    required this.animeId,
    required this.title,
    this.typeDescription,
    this.summary,
    this.imageUrl,
    this.rating,
    this.ratingDetails = const {},
    this.tags = const [],
    this.metadata = const [],
    this.bangumiUrl,
    this.similars = const [],
    this.episodes = const [],
    this.titles = const [],
    this.relateds = const [],
    this.trailers = const [],
    this.onlineDatabases = const [],
    this.isOnAir = false,
    this.airDay,
    this.type,
    this.comment,
  });

  final String animeId;
  final String title;

  /// 如「TV动画」。
  final String? typeDescription;

  /// 长简介。
  final String? summary;
  final String? imageUrl;

  /// 聚合评分（10 分制）。
  final double? rating;

  /// 各来源评分，如 `{'Bangumi评分': 4.4}`。
  final Map<String, double> ratingDetails;

  /// 标签与计数。
  final List<AnimeTag> tags;

  /// 「中文名: xxx」「话数: 12」这类键值字符串。
  final List<String> metadata;

  final String? bangumiUrl;

  /// 相关推荐。
  final List<AnimeSimilar> similars;

  /// Bangumi 侧剧集表（含播出日期），用于给本地剧集补日期。
  final List<RemoteEpisode> episodes;

  /// 多语言标题（主标题/别名/各语言官方标题）。
  final List<AnimeTitle> titles;

  /// 相关作品（前传/续集/同系列），与 [similars]（算法推荐）不同。
  final List<AnimeRelated> relateds;

  /// 预告片。
  final List<AnimeTrailer> trailers;

  /// 外部资料库链接（Bangumi / MAL / AniDB / IMDb …）。
  final List<ExternalLink> onlineDatabases;

  /// 是否在播。
  final bool isOnAir;

  /// 放送星期（0~6，-1 表示未知）。
  final int? airDay;

  /// 类型（TV/剧场版…）。
  final String? type;

  /// 弹弹侧的简短评论。
  final String? comment;

  factory AnimeDetail.fromJson(Map<String, dynamic> json) {
    final ratingOrigin = json['rating'];
    final rating = ratingOrigin is num
        ? ratingOrigin.toDouble()
        : double.tryParse(ratingOrigin?.toString() ?? '');

    final ratingDetails = <String, double>{};
    final rawDetails = json['ratingDetails'];
    if (rawDetails is Map) {
      rawDetails.forEach((key, value) {
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value?.toString() ?? '');
        if (parsed != null) ratingDetails[key.toString()] = parsed;
      });
    }

    return AnimeDetail(
      animeId: json['animeId']?.toString() ?? '',
      title: json['animeTitle']?.toString() ?? '未知番剧',
      typeDescription: _nonEmpty(json['typeDescription']),
      summary: _nonEmpty(json['summary']),
      imageUrl: _nonEmpty(json['imageUrl']),
      rating: rating,
      ratingDetails: ratingDetails,
      tags: _mapList(json['tags'], AnimeTag.fromJson),
      metadata:
          (json['metadata'] as List?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false) ??
          const [],
      bangumiUrl: _nonEmpty(json['bangumiUrl']),
      similars: _mapList(json['similars'], AnimeSimilar.fromJson),
      episodes: _mapList(json['episodes'], RemoteEpisode.fromJson),
      titles: _mapList(json['titles'], AnimeTitle.fromJson),
      relateds: _mapList(json['relateds'], AnimeRelated.fromJson),
      trailers: _mapList(json['trailers'], AnimeTrailer.fromJson),
      onlineDatabases: _mapList(json['onlineDatabases'], ExternalLink.fromJson),
      isOnAir: json['isOnAir'] as bool? ?? false,
      airDay: (json['airDay'] as num?)?.toInt(),
      type: _nonEmpty(json['type']),
      comment: _nonEmpty(json['comment']),
    );
  }

  /// 派生一份副本。
  ///
  /// 目前唯一的用途是**离线封面重定向**：缓存里的 raw-json 带着远程
  /// `imageUrl`，断网时那张图永远加载不出来；下载中心其实已经留了
  /// 一份 `cover.jpg`，用它替换掉远程地址即可，页面代码不必分叉。
  AnimeDetail copyWith({
    String? animeId,
    String? title,
    String? typeDescription,
    String? summary,
    String? imageUrl,
    double? rating,
    Map<String, double>? ratingDetails,
    List<AnimeTag>? tags,
    List<String>? metadata,
    String? bangumiUrl,
    List<AnimeSimilar>? similars,
    List<RemoteEpisode>? episodes,
    List<AnimeTitle>? titles,
    List<AnimeRelated>? relateds,
    List<AnimeTrailer>? trailers,
    List<ExternalLink>? onlineDatabases,
    bool? isOnAir,
    int? airDay,
    String? type,
    String? comment,
  }) {
    return AnimeDetail(
      animeId: animeId ?? this.animeId,
      title: title ?? this.title,
      typeDescription: typeDescription ?? this.typeDescription,
      summary: summary ?? this.summary,
      imageUrl: imageUrl ?? this.imageUrl,
      rating: rating ?? this.rating,
      ratingDetails: ratingDetails ?? this.ratingDetails,
      tags: tags ?? this.tags,
      metadata: metadata ?? this.metadata,
      bangumiUrl: bangumiUrl ?? this.bangumiUrl,
      similars: similars ?? this.similars,
      episodes: episodes ?? this.episodes,
      titles: titles ?? this.titles,
      relateds: relateds ?? this.relateds,
      trailers: trailers ?? this.trailers,
      onlineDatabases: onlineDatabases ?? this.onlineDatabases,
      isOnAir: isOnAir ?? this.isOnAir,
      airDay: airDay ?? this.airDay,
      type: type ?? this.type,
      comment: comment ?? this.comment,
    );
  }

  /// 主标题（有多语言标题时取「主标题」那条）。
  String get primaryTitle {
    for (final entry in titles) {
      if (entry.language.contains('主标题') && !entry.language.contains('别名')) {
        return entry.title;
      }
    }
    return title;
  }

  /// 取出「弹弹play连载中评分」这类具体来源的评分。
  double? ratingOf(String contains) {
    for (final entry in ratingDetails.entries) {
      if (entry.key.contains(contains) && entry.value > 0) {
        return entry.value;
      }
    }
    return null;
  }

  /// 放送星期文案。
  String? get airDayLabel {
    const labels = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final day = airDay;
    if (day == null || day < 0 || day > 6) return null;
    return labels[day];
  }

  /// 从 `metadata` 里取出指定前缀的值，例如「话数」。
  String? metaValue(String key) {
    for (final entry in metadata) {
      if (entry.startsWith('$key:')) {
        return entry.substring(key.length + 1).trim();
      }
    }
    return null;
  }

  static List<T> _mapList<T>(
    Object? raw,
    T Function(Map<String, dynamic>) build,
  ) {
    if (raw is! List) return const [];
    final result = <T>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) result.add(build(item));
    }
    return result;
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }
}

class AnimeTag {
  const AnimeTag({required this.name, required this.count});

  final String name;
  final int count;

  factory AnimeTag.fromJson(Map<String, dynamic> json) => AnimeTag(
    name: json['name']?.toString() ?? '',
    count: (json['count'] as num?)?.toInt() ?? 0,
  );
}

class AnimeSimilar {
  const AnimeSimilar({
    required this.animeId,
    required this.title,
    this.imageUrl,
    this.rating,
  });

  final String animeId;
  final String title;
  final String? imageUrl;
  final double? rating;

  factory AnimeSimilar.fromJson(Map<String, dynamic> json) {
    final raw = json['rating'];
    return AnimeSimilar(
      animeId: json['animeId']?.toString() ?? '',
      title: json['animeTitle']?.toString() ?? '',
      imageUrl: _nonEmpty(json['imageUrl']),
      rating: raw is num ? raw.toDouble() : double.tryParse('$raw'),
    );
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}

/// Bangumi 侧剧集条目（仅用于补播出日期）。
class RemoteEpisode {
  const RemoteEpisode({
    required this.episodeNumber,
    required this.title,
    this.airDate,
  });

  final String episodeNumber;
  final String title;
  final DateTime? airDate;

  factory RemoteEpisode.fromJson(Map<String, dynamic> json) => RemoteEpisode(
    episodeNumber: json['episodeNumber']?.toString() ?? '',
    title: json['episodeTitle']?.toString() ?? '',
    airDate: DateTime.tryParse(json['airDate']?.toString() ?? ''),
  );
}

/// 多语言标题。
class AnimeTitle {
  const AnimeTitle({required this.language, required this.title});

  final String language;
  final String title;

  factory AnimeTitle.fromJson(Map<String, dynamic> json) => AnimeTitle(
    language: json['language']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
  );
}

/// 相关作品（前传/续集/同系列）。
class AnimeRelated {
  const AnimeRelated({
    required this.relation,
    required this.animeId,
    this.title,
    this.imageUrl,
  });

  /// 关系，如「续集」「前传」。
  final String relation;
  final String animeId;
  final String? title;
  final String? imageUrl;

  factory AnimeRelated.fromJson(Map<String, dynamic> json) => AnimeRelated(
    relation: json['relation']?.toString() ?? json['type']?.toString() ?? '相关',
    animeId:
        json['animeId']?.toString() ??
        json['bangumiId']?.toString() ??
        json['id']?.toString() ??
        '',
    title: _nonEmpty(json['animeTitle'] ?? json['title'] ?? json['name']),
    imageUrl: _nonEmpty(json['imageUrl']),
  );

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}

/// 预告片。
class AnimeTrailer {
  const AnimeTrailer({required this.title, this.url, this.imageUrl});

  final String title;
  final String? url;
  final String? imageUrl;

  factory AnimeTrailer.fromJson(Map<String, dynamic> json) => AnimeTrailer(
    title: json['title']?.toString() ?? json['name']?.toString() ?? '预告片',
    url: _nonEmpty(json['url'] ?? json['link']),
    imageUrl: _nonEmpty(json['imageUrl']),
  );

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}

/// 外部资料库链接。
class ExternalLink {
  const ExternalLink({required this.name, required this.url});

  final String name;
  final String url;

  factory ExternalLink.fromJson(Map<String, dynamic> json) => ExternalLink(
    name: json['name']?.toString() ?? '',
    url: json['url']?.toString() ?? '',
  );
}
