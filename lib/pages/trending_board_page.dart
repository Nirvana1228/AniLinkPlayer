import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../models/trending.dart';
import '../utils/motion.dart';
import '../widgets/blurred_backdrop.dart';
import '../widgets/remote_image.dart';
import 'anime_detail_page.dart';
import 'main_shell.dart';

/// 热播榜完整列表页。
///
/// 首页横幅/榜单只放前 5~20 条，点「查看全部」进这里看完整榜单。
/// 与「发现」页的 Bangumi 排行榜不是一回事：那个是 Bangumi 全站排名
/// （按评分），这个是弹弹的**播放热度**周榜/季榜，数据来源不同、
/// 排序逻辑不同，混在一个页面里会让人搞不懂「排名」到底按什么排。
class TrendingBoardPage extends StatefulWidget {
  const TrendingBoardPage({
    super.key,
    required this.board,
    required this.title,
    this.icon = Icons.local_fire_department_rounded,
  });

  /// 首页已经拉到的那份榜单（先渲染，避免白屏）。
  final TrendingBoard board;
  final String title;
  final IconData icon;

  @override
  State<TrendingBoardPage> createState() => _TrendingBoardPageState();
}

class _TrendingBoardPageState extends State<TrendingBoardPage> {
  late TrendingBoard _board = widget.board;
  bool _refreshing = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final api = AppScope.of(context).api;
      // 榜单有两个来源：全站周榜与季度新番榜，按标题区分。
      final next = widget.title.contains('新番')
          ? await api.fetchTrendingNewAnime()
          : await api.fetchTrendingHot();
      if (!mounted || next == null) return;
      setState(() => _board = next);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _open(TrendingItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(animeId: item.animeId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: SecondaryAppBar(title: widget.title, showHome: false),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (_board.dateFrom != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Icon(
                        widget.icon,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${_board.dateFrom} ~ ${_board.dateTo}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
              sliver: SliverList.builder(
                itemCount: _board.items.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: StaggeredFadeIn(
                    index: index,
                    child: _RankRow(
                      rank: index + 1,
                      item: _board.items[index],
                      onTap: () => unawaited(_open(_board.items[index])),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 榜单里的一行：名次 + 海报 + 标题 + 评分/热度。
///
/// 用列表而不是网格：完整榜单动辄 20~50 条，竖列表每屏能看到 5~6 条
/// 且**名次是连续的**，一眼扫下来比网格更符合「看排行」的诉求。
class _RankRow extends StatelessWidget {
  const _RankRow({required this.rank, required this.item, required this.onTap});

  final int rank;
  final TrendingItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final top = rank <= 3;

    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: top ? 17 : 14,
                    fontWeight: FontWeight.w700,
                    color: top
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.7,
                          ),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 48,
                  height: 68,
                  child: RemoteImage(
                    url: item.imageUrl,
                    fit: BoxFit.cover,
                    seed: item.animeId,
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      item.animeTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (item.rating != null) ...[
                          const Icon(
                            Icons.star_rounded,
                            size: 12,
                            color: Color(0xFFFBBF24),
                          ),
                          const SizedBox(width: 2),
                          Text(
                            item.rating!.toStringAsFixed(1),
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 9),
                        ],
                        if (item.heatLabel != null) ...[
                          Icon(
                            Icons.local_fire_department_rounded,
                            size: 12,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            '${item.heatLabel} 热度',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「回到首页」按钮。
///
/// 语义不是「pop 到栈底」——栈底是服务器列表，不是首页。
/// 而是「退回到主框架并把底部导航切到首页」，见 [popToHome]。
class HomeButton extends StatelessWidget {
  const HomeButton({super.key, this.tooltip = '回到首页'});

  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      icon: const Icon(Icons.home_outlined),
      onPressed: () => popToHome(context),
    );
  }
}

/// 退回主框架（[MainShell] 所在的那一层）并把导航切到首页。
///
/// 为什么不用 `popUntil((r) => r.isFirst)`：根路由是服务器列表页，
/// 「回首页」把用户送到服务器管理会非常困惑。这里按**路由名**找主框架，
/// 找不到再退回栈底兜底。
void popToHome(BuildContext context) {
  final navigator = Navigator.of(context);
  var found = false;
  navigator.popUntil((route) {
    if (route.settings.name == MainShell.routeName) {
      found = true;
      return true;
    }
    return route.isFirst;
  });
  if (found) MainShell.requestHomeTab();
}

/// 二级页统一 AppBar：返回键在左，**紧挨着**一个回首页按钮。
///
/// 把两者放一起是有意的：用户从三级页进来后，想「回首页」和想「退一级」
/// 是两个完全不同的意图，但都要先看一眼左上角；挨着放能减少一次视觉搜索。
///
/// 用自定义 [leading] 实现（`Row` 里塞两个按钮），而不是把首页按钮塞进
/// `actions`：actions 在右侧，与「返回」隔着整个标题栏，用户根本不会往那看。
class SecondaryAppBar extends StatelessWidget implements PreferredSizeWidget {
  const SecondaryAppBar({
    super.key,
    required this.title,
    this.actions,
    this.showHome = true,
  });

  final String title;
  final List<Widget>? actions;
  final bool showHome;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();

    return AppBar(
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      leadingWidth: (canPop ? 48 : 0) + (showHome ? 48 : 0) + 4,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canPop)
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded, size: 22),
              tooltip: '返回',
              visualDensity: VisualDensity.compact,
            ),
          if (showHome)
            IconButton(
              onPressed: () => popToHome(context),
              icon: const Icon(Icons.home_outlined, size: 21),
              tooltip: '回到首页',
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
      actions: actions,
    );
  }
}

/// 一个「模糊封面背景」的页头（详情页、榜单页通用）。
class BlurredHeader extends StatelessWidget {
  const BlurredHeader({
    super.key,
    required this.imageUrl,
    required this.child,
    this.height = 200,
  });

  final String? imageUrl;
  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          BlurredBackdrop(imageUrl: imageUrl, forceDarkScrim: true),
          child,
        ],
      ),
    );
  }
}
