/// 榜单条目（来自 `/api/v2/trending/*`）。
///
/// 与媒体库条目（[AnimeItem]）不是一回事：榜单来自弹弹play 的
/// 全站热度统计，**不一定在本地媒体库里**。因此它只带 `animeId`
/// 与展示信息，能否播放要在进详情页后由 `/api/animes/{id}/episodes`
/// 决定。
class TrendingItem {
  const TrendingItem({
    required this.animeId,
    required this.animeTitle,
    this.imageUrl,
    this.rating,
    this.heat,
    this.rank,
    this.isOnAir = false,
    this.searchKeyword,
  });

  final int animeId;
  final String animeTitle;
  final String? imageUrl;

  /// 评分（0~10）。0 或 null 表示无评分。
  final double? rating;

  /// 原始热度字符串，如 `3587.8K`。
  final String? heat;

  final int? rank;
  final bool isOnAir;
  final String? searchKeyword;

  /// 热度展示：直接透传服务端已经缩写过的那一份。
  String? get heatLabel => heat;

  static TrendingItem? fromJson(Map<String, dynamic> json) {
    final id = _asInt(json['animeId']);
    final title = json['animeTitle']?.toString().trim();
    if (id == null || id <= 0 || title == null || title.isEmpty) return null;

    final rating = _asDouble(json['rating']);
    return TrendingItem(
      animeId: id,
      animeTitle: title,
      imageUrl: _nonEmpty(json['imageUrl']),
      // 0 分在弹弹里表示「暂无评分」，展示成 0.0 会误导。
      rating: (rating == null || rating <= 0) ? null : rating,
      heat: _nonEmpty(json['heat']),
      rank: _asInt(json['rank']),
      isOnAir: json['isOnAir'] as bool? ?? false,
      searchKeyword: _nonEmpty(json['searchKeyword']),
    );
  }

  static int? _asInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static double? _asDouble(Object? value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}

/// 一个榜单（含标题与时间范围）。
class TrendingBoard {
  const TrendingBoard({
    required this.title,
    this.period,
    this.dateFrom,
    this.dateTo,
    this.items = const [],
  });

  final String title;
  final String? period;
  final String? dateFrom;
  final String? dateTo;
  final List<TrendingItem> items;

  bool get isEmpty => items.isEmpty;

  static TrendingBoard? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.map((k, v) => MapEntry(k.toString(), v));

    final summary = map['summary'];
    final summaryMap = summary is Map
        ? summary.map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};

    // 服务端字段名在历史上有过 bangumiList / bangumi_list 两种写法。
    final list = map['bangumiList'] ?? map['bangumi_list'];
    final items = <TrendingItem>[];
    if (list is List) {
      for (final entry in list) {
        if (entry is Map) {
          final item = TrendingItem.fromJson(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (item != null) items.add(item);
        }
      }
    }

    final title = summaryMap['title']?.toString() ?? '榜单';
    final period = summaryMap['period']?.toString();
    var dateFrom = summaryMap['dateFrom']?.toString();
    var dateTo = summaryMap['dateTo']?.toString();
    // 弹弹当前季度榜的 summary 有时把 dateFrom/dateTo 都填成最新数据日
    // （如 2026-12-16 ~ 2026-12-16）。「本季新番榜」展示成同一天既
    // 误导又会被误认为日榜；当区间退化时按数据日期所在的自然季度修正。
    if (period == 'season' || period == 'current-season') {
      final brokenRange =
          dateFrom == null ||
          dateTo == null ||
          dateFrom.trim().isEmpty ||
          dateTo.trim().isEmpty ||
          dateFrom.trim() == dateTo.trim();
      if (brokenRange) {
        final anchor =
            _parseDate(summaryMap['latestDataDate']?.toString()) ??
            _parseDate(dateTo) ??
            _parseDate(dateFrom) ??
            DateTime.now();
        final quarterStartMonth = ((anchor.month - 1) ~/ 3) * 3 + 1;
        final start = DateTime(anchor.year, quarterStartMonth, 1);
        final end = DateTime(anchor.year, quarterStartMonth + 3, 0);
        dateFrom = _formatDate(start);
        dateTo = _formatDate(end);
      }
    }

    return TrendingBoard(
      title: title,
      period: period,
      dateFrom: dateFrom,
      dateTo: dateTo,
      items: List<TrendingItem>.unmodifiable(items),
    );
  }

  static DateTime? _parseDate(String? raw) {
    final text = raw?.trim();
    if (text == null || text.isEmpty) return null;
    return DateTime.tryParse(text);
  }

  static String _formatDate(DateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '${value.year}-$month-$day';
  }
}
