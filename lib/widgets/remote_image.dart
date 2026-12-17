import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../utils/image_source.dart';

/// 网络图片组件：带占位渐变、加载态与错误兜底。
///
/// 为什么不用 `Image.network` 裸用：
/// * 需要统一的加载/失败视觉，避免破损图标到处出现；
/// * 列表与网格里大量复用同一批 URL，靠 Flutter 自带 `ImageCache`
///   即可，但必须给出稳定的 `key`（URL）才能命中缓存——
///   这里直接用 URL 作为 `key`，保证滚动回来不重新下载。
class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.seed = 0,
    this.width,
    this.height,
    this.borderRadius,
    this.cacheWidth,
  });

  final String? url;
  final BoxFit fit;

  /// 占位渐变种子，让不同条目占位色不同。
  final int seed;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  /// 解码宽度上限（逻辑像素）。
  ///
  /// 背景层（模糊铺底）用不着原图分辨率——反正要糊掉，按一半尺寸解码
  /// 能省掉几十 MB 内存，而且看不出差别。列表缩略图同理。
  final double? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final imageUrl = url;
    final placeholder = _placeholder();

    // 本地路径（下载中心缓存的封面）与网络地址共用同一套渲染：
    // 走 `Image(image: provider)` 而不是 `Image.network`，否则离线时
    // 那个 `/data/.../cover.jpg` 会被当成 http 地址，永远落到占位图。
    final child = imageUrl == null || imageUrl.isEmpty
        ? placeholder
        : Image(
            image: _decodeSized(imageUrl),
            fit: fit,
            width: width,
            height: height,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return child;
              return Stack(
                fit: StackFit.expand,
                children: [placeholder, child],
              );
            },
            errorBuilder: (context, error, stackTrace) => placeholder,
          );

    final radius = borderRadius;
    return radius == null
        ? child
        : ClipRRect(borderRadius: radius, child: child);
  }

  Widget _placeholder() =>
      DecoratedBox(decoration: _gradient(seed), child: const SizedBox.expand());

  /// 只缓存解码后的合适尺寸，避免原图占满内存。
  ///
  /// 通用的 `Image(image:)` 没有 `cacheWidth` 参数（那是
  /// `Image.network/asset/file` 这些具名构造才有的语法糖），
  /// 所以这里显式包一层 [ResizeImage]。
  ImageProvider _decodeSized(String source) {
    final provider = imageProviderFor(source);
    final logicalWidth = cacheWidth ?? width;
    if (logicalWidth == null || logicalWidth <= 0) return provider;
    return ResizeImage(provider, width: (logicalWidth * 2).round());
  }

  /// 用种子在几组低饱和渐变里挑一个，避免整屏灰块。
  static BoxDecoration _gradient(int seed) {
    const palettes = [
      [Color(0xFF2B3A67), Color(0xFF496A81)],
      [Color(0xFF3A2B5C), Color(0xFF6B4A82)],
      [Color(0xFF1F3B4D), Color(0xFF3D6B7A)],
      [Color(0xFF4A2C2A), Color(0xFF7A4E42)],
    ];
    final colors = palettes[seed.abs() % palettes.length];
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ),
    );
  }
}

/// 圆形头像。
///
/// 单独封装是因为评论列表里会有几十个头像，
/// 统一在这里加尺寸钳制，避免个别超大原图把内存顶上去。
class RemoteAvatar extends StatelessWidget {
  const RemoteAvatar({
    super.key,
    required this.url,
    this.size = 34,
    this.seed = 0,
  });

  final String? url;
  final double size;
  final int seed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = url;

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: imageUrl == null || imageUrl.isEmpty
            ? _fallback(theme)
            : Image(
                image: ResizeImage(
                  imageProviderFor(imageUrl),
                  // 头像最大按 3 倍物理像素解码就够，超出纯属浪费。
                  width: (size * 3).round(),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _fallback(theme),
                frameBuilder: (context, child, frame, sync) =>
                    sync || frame != null ? child : _fallback(theme),
              ),
      ),
    );
  }

  Widget _fallback(ThemeData theme) => Container(
    color: theme.colorScheme.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Icon(
      Icons.person_rounded,
      size: size * 0.6,
      color: theme.colorScheme.onSurfaceVariant,
    ),
  );
}

/// 把 HTML 简介转成纯文本。
///
/// 后端 `summary` 可能是富文本（含 `<br>`、`<p>` 等），
/// Flutter 的 Text 不解析 HTML，需要先清洗，否则会显示成一堆标签。
String htmlToPlainText(String html) {
  var text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  // 折叠多余空行。
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text.trim();
}

/// 让 `ui.Image` 之类的一次性资源有统一释放入口（保留给截图功能）。
Future<void> disposeUiImage(ui.Image? image) async => image?.dispose();
