import 'package:flutter/material.dart';

import '../design/design_tokens.dart';
import 'poster_title.dart';
import 'remote_image.dart';

/// 海报网格卡片。
///
/// ## 网格密度**随风格变化**，不只是圆角
///
/// 这是设计约定里最容易被忽略、但影响最大的一条：
///
/// | | MD3 | 液态玻璃 |
/// |---|---|---|
/// | 单元最小宽 | 120dp | 150dp |
/// | 间距 | 10dp | 14dp |
/// | 手机列数 | 自适应（约 3 列） | **固定 2 列** |
///
/// 原注释写得很直白：*"two large tiles per row on phones reads calmer
/// than three thumbnails"*——玻璃风格用两张大卡换更慢的阅读节奏。
/// 所以切风格时，屏幕上的信息密度会真的变，而不是「同样的排布换个圆角」。
class PosterGrid extends StatelessWidget {
  const PosterGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding,
    this.minCellSize,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// 为 null 时按当前风格与窗口宽度给。
  final EdgeInsets? padding;

  /// 覆盖单元最小宽度。
  final double? minCellSize;

  @override
  Widget build(BuildContext context) {
    final spec = gridSpecOf(context);
    final effectivePadding =
        padding ?? EdgeInsets.symmetric(horizontal: spec.pageHorizontalPadding);

    return GridView.builder(
      padding: effectivePadding,
      gridDelegate: posterSliverDelegate(context, minCellSize: minCellSize),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );
  }
}

/// 按「风格 + 窗口宽度」取网格规格。
GridSpec gridSpecOf(BuildContext context) {
  final tokens = AppDesign.of(context);
  final tablet = isTabletLayout(MediaQuery.sizeOf(context).width);
  final clean = tokens.isGlass;

  if (!tablet) return tokens.grid;

  // 平板：页边距 28，间距玻璃 18 / MD3 14，单元玻璃 156 / MD3 144。
  return GridSpec(
    pageHorizontalPadding: 28,
    contentPadding: 14,
    spacing: clean ? 18 : 14,
    minCellSize: clean ? 156 : 144,
    // 平板不强制列数。
    twoColumnPhone: false,
  );
}

/// 给 `SliverGrid` 用的同一套规格（发现页/资料库/排行榜都在用 sliver）。
SliverGridDelegate posterSliverDelegate(
  BuildContext context, {
  double? minCellSize,
  double? crossAxisSpacing,
}) {
  final spec = gridSpecOf(context);
  final cell = minCellSize ?? spec.minCellSize;
  final spacing = crossAxisSpacing ?? spec.spacing;

  // 手机 + 玻璃风格：强制两列。
  // 其它情况用自适应：`MaxCrossAxisExtent` 按**真实约束**反推列数，
  // 不需要事先知道可用宽度（`gridDelegate` 拿不到）。
  if (spec.twoColumnPhone) {
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      crossAxisSpacing: spacing,
      mainAxisSpacing: spacing,
      childAspectRatio: 2 / 3,
    );
  }
  return SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: cell,
    crossAxisSpacing: spacing,
    mainAxisSpacing: spacing,
    childAspectRatio: 2 / 3,
  );
}

/// 便捷版（历史命名保留）。
SliverGridDelegate adaptivePosterDelegate(
  BuildContext context, {
  double? minCellSize,
}) {
  return posterSliverDelegate(context, minCellSize: minCellSize);
}

/// 单张海报卡：封面 + 可选角标 + 标题 + 副标题。
class PosterGridCard extends StatelessWidget {
  const PosterGridCard({
    super.key,
    required this.title,
    required this.onTap,
    this.imageUrl,
    this.badge,
    this.badgeColor,
    this.score,
    this.meta,
    this.dimmed = false,
    this.heroTag,
  });

  final String title;
  final VoidCallback onTap;
  final String? imageUrl;

  /// 共享元素转场的分组 tag（见 `heroTagFor`）。
  ///
  /// 网格卡片**必须**参与 Hero：它才是用户最常点的那类卡片。
  /// 只给首页横幅加 Hero 的话，用户会在「横幅能飞、网格不能飞」
  /// 之间感到不一致——同一部番、同样的封面，动效却时有时无。
  final String? heroTag;

  /// 左上角角标（排名 `#12` / `Bangumi` / 未读集数）。
  final String? badge;
  final Color? badgeColor;

  /// 右下角评分。
  final double? score;

  /// 标题下方的小字（类型 / 年份）。
  final String? meta;

  /// 变暗（仅关联 Bangumi、暂无本地片源时用）。
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final radius = AppDesign.of(context).coverSmallRadius;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: dimmed ? 0.72 : 1,
                child: heroTag == null
                    ? RemoteImage(
                        url: imageUrl,
                        fit: BoxFit.cover,
                        seed: title.hashCode,
                      )
                    : Hero(
                        tag: heroTag!,
                        child: RemoteImage(
                          url: imageUrl,
                          fit: BoxFit.cover,
                          seed: title.hashCode,
                        ),
                      ),
              ),
              // 标题与副标题压在封面底部：白字 + 黑色渐变。
              // 不再另起一行，卡片本身就是一张完整海报。
              PosterTitleOverlay(
                title: title,
                subtitle: (meta != null && meta!.isNotEmpty) ? meta : null,
                fontSize: 11.5,
                trailing: score == null
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.star_rounded,
                            size: 10,
                            color: Color(0xFFFBBF24),
                          ),
                          const SizedBox(width: 2),
                          Text(
                            score!.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
              ),
              if (badge != null)
                Positioned(
                  left: 0,
                  top: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor ?? const Color(0xCC000000),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(12),
                        bottomRight: Radius.circular(8),
                      ),
                    ),
                    child: Text(
                      badge!,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一的空态 / 错误态块（对齐网页端 `.empty-block`）。
class EmptyBlock extends StatelessWidget {
  const EmptyBlock({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.onRetry,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final VoidCallback? onRetry;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isError
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: color.withValues(alpha: 0.45)),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: isError ? theme.colorScheme.error : null,
            ),
          ),
          if (hint != null) ...[
            const SizedBox(height: 5),
            Text(
              hint!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
          ],
        ],
      ),
    );
  }
}

/// 列表底部的「加载中 / 已加载全部」提示。
class LoadMoreFooter extends StatelessWidget {
  const LoadMoreFooter({
    super.key,
    required this.hasMore,
    required this.loading,
    required this.loadedLabel,
    this.onLoadMore,
  });

  final bool hasMore;
  final bool loading;
  final String loadedLabel;
  final VoidCallback? onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 9),
            Text(
              '加载中…',
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    if (!hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(
            loadedLabel,
            style: TextStyle(
              fontSize: 11.5,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: OutlinedButton(onPressed: onLoadMore, child: const Text('加载更多')),
      ),
    );
  }
}
