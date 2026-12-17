import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../design/app_dialog.dart';
import '../design/app_surface.dart';
import '../models/anime_item.dart';
import '../models/paged.dart';
import '../models/user_profile.dart';
import '../widgets/poster_grid.dart';
import '../widgets/skeleton.dart';
import 'anime_detail_page.dart';
import 'player_page.dart';
import 'trending_board_page.dart';

/// 消息中心（对齐网页端 `Profile › Messages.vue`）。
///
/// ## 点击行为对齐 web
///
/// 网页端的 `useMessageActions.openMessage`：
/// * 先 `PUT /messages/{id}/read` 单条标记已读；
/// * `type == 'episode_update'` 且有 `videoId` → 打开**播放页**（那一集）；
/// * 否则带 `animeId` → 打开**番剧详情页**。
///
/// 这里照搬，并多加一步：`PUT /messages/read-by-episode/{episodeId}`，
/// 把同一集的其他更新提醒也一起读掉——用户已经看过了，再堆一堆红点没意义。
class MessageCenterPage extends StatefulWidget {
  const MessageCenterPage({super.key});

  @override
  State<MessageCenterPage> createState() => _MessageCenterPageState();
}

class _MessageCenterPageState extends State<MessageCenterPage> {
  static const int _pageSize = 20;

  final ScrollController _scroll = ScrollController();

  Paged<SiteMessage> _page = Paged.empty();
  bool _loading = true;
  bool _loadingMore = false;
  bool _markingAll = false;
  String? _error;

