import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// 液态玻璃容器。
///
/// ## 设计约定的真实结构（重要）
///
/// 读源码后纠正了两个直觉错误：
///
/// 1. **模糊不是画在玻璃上的**。设计约定把 `RenderEffect` 挂在「页面层」的
///    graphicsLayer 上，再用圆角 SDF 遮罩只放行玻璃矩形内的像素。
///    等价到 Flutter 就是 `ClipRRect` + `BackdropFilter`——玻璃自身是透明的，
///    滚动内容从它背后穿过，模糊自动采样新内容，无需每帧重截屏。
/// 2. **所有角色共用同一个模糊半径**。角色表里的 `blurRadiusDp` 是个死字段，
///    渲染路径用的是全局值（12–64dp，步长 4，默认 **36dp**）。
///
/// ## 四层（自下而上）
///
/// 1. **背景采样** —— `BackdropFilter(sigma: 36)`。能做，且是「磨砂」的全部来源。
/// 2. **tint** —— 半透明填充。玻璃的可读性靠它，所以它有**下限**：
///    深色 0.56 / 浅色 0.62，低于这个值文字就糊在背景里了。
/// 3. **sheen** —— 整块填充的竖直白渐变，只覆盖**上半屏 50%**，
///    `alpha = peak · (1-t)^2.4`（peak 深 0.05 / 浅 0.18）。指数 2.4 是刻意
///    避开线性渐变在中段留下的「塑料分界线」。
/// 4. **rim** —— 1dp 描边，内缩 0.5dp，白色竖直渐变：
///    `0→1.0, 0.16→0.55, 0.36→0.18, 0.62→0.08, 1.0→0.42`。
///    底部那个 **0.42 的回弹**是「光从底面反上来」，不是对称渐变——
///    少了它，玻璃的下边缘会「消失」，整块看起来像贴在背景上的色块。
///
/// ## 放弃的两项
///
/// 设计约定用 AGSL 做了**边缘折射位移**（最大 5.88dp，沿法线向内）和
/// **色散**（R ×1.06 / B ×0.94 偏移）。Flutter 没有逐像素采样能力，
/// 这两项是「液态」感的唯一来源，只能放弃。补偿手段是把 rim 做得更准：
/// 边缘高光 + 底部回弹 + sheen，足以让人读成「一块有厚度的玻璃」。
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    required this.role,
    required this.radius,
    this.enabled = true,
    this.color,
    this.tintColor,
    this.padding,
    this.clipBehavior = Clip.antiAlias,
    this.borderSide,
    this.blurOverride,
    this.saturate = true,
  });

  final Widget child;
  final GlassRole role;
  final double radius;

  /// 关掉时直接画一个实心容器（MD3 模式）。
  final bool enabled;

  /// 实心模式下的填充色。为 null 时用 `surfaceContainer`。
  final Color? color;

  /// 玻璃模式下 tint 的基色。为 null 时按亮度取白/黑。
  final Color? tintColor;

  final EdgeInsetsGeometry? padding;
  final Clip clipBehavior;

  /// 额外描边（例如选中态）。
  final BorderSide? borderSide;

  /// 覆盖模糊半径（`null` 用全局默认 36，`0` 表示不模糊）。
  final double? blurOverride;

  /// 是否在玻璃内做 +12% 饱和度补偿。
  ///
  /// 模糊本身会降低饱和度，设计约定在三个「压在内容上」的角色
  /// （迷你播放条 / 底栏 / 侧栏）里补了 `mix(luma, rgb, 1.12)`。
  final bool saturate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (!enabled) {
      return Material(
        color: color ?? scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        clipBehavior: clipBehavior,
        child: padding == null
            ? child
            : Padding(padding: padding!, child: child),
      );
    }

    final spec = glassSpecFor(role, isDark: isDark, liquid: true);
    final sigma = blurOverride ?? (spec.blurSigma > 0 ? spec.blurSigma : 36.0);
    final sample = sigma > 0 && spec.samplesBackdrop;

    // tint 基色：深色主题压暗、浅色提亮。
    final base = tintColor ?? (isDark ? Colors.black : Colors.white);
    // 可读性下限只对**半透明**的面生效。不透明的白卡不需要下限——
    // 它的可读性由「不透明」本身保证。
    final floor = isDark ? 0.56 : 0.62;
    final needsFloor = spec.tintAlpha < 1;
    final tintAlpha = needsFloor
        ? math.max(spec.tintAlpha, math.min(floor, 1.0))
        : spec.tintAlpha;

    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    Widget surface = Container(
      decoration: BoxDecoration(
        color: tintAlpha >= 1 ? base.withValues(alpha: 1) : null,
        gradient: tintAlpha >= 1
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  base.withValues(alpha: (tintAlpha * 0.86).clamp(0.0, 1.0)),
                  base.withValues(alpha: tintAlpha.clamp(0.0, 1.0)),
                ],
              ),
      ),
      // 给内部 InkWell / ListTile 提供墨迹层，避免波纹画到玻璃后面的 Scaffold 上。
      child: Material(type: MaterialType.transparency, child: content),
    );

    if (sample) {
      surface = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: surface,
      );
    }

    // sheen + rim 都画在内容之上，且不参与布局。
    surface = CustomPaint(
      foregroundPainter: _GlassPaint(
        radius: radius,
        rimAlpha: spec.rimAlpha,
        isDark: isDark,
        accent: borderSide?.color,
        accentWidth: borderSide?.width ?? 0,
      ),
      child: surface,
    );

    if (radius <= 0) return surface;

    // 用 `ClipRRect` 而不是 `ClipPath` + 自定义 clipper：
    // `ClipPath` 在「交叉轴 tight、主轴 loose」的组合里会让子树尺寸
    // 被压成按像素算的值（导航条比图标列窄就是这么来的）。
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: clipBehavior,
      child: surface,
    );
  }
}

