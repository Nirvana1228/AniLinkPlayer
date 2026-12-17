import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 界面风格。
///
/// 两套风格共用同一份语义色 role，但**色板来源不同**：
///
/// * [material] —— 从强调色 seed 生成的 M3 色调板（surface 一族带一点色相）；
/// * [liquidGlass] —— 一套**中性灰**色板（`#F4F4F7` / `#0E0E10`），
///   只把强调色以 1%~2% 的比例混进去。这是 iOS 语汇的关键：
///   背景几乎无彩，彩色全部留给操作。
///
/// 几何、排版、按压反馈也都各有两套值。
enum UiStyle {
  material(
    id: 'material',
    label: 'MD3',
    tagline: 'Material Design 3',
    description: '色调面板 + 药丸指示器，强调色参与背景',
    icon: Icons.rounded_corner_rounded,
  ),

  liquidGlass(
    id: 'liquid_glass',
    label: '液态玻璃',
    tagline: 'Liquid Glass',
    description: '中性画布 + 分组白卡，强调色只留给动作',
    icon: Icons.blur_on_rounded,
  );

  const UiStyle({
    required this.id,
    required this.label,
    required this.tagline,
    required this.description,
    required this.icon,
  });

  final String id;
  final String label;

  /// 风格名（用于预览卡标题旁的小徽章）。
  final String tagline;

  /// 一句话说明，显示在预览卡下方。
  final String description;

  final IconData icon;

  bool get isGlass => this == UiStyle.liquidGlass;

  static UiStyle fromId(String? id) {
    for (final value in UiStyle.values) {
      if (value.id == id) return value;
    }
    return UiStyle.material;
  }
}

/// 几何 token。
///
/// 每个字段都有 Material / Clean 两个取值，来源是对设计约定的逐项记录。
/// 注意 Clean 的控件与标签是**全圆角**（Circle），不是「更大的圆角」——
/// 这一条决定了整页的语汇是「矩形卡片 + 圆按钮」还是「圆角卡片 + 药丸」。
@immutable
class AppDesignTokens {
  const AppDesignTokens({
    required this.style,
    required this.cardRadius,
    required this.groupRadius,
    required this.controlRadius,
    required this.chipRadius,
    required this.coverSmallRadius,
    required this.coverLargeRadius,
    required this.dialogRadius,
    required this.sheetRadius,
    required this.menuRadius,
    required this.miniPlayerRadius,
    required this.barRadius,
    required this.pageHorizontalPadding,
    required this.sectionSpacing,
    required this.hairlineAlpha,
    required this.pressScale,
    required this.grid,
  });

  final UiStyle style;

  /// 普通卡片（列表项、统计块）。
  final double cardRadius;

  /// 分组容器（设置页的一整块、详情页的信息卡）。
  final double groupRadius;

  /// 控件（输入框、按钮底座）。Clean 下是 999（全圆角）。
  final double controlRadius;

  /// 标签/筛选 chip。Clean 下是 999。
  final double chipRadius;

  final double coverSmallRadius;
  final double coverLargeRadius;
  final double dialogRadius;
  final double sheetRadius;
  final double menuRadius;
  final double miniPlayerRadius;

  /// 顶栏/底栏/侧栏容器的圆角。MD3 贴边（0），Clean 浮起（24）。
  final double barRadius;

  final double pageHorizontalPadding;
  final double sectionSpacing;

  /// 描边透明度。MD3 为 0（不画线），Clean 为 0.06。
  final double hairlineAlpha;

  /// 是否启用按压缩放反馈。
  final bool pressScale;

  /// 网格密度规格（随风格变化，不只是圆角）。
  final GridSpec grid;

  bool get isGlass => style.isGlass;

  bool get usesPillControls => controlRadius >= 999;

  BorderRadius get cardBorder => BorderRadius.circular(cardRadius);
  BorderRadius get groupBorder => BorderRadius.circular(groupRadius);
  BorderRadius get coverSmallBorder => BorderRadius.circular(coverSmallRadius);
  BorderRadius get coverLargeBorder => BorderRadius.circular(coverLargeRadius);
  BorderRadius get sheetBorder =>
      BorderRadius.vertical(top: Radius.circular(sheetRadius));

  /// 描边颜色：Clean 下用 `onSurface @ 0.06`，MD3 下不画。
  Color hairlineColor(ColorScheme scheme) =>
      scheme.onSurface.withValues(alpha: hairlineAlpha);

