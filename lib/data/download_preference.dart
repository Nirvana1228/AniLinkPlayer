import 'package:flutter/foundation.dart';

import '../models/episode_item.dart';

/// 同一集有多个视频文件时，按什么规则自动挑一个。
enum DownloadQuality {
  highest('最高清晰度'),
  preferred1080('优先 1080p'),
  preferred720('优先 720p'),
  smallest('最小体积');

  const DownloadQuality(this.label);

  final String label;
}

/// 编码偏好。
///
/// h264 兼容性最好（任何手机硬解无压力），hevc 同画质体积小约 30% 但
/// 老机型可能软解。默认「不限」，让清晰度规则说话。
enum DownloadCodec {
  any('不限'),
  h264('H.264'),
  hevc('HEVC');

  const DownloadCodec(this.label);

  final String label;
}

/// 下载偏好：决定「一集有多个片源时缓存哪一个」。
///
/// ## 为什么需要它
///
/// 媒体库里同一集经常有两个以上文件（不同字幕组、不同分辨率、重压版）。
/// 以前点「缓存整季」是把同集所有版本全下下来——体积翻倍，下载中心的
/// 分集列表还会出现两行「第 1 话」。现在一次只取一个，
/// 取哪个由这里的规则决定。
@immutable
class DownloadPreference {
  const DownloadPreference({
    this.quality = DownloadQuality.highest,
    this.codec = DownloadCodec.any,
  });

  final DownloadQuality quality;
  final DownloadCodec codec;

  DownloadPreference copyWith({
    DownloadQuality? quality,
    DownloadCodec? codec,
  }) {
    return DownloadPreference(
      quality: quality ?? this.quality,
      codec: codec ?? this.codec,
    );
  }

  Map<String, dynamic> toJson() => {
    'quality': quality.name,
    'codec': codec.name,
  };

  static DownloadPreference fromJson(Object? json) {
    if (json is! Map) return const DownloadPreference();
    return DownloadPreference(
      quality: DownloadQuality.values.firstWhere(
        (value) => value.name == json['quality']?.toString(),
        orElse: () => DownloadQuality.highest,
      ),
      codec: DownloadCodec.values.firstWhere(
        (value) => value.name == json['codec']?.toString(),
        orElse: () => DownloadCodec.any,
      ),
    );
  }

  /// 从同一集的多个版本里挑一个；[versions] 为空时返回 null。
  ///
  /// 排序是**稳定**的：规则只表达偏好，不表达排除。用户选了「优先 1080p」
  /// 而这集只有 720p，照样下 720p，而不是什么都不下。
  EpisodeItem? pick(Iterable<EpisodeItem> versions) {
    final list = versions.toList(growable: false);
    if (list.isEmpty) return null;
    if (list.length == 1) return list.first;

    // 编码偏好：有匹配的先排前面，没有就保持原序。
    int codecRank(EpisodeItem item) {
      final codec = item.videoCodec?.toLowerCase();
      return switch (codec) {
        null => 1,
        _ when codec.contains('h264') || codec.contains('avc') => codecRankOf(
          DownloadCodec.h264,
        ),
        _ when codec.contains('hevc') || codec.contains('h265') => codecRankOf(
          DownloadCodec.hevc,
        ),
        _ => 1,
      };
    }

    final sorted = [...list]
      ..sort((a, b) {
        // 1) 编码偏好
        final byCodec = codecRank(a).compareTo(codecRank(b));
        if (byCodec != 0) return byCodec;

        // 2) 清晰度偏好
        final byQuality = _compareQuality(a, b);
        if (byQuality != 0) return byQuality;

        // 3) 兜底：体积大的通常码率高；再不行按 id 保证稳定。
        final bySize = (b.sizeBytes ?? 0).compareTo(a.sizeBytes ?? 0);
        if (bySize != 0) return bySize;
        return a.id.compareTo(b.id);
      });
    return sorted.first;
  }

  /// 编码偏好的排序权重：命中的排 0，不命中的排 2，未知排 1。
  int codecRankOf(DownloadCodec target) => codec == target ? 0 : 2;

  int _compareQuality(EpisodeItem a, EpisodeItem b) {
    final pa = (a.width ?? 0) * (a.height ?? 0);
    final pb = (b.width ?? 0) * (b.height ?? 0);

    switch (quality) {
      case DownloadQuality.highest:
        return pb.compareTo(pa);
      case DownloadQuality.smallest:
        return (a.sizeBytes ?? 0).compareTo(b.sizeBytes ?? 0);
      case DownloadQuality.preferred1080:
        return _distanceTo(a, 1080).compareTo(_distanceTo(b, 1080));
      case DownloadQuality.preferred720:
        return _distanceTo(a, 720).compareTo(_distanceTo(b, 720));
    }
  }

  /// 高度与目标的距离。分辨率未知时给一个很大的值，排到最后。
  int _distanceTo(EpisodeItem item, int target) {
    final height = item.height;
    if (height == null || height <= 0) return 1 << 20;
    return (height - target).abs();
  }
}
