import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../design/app_surface.dart';
import '../models/anime_item.dart';
import '../models/paged.dart';
import '../models/user_profile.dart';
import '../widgets/poster_grid.dart';
import '../widgets/skeleton.dart';
import '../widgets/remote_image.dart';
import 'anime_detail_page.dart';
import 'trending_board_page.dart';
import 'player_page.dart';

/// 观看历史（对齐网页端 `Profile › History.vue`）。
///
/// 数据来自**服务端** `/api/play-history`：跨设备、自带番剧名/封面/集名，
/// 因此这里不需要再去媒体库反查标题。
///
/// 删除/清空是写操作，本次未接（用户要求不做写操作）。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const int _pageSize = 20;

  final ScrollController _scroll = ScrollController();

  Paged<PlayHistoryItem> _page = Paged.empty();
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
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
          .fetchPlayHistory(page: 1, pageSize: _pageSize);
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
      final next = await AppScope.of(context).api
          .fetchPlayHistory(page: _page.page + 1, pageSize: _pageSize);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: const SecondaryAppBar(title: '观看历史'),
      body: _loading
          ? const ListRowsSkeleton(count: 6, thumbWidth: 78, thumbHeight: 108)
          : RefreshIndicator(onRefresh: _reload, child: _buildList(theme)),
    );
  }

  Widget _buildList(ThemeData theme) {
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
              title: '加载播放历史失败',
              hint: error,
              isError: true,
              onRetry: () => unawaited(_reload()),
            ),
          )
        else if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyBlock(
              icon: Icons.history_rounded,
              title: '还没有观看记录',
              hint: '看过的剧集会出现在这里',
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return Padding(
                padding: EdgeInsets.fromLTRB(14, index == 0 ? 10 : 0, 14, 10),
                child: _HistoryCard(
                  item: item,
                  onPlay: () => unawaited(_resume(item)),
                  onDetail: () => unawaited(_openDetail(item)),
                ),
              );
            },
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

  Future<void> _resume(PlayHistoryItem entry) async {
    final videoId = entry.videoId;
    if (videoId == null || videoId.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这条记录没有可播放的视频')));
      return;
    }

    final item = AnimeItem(
      id: videoId,
      name: entry.videoName ?? entry.animeTitle,
      animeId: int.tryParse(entry.animeId ?? ''),
      animeTitle: entry.animeTitle,
      episodeTitle: entry.videoName,
      episodeId: int.tryParse(entry.episodeId ?? ''),
    );

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(
          item: item,
          startAt: entry.progressSeconds > 5
              ? Duration(seconds: entry.progressSeconds)
              : null,
        ),
      ),
    );
    if (mounted) unawaited(_reload());
  }

  Future<void> _openDetail(PlayHistoryItem entry) async {
    final animeId = int.tryParse(entry.animeId ?? '');
    if (animeId == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(animeId: animeId),
      ),
    );
    if (mounted) unawaited(_reload());
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.onPlay,
    required this.onDetail,
  });

  final PlayHistoryItem item;
  final VoidCallback onPlay;
  final VoidCallback onDetail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      role: SurfaceRole.card,
      onTap: onDetail,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 78,
                height: 108,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RemoteImage(
                      url: item.imageUrl,
                      fit: BoxFit.cover,
                      seed: item.animeTitle.hashCode,
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(
                        value: item.ratio,
                        minHeight: 3,
                        backgroundColor: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.animeTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (item.videoName != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.videoName!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.3,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _formatTime(item.lastPlayTime),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        item.isCompleted ? '已看完' : '${item.progressPercent}%',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: onPlay,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        icon: const Icon(Icons.play_arrow_rounded, size: 16),
                        label: const Text(
                          '继续播放',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        item.progressLabel,
                        style: TextStyle(
                          fontSize: 10,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatTime(DateTime? time) {
    if (time == null) return '--';
    final now = DateTime.now();
    final sameYear = time.year == now.year;
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return sameYear ? '$month-$day $hour:$minute' : '${time.year}-$month-$day';
  }
}