  /// Clean 的圆角换算。
  ///
  /// 设计约定里有一个明确的映射表：0→0、4→6、8→12、12→16、16→20、
  /// 24→26、28→28。它的用意是「小圆角放大得更多」——4dp 的正圆
  /// 在视觉上太硬，而 24dp 已经足够软。沿用这张表，切换风格时
  /// 同一处圆角的观感变化才是连续的。
  static double cleanCornerRadiusFor(double radius) {
    if (radius <= 0) return 0;
    if (radius <= 4) return radius + 2;
    if (radius <= 16) return radius + 4;
    if (radius <= 24) return radius + 2;
    return radius;
  }
}

/// 网格密度规格。
///
/// **风格切换会改变列数**，这是设计约定里最重要的一条设计决策：
/// MD3 在手机上铺三列小海报（密度优先），Clean 铺**两列大卡**
/// （节奏优先，原注释："two large tiles per row on phones reads
/// calmer than three thumbnails"）。
///
/// 所以切风格不是「换一层皮」，而是「换一种信息密度」。
@immutable
class GridSpec {
  const GridSpec({
    required this.pageHorizontalPadding,
    required this.contentPadding,
    required this.spacing,
    required this.minCellSize,
    required this.twoColumnPhone,
  });

  /// 页面左右外边距。
  final double pageHorizontalPadding;

  /// 网格自身的左右内边距。
  final double contentPadding;

  /// 卡片间距（横竖相同）。
  final double spacing;

  /// 自适应网格的最小单元宽度。
  final double minCellSize;

  /// 手机上是否强制两列（Clean 风格用）。
  final bool twoColumnPhone;
}

/// MD3 几何：小圆角、贴边栏、无描边、无按压缩放、三列密度。
const AppDesignTokens materialTokens = AppDesignTokens(
  style: UiStyle.material,
  cardRadius: 16,
  groupRadius: 24,
  controlRadius: 16,
  chipRadius: 12,
  coverSmallRadius: 10,
  coverLargeRadius: 16,
  dialogRadius: 28,
  sheetRadius: 28,
  menuRadius: 16,
  miniPlayerRadius: 24,
  barRadius: 0,
  pageHorizontalPadding: 16,
  sectionSpacing: 20,
  hairlineAlpha: 0,
  pressScale: false,
  grid: GridSpec(
    pageHorizontalPadding: 16,
    contentPadding: 8,
    spacing: 10,
    minCellSize: 120,
    twoColumnPhone: false,
  ),
);

/// 液态玻璃几何：大圆角、浮起栏、极淡描边、按压缩放。
///
/// 网格密度与 MD3 共用「自适应」模型（minCell 130）：强制两列大卡的
/// 方案在 360dp 手机上产出 172dp 宽的海报卡，视觉上是一面墙——
/// 用户反馈「动漫卡片调得太大」正源于此。玻璃风格靠间距（14 vs 10）
/// 与圆角（20 vs 16）表达节奏差异，不再改变信息密度。
const AppDesignTokens glassTokens = AppDesignTokens(
  style: UiStyle.liquidGlass,
  cardRadius: 20,
  groupRadius: 22,
  controlRadius: 999,
  chipRadius: 999,
  coverSmallRadius: 10,
  coverLargeRadius: 18,
  dialogRadius: 30,
  sheetRadius: 30,
  menuRadius: 18,
  miniPlayerRadius: 22,
  barRadius: 24,
  pageHorizontalPadding: 20,
  sectionSpacing: 28,
  hairlineAlpha: 0.06,
  pressScale: true,
  grid: GridSpec(
    pageHorizontalPadding: 20,
    contentPadding: 8,
    spacing: 14,
    minCellSize: 130,
    twoColumnPhone: false,
  ),
);

AppDesignTokens tokensFor(UiStyle style) =>
    style.isGlass ? glassTokens : materialTokens;

/// 平板布局断点。
///
/// 与 Material 3 window size class 的 expanded 档对齐（840dp），
/// 这样网格、双栏、侧栏不会在 720–839dp 之间出现半平板状态。
const double kTabletBreakpoint = 840;

bool isTabletLayout(double windowWidth) => windowWidth >= kTabletBreakpoint;

/// 横向卡片（继续观看、横向榜单）的固定宽度。
///
/// 用固定 dp 而不是「按行宽切槽位」：卡片才会随系统显示大小等比变化，
/// 也不会在槽位数切换的那一帧跳变。
/// 手机 118dp（一屏约 3 张）——之前 148dp 一屏只有 2.5 张，海报
/// 放大到接近半屏宽，「热播榜」看起来是一面墙。
double shelfCardWidth(double windowWidth) =>
    isTabletLayout(windowWidth) ? 150 : 118;

/// 横向列表的左右内边距与卡片间距。
const double kShelfContentPadding = 8;
const double kShelfCardSpacing = 12;

/// 玻璃材质的「角色」。
enum GlassRole { navigation, appBar, card, sheet, chip, miniPlayer }

