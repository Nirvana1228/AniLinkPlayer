import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 原生通道（见 `android/.../MainActivity.kt`）。
///
/// 只承载两件 Flutter 侧拿不到的系统信息：动态色彩与外部目录。
/// 所有方法都做成「失败返回 null」而不是抛异常——这些是锦上添花的能力，
/// 拿不到时整个 UI 应该照常工作。
class SystemChannel {
  SystemChannel._();

  static const MethodChannel _channel = MethodChannel(
    'xyz.ezsky.anilink/system',
  );

  static int? _sdkInt;
  static Color? _lightAccent;
  static Color? _darkAccent;
  static bool _probed = false;

  /// 当前设备是否支持动态色彩（Android 12+）。
  static bool get supportsDynamicColor =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      (_sdkInt ?? 0) >= 31;

  /// 探测一次系统能力与强调色。重复调用只跑一次。
  static Future<void> probe() async {
    if (_probed) return;
    _probed = true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    try {
      _sdkInt = await _channel.invokeMethod<int>('sdkInt');
      if (supportsDynamicColor) {
        final light = await _channel.invokeMethod<int>('systemAccentColor');
        final dark = await _channel.invokeMethod<int>('systemAccentDark');
        _lightAccent = light == null ? null : Color(light);
        _darkAccent = dark == null ? null : Color(dark);
      }
    } on PlatformException {
      // 老版本 / 非 Android：静默忽略。
    } on MissingPluginException {
      // 单元测试环境没有原生侧。
    }
  }

  static Color? accentFor(Brightness brightness) =>
      brightness == Brightness.dark ? _darkAccent : _lightAccent;

  /// 应用专属外部目录（`/sdcard/Android/data/<pkg>/files`）。
  static Future<String?> externalDir() async {
    try {
      return await _channel.invokeMethod<String>('externalDir');
    } on Object {
      return null;
    }
  }

  /// 设置本窗口屏幕亮度（0..1），传 null 恢复跟随系统。
  ///
  /// 只影响当前 Activity 窗口，不改系统全局亮度——退出播放页时
  /// 传 null 即自动还原，不留副作用。手势调亮度靠它。
  static Future<void> setBrightness(double? value) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setBrightness', {
        'value': value ?? -1.0,
      });
    } on Object {
      // 非 Android / 单测环境没有原生侧：忽略。
    }
  }

  /// 当前**系统媒体音量**（0..1）。取不到时返回 null。
  static Future<double?> systemVolume() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<double>('getSystemVolume');
    } on Object {
      return null;
    }
  }

  /// 设置**系统媒体音量**（0..1），返回设置后的实际值（按音量档位取整）。
  ///
  /// 为什么不用 `player.setVolume`：那只是 mpv 内部的增益系数，系统音量
  /// 格数纹丝不动——用户拖完手柄，音量键的档位、其他 App 的提示音、
  /// 蓝牙耳机的绝对音量全都还是旧值，手感就是「调了个寂寞」。
  static Future<double?> setSystemVolume(double value) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _channel.invokeMethod<double>('setSystemVolume', {
        'value': value.clamp(0.0, 1.0),
      });
    } on Object {
      return null;
    }
  }

  /// 电量快照：百分比 + 是否在充电。拿不到返回 null（UI 整块隐藏）。
  ///
  /// 「在控制栏上显示剩余电量」这项设置以前是个纯摆设：开关能翻，
  /// 没有任何代码去读电量。
  static Future<({int level, bool charging})?> battery() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('getBattery');
      if (raw == null) return null;
      final level = raw['level'];
      if (level is! int || level < 0 || level > 100) return null;
      return (level: level, charging: raw['charging'] == true);
    } on Object {
      return null;
    }
  }

  /// 强制/取消本窗口的最高刷新率，返回实际生效的刷新率（Hz，0 = 未知）。
  static Future<double> setHighRefreshRate(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return 0;
    try {
      return await _channel.invokeMethod<double>('setHighRefreshRate', {
            'enabled': enabled,
          }) ??
          0;
    } on Object {
      return 0;
    }
  }

  /// 系统是否支持画中画（Android 8.0 起，且厂商得实现该特性）。
  static Future<bool> isPipSupported() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('isPipSupported') ?? false;
    } on Object {
      return false;
    }
  }

  /// 预置「离开 App 时自动进小窗」开关。
  ///
  /// 真正的触发点在原生 `onUserLeaveHint`：只有「用户主动离开」才该进小窗，
  /// 锁屏/通知栏/权限弹窗不该。
  static Future<void> setPipArmed(bool armed) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setPipArmed', {'armed': armed});
    } on Object {
      // 忽略：非 Android / 单测环境。
    }
  }

  /// 立刻进小窗，返回是否成功。
  static Future<bool> enterPip() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('enterPip') ?? false;
    } on Object {
      return false;
    }
  }

  /// 设备首选 ABI（例如 arm64-v8a / x86_64）。
  static Future<String> primaryAbi() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return '';
    try {
      return await _channel.invokeMethod<String>('primaryAbi') ?? '';
    } on Object {
      return '';
    }
  }

  /// 调起 Android 系统安装器。失败或用户尚未授权「安装未知应用」时返回 false。
  static Future<bool> installApk(String path) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _channel.invokeMethod<bool>('installApk', {'path': path}) ??
          false;
    } on Object {
      return false;
    }
  }

  /// 设备上可用的字体族名（系统 `fonts.xml` + `/system/fonts` 文件名）。  ///
  /// 字幕字体下拉的数据源：mpv 的 `sub-fonts` 属性在部分构建里为空，
  /// 这里从系统侧枚举，保证用户总能选到一个真实存在的字体。
  static Future<List<String>> fontFamilies() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        'listFontFamilies',
      );
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is String && item.trim().isNotEmpty) item.trim(),
      ];
    } on Object {
      return const [];
    }
  }
}