  /// 类型筛选：空串 = 全部。
  String _filter = '';
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_reload()));
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels + 600 < position.maxScrollExtent) return;
    unawaited(_loadMore());
  }

  Future<void> _reload() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .fetchMessages(page: 1, pageSize: _pageSize, type: _filter);
      if (!mounted || seq != _seq) return;
      setState(() {
        _page = page;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _error = error.toString();
        _page = Paged.empty();
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_page.hasMore || _loading) return;
    final seq = _seq;
    setState(() => _loadingMore = true);
    try {
      final next = await AppScope.of(context).api.fetchMessages(
        page: _page.page + 1,
        pageSize: _pageSize,
        type: _filter,
      );
      if (!mounted) return;
      if (seq != _seq) {
        setState(() => _loadingMore = false);
        return;
      }
      setState(() {
        _page = _page.append(next);
        _loadingMore = false;
      });
    } on Object {
      if (!mounted) return;
      if (seq == _seq) setState(() => _loadingMore = false);
    }
  }

  void _applyFilter(String value) {
    if (_filter == value) return;
    setState(() => _filter = value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reload());
  }

  /// 点一条消息：标已读 → 进播放页 / 详情页。
  Future<void> _openMessage(SiteMessage message) async {
    final scope = AppScope.of(context);
    final api = scope.api;

    // 1) 先本地置灰，别让用户看到「点进去了但红点还在」。
    _markLocalRead(message.id);

    // 2) 服务端标已读（失败不阻断跳转：这是次要动作）。
    if (!message.isRead) {
      unawaited(api.markMessageRead(message.id).catchError((Object _) {}));
      final episodeId = message.episodeId;
      if (episodeId != null && episodeId.isNotEmpty) {
        unawaited(
          api.markEpisodeMessagesRead(episodeId).catchError((Object _) {}),
        );
      }
      unawaited(scope.unread.refresh());
    }

    // 3) 剧集更新 + 有 videoId → 直接播这一集。
    if (message.isEpisodeUpdate && message.videoId != null) {
      final item = AnimeItem(
        id: message.videoId!,
        name: message.animeTitle ?? message.title,
        animeId: int.tryParse(message.animeId ?? ''),
        animeTitle: message.animeTitle,
        episodeTitle: _episodeLine(message),
        episodeId: int.tryParse(message.episodeId ?? ''),
      );
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => PlayerPage(item: item)));
      return;
    }

    // 4) 其余带 animeId 的 → 番剧详情页。
    final animeId = int.tryParse(message.animeId ?? '');
    if (animeId != null) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailPage(animeId: animeId),
        ),
      );
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('这条通知没有关联的番剧')));
  }

  /// 从消息内容里抠出集名：`《番名》更新了新剧集：第9话 xxx`。
  static String? _episodeLine(SiteMessage message) {
    final content = message.content;
    if (content == null) return message.animeTitle;
    final index = content.indexOf('新剧集：');
    if (index >= 0) return content.substring(index + 4).trim();
    return message.animeTitle;
  }

  void _markLocalRead(String id) {
    final items = [
      for (final item in _page.items)
        item.id == id ? item.copyWith(isRead: true) : item,
    ];
    setState(() {
      _page = Paged<SiteMessage>(
        items: items,
        total: _page.total,
        page: _page.page,
        pageSize: _page.pageSize,
        totalPages: _page.totalPages,
        hasMore: _page.hasMore,
      );
    });
  }

  /// 一键全部已读。
  Future<void> _markAllRead() async {
    if (_markingAll) return;
    final scope = AppScope.of(context);
    if (!scope.auth.value.isLoggedIn) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }

    final confirmed = await showAppConfirm(
      context,
      title: '全部标为已读',
      message: '所有未读消息都会被标记为已读，该操作不可撤销。',
    );
    if (confirmed != true || !mounted) return;

    setState(() => _markingAll = true);
    final ok = await scope.unread.markAllRead();
    if (!mounted) return;
    setState(() => _markingAll = false);

    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('操作失败，请稍后重试')));
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已全部标为已读')));
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: SecondaryAppBar(
        title: '消息中心',
        actions: [
          if (_markingAll)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 1.9),
              ),
            )
          else
            TextButton(
              onPressed: () => unawaited(_markAllRead()),
              child: const Text('全部已读', style: TextStyle(fontSize: 13)),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildFilterBar(context),
          Expanded(
            child: _loading
                // 消息是等高行：用列表骨架而不是转圈，
                // 数据回来时不会出现「突然长出一整屏」的跳变。
                ? const ListRowsSkeleton(
                    count: 7,
                    thumbWidth: 6,
                    thumbHeight: 6,
                    padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
                  )
                : RefreshIndicator(onRefresh: _reload, child: _buildList()),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context) {
    const filters = [
      ('', '全部'),
      ('episode_update', '剧集更新'),
      ('system', '系统通知'),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (value, label) in filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: Text(label),
                  selected: _filter == value,
                  showCheckmark: false,
                  onSelected: (_) => _applyFilter(value),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final error = _error;
    final items = _page.items;

    return CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyBlock(
              icon: Icons.cloud_off_rounded,
              title: '加载消息失败',
              hint: error,
              isError: true,
              onRetry: () => unawaited(_reload()),
            ),
          )
        else if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyBlock(
              icon: Icons.notifications_none_rounded,
              title: '暂无消息',
              hint: '追番有新剧集时会在这里提醒',
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => Padding(
              padding: EdgeInsets.fromLTRB(14, index == 0 ? 6 : 0, 14, 9),
              child: _MessageCard(
                message: items[index],
                onTap: () => unawaited(_openMessage(items[index])),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: LoadMoreFooter(
              hasMore: _page.hasMore,
              loading: _loadingMore,
              loadedLabel: '— 已加载全部 ${_page.total} 条 —',
              onLoadMore: () => unawaited(_loadMore()),
            ),
          ),
        ],
      ],
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, required this.onTap});

  final SiteMessage message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      role: SurfaceRole.card,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (!message.isRead)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 7),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                Expanded(
                  child: Text(
                    message.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: message.isRead
                          ? FontWeight.w500
                          : FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                _typeBadge(theme),
                if (message.createdAt != null) ...[
                  const SizedBox(width: 7),
                  Text(
                    _formatTime(message.createdAt!),
                    style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            if (message.content != null) ...[
              const SizedBox(height: 6),
              Text(
                message.content!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            // 可点进的消息给个明确暗示，否则用户不知道「这条能不能点」。
            if (message.canOpen) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    message.isEpisodeUpdate
                        ? Icons.play_circle_outline_rounded
                        : Icons.arrow_forward_rounded,
                    size: 13,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    message.isEpisodeUpdate ? '立即观看本集' : '查看番剧详情',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _typeBadge(ThemeData theme) {
    final isUpdate = message.isEpisodeUpdate;
    final color = isUpdate
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        message.typeLabel,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$month-$day $hour:$minute';
  }
}
