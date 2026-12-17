import 'dart:io';

import 'package:flutter/painting.dart';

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
ImageProvider imageProviderFor(String source) => isLocalImageSource(source)
    ? FileImage(File(localPathOf(source)))
    : NetworkImage(source);
