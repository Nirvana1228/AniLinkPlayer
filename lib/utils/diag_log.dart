import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 一份**发布版也能拿到**的轻量诊断日志。
///
/// ## 为什么不能只靠 `debugPrint`
///
/// Flutter 的 `debugPrint` 只在 debug 构建里进 logcat；release 包的标准
/// 输出不进 logd。于是「只有 release 才复现的播放/字幕问题」在设备上
/// 一点线索都没有，只能靠猜。
///
/// 这里把少量关键事件（字幕挂载结果、mpv 的 warn/error）追加到应用自己的
/// **外部私有目录**：
///
/// ```
/// /sdcard/Android/data/<包名>/files/anilink-diag.log
/// ```
///
/// 这个路径用户用文件管理器能看到，`adb pull` 也能直接取，不需要 debug
/// 构建，也不需要 root。写入是尽力而为的：日志失败绝不影响播放。
class DiagLog {
  DiagLog._();

  /// 单文件上限（1MB，足够定位一次问题）。
  static const int maxBytes = 1024 * 1024;

  static File? _file;
  static Future<void>? _opening;
  static bool _disabled = false;

  /// Release 默认关闭诊断日志；只有显式 --dart-define=ANILINK_DIAG=true 才开启。
  static bool get _enabled =>
      !kReleaseMode || const bool.fromEnvironment('ANILINK_DIAG');

  /// 日志文件路径；尚未初始化或不可用时为 null。
  static String? get path => _file?.path;

  static Future<void> start() async {
    if (!_enabled || _disabled || _file != null) return;
    _opening ??= _open();
    await _opening;
  }

  static Future<void> _open() async {
    if (!_enabled) {
      _disabled = true;
      return;
    }
    try {
      final dir = await getApplicationCacheDirectory();
      final file = File('${dir.path}/anilink-diag.log');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '# AniLink 诊断日志 ${DateTime.now().toIso8601String()}\n',
        flush: true,
      );
      _file = file;
    } on Object catch (error) {
      _disabled = true;
      debugPrint('DiagLog 不可用: $error');
    }
  }

  static void add(String tag, String message) {
    if (!_enabled || _disabled) return;
    final line = '${DateTime.now().toIso8601String()} [$tag] $message\n';
    final file = _file;
    if (file != null) {
      _append(file, line);
      return;
    }
    // 还没打开：先打开，再补写这一条（不阻塞调用方）。
    Future<void>(() async {
      await start();
      final opened = _file;
      if (opened != null) _append(opened, line);
    }).catchError((Object _) {});
  }

  static void _append(File file, String line) {
    Future<void>(() async {
      try {
        if (await file.length() > maxBytes) {
          await file.writeAsString('# 日志已滚动\n', flush: true);
        }
        await file.writeAsString(line, mode: FileMode.append, flush: true);
      } on Object {
        // 忽略：日志失败不影响播放。
      }
    }).catchError((Object _) {});
  }
}
