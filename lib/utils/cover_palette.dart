import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart';

import 'image_source.dart';

/// 从封面图提取主色调。
///
/// ## 为什么自己做而不直接用 palette_generator
///
/// `palette_generator` 依赖 `package:image` 把整张图解码成位图，1080p 的
/// 封面要几 MB 位图 + 数百毫秒。这里只关心「这张图整体什么色温」，
/// 用 `ui.Image` 的 GPU 缩略图（`toByteData` 采样几十个点）就够，
/// 在真机上通常 <30ms，且不需要额外依赖。
///
/// ## 算法
///
/// 1. 用 `instantiateImageCodec` 按 32px 宽解码（解码器侧就缩了，最省）；
/// 2. 取每像素 RGB，转 HSL；
/// 3. **丢掉过暗/过亮/低饱和**的像素（黑边、白色字幕、灰背景），
///    它们会把结果拽向灰；
/// 4. 剩下的按**饱和度加权**求平均色相，再统一成「够艳但不过曝」的
///    S/L 取值，保证压到背景上时是一层有色的雾而不是脏色。
class CoverPalette {
  const CoverPalette({required this.primary, this.secondary});

  final Color primary;
  final Color? secondary;

  static const CoverPalette fallback = CoverPalette(primary: Color(0xFF3E4A5C));
}

/// 简单的内存缓存，避免同一张封面反复解码。
final Map<String, CoverPalette> _paletteCache = {};

Future<CoverPalette> extractCoverPalette(String? imageUrl) async {
  if (imageUrl == null || imageUrl.isEmpty) return CoverPalette.fallback;
  final cached = _paletteCache[imageUrl];
  if (cached != null) return cached;

  try {
    // 用 Flutter 的 ImageProvider → ImageStream 拿 ui.Image，
    // 这样能复用 ImageCache（列表里已经加载过的封面不会重复下载）。
    //
    // 离线时封面是本地文件路径（`<animeId>/cover.jpg`），
    // 用 `NetworkImage` 会直接抛，动态主题就永远拿不到主色。
    final provider = imageProviderFor(imageUrl);
    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ui.Image>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image);
        stream.removeListener(listener);
      },
      onError: (error, stack) {
        if (!completer.isCompleted) completer.completeError(error);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);

    final image = await completer.future.timeout(const Duration(seconds: 8));

    final palette = await _computePalette(image);
    _paletteCache[imageUrl] = palette;
    return palette;
  } on Object {
    return CoverPalette.fallback;
  }
}

Future<CoverPalette> _computePalette(ui.Image image) async {
  // 缩到 24×24：取色只关心「大面积是什么色」，这个尺寸足够，
  // 而且 toByteData 的开销也随之降到可忽略。
  const target = 24;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final aspect = image.width / image.height;
  final w = aspect >= 1 ? target.toDouble() : target * aspect;
  final h = aspect >= 1 ? target / aspect : target.toDouble();
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromLTWH(0, 0, w, h),
    Paint()..filterQuality = FilterQuality.low,
  );
  final picture = recorder.endRecording();
  final thumb = await picture.toImage(w.round(), h.round());
  final data = await thumb.toByteData(format: ui.ImageByteFormat.rawRgba);
  picture.dispose();
  thumb.dispose();
  if (data == null) return CoverPalette.fallback;

  final bytes = data.buffer.asUint8List();
  var weightSum = 0.0;
  var hueX = 0.0;
  var hueY = 0.0;
  var satSum = 0.0;
  var lightSum = 0.0;
  var counted = 0;

  for (var i = 0; i + 3 < bytes.length; i += 4) {
    final a = bytes[i + 3];
    if (a < 200) continue;

    final hsl = HSLColor.fromColor(
      Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]),
    );

    // 丢掉会污染结论的像素：太暗（黑边/暗部）、太亮（白字/白底）、
    // 太灰（背景板）。留下来的才是「这部番的主色」。
    if (hsl.lightness < 0.18 || hsl.lightness > 0.86) continue;
    if (hsl.saturation < 0.16) continue;

    // 色相是**环形**的：直接求算术平均会把 350° 和 10°（都偏红）
    // 平均成 180°（青）。用单位圆上的向量求和再取角度才是对的。
    final radians = hsl.hue * 3.1415926535897932 / 180.0;
    final weight = hsl.saturation * (1 - (hsl.lightness - 0.5).abs());
    hueX += weight * math.cos(radians);
    hueY += weight * math.sin(radians);
    weightSum += weight;
    satSum += hsl.saturation;
    lightSum += hsl.lightness;
    counted++;
  }

  if (counted == 0 || weightSum < 0.001) return CoverPalette.fallback;

  final hue = (math.atan2(hueY, hueX) * 180.0 / 3.1415926535897932 + 360) % 360;
  final saturation = (satSum / counted).clamp(0.24, 0.62);
  final lightness = (lightSum / counted).clamp(0.30, 0.58);

  final primary = HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();
  final secondary = HSLColor.fromAHSL(
    1,
    (hue + 24) % 360,
    (saturation * 0.86).clamp(0.15, 0.6),
    (lightness + 0.10).clamp(0.2, 0.8),
  ).toColor();

  return CoverPalette(primary: primary, secondary: secondary);
}
