import 'package:flutter/material.dart';

/// 骨架屏基础件。
///
/// ## 为什么要有这个文件
///
/// 之前每个页面在加载时都摆一个 `CircularProgressIndicator`。转圈的代价是：
/// **它不告诉用户「马上要出现什么」**，页面从「空白 + 转圈」跳到「满屏内容」
/// 是一次突变，观感上非常像网页（浏览器白屏 → 内容砸下来）。
///
/// 骨架屏的价值在于「先摆好版式，再填内容」：用户看到的是
/// 「海报位 + 标题条 + 两行正文」的灰块，网络回来后灰块原地变成真内容，
/// 位置不回跳、视线不用重新找。这是原生客户端与网页最容易区分的细节之一。
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.radius = 8,
    this.opacity = 0.055,
  });

  final double? width;
  final double? height;
  final double radius;

  /// 灰块强度。叠在深色背景上取 0.055 左右最像「待填充」，
  /// 再高就会被误认成真实色块。
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        // 用主题的 onSurface 而不是写死白色：浅色主题下写死白色
        // 灰块会完全看不见（背景本来就是白的）。
        color: Theme.of(context).colorScheme.onSurface
            .withValues(alpha: opacity),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 亮度呼吸：让骨架整块「一动」，而不是死灰。
///
/// 纯静态灰块看起来像加载失败后的占位；一个 1.4 秒的明暗循环能明确
/// 传达「正在处理中」。用 [AnimatedBuilder] 驱动单个 controller，
/// 不依赖第三方 shimmer 包。
class SkeletonShimmer extends StatefulWidget {
  const SkeletonShimmer({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<SkeletonShimmer> createState() => _SkeletonShimmerState();
}

class _SkeletonShimmerState extends State<SkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(SkeletonShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.enabled && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return FadeTransition(
      // 0.5~1.0：不要闪到 0，否则骨架会「消失」一下，反而更乱。
      opacity: Tween<double>(
        begin: 0.5,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: widget.child,
    );
  }
}

/// 海报网格骨架：列数与 [PosterGrid] 完全一致，加载完原地替换。
class PosterGridSkeleton extends StatelessWidget {
  const PosterGridSkeleton({
    super.key,
    this.count = 9,
    this.crossAxisCount = 3,
    this.showMeta = true,
  });

  final int count;
  final int crossAxisCount;
  final bool showMeta;

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 18),
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 130,
          crossAxisSpacing: 10,
          mainAxisSpacing: 12,
          childAspectRatio: 2 / 3,
        ),
        itemCount: count,
        itemBuilder: (context, index) => const SkeletonBox(radius: 10),
      ),
    );
  }
}

/// 竖列表骨架：一行 = 缩略图 + 两行文字，用于历史/追番/消息/榜单。
class ListRowsSkeleton extends StatelessWidget {
  const ListRowsSkeleton({
    super.key,
    this.count = 6,
    this.thumbWidth = 56,
    this.thumbHeight = 78,
    this.padding = const EdgeInsets.fromLTRB(14, 10, 14, 10),
  });

  final int count;
  final double thumbWidth;
  final double thumbHeight;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 4),
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count,
        itemBuilder: (context, index) => Padding(
          padding: padding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonBox(width: thumbWidth, height: thumbHeight, radius: 9),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SkeletonBox(height: 11, radius: 5),
                    const SizedBox(height: 7),
                    FractionallySizedBox(
                      widthFactor: 0.62,
                      child: SkeletonBox(height: 9, radius: 4),
                    ),
                    const SizedBox(height: 10),
                    FractionallySizedBox(
                      widthFactor: 0.4,
                      child: SkeletonBox(height: 8, radius: 4),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 详情页骨架：模糊头图位 + 海报 + 标题条 + 播放按钮 + 选集条。
///
/// 布局是**照着真实详情页排的**，所以数据回来后只有颜色从灰变彩，
/// 结构完全不动。这是「像客户端」和「像网页」的分水岭。
class DetailPageSkeleton extends StatelessWidget {
  const DetailPageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;

    return SkeletonShimmer(
      child: ListView(
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, topInset + 52, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBox(width: 116, height: 174, radius: 11),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SkeletonBox(height: 17, radius: 6),
                      const SizedBox(height: 7),
                      FractionallySizedBox(
                        widthFactor: 0.7,
                        child: SkeletonBox(height: 17, radius: 6),
                      ),
                      const SizedBox(height: 14),
                      const SkeletonBox(width: 96, height: 22, radius: 8),
                      const SizedBox(height: 12),
                      FractionallySizedBox(
                        widthFactor: 0.84,
                        child: const SkeletonBox(height: 10, radius: 5),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: const [
                          SkeletonBox(width: 42, height: 24, radius: 6),
                          SizedBox(width: 10),
                          SkeletonBox(width: 92, height: 12, radius: 6),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: SkeletonBox(height: 44, radius: 22),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Row(
              children: [
                SkeletonBox(width: 40, height: 14, radius: 5),
                SizedBox(width: 22),
                SkeletonBox(width: 56, height: 14, radius: 5),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                SkeletonBox(width: 16, height: 16, radius: 4),
                SizedBox(width: 6),
                SkeletonBox(width: 48, height: 13, radius: 5),
              ],
            ),
          ),
          SizedBox(
            height: 96,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 4,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, _) => const SkeletonBox(width: 132, radius: 8),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 22, 16, 0),
            child: SkeletonBox(height: 13, radius: 5),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(height: 11, radius: 5),
                SizedBox(height: 8),
                SkeletonBox(height: 11, radius: 5),
                SizedBox(height: 8),
                FractionallySizedBox(
                  widthFactor: 0.66,
                  child: SkeletonBox(height: 11, radius: 5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}

/// 首页骨架：横幅位 + 两排海报。
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: ListView(
        padding: const EdgeInsets.only(top: 8),
        physics: const NeverScrollableScrollPhysics(),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: SkeletonBox(height: 196, radius: 16),
          ),
          for (var row = 0; row < 2; row++) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 8, 18, 10),
              child: Row(
                children: [
                  SkeletonBox(width: 18, height: 18, radius: 5),
                  SizedBox(width: 7),
                  SkeletonBox(width: 96, height: 13, radius: 5),
                ],
              ),
            ),
            SizedBox(
              height: 208,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                physics: const NeverScrollableScrollPhysics(),
                itemCount: 4,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, _) => const SizedBox(
                  width: 118,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: SkeletonBox(radius: 10)),
                      SizedBox(height: 6),
                      SkeletonBox(height: 9, radius: 4),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 「我的」页骨架：用户卡片 + 四宫格统计 + 功能列表。
class ProfileSkeleton extends StatelessWidget {
  const ProfileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: SkeletonBox(height: 90, radius: 16),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 2.35,
              children: [
                for (var i = 0; i < 4; i++) const SkeletonBox(radius: 14),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: SkeletonBox(height: 230, radius: 14),
          ),
        ],
      ),
    );
  }
}
