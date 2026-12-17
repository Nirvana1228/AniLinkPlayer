import 'package:flutter/material.dart';

import '../utils/motion.dart';
import 'design_tokens.dart';
import 'liquid_glass.dart';

/// 容器角色。
///
/// 全 App 只有这七种「面」。每个页面不再自己写
/// `Container(decoration: BoxDecoration(...))`，而是声明「这是一个分组」，
/// 由 [AppSurface] 按当前风格去画。
enum SurfaceRole {
  /// 列表项、统计块这类独立小卡片。
  card,

  /// 一整块分组（设置页的一组、详情页的信息区）。
  group,

  /// 分组内部的行（设置页的一行）。
  ///
  /// 与 [card] 的区别只有圆角：设计约定里分组卡是 22dp，而行本身
  /// 用 18dp 的圆角裁切点击水波纹——两者不同，抄错会让行的高亮
  /// 溢出到分组卡的圆角外面。
  row,

  /// 底部面板 / 侧滑面板。
  sheet,

  /// 弹窗。
  dialog,

  /// 标签 / 筛选 chip。
  chip,

  /// 顶栏 / 底栏 / 侧栏 / 迷你播放条。
  bar,
}

/// 统一容器：MD3 下是实心 surface，玻璃下是磨砂玻璃。
///
/// ## 为什么必须走这一层
///
/// 「通盘规范」这件事没法靠人工逐个页面改——改完还会有新页面用
/// `Container` 随手写一个 `circular(14)`。把「面」收敛到单一入口后：
///
/// * 圆角、底色、描边全部来自 [AppDesignTokens]，不会再出现 12/14/16
///   三种近似值并存；
/// * 加第二套风格只是给这一层加一个分支，而不是「把 60 个页面再写一遍」；
/// * 无障碍与对比度只在一个地方调。
class AppSurface extends StatelessWidget {
  const AppSurface({
    super.key,
    required this.child,
    this.role = SurfaceRole.card,
    this.padding,
    this.margin,
    this.radius,
    this.color,
    this.onTap,
    this.borderSide,
    this.clipBehavior = Clip.antiAlias,
    this.showHairline,
  });

  final Widget child;
  final SurfaceRole role;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// 覆盖 token 圆角（少数需要特殊形状的地方用）。
  final double? radius;

  /// 覆盖 MD3 填充色 / 玻璃 tint 基色。
  final Color? color;

  final VoidCallback? onTap;
  final BorderSide? borderSide;
  final Clip clipBehavior;

  /// 是否画 0.5~1dp 的发丝描边。`null` 时按风格决定（玻璃画、MD3 不画）。
  final bool? showHairline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = AppDesign.of(context);
    final effectiveRadius = radius ?? _radiusFor(role, tokens);
    final hairline = showHairline ?? tokens.hairlineAlpha > 0;

    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    Widget surface;
    if (tokens.isGlass) {
      surface = LiquidGlass(
        role: _glassRoleFor(role),
        radius: effectiveRadius,
        tintColor: color ?? _glassTintFor(role, scheme),
        borderSide: borderSide,
        clipBehavior: clipBehavior,
        child: content,
      );
    } else {
      surface = Material(
        color: color ?? _md3ColorFor(role, scheme),
        borderRadius: BorderRadius.circular(effectiveRadius),
        clipBehavior: clipBehavior,
        child: content,
      );
    }

