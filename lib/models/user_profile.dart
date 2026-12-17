import 'json_value.dart';

/// 当前登录用户（`POST /api/auth/currentUser`）。
class UserInfo {
  const UserInfo({
    required this.id,
    required this.username,
    this.email,
    this.roleCodes = const [],
    this.isActive = true,
    this.bangumiBound = false,
    this.bangumiUsername,
    this.bangumiNickname,
  });

  final String id;
  final String username;
  final String? email;
  final List<String> roleCodes;
  final bool isActive;

  /// 是否已绑定 Bangumi 账号。
  final bool bangumiBound;
  final String? bangumiUsername;
  final String? bangumiNickname;

  /// 角色中文名（对齐网页端 `Profile.vue`）。
  String get roleLabel {
    if (roleCodes.contains('super-admin')) return '超级管理员';
    if (roleCodes.contains('admin')) return '管理员';
    return '普通用户';
  }

  String get initial {
    final text = username.trim();
    return text.isEmpty ? '用' : text.substring(0, 1).toUpperCase();
  }

  static UserInfo? fromJson(Object? raw) {
    final map = asMap(raw);
    if (map == null) return null;
    final username = asString(map['username']);
    if (username == null) return null;
    return UserInfo(
      id: asString(map['id']) ?? '',
      username: username,
      email: asString(map['email']),
      roleCodes: [
        for (final code
            in (map['roleCodeList'] is List)
                ? map['roleCodeList'] as List
                : const [])
          if (asString(code) != null) asString(code)!,
      ],
      isActive: asBool(map['isActive'], fallback: true),
      bangumiBound: asBool(map['bangumiBound']),
      bangumiUsername: asString(map['bangumiUsername']),
      bangumiNickname: asString(map['bangumiNickname']),
    );
  }
}

/// 追番状态。
enum FollowStatus {
  wish('wish', '想看'),
  watching('watching', '在看'),
  watched('watched', '看过'),
  onHold('on_hold', '搁置'),
  dropped('dropped', '抛弃');

  const FollowStatus(this.value, this.label);

  final String value;
  final String label;

  static FollowStatus? fromValue(String? raw) {
    if (raw == null) return null;
    for (final status in FollowStatus.values) {
      if (status.value == raw) return status;
    }
    return null;
  }
}

/// 一条追番记录（`/api/follows` 系列接口）。
class FollowItem {
  const FollowItem({
    required this.id,
    this.animeId,
    this.bangumiSubjectId,
    required this.animeTitle,
    this.imageUrl,
    this.status,
    this.unreadEpisodeCount = 0,
    this.updatedAt,
  });

  final String id;

  /// 本地番剧 id；为 null 表示只关联了 Bangumi、尚未绑定片源。
  final String? animeId;
  final String? bangumiSubjectId;
  final String animeTitle;
  final String? imageUrl;
  final FollowStatus? status;
  final int unreadEpisodeCount;

  /// 追番记录本身的更新时间（改状态也会刷新）。
  final DateTime? updatedAt;

  bool get isBgmOnly => animeId == null && bangumiSubjectId != null;

  String get statusLabel => status?.label ?? '未标记';

  static FollowItem? fromJson(Map<String, dynamic> json) {
    final title = asString(json['animeTitle']);
    if (title == null) return null;
    return FollowItem(
      id: asString(json['id']) ?? title,
      animeId: asString(json['animeId']),
      bangumiSubjectId: asString(json['bangumiSubjectId']),
      animeTitle: title,
      imageUrl: asString(json['imageUrl']),
      status: FollowStatus.fromValue(asString(json['status'])),
      unreadEpisodeCount: asInt(json['unreadEpisodeCount']) ?? 0,
      updatedAt: asDateTime(json['updatedAt']),
    );
  }
}

/// 一条服务端播放历史（`GET /api/play-history`）。
///
/// 与本地 `PlayProgress` 的区别：这份是**跨设备**的（存在服务端），
/// 自带番剧名/封面/集名，因此不需要再去媒体库里反查标题，
/// 「继续观看」用它比用本地进度更完整。
class PlayHistoryItem {
  const PlayHistoryItem({
    required this.id,
    this.animeId,
    required this.animeTitle,
    this.imageUrl,
    this.videoId,
    this.videoName,
    this.episodeId,
    this.progressSeconds = 0,
    this.durationSeconds = 0,
    this.progressPercent = 0,
    this.isCompleted = false,
    this.lastPlayTime,
  });

  final String id;
  final String? animeId;
  final String animeTitle;
  final String? imageUrl;

  /// 媒体文件主键（`/api/v1/stream/id/{videoId}`）。
  final String? videoId;
  final String? videoName;

  /// 弹幕库 id（发弹幕用）。
  final String? episodeId;
  final int progressSeconds;
  final int durationSeconds;

  /// 0~100。
  final int progressPercent;
  final bool isCompleted;
  final DateTime? lastPlayTime;

  /// 0..1，供进度条使用。
  double get ratio => (progressPercent / 100).clamp(0.0, 1.0);

  String get progressLabel {
    final current = _mmss(progressSeconds);
    final total = _mmss(durationSeconds);
    return '$current / $total';
  }

