import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_surface.dart';
import 'design_tokens.dart';
import 'liquid_glass.dart';

/// 底部面板的展开档位。
enum SheetDetent {
  /// 半屏（初始档）。高度 = min(可用高 × 0.72, 620dp)。
  half,

  /// 全屏。
  full,

  /// 已关闭。
  dismissed,
}

/// 打开一个应用统一的底部面板。
///
/// 与 `showModalBottomSheet` 的差别：
/// * 背景遮罩是**黑 32%**（设计约定的默认值），不是系统那个偏淡的 scrim；
/// * 面板顶部圆角走 token（玻璃 30 / MD3 28）；
/// * 面板自带拖拽勾柄，且默认是「半屏 → 可拖到全屏」的两档结构。
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool expandable = true,
  Color? barrierColor,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) => expandable
        ? HalfExpandableSheet(child: Builder(builder: builder))
        : AppSheetBody(fill: false, child: Builder(builder: builder)),
  );
}

/// 半屏可拖到全屏的面板。
///
/// ## 三档吸附
///
/// 松手时按当前高度落位（设计约定的判定，不是「拖过一半就变」）：
///
/// | 当前高度 | 落位 |
/// |---|---|
/// | ≤ 半屏 − 96dp | 关闭 |
/// | ≥ (半屏 + 全屏) / 2 | 全屏 |
/// | 其余 | 半屏 |
///
/// 那个 96dp 的偏移量很关键：它让「稍微往下拉一点」不会立刻关掉面板，
/// 用户必须有明确的关闭意图。吸附动画 800ms `LinearOutSlowIn`——
/// 比常见的 300ms 慢得多，但正因为慢，拖到一半松手时面板「飘」回去的
/// 过程是可以被眼睛跟住的，不会像瞬移。
///
/// ## 手势只挂在勾柄和标题条上
///
/// 面板内容通常是可滚动列表，如果把垂直拖拽挂在整块上，滚动和拖拽会
/// 互相抢手势。设计约定的做法是：拖拽区只有顶部那条勾柄（含标题行），
/// 内容区完全交给列表。
class HalfExpandableSheet extends StatefulWidget {
  const HalfExpandableSheet({super.key, required this.child});

  final Widget child;

  @override
  State<HalfExpandableSheet> createState() => _HalfExpandableSheetState();
}

class _HalfExpandableSheetState extends State<HalfExpandableSheet> {
  /// 当前高度（逻辑像素）。null 表示还没初始化，按半屏算。
  double? _height;
  bool _animating = false;

  /// 松手后落位到某一档。
  void _settle(SheetDetent detent, double half, double full) {
    switch (detent) {
      case SheetDetent.dismissed:
        Navigator.of(context).maybePop();
        return;
      case SheetDetent.half:
        setState(() {
          _animating = true;
          _height = half;
        });
      case SheetDetent.full:
        setState(() {
          _animating = true;
          _height = full;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // 可用高度：横屏时半屏就等于全屏（屏幕本来就矮，再分两档没有意义）。
    // 可用高度：横屏时半屏就等于全屏（屏幕本来就矮，再分两档没有意义）。
    final landscape = media.size.width > media.size.height;
    final keyboard = media.viewInsets.bottom;
    final available = media.size.height - media.padding.top - keyboard;
    final full = math.max(0.0, available);
    final half = (landscape || keyboard > 0)
        ? full
        : math.min(full * 0.72, 620.0);
    final current = (keyboard > 0 ? full : (_height ?? half)).clamp(0.0, full);

    // 拖动过程中不能有动画，松手后才播吸附动画。
    final duration = _animating
        ? const Duration(milliseconds: 800)
        : Duration.zero;

    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 面板外的空白区域显式交给遮罩处理。透明占位如果只依赖
          // showModalBottomSheet 的 route barrier，在高度占满约束时
          // 会被 BottomSheet 自身的命中区域吞掉，竖屏点上方区域不关闭。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: const SizedBox.expand(),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 面板空白处点击不穿透到背后的关闭区域。
              onTap: () {},
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.linearToEaseOut,
                height: current,
                onEnd: () {
                  if (_animating) setState(() => _animating = false);
                },
                child: AppSheetBody(
                  showHandle: !landscape,
                  onDragStart: () => setState(() => _animating = false),
                  onDragUpdate: (dy) {
                    setState(() {
                      _height = (current - dy).clamp(0.0, full);
                    });
                  },
                  onDragEnd: () {
                    final h = _height ?? half;
                    final mid = (half + full) / 2;
                    if (h <= half - 96) {
                      _settle(SheetDetent.dismissed, half, full);
                    } else if (h >= mid) {
                      _settle(SheetDetent.full, half, full);
                    } else {
                      _settle(SheetDetent.half, half, full);
                    }
                  },
                  onHandleTap: () => Navigator.of(context).maybePop(),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 面板外壳：圆角 + 拖拽勾柄 + 玻璃/实心底。
class AppSheetBody extends StatelessWidget {
  const AppSheetBody({
    super.key,
    required this.child,
    this.showHandle = true,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onHandleTap,
    this.fill = true,
  });

  final Widget child;
  final bool showHandle;
  final VoidCallback? onDragStart;
  final ValueChanged<double>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final VoidCallback? onHandleTap;

  /// 是否用 Expanded 填满父级高度。非 expandable 的简单面板必须为 false，
  /// 否则 Column(mainAxisSize.min) 里的 Expanded 会把面板撑满屏幕。
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final tokens = AppDesign.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    // 勾柄：玻璃风格 36×5 的 18% 墨色胶囊；MD3 32×4 的 40% 变体色。
    final handleWidth = tokens.isGlass ? 36.0 : 32.0;
    final handleHeight = tokens.isGlass ? 5.0 : 4.0;
    final handleColor = tokens.isGlass
        ? scheme.onSurface.withValues(alpha: 0.18)
        : scheme.onSurfaceVariant.withValues(alpha: 0.4);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showHandle)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onHandleTap,
            onVerticalDragStart: onDragStart == null
                ? null
                : (_) => onDragStart!(),
            onVerticalDragUpdate: onDragUpdate == null
                ? null
                : (details) => onDragUpdate!(details.delta.dy),
            onVerticalDragEnd: onDragEnd == null ? null : (_) => onDragEnd!(),
            child: SizedBox(
              height: 28,
              width: double.infinity,
              child: Center(
                child: Container(
                  width: handleWidth,
                  height: handleHeight,
                  decoration: BoxDecoration(
                    color: handleColor,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        if (fill)
          Expanded(child: child)
        else
          Flexible(fit: FlexFit.loose, child: child),
      ],
    );

    // 面板顶部圆角，底部贴屏幕边。
    final radius = BorderRadius.vertical(
      top: Radius.circular(tokens.sheetRadius),
    );

    if (!tokens.isGlass) {
      return ClipRRect(
        borderRadius: radius,
        child: Material(
          color: scheme.surfaceContainer,
          child: SafeArea(top: false, child: body),
        ),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: LiquidGlass(
        role: GlassRole.sheet,
        radius: 0,
        child: SafeArea(top: false, child: body),
      ),
    );
  }
}

/// 面板里的一个分组（列表段）。
///
/// 设计约定的 sheet 内部结构与设置页一致：标题 + 一组行 + 组间距。
class AppSheetSection extends StatelessWidget {
  const AppSheetSection({
    super.key,
    this.title,
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 8),
  });

  final String? title;
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppDesign.of(context);

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text(
                title!,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.isGlass
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          AppSurface(
            role: SurfaceRole.group,
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ],
      ),
    );
  }
}
