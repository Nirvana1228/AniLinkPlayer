import 'package:flutter/material.dart';

/// Material Design 3 窗口尺寸类别（Window size classes）。
///
/// ## 为什么需要这一层
///
/// 同一套布局在 360dp 手机和 1280dp 平板上不可能是同一个观感：
/// * 手机上 3 列海报刚好，平板上 3 列会变成三张巨幅海报，一屏只能看 3 部；
/// * 手机上底部导航是对的，平板上它会把内容挤成一条窄带；
/// * 手机上正文占满宽度是对的，平板上 1280dp 宽的一行文字没人读得下去。
///
/// MD3 的做法是按**窗口宽度**分档，而不是按设备类型判断
/// （平板分屏、手机横屏都会落进 medium/expanded）。
/// 这里照 MD3 的官方断点实现，供全 App 统一引用。
///
/// 参考：Material 3 `WindowSizeClass` — compact / medium / expanded /
/// large / extra-large。
enum WindowSizeClass {
  /// < 600dp：手机竖屏。
  compact,

  /// 600–839dp：手机横屏、小平板竖屏、分屏。
  medium,

  /// 840–1199dp：平板横屏、大平板竖屏。
  expanded,

  /// 1200–1599dp：大平板横屏、桌面窗口。
  large,

  /// >= 1600dp：桌面全屏。
  extraLarge;

  /// 是否手机竖屏宽度（<600dp）。
  bool get isCompact => this == WindowSizeClass.compact;

  /// 是否宽到该把底部导航换成侧边导航栏（MD3：medium 起）。
  bool get useNavigationRail => index >= WindowSizeClass.medium.index;

  /// 是否是「平板级」布局（expanded 起）。
  bool get isTabletLike => index >= WindowSizeClass.expanded.index;

  /// 是否该用双栏（列表 + 详情并排）。
  ///
  /// 双栏要 840dp 起才不挤：详情页左栏至少要 360dp 放海报与信息，
  /// 右栏要 420dp 放选集/简介，加上间距刚好 840。
  bool get useTwoPane => index >= WindowSizeClass.expanded.index;
}

/// 从 [BuildContext] 读当前窗口尺寸类别。
///
/// 用 `MediaQuery.sizeOf` 而不是 `MediaQuery.of(context).size`：
/// 前者只在 size 真的变化时重建，后者订阅整个 MediaQuery，
/// 键盘弹出、旋转、字号变化都会触发不必要的重建。
WindowSizeClass windowSizeOf(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  if (width < 600) return WindowSizeClass.compact;
  if (width < 840) return WindowSizeClass.medium;
  if (width < 1200) return WindowSizeClass.expanded;
  if (width < 1600) return WindowSizeClass.large;
  return WindowSizeClass.extraLarge;
}

/// 便捷判断：当前是否宽屏（medium 及以上）。
bool isWideLayout(BuildContext context) =>
    windowSizeOf(context).useNavigationRail;

/// 是否该用侧边导航栏。
///
/// 采用 Material 3 的窗口尺寸类别：compact（<600）用底栏，medium 起
/// 用 rail。具体宽度由 [windowSizeOf] 统一计算，避免各处各写一套阈值。
bool shouldUseNavigationRail(BuildContext context) =>
    windowSizeOf(context).useNavigationRail;

/// 内容最大宽度（读起来舒服的行长）。
///
/// 正文在 1280dp 上铺满时，一行能塞 90+ 个汉字，眼睛回行会跳行。
/// 排版学上单行 45–75 个西文字符最舒适，对应约 720–840dp。
/// 超过这个宽度就居中留白，而不是把内容拉宽。
double contentMaxWidth(WindowSizeClass size) => switch (size) {
  WindowSizeClass.compact => double.infinity,
  WindowSizeClass.medium => 720,
  WindowSizeClass.expanded => 840,
  WindowSizeClass.large => 960,
  WindowSizeClass.extraLarge => 1080,
};

/// 页面外边距：屏幕越宽，留白越多（MD3 的 margin token）。
double pageHorizontalPadding(WindowSizeClass size) => switch (size) {
  WindowSizeClass.compact => 16,
  WindowSizeClass.medium => 24,
  WindowSizeClass.expanded => 32,
  WindowSizeClass.large => 40,
  WindowSizeClass.extraLarge => 48,
};

/// 海报网格的**最大卡片宽度**。
///
/// 这是「每张海报最多这么宽」的上限，列数由布局自己按真实可用宽度算
/// （见 `posterSliverDelegate`）。用上限而不是「目标宽度 + 算列数」，
/// 是因为 `GridView` 里的 `gridDelegate` 拿不到自己的约束宽度，
/// 以前只能拿 `MediaQuery.sizeOf` 估——一旦页面有侧栏、双栏或
/// 内边距，估出来的宽度偏大，卡片就被撑大。
///
/// 取值让同一张海报在任何宽度下都落在 **90–125dp** 这个区间：
/// 再大就变成「一屏只看得见两部」，再小封面上的字就认不出了。
double posterMaxExtent(WindowSizeClass size) => switch (size) {
  WindowSizeClass.compact => 110,
  WindowSizeClass.medium => 112,
  WindowSizeClass.expanded => 120,
  WindowSizeClass.large => 128,
  WindowSizeClass.extraLarge => 136,
};

/// 把内容限制在 [maxWidth] 内并水平居中。
///
/// 宽屏上「铺满」是最常见的廉价感来源：一张 1280dp 宽的卡片、
/// 一段 1280dp 宽的文字，都会让人一眼看出「这是把手机布局拉伸了」。
class ContentWidthLimiter extends StatelessWidget {
  const ContentWidthLimiter({super.key, required this.child, this.maxWidth});

  final Widget child;

  /// 为 null 时按当前窗口尺寸自动取值（见 [contentMaxWidth]）。
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final limit = maxWidth ?? contentMaxWidth(windowSizeOf(context));
    if (limit.isInfinite) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: limit),
        child: child,
      ),
    );
  }
}