    // 玻璃模式由 LiquidGlass 自绘 rim，这里只在 MD3 或显式 borderSide 时描边。
    if ((hairline && !tokens.isGlass) || borderSide != null) {
      final side =
          borderSide ??
          BorderSide(
            color: tokens.hairlineColor(scheme),
            width: tokens.isGlass ? 0.5 : 1,
          );
      surface = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(effectiveRadius),
          border: Border.fromBorderSide(side),
        ),
        child: surface,
      );
    }

    if (onTap != null) {
      surface = _PressableSurface(
        onTap: onTap!,
        radius: effectiveRadius,
        pressScale: tokens.pressScale,
        child: surface,
      );
    }

    if (margin == null) return surface;
    return Padding(padding: margin!, child: surface);
  }

  static double _radiusFor(SurfaceRole role, AppDesignTokens tokens) {
    switch (role) {
      case SurfaceRole.card:
        return tokens.cardRadius;
      case SurfaceRole.group:
        return tokens.groupRadius;
      case SurfaceRole.row:
        return tokens.isGlass ? 18 : 12;
      case SurfaceRole.sheet:
        return tokens.sheetRadius;
      case SurfaceRole.dialog:
        return tokens.dialogRadius;
      case SurfaceRole.chip:
        return tokens.chipRadius;
      case SurfaceRole.bar:
        return tokens.barRadius;
    }
  }

  static GlassRole _glassRoleFor(SurfaceRole role) {
    switch (role) {
      case SurfaceRole.card:
      case SurfaceRole.group:
      case SurfaceRole.row:
        return GlassRole.card;
      case SurfaceRole.sheet:
      case SurfaceRole.dialog:
        return GlassRole.sheet;
      case SurfaceRole.chip:
        return GlassRole.chip;
      case SurfaceRole.bar:
        return GlassRole.navigation;
    }
  }

  /// 玻璃模式下 tint 的基色。
  ///
  /// 设计约定里分组/卡片用 `surfaceContainerLow`（Clean 下是纯白 /
  /// `#17171A`），而不是「白色半透明」——玻璃的观感来自「一块白玻璃」，
  /// 不是「一层白雾」。
  static Color _glassTintFor(SurfaceRole role, ColorScheme scheme) {
    switch (role) {
      case SurfaceRole.card:
      case SurfaceRole.group:
      case SurfaceRole.row:
      case SurfaceRole.bar:
        return scheme.surfaceContainerLow;
      case SurfaceRole.sheet:
        return scheme.surfaceContainer;
      case SurfaceRole.dialog:
        return scheme.surfaceContainerHigh;
      case SurfaceRole.chip:
        // chip 的底是「6% 墨色」，不是某个容器色——这样它在白卡上和
        // 在灰底上看起来一样，不会因为父容器不同而变色。
        return scheme.onSurface;
    }
  }

  static Color _md3ColorFor(SurfaceRole role, ColorScheme scheme) {
    switch (role) {
      case SurfaceRole.card:
        return scheme.surfaceContainer;
      case SurfaceRole.group:
        return scheme.surfaceContainer;
      case SurfaceRole.row:
        return Colors.transparent;
      case SurfaceRole.sheet:
        return scheme.surfaceContainer;
      case SurfaceRole.dialog:
        return scheme.surfaceContainerHigh;
      case SurfaceRole.chip:
        return scheme.surfaceContainerHighest;
      case SurfaceRole.bar:
        return scheme.surfaceContainer;
    }
  }
}

/// 点击反馈。
///
/// 两套风格的反馈机制完全不同：
///
/// * **MD3** —— `InkWell` 的水波纹，规范如此；
/// * **液态玻璃** —— 没有水波纹。整块按 `min(6 / 最长边, 0.06)` 收缩，
///   同时铺一层 `onSurface @ 0.07` 的墨色高亮（铺在**未缩放**的原矩形上）。
///   按下用 `spring(damping 1.0, stiffness 1400)`（几乎无回弹、跟手），
///   松开用 `spring(0.62, 420)`（略微回弹）。
class _PressableSurface extends StatefulWidget {
  const _PressableSurface({
    required this.onTap,
    required this.radius,
    required this.pressScale,
    required this.child,
  });

  final VoidCallback onTap;
  final double radius;
  final bool pressScale;
  final Widget child;

  @override
  State<_PressableSurface> createState() => _PressableSurfaceState();
}

class _PressableSurfaceState extends State<_PressableSurface> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(widget.radius);

    if (!widget.pressScale) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: borderRadius,
          child: widget.child,
        ),
      );
    }

    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(
            constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
            constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
          );
          final shrink = PressFeedback.shrinkFor(size);

          return InkWell(
            onTap: widget.onTap,
            borderRadius: borderRadius,
            // 玻璃风格不使用水波纹，但必须保留 InkWell 的焦点/键盘/
            // 语义能力；按压视觉由 onHighlightChanged 驱动。
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            hoverColor: scheme.onSurface.withValues(alpha: 0.04),
            focusColor: scheme.onSurface.withValues(alpha: 0.06),
            onHighlightChanged: (value) => setState(() => _pressed = value),
            child: Stack(
              children: [
                AnimatedScale(
                  scale: _pressed ? 1 - shrink : 1.0,
                  duration: Duration(milliseconds: _pressed ? 90 : 220),
                  curve: _pressed
                      ? const Cubic(0.2, 0, 0, 1)
                      : AppMotion.bouncySpring(),
                  child: widget.child,
                ),
                // 高亮铺在未缩放的原矩形上，避免整块变暗。
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _pressed ? 1 : 0,
                      duration: const Duration(milliseconds: 90),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(
                            alpha: PressFeedback.highlightAlpha,
                          ),
                          borderRadius: borderRadius,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
