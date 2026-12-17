/// AniLinkService `/api/v1/library` 返回项。
///
/// 字段名保持服务端 `PascalCase`（来自弹弹播放器兼容协议），
/// 解析时统一做空值兜底，避免个别老数据缺字段导致整页崩溃。
class AnimeItem {
  const AnimeItem({
    required this.id,
    required this.name,
    this.animeId,
    this.episodeId,
    this.animeTitle,
    this.episodeTitle,
    this.path,
    this.size,
    this.duration,
    this.hash,
  });

  /// 媒体文件主键，视频流接口为 `/api/v1/stream/id/{id}`。
  final String id;
  final String name;

  final int? animeId;
  final int? episodeId;
  final String? animeTitle;
  final String? episodeTitle;
  final String? path;

  /// 字节。
  final int? size;

  /// **毫秒**（服务端 Duration 字段单位）。
  final int? duration;
  final String? hash;

  factory AnimeItem.fromJson(Map<String, dynamic> json) {
    return AnimeItem(
      id: json['Id']?.toString() ?? '',
      name: json['Name']?.toString() ?? '未知文件',
      animeId: _asInt(json['AnimeId']),
      episodeId: _asInt(json['EpisodeId']),
      animeTitle: _nonEmpty(json['AnimeTitle']),
      episodeTitle: _nonEmpty(json['EpisodeTitle']),
      path: _nonEmpty(json['Path']),
      size: _asInt(json['Size']),
      duration: _asInt(json['Duration']),
      hash: _nonEmpty(json['Hash']),
    );
  }

  /// 展示标题：优先「番剧名 - 子标题」，否则回退文件名。
  String get displayTitle {
    final anime = animeTitle;
    final episode = episodeTitle;
    if (anime != null && episode != null) return '$anime · $episode';
    if (anime != null) return anime;
    return name;
  }

  Duration? get durationAsDuration {
    final ms = duration;
    if (ms == null || ms <= 0) return null;
    return Duration(milliseconds: ms);
  }

  static int? _asInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static String? _nonEmpty(Object? value) {
    final s = value?.toString().trim();
    if (s == null || s.isEmpty) return null;
    return s;
  }
}
