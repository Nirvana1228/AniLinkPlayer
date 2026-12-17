import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 弹幕密度直方图数据。
///
/// [buckets] 为固定长度数组，值归一化到 0..1，用于在进度条下方绘制热力条。
@immutable
class DanmakuDensity {
  const DanmakuDensity(this.buckets);

  final List<double> buckets;

  static const DanmakuDensity empty = DanmakuDensity([]);

  bool get isEmpty => buckets.isEmpty;

  /// 从「毫秒时间戳列表」构建密度直方图。
  ///
  /// [bucketCount] 控制在 160 左右即可：再多在手机宽度上也是亚像素，
  /// 反而浪费绘制时间。
  factory DanmakuDensity.fromTimes(
    List<int> timesMs, {
    required int durationMs,
    int bucketCount = 160,
  }) {
    if (timesMs.isEmpty || durationMs <= 0 || bucketCount <= 0) {
      return empty;
    }

    final counts = List<int>.filled(bucketCount, 0);
    final slotMs = durationMs / bucketCount;
    for (final time in timesMs) {
      if (time < 0 || time > durationMs) continue;
      final index = (time / slotMs).floor().clamp(0, bucketCount - 1);
      counts[index]++;
    }

    var max = 0;
    for (final value in counts) {
      if (value > max) max = value;
    }
    if (max == 0) return empty;

    // 用 sqrt 压缩长尾，弹幕稀疏段也能看出起伏。
    return DanmakuDensity(
      List<double>.unmodifiable(counts.map((value) => math.sqrt(value / max))),
    );
  }
}

/// 现代化进度条。
///
/// 特性：
/// * 悬停/拖动时显示时间气泡与预览进度；
/// * 弹幕密度热力条作为背景，找高能片段；
/// * 已缓冲区间半透明显示；
/// * 拖动使用局部状态，不触碰播放器，松手才 seek（避免 seek 风暴）。
class PlayerSeekBar extends StatefulWidget {
  const PlayerSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onSeek,
    this.density = DanmakuDensity.empty,
    this.onSeekStart,
    this.onSeekEnd,
    this.barHeight = 34,
  });

  final Duration position;
  final Duration duration;
  final Duration buffered;
  final ValueChanged<Duration> onSeek;
  final DanmakuDensity density;
  final VoidCallback? onSeekStart;
  final VoidCallback? onSeekEnd;
  final double barHeight;

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {
  double? _dragRatio;

  double get _progress {
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return 0;
    final ratio = widget.position.inMilliseconds / total;
    return ratio.clamp(0.0, 1.0);
  }

  double get _displayRatio => _dragRatio ?? _progress;

  void _updateDrag(double localX, double width) {
    if (width <= 0) return;
    final ratio = (localX / width).clamp(0.0, 1.0);
    if (_dragRatio == ratio) return;
    setState(() => _dragRatio = ratio);
  }

  void _commitSeek() {
    final ratio = _dragRatio;
    if (ratio == null) return;
    final total = widget.duration.inMilliseconds;
    setState(() => _dragRatio = null);
    if (total <= 0) return;
    widget.onSeek(Duration(milliseconds: (total * ratio).round()));
    widget.onSeekEnd?.call();
  }

  String _formatDuration(Duration value) {
    final total = value.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        // 热力条要**紧贴**在进度条上方：柱子的底边就是轨道的圆心。
        //
        // 这里有个必须写死的几何关系，算错就会变成「热力图跑到进度条下面」：
        //
        //   总高 = barHeight + densityHeight        ← 不是 max()
        //   轨道 = 贴底，占 [densityHeight, barHeight + densityHeight]
        //          圆心在 densityHeight + barHeight/2
        //   热力 = 贴顶，高 densityHeight + barHeight/2
        //          底边 = densityHeight + barHeight/2  ← 正好等于轨道圆心
        //
        // 上一版写成 `max(barHeight, densityBand)`，总高被压到 34，
        // 轨道圆心落在 17，而热力带底边在 29 —— 热力带整个越过圆心
        // 伸到轨道下方 12dp，看起来就是热力图掉到了进度条底下。
        final densityHeight = widget.density.isEmpty ? 0.0 : 14.0;
        final densityBand = densityHeight + widget.barHeight / 2;
        final totalHeight = widget.barHeight + densityHeight;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            widget.onSeekStart?.call();
            _updateDrag(details.localPosition.dx, width);
            _commitSeek();
          },
          onHorizontalDragStart: (details) {
            widget.onSeekStart?.call();
            _updateDrag(details.localPosition.dx, width);
          },
          onHorizontalDragUpdate: (details) =>
              _updateDrag(details.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _commitSeek(),
          onHorizontalDragCancel: _commitSeek,
          child: SizedBox(
            height: totalHeight,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                // ---- 弹幕密度热力条（从轨道圆心向上长）----
                if (densityHeight > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: densityBand,
                    child: CustomPaint(
                      painter: _DensityPainter(
                        density: widget.density,
                        color: accent.withValues(alpha: 0.55),
                        // 0 = 柱子底边正好压在轨道圆心上，两者贴合。
                        // 留 inset 会在中间露出一条缝，看起来又断开成两个控件。
                        bottomInset: 0,
                        maxBarHeight: densityHeight,
                      ),
                    ),
                  ),
                // ---- 轨道 + 缓冲 + 进度 ----
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: widget.barHeight,
                  child: CustomPaint(
                    painter: _SeekBarPainter(
                      progress: _displayRatio,
                      buffered: widget.duration.inMilliseconds <= 0
                          ? 0
                          : (widget.buffered.inMilliseconds /
                                    widget.duration.inMilliseconds)
                                .clamp(0.0, 1.0),
                      accent: accent,
                      dragging: _dragRatio != null,
                    ),
                  ),
                ),
                // 拖动时的时间气泡。
                if (_dragRatio != null)
                  Positioned(
                    left: (_displayRatio * width).clamp(
                      0.0,
                      math.max(0.0, width - 72),
                    ),
                    // 气泡提到热力条上方，避免遮住密度与进度。
                    top: -26,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _formatDuration(
                          Duration(
                            milliseconds:
                                (widget.duration.inMilliseconds * _displayRatio)
                                    .round(),
                          ),
                        ),
                        style: TextStyle(
                          color: theme.colorScheme.onPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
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

class _SeekBarPainter extends CustomPainter {
  _SeekBarPainter({
    required this.progress,
    required this.buffered,
    required this.accent,
    required this.dragging,
  });

  final double progress;
  final double buffered;
  final Color accent;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final trackHeight = dragging ? 6.0 : 4.0;
    final radius = Radius.circular(trackHeight);

    final trackRect = Rect.fromLTWH(
      0,
      centerY - trackHeight / 2,
      size.width,
      trackHeight,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = Colors.white.withValues(alpha: 0.24),
    );

    if (buffered > 0) {
      final bufferedWidth = size.width * buffered;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            0,
            centerY - trackHeight / 2,
            bufferedWidth,
            trackHeight,
          ),
          radius,
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.16),
      );
    }

    final progressWidth = size.width * progress;
    if (progressWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            0,
            centerY - trackHeight / 2,
            progressWidth,
            trackHeight,
          ),
          radius,
        ),
        Paint()..color = accent,
      );
    }

    // 指示点：拖动时放大，静止时收敛，给触觉之外的视觉反馈。
    final knobRadius = dragging ? 8.0 : 5.0;
    final knobX = progressWidth.clamp(0.0, size.width);
    canvas.drawCircle(
      Offset(knobX, centerY),
      knobRadius + 2,
      Paint()..color = Colors.black.withValues(alpha: 0.28),
    );
    canvas.drawCircle(
      Offset(knobX, centerY),
      knobRadius,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_SeekBarPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.buffered != buffered ||
      oldDelegate.dragging != dragging ||
      oldDelegate.accent != accent;
}

