import 'package:flutter/material.dart';

import '../../models/bangumi_comment.dart';
import '../../widgets/remote_image.dart';

/// 评论 Tab：番剧吐槽箱 / 单集吐槽。
///
/// 两种数据源共用一套渲染，用 [mode] 区分标题与空状态文案。
enum CommentMode { subject, episode }

class CommentTab extends StatefulWidget {
  const CommentTab({
    super.key,
    required this.comments,
    required this.mode,
    required this.loading,
    required this.onRefresh,
    this.episodeLabel,
    this.hasMore = false,
    this.loadingMore = false,
    this.total = 0,
    this.onLoadMore,
    this.embedded = false,
    this.emptyHint,
  });

  final List<BangumiComment> comments;
  final CommentMode mode;
  final bool loading;
  final VoidCallback onRefresh;

  /// 如「第10话」，仅单集模式展示。
  final String? episodeLabel;

  /// 服务端还有更多（单集吐槽常有几百条，按页取）。
  final bool hasMore;
  final bool loadingMore;

  /// 服务端总条数（比当前已加载的多时，页头显示「已加载 X / Y」）。
  final int total;
  final VoidCallback? onLoadMore;

  /// **内嵌模式**：由外层页面负责滚动，本组件只输出一列内容。
  ///
  /// 详情页把评论区铺进自己的 `CustomScrollView`，所以这里不能再套
  /// `ListView`（嵌套滚动会让「加载更多」卡在一个小框里，页面滚到底
  /// 也看不到它）。[onLoadMore] 由外层按页面滚动位置触发。
  final bool embedded;

  /// 空状态文案覆盖。
  ///
  /// 「暂无吐槽，来做第一个」在离线时是句假话：既看不到别人的，
  /// 也发不出自己的。这种情况由调用方换成更准确的说明。
  final String? emptyHint;

  @override
  State<CommentTab> createState() => _CommentTabState();
}

class _CommentTabState extends State<CommentTab> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    // 内嵌模式下滚动由外层页面负责，这里不接管。
    if (widget.embedded) return;
    if (!widget.hasMore || widget.loadingMore) return;
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    // 离底部 400px 就开始取下一页：留出网络往返的时间，
    // 用户滚到底时数据通常已经到了，不会看到明显的「加载中」。
    if (position.pixels + 400 < position.maxScrollExtent) return;
    widget.onLoadMore?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final comments = widget.comments;

    if (widget.loading && comments.isEmpty) {
      // 内嵌模式下没有可撑开的父高度，`Center` 会塌成 0 高；
      // 给一个最小高度，骨架/转圈才看得见。
      final indicator = const Padding(
        padding: EdgeInsets.all(32),
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      );
      if (widget.embedded) {
        return SizedBox(height: 140, child: Center(child: indicator));
      }
      return Center(child: indicator);
    }

    if (comments.isEmpty) {
      final empty = Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.forum_outlined,
              size: 42,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              widget.emptyHint ??
                  (widget.mode == CommentMode.episode
                      ? '本集暂无吐槽'
                      : '暂无吐槽，来做第一个'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextButton.icon(
              onPressed: widget.onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新加载'),
            ),
          ],
        ),
      );
      if (widget.embedded) {
        return SizedBox(height: 200, child: Center(child: empty));
      }
      return Center(child: empty);
    }

    // 末尾多一格：页头的下一格之外，底部还要一个「加载更多 / 到底了」。
    final showFooter = widget.hasMore || widget.loadingMore;

    if (widget.embedded) {
      // 内嵌：一列到底，不加分隔线（页面本身有 section 间距），
      // 由外层滚动。这样「加载更多」是页面里普通的一行，永远滚得到。
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(theme),
            for (final comment in comments) _commentTile(theme, comment),
            if (showFooter) _footer(theme),
          ],
        ),
      );
    }

    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: comments.length + 1 + (showFooter ? 1 : 0),
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: Theme.of(context).dividerColor),
      itemBuilder: (context, index) {
        if (index == 0) return _header(theme);
        if (index <= comments.length) {
          return _commentTile(theme, comments[index - 1]);
        }
        return _footer(theme);
      },
    );
  }

  Widget _footer(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(
        child: widget.loadingMore
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '加载中…',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              )
            : TextButton(
                onPressed: widget.onLoadMore,
                child: const Text('加载更多'),
              ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    final title = widget.mode == CommentMode.episode
        ? '${widget.episodeLabel ?? '本集'}的吐槽'
        : '番剧吐槽箱';
    // 有分页时展示「已加载 X / 总数」，让用户知道还有多少。
    final countText = widget.total > widget.comments.length
        ? '已加载 ${widget.comments.length} / ${widget.total} 条 · 来自 Bangumi'
        : '${widget.comments.length} 条 · 来自 Bangumi';

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              countText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          IconButton(
            onPressed: widget.loading ? null : widget.onRefresh,
            icon: widget.loading
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : const Icon(Icons.refresh_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            tooltip: '刷新评论',
          ),
        ],
      ),
    );
  }

  Widget _commentTile(ThemeData theme, BangumiComment comment) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      // 内嵌模式没有 ListView.separated 帮忙画分隔线，这里自己补一条。
      decoration: widget.embedded
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: theme.dividerColor)),
            )
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RemoteAvatar(
            url: comment.avatarUrl,
            size: 34,
            seed: comment.nickname.hashCode,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        comment.nickname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (comment.rate != null && comment.rate! > 0) ...[
                      const SizedBox(width: 6),
                      _rateBadge(comment.rate!),
                    ],
                    const Spacer(),
                    if (comment.createdAt != null)
                      Text(
                        _formatDate(comment.createdAt!),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  comment.content,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                ),
                if (comment.replies.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _replies(theme, comment.replies),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _rateBadge(int rate) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFFFFB86B).withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$rate',
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFFFFB86B),
        ),
      ),
    );
  }

  /// 楼中楼：默认全部展示（吐槽箱回复通常不多），过深不再递归。
  Widget _replies(ThemeData theme, List<BangumiComment> replies) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final reply in replies.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: RichText(
                text: TextSpan(
                  children: [
                    TextSpan(
                      text: '${reply.nickname}：',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    TextSpan(
                      text: reply.content,
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _formatDate(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inMinutes < 60) return '${diff.inMinutes.clamp(1, 59)} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }
}
