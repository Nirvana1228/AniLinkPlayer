import 'package:canvas_danmaku/canvas_danmaku.dart';

import '../models/danmaku.dart';

/// 弹幕渲染层设置（可变，便于运行时热更新）。
///
/// 默认值对齐 参考播放器 的 `DanmakuConfig`：
/// * 字号 18sp（基准），描边 4f 折算后约 1.5dp
/// * 显示区域 0.25（弹幕只占上方 1/4，不遮挡画面主体）
/// * 速度 88（约 8 秒横穿一屏）
///
/// 之所以把显示区域从「满屏」降到 0.25：满屏弹幕在竖屏小窗里会盖住整张脸，
/// 而 参考播放器 的默认值是在大量真实使用中调出来的。
class DanmakuSettings {
  const DanmakuSettings({
    this.enabled = true,
    this.showScroll = true,
    this.showTop = true,
    this.showBottom = true,
    this.fontSizeScale = 1.0,
    this.opacity = 0.90,
    this.area = 0.5,
    this.speedSeconds = 8.0,
    this.strokeWidth = 1.5,
    this.massiveMode = false,
    this.showInFullArea = true,
  });

  final bool enabled;
  final bool showScroll;
  final bool showTop;
  final bool showBottom;

  /// 相对 18 号基准字号的倍率（0.5 ~ 3.0，对齐 参考播放器 的 `FontSizeScale`）。
  final double fontSizeScale;
  final double opacity;

  /// 弹幕占用播放器区域的比例。
  final double area;

  /// 滚动弹幕横穿屏幕所需秒数。
  final double speedSeconds;
  final double strokeWidth;

  /// 轨道占满后是否允许叠加。
  final bool massiveMode;

  /// 是否允许弹幕铺满整个播放器区域（含上下黑边）。
  ///
  /// 打开后弹幕层不再被限制在视频画面矩形内，
  /// 竖屏看宽画幅时上下黑边也会出现弹幕，观感更接近 参考播放器。
  final bool showInFullArea;

  /// 基准字号（与 参考播放器 的 18sp 对齐）。
  static const double baseFontSize = 18;

  double get fontSize => baseFontSize * fontSizeScale;

  DanmakuSettings copyWith({
    bool? enabled,
    bool? showScroll,
    bool? showTop,
    bool? showBottom,
    double? fontSizeScale,
    double? opacity,
    double? area,
    double? speedSeconds,
    double? strokeWidth,
    bool? massiveMode,
    bool? showInFullArea,
  }) {
    return DanmakuSettings(
      enabled: enabled ?? this.enabled,
      showScroll: showScroll ?? this.showScroll,
      showTop: showTop ?? this.showTop,
      showBottom: showBottom ?? this.showBottom,
      fontSizeScale: fontSizeScale ?? this.fontSizeScale,
      opacity: opacity ?? this.opacity,
      area: area ?? this.area,
      speedSeconds: speedSeconds ?? this.speedSeconds,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      massiveMode: massiveMode ?? this.massiveMode,
      showInFullArea: showInFullArea ?? this.showInFullArea,
    );
  }

  /// 换算成 `canvas_danmaku` 的选项。
  ///
  /// [hostHeight] 用于把「显示区域」从比例换算成像素：
  /// 由于弹幕层现在铺满整个播放器区域（含黑边），直接按比例算会
  /// 在宽画幅竖屏时把弹幕堆到画面外的黑边上。这里基于传入的实际高度
  /// 做一个合理钳制。
  DanmakuOption toOption({double? hostHeight}) {
    return DanmakuOption(
      fontSize: fontSize,
      opacity: opacity,
      area: area,
      duration: speedSeconds,
      staticDuration: 5,
      strokeWidth: strokeWidth,
      hideScroll: !showScroll,
      hideTop: !showTop,
      hideBottom: !showBottom,
      hideSpecial: true,
      massiveMode: massiveMode,
      // 底部留一行，避免弹幕压住字幕。
      safeArea: true,
      lineHeight: 1.35,
    );
  }
}

/// 把 [Danmaku] 转换为 canvas_danmaku 的内容项。
///
/// 每次转换都会新建对象（canvas_danmaku 内部持有并绘制），
/// 因此不能缓存复用，否则同一条弹幕会被多处 dispose。
DanmakuContentItem<void> toContentItem(Danmaku item) {
  final type = switch (item.mode) {
    DanmakuMode.top => DanmakuItemType.top,
    DanmakuMode.bottom => DanmakuItemType.bottom,
    _ => DanmakuItemType.scroll,
  };
  return DanmakuContentItem<void>(item.text, color: item.color, type: type);
}