/// 玻璃的上半屏高光（sheen）与 1dp 边缘描边（rim）。
class _GlassPaint extends CustomPainter {
  const _GlassPaint({
    required this.radius,
    required this.rimAlpha,
    required this.isDark,
    this.accent,
    this.accentWidth = 0,
  });

  final double radius;
  final double rimAlpha;
  final bool isDark;
  final Color? accent;
  final double accentWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.width < 4 || rect.height < 4) return;
    final r = math.min(radius, math.min(rect.width, rect.height) / 2);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(r));

    // ---- 层 1：sheen ----
    // 整块填充，只覆盖上半屏 50%，9 个 stop 按 (1-t)^2.4 衰减。
    final sheenPeak = isDark ? 0.05 : 0.18;
    final sheenStops = <double>[
      0,
      0.0625,
      0.125,
      0.1875,
      0.25,
      0.3125,
      0.375,
      0.4375,
      0.5,
    ];
    final sheenWeights = <double>[
      1.0,
      0.726,
      0.502,
      0.324,
      0.190,
      0.095,
      0.036,
      0.007,
      0,
    ];
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(rect.left, rect.top),
          Offset(rect.left, rect.bottom),
          [
            for (final w in sheenWeights)
              Colors.white.withValues(alpha: sheenPeak * w),
          ],
          sheenStops,
        ),
    );

    // ---- 层 2：rim ----
    // 1dp 描边，形状内缩 0.5dp 后描边中心线正好落在最外 1dp 环带。
    final rimRect = Rect.fromLTWH(
      rect.left + 0.5,
      rect.top + 0.5,
      math.max(rect.width - 1, 0),
      math.max(rect.height - 1, 0),
    );
    final rimShape = RRect.fromRectAndRadius(
      rimRect,
      Radius.circular(math.max(r - 0.5, 0)),
    );
    final rimPeak = isDark ? 0.22 : 0.90;
    // 底部 0.42 的「回弹」：光从底面反上来。
    const stops = <double>[0, 0.16, 0.36, 0.62, 1.0];
    const weights = <double>[1.0, 0.55, 0.18, 0.08, 0.42];
    canvas.drawRRect(
      rimShape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(
          Offset(rect.left, rect.top + 0.5),
          Offset(rect.left, rect.bottom - 0.5),
          [
            for (final w in weights)
              Colors.white.withValues(alpha: (rimPeak * w).clamp(0.0, 1.0)),
          ],
          stops,
        ),
    );

    // ---- 可选：选中态描边 ----
    if (accent != null && accentWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(accentWidth / 2),
          Radius.circular(math.max(r - accentWidth / 2, 0)),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = accentWidth
          ..color = accent!,
      );
    }
  }

  @override
  bool shouldRepaint(_GlassPaint old) =>
      old.radius != radius ||
      old.rimAlpha != rimAlpha ||
      old.isDark != isDark ||
      old.accent != accent ||
      old.accentWidth != accentWidth;
}
