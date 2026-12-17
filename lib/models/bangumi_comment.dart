import '../utils/text_cleaner.dart';

/// Bangumi 评论（吐槽箱 / 单集吐槽）。
///
/// 后端已把 Bangumi 原始结构整理成统一形状，这里只取展示需要的字段。
/// 注意 `subject` 与 `episode` 两种接口返回结构略有差异，用可空字段兼容。
class BangumiComment {
  const BangumiComment({
    required this.id,
    required this.nickname,
    required this.content,
    this.avatarUrl,
    this.rate,
    this.createdAt,
    this.replies = const [],
    this.source,
  });

  final int id;
  final String nickname;
  final String content;
  final String? avatarUrl;

  /// 评分（1~10），部分吐槽不带分。
  final int? rate;
  final DateTime? createdAt;

  /// 楼中楼回复。
  final List<BangumiComment> replies;

  /// 来源标记，如 `Bangumi`。
  final String? source;

  factory BangumiComment.fromJson(
    Map<String, dynamic> json, {
    String? imageBaseUrl,
  }) {
    final user = json['user'];
    String? avatar;
    String? nickname;

    if (user is Map) {
      nickname = _nonEmpty(user['nickname']) ?? _nonEmpty(user['username']);
      final avatarObj = user['avatar'];
      if (avatarObj is Map) {
        avatar =
            _nonEmpty(avatarObj['small']) ??
            _nonEmpty(avatarObj['medium']) ??
            _nonEmpty(avatarObj['large']);
      } else {
        avatar = _nonEmpty(avatarObj);
      }
    }

    // 后端可能返回相对路径，用接口给的 imageBaseUrl 拼成绝对地址。
    if (avatar != null &&
        imageBaseUrl != null &&
        imageBaseUrl.isNotEmpty &&
        avatar.startsWith('/')) {
      avatar = '$imageBaseUrl$avatar';
    }

    final createdRaw = json['createdAt'];
    DateTime? created;
    if (createdRaw is num) {
      // Bangumi 用秒级 Unix 时间戳。
      created = DateTime.fromMillisecondsSinceEpoch(createdRaw.toInt() * 1000);
    } else if (createdRaw is String) {
      final asInt = int.tryParse(createdRaw);
      created = asInt != null
          ? DateTime.fromMillisecondsSinceEpoch(asInt * 1000)
          : DateTime.tryParse(createdRaw);
    }

    final repliesRaw = json['replies'];
    final replies = <BangumiComment>[];
    if (repliesRaw is List) {
      for (final reply in repliesRaw) {
        if (reply is Map<String, dynamic>) {
          replies.add(
            BangumiComment.fromJson(reply, imageBaseUrl: imageBaseUrl),
          );
        }
      }
    }

    return BangumiComment(
      id: (json['id'] as num?)?.toInt() ?? 0,
      nickname: nickname ?? '匿名用户',
      // Bangumi 正文含 BBCode（楼中楼常见），入库前统一清洗。
      content: cleanBangumiText(
        json['comment']?.toString() ?? json['content']?.toString() ?? '',
      ),
      avatarUrl: avatar,
      rate: (json['rate'] as num?)?.toInt(),
      createdAt: created,
      replies: replies,
      source: _nonEmpty(json['source']),
    );
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }
}

/// 评论拉取结果：带分页与源信息。
class CommentPage {
  const CommentPage({required this.comments, this.total, this.hasMore = false});

  final List<BangumiComment> comments;
  final int? total;
  final bool hasMore;

  static const CommentPage empty = CommentPage(comments: []);
}
