import 'dart:io';

import 'package:flutter/painting.dart';

/// 服务器 baseUrl，由 App 在创建/切换服务器时设置。
///
/// 服务端 Bangumi 网络方案（ECH / 代理）会把封面改写成相对地址
/// `/api/images/bgm?u=...`，需要拼上服务器地址才能加载。
String? _imageBaseUrl;

/// 设置当前服务器的 baseUrl，用于补全服务端下发的相对图片地址。
set imageBaseUrl(String? url) =>
    _imageBaseUrl = (url == null || url.isEmpty) ? null : url;

/// 把服务端下发的相对图片地址补全成绝对地址；本地路径与绝对 URL 原样返回。
///
/// 只处理 `/api/` 前缀，避免把下载中心的本地路径
/// （`/data/user/0/.../cover.jpg`）误判成服务器地址。
String resolveImageUrl(String source) {
  final s = source.trim();
  if (s.isEmpty) return s;
  if (s.startsWith('//')) return 'https:$s';
  if (_imageBaseUrl != null && s.startsWith('/api/')) {
    final base = _imageBaseUrl!;
    return base.endsWith('/') ? '$base${s.substring(1)}' : '$base$s';
  }
  return s;
}

/// 区分「本地文件」与「网络地址」的图片来源。
///
/// ## 为什么需要这个
///
/// 下载中心把封面落盘成 `<animeId>/cover.jpg`，然后把**绝对路径**写进
/// `CachedAnime.coverUrl`。字段名带着 url，值其实是路径。
///
/// 离线时这个路径被直接喂给 `Image.network`，它会尝试把
/// `/data/user/0/xyz.ezsky.anilink/files/anilink_downloads/9/cover.jpg`
/// 当成一个 http 地址去解析——必然失败，然后一路走到 `errorBuilder`。
/// 屏幕上就是一片灰色渐变占位，看起来像「封面没下载成功」，
/// 其实是取图走错了通道。
///
/// 所以凡是「可能是本地路径、也可能是网络地址」的来源，都必须先过这里。
bool isLocalImageSource(String source) {
  if (source.isEmpty) return false;
  if (source.startsWith('file://')) return true;
  // Android / Linux / macOS 的绝对路径。
  if (source.startsWith('/')) return true;
  // Windows 盘符路径（桌面端调试用，顺带兼容一下）。
  return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(source);
}

/// 把 `file://` URI 还原成文件系统路径；普通路径原样返回。
String localPathOf(String source) {
  if (!source.startsWith('file://')) return source;
  try {
    return Uri.parse(source).toFilePath();
  } on Object {
    return source;
  }
}

/// 按来源类型挑解码器。
///
/// 返回的 Provider 都实现了 `operator ==`（`FileImage` 比路径 + 缩放，
/// `NetworkImage` 比 URL + 缩放），所以每次 build 重新构造不会击穿
/// Flutter 的 ImageCache。
ImageProvider imageProviderFor(String source) {
  // 必须先补全相对地址再判断来源：服务端下发的 `/api/images/bgm?u=...`
  // 以 `/` 开头，若先过 isLocalImageSource 会被当成 Android 本地路径。
  final resolved = resolveImageUrl(source);
  return isLocalImageSource(resolved)
      ? FileImage(File(localPathOf(resolved)))
      : NetworkImage(resolved);
}