/// 某个角色在某种亮度下的玻璃参数。
@immutable
class GlassSpec {
  const GlassSpec({
    required this.blurSigma,
    required this.tintAlpha,
    required this.rimAlpha,
    this.samplesBackdrop = true,
  });

  final double blurSigma;
  final double tintAlpha;
  final double rimAlpha;

  /// 是否真的采样背景做模糊。
  final bool samplesBackdrop;
}

/// 取某个角色的玻璃参数。
///
/// 数值来自设计约定的 `advancedGlassTokens`（liquid = true 的那一列），
/// 但**有一处必须纠正直觉**：`card` 是**不透明**的。
///
/// 设计约定里设置分组卡、语义卡片的 tint 都是 `surfaceContainerLow`
/// 且 `samplesBackdrop = false`（只在有自定义背景图时才降成 0.66）。
/// 也就是说：列表里的卡片是「一块不透明的白卡 + 0.5dp 描边 + 顶部 sheen」，
/// **玻璃感来自描边和高光，不是来自透明度**。
///
/// 第一版把卡片做成半透明白，叠在灰底上得到的是「发灰的奶白」——
/// 既不像白卡也不像玻璃，正是「脏」的来源。
///
/// 只有压在滚动内容上的那几类（导航栏、面板、迷你播放条）才真的
/// 半透明 + 采样背景。
GlassSpec glassSpecFor(
  GlassRole role, {
  required bool isDark,
  required bool liquid,
}) {
  switch (role) {
    case GlassRole.navigation:
      return GlassSpec(
        blurSigma: 28,
        tintAlpha: liquid ? (isDark ? 0.48 : 0.56) : 0.75,
        rimAlpha: liquid ? 0.07 : 0.12,
      );
    case GlassRole.appBar:
      return GlassSpec(
        blurSigma: 22,
        tintAlpha: isDark ? 0.16 : 0.18,
        rimAlpha: 0.10,
      );
    case GlassRole.card:
      // 不透明：白卡 + 描边 + sheen。
      return GlassSpec(
        blurSigma: 0,
        tintAlpha: 1,
        rimAlpha: 0.10,
        samplesBackdrop: false,
      );
    case GlassRole.sheet:
      return GlassSpec(
        blurSigma: 24,
        tintAlpha: isDark ? 0.56 : 0.62,
        rimAlpha: 0.08,
      );
    case GlassRole.chip:
      // chip 是「6% 墨色」的浅底，不采样。
      return GlassSpec(
        blurSigma: 0,
        tintAlpha: isDark ? 0.10 : 0.06,
        rimAlpha: 0.08,
        samplesBackdrop: false,
      );
    case GlassRole.miniPlayer:
      return GlassSpec(
        blurSigma: 24,
        tintAlpha: liquid ? (isDark ? 0.22 : 0.30) : (isDark ? 0.30 : 0.36),
        rimAlpha: liquid ? 0.06 : 0.10,
      );
  }
}

/// 按压反馈参数（Clean 风格）。
///
/// 设计约定把按压做成**纯绘制**的收缩：没有水波纹，整块轻微缩小，
/// 同时铺一层 7% 的墨色高亮。参数记录如下：
/// * 每边收缩 3dp，且最大不超过 6%；
/// * 按下用 `spring(damping 1.0, stiffness 1400)`（几乎无回弹，跟手）；
/// * 松开用 `spring(damping 0.62, stiffness 420)`（略微回弹）。
abstract final class PressFeedback {
  static const double insetDp = 3;
  static const double maxShrink = 0.06;
  static const double highlightAlpha = 0.07;

  /// 收缩比例：由「每边 3dp」换算成整体缩放，上限 6%。
  static double shrinkFor(Size size) {
    final longest = math.max(size.width, size.height);
    if (longest <= 0) return 0;
    return math.min(insetDp * 2 / longest, maxShrink);
  }
}

/// 把设计 token 传遍整棵树。
class AppDesign extends InheritedWidget {
  const AppDesign({super.key, required this.tokens, required super.child});

  final AppDesignTokens tokens;

  static AppDesignTokens of(BuildContext context) {
    final design = context.dependOnInheritedWidgetOfExactType<AppDesign>();
    return design?.tokens ?? materialTokens;
  }

  static AppDesignTokens read(BuildContext context) {
    final design = context.getInheritedWidgetOfExactType<AppDesign>();
    return design?.tokens ?? materialTokens;
  }

  @override
  bool updateShouldNotify(AppDesign oldWidget) =>
      oldWidget.tokens.style != tokens.style;
}

extension AppDesignContext on BuildContext {
  AppDesignTokens get design => AppDesign.of(this);
}