/// 弹幕密度热力条画笔。
///
/// 画在独立的窄带里（进度条上方），柱子从**底部向上**生长，
/// 高度按 sqrt 压缩后的归一化值，稀疏段也能看出起伏。
class _DensityPainter extends CustomPainter {
  _DensityPainter({
    required this.density,
    required this.color,
    this.bottomInset = 0,
    this.maxBarHeight,
  });

  final DanmakuDensity density;
  final Color color;

  /// 柱子底部离绘制区底边多远。绘制区底边就是轨道中线，
  /// 所以这个值等于「柱子与进度条之间的呼吸位」。
  final double bottomInset;

  /// 满值柱子的高度。绘制区比它高（多出来的是探到轨道中心的那一段），
  /// 所以必须显式给出，否则峰值柱子会长到两倍高、盖住控制栏。
  final double? maxBarHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final buckets = density.buckets;
    if (buckets.isEmpty) return;

    final paint = Paint()..color = color;
    final slotWidth = size.width / buckets.length;
    final baseY = size.height - bottomInset;
    final usable = maxBarHeight ?? size.height;

    for (var i = 0; i < buckets.length; i++) {
      final value = buckets[i];
      if (value <= 0) continue;
      // 满幅就是热力带自身的高度。柱子底部已经坐在轨道中线上，
      // 再往上长就是「贴着进度条」的观感。
      final height = usable * value;
      canvas.drawRect(
        Rect.fromLTWH(
          i * slotWidth,
          baseY - height,
          // +0.5 消除相邻柱之间的亚像素缝隙（否则会出现竖条纹理）。
          slotWidth + 0.5,
          height,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DensityPainter oldDelegate) =>
      !identical(oldDelegate.density, density) ||
      oldDelegate.color != color ||
      oldDelegate.bottomInset != bottomInset ||
      oldDelegate.maxBarHeight != maxBarHeight;
}
