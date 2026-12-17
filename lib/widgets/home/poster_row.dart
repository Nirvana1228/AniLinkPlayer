import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/design_tokens.dart';
import '../../models/trending.dart';
import '../../utils/motion.dart';
import '../../utils/breakpoints.dart';
import '../blurred_backdrop.dart';
import '../poster_title.dart';
import '../remote_image.dart';

/// 首页横幅（对齐网页端 `Home.vue` 的 hero-section）。
///
/// ## 为什么背景不用封面原图直接铺
///
/// 海报是 2:3 竖构图，铺到 16:9 的横条上必须裁掉 2/3 的高度或拉变形；
/// 而且弹弹的 `poster/medium` 本身就偏小，放大到 1080 宽会明显发虚。
/// 网页端的做法是：**右侧放一张原始比例的海报卡，背景用同一张图模糊化**。
/// 这样既保留了海报的正确裁切，背景又因为是「故意糊的」而不暴露清晰度问题。
///
/// 自动播放用可取消 Timer，用户手动滑动后重置计时，
/// 避免「刚翻到第 3 张，1 秒后被轮播抢走」。
class HomeHeroCarousel extends StatefulWidget {
  const HomeHeroCarousel({
    super.key,
    required this.items,
    required this.onTap,
    this.heroSurface = 'home-hero',
  });

  final List<TrendingItem> items;
  final ValueChanged<TrendingItem> onTap;

  /// Hero 共享元素的分组名，见 [heroTagFor]。
  final String heroSurface;

  @override
  State<HomeHeroCarousel> createState() => _HomeHeroCarouselState();
}

class _HomeHeroCarouselState extends State<HomeHeroCarousel> {
  static const Duration _interval = Duration(milliseconds: 5500);

