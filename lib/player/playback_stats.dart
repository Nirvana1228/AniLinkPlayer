import 'package:flutter/foundation.dart';

/// 播放器实时诊断快照。
///
/// 这些值来自 libmpv 的属性查询（`getProperty`），是验证「硬解是否真的生效」
/// 与「流畅度是否达标」的客观依据，而不是靠肉眼感觉。
@immutable
class PlaybackStats {
  const PlaybackStats({
    this.hwdecCurrent,
    this.videoCodec,
    this.audioCodec,
    this.containerFps,
    this.estimatedFps,
    this.droppedFrames,
    this.decoderDroppedFrames,
    this.voDroppedFrames,
    this.cacheDuration,
    this.cacheSpeedBps,
    this.width,
    this.height,
    this.bitrateKbps,
    this.audioChannels,
    this.sampleRate,
  });

  /// 当前实际生效的硬解方式，如 `mediacodec` / `mediacodec-copy` / `no`。
  final String? hwdecCurrent;
  final String? videoCodec;
  final String? audioCodec;
  final double? containerFps;
  final double? estimatedFps;

  /// 总丢帧、解码丢帧、渲染丢帧。
  final int? droppedFrames;
  final int? decoderDroppedFrames;
  final int? voDroppedFrames;

  /// 当前前向缓冲时长（秒）。
  final double? cacheDuration;

  /// 当前解复用线程的**下载/读取速度**（字节/秒，mpv `cache-speed`）。
  ///
  /// 「在控制栏显示缓冲速度」用的就是它。为 null 表示这个 mpv 构建不报
  /// 该属性（或当前是本地文件），UI 侧应当整块隐藏而不是显示 0 B/s。
  final double? cacheSpeedBps;

  final int? width;
  final int? height;
  final double? bitrateKbps;
  final int? audioChannels;
  final int? sampleRate;

  /// 是否走了硬件解码（`mediacodec*` 或 `no` 之外的明确硬解名）。
  bool get isHardwareDecoding {
    final value = hwdecCurrent?.toLowerCase();
    if (value == null || value.isEmpty || value == 'no') return false;
    return value.contains('mediacodec') ||
        value.contains('nvdec') ||
        value.contains('vaapi') ||
        value.contains('videotoolbox') ||
        value.contains('d3d11');
  }

  PlaybackStats copyWith({
    String? hwdecCurrent,
    String? videoCodec,
    String? audioCodec,
    double? containerFps,
    double? estimatedFps,
    int? droppedFrames,
    int? decoderDroppedFrames,
    int? voDroppedFrames,
    double? cacheDuration,
    double? cacheSpeedBps,
    int? width,
    int? height,
    double? bitrateKbps,
    int? audioChannels,
    int? sampleRate,
  }) {
    return PlaybackStats(
      hwdecCurrent: hwdecCurrent ?? this.hwdecCurrent,
      videoCodec: videoCodec ?? this.videoCodec,
      audioCodec: audioCodec ?? this.audioCodec,
      containerFps: containerFps ?? this.containerFps,
      estimatedFps: estimatedFps ?? this.estimatedFps,
      droppedFrames: droppedFrames ?? this.droppedFrames,
      decoderDroppedFrames: decoderDroppedFrames ?? this.decoderDroppedFrames,
      voDroppedFrames: voDroppedFrames ?? this.voDroppedFrames,
      cacheDuration: cacheDuration ?? this.cacheDuration,
      cacheSpeedBps: cacheSpeedBps ?? this.cacheSpeedBps,
      width: width ?? this.width,
      height: height ?? this.height,
      bitrateKbps: bitrateKbps ?? this.bitrateKbps,
      audioChannels: audioChannels ?? this.audioChannels,
      sampleRate: sampleRate ?? this.sampleRate,
    );
  }
}
