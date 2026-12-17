import 'anime_detail.dart';

/// 本地媒体库中的一集（来自 `/api/animes/{animeId}/episodes`）。
///
/// 与 [AnimeItem]（媒体库全量列表项）字段有重叠，但这里额外带了
/// 分辨率/编码/fps 等元数据，且带分页信息，故单独建模。
class EpisodeItem {
  const EpisodeItem({
    required this.id,
    required this.animeId,
    required this.episodeTitle,
    this.animeTitle,
    this.episodeId,
    this.fileName,
    this.duration,
    this.sizeBytes,
    this.width,
    this.height,
    this.videoCodec,
    this.audioCodec,
    this.airDate,
  });

  /// 媒体文件主键，用于拼接视频流与弹幕地址。
  final String id;
  final String animeId;
  final String episodeTitle;
  final String? animeTitle;

  /// 弹幕库 ID。
  final int? episodeId;
  final String? fileName;

  /// 毫秒。
  final int? duration;

  /// 服务端 media 表里的文件字节数。
  ///
  /// 下载进度条的总长兜底：HTTP 头给不出总长时（chunked / 206 剩余量），
  /// 用这个值才能显示「1.2 GB / 3.4 GB」而不是「0 B / 0 B」。
  final int? sizeBytes;

  final int? width;
  final int? height;
  final String? videoCodec;
  final String? audioCodec;

  /// 播出日期（来自 Bangumi 剧集表，本地媒体库里没有这个字段）。
  final DateTime? airDate;

  factory EpisodeItem.fromJson(Map<String, dynamic> json) {
    return EpisodeItem(
      id: json['id']?.toString() ?? '',
      animeId: json['animeId']?.toString() ?? '',
      episodeTitle: json['episodeTitle']?.toString() ?? '未知剧集',
      animeTitle: _nonEmpty(json['animeTitle']),
      episodeId: _asInt(json['episodeId']),
      fileName: _nonEmpty(json['fileName']),
      duration: _asInt(json['duration']),
      sizeBytes: _asInt(json['size']),
      width: _asInt(json['width']),
      height: _asInt(json['height']),
      videoCodec: _nonEmpty(json['videoCodec']),
      audioCodec: _nonEmpty(json['audioCodec']),
    );
  }

  /// 「第 3 话 王者，邂逅相遇。」→ 用于紧凑展示时截断。
  String get shortTitle {
    final title = episodeTitle.trim();
    return title.isEmpty ? '第 ? 话' : title;
  }

  /// 不带「第 N 话」前缀的剧情标题。
  ///
  /// 媒体库的 `episodeTitle` 常常只有「第1话」这三个字，真正的剧集名要
  /// 从 Bangumi 剧集表补（见 [withBangumiInfo]）。剥掉前缀后为空说明
  /// 这一集本来就没名字，调用方应该回落到「第 N 话」。
  String get storyTitle =>
      episodeTitle.replaceFirst(RegExp(r'^第\s*\d+\s*[话話集]\s*'), '').trim();

  EpisodeItem copyWith({
    String? episodeTitle,
    int? duration,
    int? sizeBytes,
    int? width,
    int? height,
    DateTime? airDate,
  }) {
    return EpisodeItem(
      id: id,
      animeId: animeId,
      episodeTitle: episodeTitle ?? this.episodeTitle,
      animeTitle: animeTitle,
      episodeId: episodeId,
      fileName: fileName,
      duration: duration ?? this.duration,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      width: width ?? this.width,
      height: height ?? this.height,
      videoCodec: videoCodec,
      audioCodec: audioCodec,
      airDate: airDate ?? this.airDate,
    );
  }

  /// 用 Bangumi 剧集表补齐「集名」与「播出日期」。
  ///
  /// ## 为什么必须补
  ///
  /// 本地媒体库的 `episodeTitle` 实测就是 `"第1话"` 五个字——没有剧情标题。
  /// 网页端的选集列表显示的是「第1话 雄小鬼也有洞呢…／会长要让梅同学娶回家」
  /// 加右侧的「10-04」，那些信息全在 `/api/animes/{id}/raw-json` 的
  /// `bangumi.episodes` 里（`episodeTitle` + `airDate`），按集号能对上。
  ///
  /// 不补的话客户端和网页端就是两套集名，用户换端看会觉得「这集没名字」。
  static List<EpisodeItem> withBangumiInfo(
    List<EpisodeItem> episodes,
    List<RemoteEpisode> remote,
  ) {
    if (remote.isEmpty) return episodes;

    final byNumber = <String, RemoteEpisode>{};
    for (final entry in remote) {
      final number = entry.episodeNumber.trim();
      if (number.isNotEmpty) byNumber[number] = entry;
    }

    final result = <EpisodeItem>[];
    for (final episode in episodes) {
      final number = RegExp(r'第\s*(\d+)\s*[话話集]')
          .firstMatch(episode.episodeTitle)
          ?.group(1);
      final match = number == null ? null : byNumber[number];
      if (match == null) {
        result.add(episode);
        continue;
      }
      final title = match.title.trim();
      result.add(
        episode.copyWith(
          // 只在 Bangumi 那边确实有标题时才覆盖：拿空串覆盖会丢掉
          // 本地「第1话」这个虽然贫瘠但至少正确的名字。
          episodeTitle: title.isEmpty ? null : title,
          airDate: match.airDate,
        ),
      );
    }
    return result;
  }

  static int? _asInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}