  static String _mmss(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final m = safe ~/ 60;
    final s = safe % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static PlayHistoryItem? fromJson(Map<String, dynamic> json) {
    final title = asString(json['animeTitle']);
    if (title == null) return null;
    return PlayHistoryItem(
      id: asString(json['id']) ?? title,
      animeId: asString(json['animeId']),
      animeTitle: title,
      imageUrl: asString(json['imageUrl']),
      videoId: asString(json['videoId']),
      videoName: asString(json['videoName']),
      episodeId: asString(json['episodeId']),
      progressSeconds: asInt(json['progressSeconds']) ?? 0,
      durationSeconds: asInt(json['durationSeconds']) ?? 0,
      progressPercent: asInt(json['progressPercentage']) ?? 0,
      isCompleted: asBool(json['isCompleted']),
      lastPlayTime: asDateTime(json['lastPlayTime']),
    );
  }
}

/// 我发过的弹幕（`GET /api/v2/danmaku-records/mine`）。
class DanmakuRecord {
  const DanmakuRecord({
    required this.id,
    this.animeId,
    this.animeTitle,
    this.imageUrl,
    this.episodeId,
    this.videoId,
    this.episodeTitle,
    this.time = 0,
    this.comment = '',
    this.color = 0xFFFFFF,
    this.createdAt,
  });

  final String id;
  final String? animeId;
  final String? animeTitle;
  final String? imageUrl;
  final String? episodeId;

  /// 媒体文件 id：非空时「定位」可以直接进播放页并 seek 到发送位置
  /// （与网页端 `Profile › Danmaku.vue` 的 goToPlayer 一致）。
  final String? videoId;
  final String? episodeTitle;

  /// 视频内时间点（秒）。
  final double time;
  final String comment;
  final int color;
  final DateTime? createdAt;

  /// `mm:ss` 形式的发送位置。
  String get timeLabel {
    final total = time.round();
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  static DanmakuRecord? fromJson(Map<String, dynamic> json) {
    final comment = asString(json['comment']);
    if (comment == null) return null;
    return DanmakuRecord(
      id: asString(json['id']) ?? comment,
      animeId: asString(json['animeId']),
      animeTitle: asString(json['animeTitle']),
      imageUrl: asString(json['imageUrl']),
      episodeId: asString(json['episodeId']),
      videoId: asString(json['videoId']),
      episodeTitle: asString(json['episodeTitle']),
      time: asDouble(json['time']) ?? 0,
      comment: comment,
      color: asInt(json['color']) ?? 0xFFFFFF,
      createdAt: asDateTime(json['createdAt']),
    );
  }
}

/// 站内消息（`GET /api/messages`）。
///
/// `type == 'episode_update'` 的消息带 `animeId / videoId / episodeId`，
/// 点进去应该**直接播这一集**（网页端 `useMessageActions.openMessage`
/// 就是新窗口打开播放页）；`system` 类型只带 `animeId` 时进详情页。
class SiteMessage {
  const SiteMessage({
    required this.id,
    required this.title,
    this.content,
    this.type,
    this.animeId,
    this.animeTitle,
    this.videoId,
    this.episodeId,
    this.isRead = false,
    this.createdAt,
  });

  final String id;
  final String title;
  final String? content;
  final String? type;
  final String? animeId;
  final String? animeTitle;

  /// 媒体文件主键（可直接拼 `/api/v1/stream/id/{videoId}`）。
  final String? videoId;

  /// 弹幕库 id。
  final String? episodeId;

  final bool isRead;
  final DateTime? createdAt;

  /// 是不是「新剧集更新」类消息。
  bool get isEpisodeUpdate => type == 'episode_update';

  /// 能不能点进去看点什么。
  bool get canOpen =>
      (isEpisodeUpdate && (videoId != null || animeId != null)) ||
      animeId != null;

  String get typeLabel => switch (type) {
    'episode_update' => '剧集更新',
    'system' => '系统通知',
    _ => '通知',
  };

  static SiteMessage? fromJson(Map<String, dynamic> json) {
    final title = asString(json['title']);
    if (title == null) return null;
    return SiteMessage(
      id: asString(json['id']) ?? title,
      title: title,
      content: asString(json['content']),
      type: asString(json['type']),
      animeId: asString(json['animeId']),
      animeTitle: asString(json['animeTitle']),
      videoId: asString(json['videoId']),
      episodeId: asString(json['episodeId']),
      isRead: asBool(json['isRead']),
      createdAt: asDateTime(json['createdAt']),
    );
  }

  SiteMessage copyWith({bool? isRead}) => SiteMessage(
    id: id,
    title: title,
    content: content,
    type: type,
    animeId: animeId,
    animeTitle: animeTitle,
    videoId: videoId,
    episodeId: episodeId,
    isRead: isRead ?? this.isRead,
    createdAt: createdAt,
  );
}

/// 「我的」页顶部的四项统计。
///
/// 值可能为 null——某项接口失败不该让整页数字变成 0（0 是「确实没有」，
/// null 才是「没查到」，展示上要区分）。
class ProfileStats {
  const ProfileStats({this.follows, this.history, this.danmaku, this.unread});

  final int? follows;
  final int? history;
  final int? danmaku;
  final int? unread;
}
