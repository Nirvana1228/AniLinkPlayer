import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../player/playback_stats.dart';

/// 实时诊断面板：验证「硬解是否生效」「有没有丢帧」的客观依据。
///
/// 刷新由播放器侧 2 秒轮询驱动（[stats] 是 [ValueListenable]），
/// 本组件自身不持有定时器，也就不存在泄漏风险。
class StatsPanel extends StatelessWidget {
  const StatsPanel({
    super.key,
    required this.stats,
    required this.danmakuCount,
    required this.danmakuCursor,
    required this.onRefresh,
    required this.onClose,
  });

  final ValueListenable<PlaybackStats> stats;
  final int danmakuCount;
  final int danmakuCursor;
  final VoidCallback onRefresh;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlaybackStats>(
      valueListenable: stats,
      builder: (context, value, _) {
        final rows = <(String, String)>[
          ('解码器', value.hwdecCurrent ?? '—'),
          ('视频编码', value.videoCodec ?? '—'),
          ('音频编码', value.audioCodec ?? '—'),
          (
            '分辨率',
            (value.width != null && value.height != null)
                ? '${value.width}×${value.height}'
                : '—',
          ),
          (
            '帧率',
            value.containerFps != null
                ? '${value.containerFps!.toStringAsFixed(2)} fps'
                : '—',
          ),
          (
            '实际渲染帧率',
            value.estimatedFps != null
                ? '${value.estimatedFps!.toStringAsFixed(1)} fps'
                : '—',
          ),
          (
            '丢帧（解码/渲染）',
            '${value.decoderDroppedFrames ?? 0} / ${value.voDroppedFrames ?? 0}',
          ),
          (
            '缓冲',
            value.cacheDuration != null
                ? '${value.cacheDuration!.toStringAsFixed(1)} s'
                : '—',
          ),
          (
            '视频码率',
            value.bitrateKbps != null
                ? '${(value.bitrateKbps! / 1000).toStringAsFixed(1)} Mbps'
                : '—',
          ),
          (
            '音频',
            (value.audioChannels != null && value.sampleRate != null)
                ? '${value.audioChannels}ch / ${value.sampleRate}Hz'
                : '—',
          ),
          ('弹幕', '$danmakuCursor / $danmakuCount 条已调度'),
        ];

        return Container(
          // 不写死宽度：由外层的约束决定，小屏也不会溢出。
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xF010151C),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.insights_rounded,
                    size: 14,
                    color: const Color(0xFFFFC08A),
                  ),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '播放诊断',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        // 面板底色是固定的深色，文字必须显式用浅色：
                        // 之前跟着主题走，浅色主题下就是「深字 + 深底」，
                        // 整块面板等于看不见。
                        color: Colors.white,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: onRefresh,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.refresh_rounded,
                        size: 14,
                        color: Colors.white.withValues(alpha: 0.75),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: onClose,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: Colors.white.withValues(alpha: 0.75),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 86,
                        child: Text(
                          row.$1,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.54),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          row.$2,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color:
                      (value.isHardwareDecoding
                              ? const Color(0xFF7FE3C4)
                              : const Color(0xFFFFB86B))
                          .withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  value.isHardwareDecoding ? '硬件解码已生效' : '当前为软件解码',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: value.isHardwareDecoding
                        ? const Color(0xFF7FE3C4)
                        : const Color(0xFFFFB86B),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