  /// 卡片轮播的翻页控制器。
  ///
  /// `viewportFraction` 用 1.0（默认）：横幅本来就被限宽居中，
  /// 再把它缩到 0.92 会让左右各露出一条 30dp 宽的**残片**——
  /// 在宽屏上那两片看起来像被裁坏的图，而不是「还有别的卡片」。
  /// 「能往两边滑」的暗示交给底部的页码点。
  final PageController _controller = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _restartTimer();
  }

  @override
  void didUpdateWidget(HomeHeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) _restartTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _controller.dispose();
    super.dispose();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(_interval, (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.items.length;
      _controller.animateToPage(
        next,
        duration: AppMotion.long,
        curve: AppMotion.enter,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    // 横幅高度随窗口宽度放大：手机 176dp、平板 240dp。
    // 平板上一屏能放下的内容更多，用手机高度会显得横幅是条细缝。
    final size = windowSizeOf(context);
    final heroHeight = switch (size) {
      WindowSizeClass.compact => 176.0,
      WindowSizeClass.medium => 196.0,
      WindowSizeClass.expanded => 210.0,
      WindowSizeClass.large => 224.0,
      WindowSizeClass.extraLarge => 236.0,
    };

    // 宽屏上给横幅一个**最大宽度**并居中。
    //
    // 1160dp 的可用宽度下，一张撑满的 16:9 模糊图会变成一堵 1160×240
    // 的墙：左边一行字、右边一张小海报，中间全是糊掉的色块。
    // 限到 820dp 之后它才重新“是张卡片”，两侧的留白让眼睛有休息的地方。
    const maxHeroWidth = 820.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > maxHeroWidth
            ? maxHeroWidth
            : constraints.maxWidth;
        return Center(
          child: SizedBox(
            width: width,
            height: heroHeight,
            child: Stack(
              children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: widget.items.length,
                  onPageChanged: (value) {
                    setState(() => _index = value);
                    _restartTimer();
                  },
                  itemBuilder: (context, index) {
                    final item = widget.items[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: ClipRRect(
                        // MD3 的大圆角容器：与列表卡片同一套语言，
                        // 而不是把图片直接顶到屏幕边缘。
                        borderRadius: BorderRadius.circular(20),
                        child: _HeroSlide(
                          item: item,
                          tag: heroTagFor(item.animeId, widget.heroSurface),
                          onTap: () => widget.onTap(item),
                        ),
                      ),
                    );
                  },
                ),
                // 页码指示点：压在底部左侧文案区之外，不遮挡标题。
                if (widget.items.length > 1)
                  Positioned(
                    right: 22,
                    bottom: 12,
                    child: Row(
                      children: [
                        for (var i = 0; i < widget.items.length; i++)
                          AnimatedContainer(
                            duration: AppMotion.short,
                            curve: AppMotion.enter,
                            margin: const EdgeInsets.only(left: 4),
                            width: i == _index ? 16 : 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.38),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroSlide extends StatelessWidget {
  const _HeroSlide({
    required this.item,
    required this.tag,
    required this.onTap,
  });

  final TrendingItem item;
  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = windowSizeOf(context);
    // 海报等比放大（2:3 不变）：宽屏上 92dp 太小，
    // 会被右侧大片空白衬得像缩略图。
    final posterWidth = switch (size) {
      WindowSizeClass.compact => 92.0,
      WindowSizeClass.medium => 110.0,
      WindowSizeClass.expanded => 128.0,
      WindowSizeClass.large => 138.0,
      WindowSizeClass.extraLarge => 148.0,
    };

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 模糊封面当背景（不是原图直铺）。
          // 横幅左侧是白字文案，必须压在暗底上——与 App 主题无关，
          // 所以强制暗色遮罩（浅色主题下压白会让文字直接消失）。
          BlurredBackdrop(
            imageUrl: item.imageUrl,
            blur: 1.0,
            forceDarkScrim: true,
            // 横幅下面是内容区，不需要向页面背景色渐隐。
            fadeBottom: false,
          ),

          // 内容：左侧文案 + 右侧标准海报。
          Padding(
            padding: EdgeInsets.fromLTRB(
              pageHorizontalPadding(size) + 2,
              6,
              pageHorizontalPadding(size),
              12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.isOnAir)
                        Container(
                          margin: const EdgeInsets.only(bottom: 7),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '热播中',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onPrimary,
                            ),
                          ),
                        ),
                      Text(
                        item.animeTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (item.rating != null) ...[
                            const Icon(
                              Icons.star_rounded,
                              size: 13,
                              color: Color(0xFFFBBF24),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              item.rating!.toStringAsFixed(1),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          if (item.heatLabel != null)
                            Flexible(
                              child: Text(
                                '${item.heatLabel} 热度',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white.withValues(alpha: 0.8),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // 右侧标准海报（2:3 原比例）。共享元素转场从这里飞到详情页。
                TapScale(
                  onTap: onTap,
                  child: Hero(
                    tag: tag,
                    // 转场中途用小圆角，落位后详情页自己会画更大的圆角。
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: SizedBox(
                        width: posterWidth,
                        height: posterWidth * 1.5,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RemoteImage(
                              url: item.imageUrl,
                              fit: BoxFit.cover,
                              seed: item.animeId,
                            ),
                            // 极轻的暗角，让白底海报也能与深色背景衔接。
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.center,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x00000000),
                                    Color(0x55000000),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 分区标题。
///
/// ## 两套风格是两种结构，不是两种配色
///
/// 设计约定里这两条路径**没有共享任何布局代码**：
///
/// * **MD3** —— 28dp 的 `primaryContainer` 圆点装 16dp 图标，标题
///   `titleLarge` SemiBold，右侧 32dp 的 `secondaryContainer` 圆按钮放箭头。
///   强调色在这里是**装饰**：它告诉眼睛「这是一个区块」。
/// * **液态玻璃** —— 没有图标、没有圆点、没有底色。标题 `headlineSmall`
///   Bold，箭头裸放在右侧 22dp。注释写得很直白：
///   *"clean style carries hierarchy by weight alone; the accent stays
///   reserved for actions"*（层级只靠字重表达，强调色留给真正的操作）。
///
/// 这就是「通盘统一」的实质：不是把同一个组件换个圆角，而是**换一种
/// 表达层级的方式**。MD3 用色块分区，玻璃用留白与字重分区。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.onMore,
    this.moreLabel = '查看全部',
  });

  final String title;

  /// MD3 下显示在圆点里的图标；玻璃风格忽略它。
  final IconData? icon;

  final String? subtitle;
  final VoidCallback? onMore;
  final String moreLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = AppDesign.of(context);
    final pad = tokens.pageHorizontalPadding;

    if (tokens.isGlass) {
      // ---- 液态玻璃：纯文字，层级靠字重 ----
      final text = Text(
        title,
        style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
      final arrow = Icon(
        Icons.chevron_right_rounded,
        size: 22,
        color: scheme.onSurfaceVariant,
      );

      if (onMore == null) {
        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 18, pad, 10),
          child: Align(alignment: Alignment.centerLeft, child: text),
        );
      }
      return InkWell(
        onTap: onMore,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad, 18, pad, 10),
          child: Row(
            children: [
              Flexible(child: text),
              arrow,
            ],
          ),
        ),
      );
    }

    // ---- MD3：色块圆点 + 胶囊箭头按钮 ----
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, 20, pad, 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon ?? Icons.widgets_rounded,
              size: 16,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (onMore != null)
            Material(
              color: scheme.secondaryContainer,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onMore,
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 横滑分页的页码点。
///
/// 当前页拉长成 18×6 的胶囊，其余是 6×6 的圆点；宽度与颜色都用弹簧过渡。
/// MD3 用 `primary` 作选中色，玻璃风格用 `onSurface`——后者的强调色
/// 只留给操作，页码点属于「状态指示」不是「可点操作」。
///
/// 最多显示 7 个点并随当前页居中滚动：超过 7 页时把所有点铺出来会变成
/// 一排细碎的像素噪点。
class HomePagerDots extends StatelessWidget {
  const HomePagerDots({
    super.key,
    required this.pageCount,
    required this.currentPage,
  });

  final int pageCount;
  final int currentPage;

  static const int _maxDots = 7;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = AppDesign.of(context);

    final active = tokens.isGlass ? scheme.onSurface : scheme.primary;
    final inactive = scheme.onSurface.withValues(alpha: 0.18);

    final dotCount = pageCount < _maxDots ? pageCount : _maxDots;
    final first = (currentPage - dotCount ~/ 2).clamp(0, pageCount - dotCount);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < dotCount; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          AnimatedContainer(
            duration: const Duration(milliseconds: 320),
            curve: AppMotion.smoothSpring(),
            width: first + i == currentPage ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: first + i == currentPage ? active : inactive,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ],
    );
  }
}

/// 横向海报行（手机竖屏下比 3 列网格更省滚动成本）。
class PosterRow extends StatelessWidget {
  const PosterRow({
    super.key,
    required this.items,
    required this.onTap,
    this.showRank = true,
    this.heroSurface = 'home-row',
  });

  final List<TrendingItem> items;
  final ValueChanged<TrendingItem> onTap;
  final bool showRank;
  final String heroSurface;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    // 卡片宽度用**固定 dp**，不按行宽切槽位。
    //
    // 设计约定的理由：按行宽切槽位时，卡片会在「一屏 3 张」和「一屏 4 张」
    // 的分界点上突然跳变一次宽度；而固定 dp 让卡片随系统显示大小
    // 等比缩放，滚动时的视觉节奏是连续的。
    // 手机 148dp（一屏约 3 张），平板 172dp。
    final cardWidth = shelfCardWidth(windowWidth);
    // 卡片 = 海报(1.5 倍宽)。标题已经压进封面内部，不再额外占一行。
    final rowHeight = cardWidth * 1.5 + 4;

    return SizedBox(
      height: rowHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // 横向列表的左右内边距 8dp（不是页面的 16/20dp）：
        // 卡片本身有圆角，贴边时视觉上已经留出了呼吸位。
        padding: const EdgeInsets.symmetric(horizontal: kShelfContentPadding),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: kShelfCardSpacing),
        itemBuilder: (context, index) => StaggeredFadeIn(
          index: index,
          child: _PosterCard(
            item: items[index],
            width: cardWidth,
            rank: showRank ? index + 1 : null,
            tag: heroTagFor(items[index].animeId, heroSurface),
            onTap: () => onTap(items[index]),
          ),
        ),
      ),
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.item,
    required this.onTap,
    required this.tag,
    required this.width,
    this.rank,
  });

  final TrendingItem item;
  final VoidCallback onTap;
  final String tag;
  final double width;
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SizedBox(
      width: width,
      child: TapScale(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: width,
            height: width * 1.5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Hero(
                  tag: tag,
                  child: RemoteImage(
                    url: item.imageUrl,
                    fit: BoxFit.cover,
                    seed: item.animeId,
                  ),
                ),
                // 标题压进封面底部（白字 + 黑色渐变），不再另起一行。
                PosterTitleOverlay(
                  title: item.animeTitle,
                  subtitle: item.heatLabel == null
                      ? null
                      : '${item.heatLabel} 热度',
                  trailing: item.rating == null
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              size: 11,
                              color: Color(0xFFFBBF24),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              item.rating!.toStringAsFixed(1),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                ),
                if (rank != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: rank! <= 3
                            ? theme.colorScheme.primary
                            : Colors.black.withValues(alpha: 0.62),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(10),
                          bottomRight: Radius.circular(8),
                        ),
                      ),
                      child: Text(
                        '$rank',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: rank! <= 3
                              ? theme.colorScheme.onPrimary
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
