import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../design/app_surface.dart';
import '../models/anime_item.dart';
import '../models/paged.dart';
import '../models/user_profile.dart';
import '../widgets/poster_grid.dart';
import '../widgets/skeleton.dart';
import 'player_page.dart';
import 'anime_detail_page.dart';
import 'trending_board_page.dart';
import '../widgets/remote_image.dart';

/// 我的弹幕（对齐网页端 `Profile › Danmaku.vue`）。
///
/// 跳转行为**沿用网页端** `goToPlayer`：
/// * `videoId` 非空 → 直接进播放页并 seek 到发送位置（`t` 参数）；
/// * 否则 `animeId` 非空 → 进番剧详情页。
///
/// 删除弹幕是写操作，本次未接。
class MyDanmakuPage extends StatefulWidget {
  const MyDanmakuPage({super.key});

  @override
  State<MyDanmakuPage> createState() => _MyDanmakuPageState();
}

class _MyDanmakuPageState extends State<MyDanmakuPage> {
  static const int _pageSize = 20;

  final ScrollController _scroll = ScrollController();

  Paged<DanmakuRecord> _page = Paged.empty();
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
          .fetchMyDanmakuRecords(page: 1, pageSize: _pageSize);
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
          .fetchMyDanmakuRecords(page: _page.page + 1, pageSize: _pageSize);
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

  /// 打开一条弹幕的落点（对齐 web `goToPlayer`）。
  Future<void> _open(DanmakuRecord record) async {
    final videoId = int.tryParse(record.videoId ?? '');
    final animeId = int.tryParse(record.animeId ?? '');

    if (videoId != null) {
      final item = AnimeItem(
        id: record.videoId!,
        name: record.episodeTitle ?? record.animeTitle ?? '播放',
        animeId: animeId,
        animeTitle: record.animeTitle,
        episodeTitle: record.episodeTitle,
        // episodeId 在播放语境里是**弹幕库 id**；发送弹幕接口用的是它。
        episodeId: int.tryParse(record.episodeId ?? ''),
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerPage(
            item: item,
            // seek 到弹幕发送位置。
            startAt: record.time > 0
                ? Duration(milliseconds: (record.time * 1000).round())
                : null,
          ),
        ),
      );
      return;
    }
    if (animeId != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailPage(
            animeId: animeId,
            fallbackTitle: record.animeTitle,
            fallbackCoverUrl: record.imageUrl,
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('这条弹幕没有关联的番剧或视频')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const SecondaryAppBar(title: '我的弹幕'),
      body: _loading
          ? const ListRowsSkeleton(count: 6)
          : RefreshIndicator(onRefresh: _reload, child: _buildList()),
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
              title: '加载弹幕失败',
              hint: error,
              isError: true,
              onRetry: () => unawaited(_reload()),
            ),
          )
        else if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyBlock(
              icon: Icons.comment_bank_rounded,
              title: '还没有发过弹幕',
              hint: '在播放页发一条试试',
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) => Padding(
              padding: EdgeInsets.fromLTRB(14, index == 0 ? 10 : 0, 14, 10),
              child: _DanmakuCard(
                record: items[index],
                onTap: () => unawaited(_open(items[index])),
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

class _DanmakuCard extends StatelessWidget {
  const _DanmakuCard({required this.record, required this.onTap});

  final DanmakuRecord record;
  final VoidCallback onTap;

  bool get _canJump =>
      (record.videoId != null && record.videoId!.isNotEmpty) ||
      (record.animeId != null && record.animeId!.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSurface(
      role: SurfaceRole.card,
      padding: const EdgeInsets.all(11),
      onTap: _canJump ? onTap : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 44,
                  height: 60,
                  child: RemoteImage(
                    url: record.imageUrl,
                    fit: BoxFit.cover,
                    seed: (record.animeTitle ?? '').hashCode,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.animeTitle ?? '未知番剧',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (record.episodeTitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        record.episodeTitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.16,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            record.timeLabel,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        if (record.createdAt != null) ...[
                          const SizedBox(width: 7),
                          Text(
                            _formatDate(record.createdAt!),
                            style: TextStyle(
                              fontSize: 9.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // 「定位」按钮：与网页端的按钮同语义。videoId 直接播放并
              // seek；只有 animeId 时进详情页。
              if (_canJump)
                SizedBox(
                  height: 30,
                  child: OutlinedButton.icon(
                    onPressed: onTap,
                    icon: Icon(
                      Icons.play_arrow_rounded,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    label: Text(
                      '定位',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: Size.zero,
                      side: BorderSide(
                        color: theme.colorScheme.primary.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 9),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.24),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              record.comment,
              style: const TextStyle(fontSize: 12.5, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatDate(DateTime time) {
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    return '${time.year}-$month-$day';
  }
}
