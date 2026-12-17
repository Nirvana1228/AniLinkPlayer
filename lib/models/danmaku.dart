import 'dart:ui' show Color;

/// 弹幕显示模式（对应弹弹/bilibili XML 中的 `p` 第 2 段）。
enum DanmakuMode {
  /// 1、2、3 —— 滚动弹幕。
  scroll,

  /// 4 —— 底部固定。
  bottom,

  /// 5 —— 顶部固定。
  top,

  /// 6 —— 逆向滚动。
  reverse,

  /// 7 —— 高级弹幕（位置/旋转/透明度动画）。
  special,

  /// 8 —— 代码弹幕（本 demo 不渲染）。
  code,

  /// 9 —— BAS 弹幕（本 demo 不渲染）。
  bas,
}

/// 单条弹幕。[timeMs] 为相对视频起点的毫秒偏移。
class Danmaku {
  const Danmaku({
    required this.timeMs,
    required this.text,
    required this.mode,
    required this.color,
    this.fontSize = 25,
  });

  final int timeMs;
  final String text;
  final DanmakuMode mode;
  final Color color;

  /// 原始字号（XML 标准为 25），用于字号缩放基准。
  final int fontSize;

  bool get isScroll =>
      mode == DanmakuMode.scroll || mode == DanmakuMode.reverse;
}
