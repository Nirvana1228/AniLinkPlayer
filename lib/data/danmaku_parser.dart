import 'dart:ui' show Color;

import 'package:xml/xml.dart';

import '../models/danmaku.dart';

/// 解析 bilibili / 弹弹play 标准弹幕 XML（`<d p="time,mode,color,...">`）。
///
/// 解析在后台 isolate 中执行的重要性由调用方负责（见 `DanmakuRepository`）；
/// 本函数是纯 CPU 计算，无副作用，可安全在 isolate 内调用。
///
/// 说明：
/// * `p` 第 1 段为秒（浮点），转换为毫秒整数；
/// * 第 2 段为模式 1~9，见 [DanmakuMode]；
/// * 第 3 段为十进制 RGB 颜色；
/// * 第 4 段为用户哈希（本 demo 不使用）；
/// * 超长（>300 字）与空文本弹幕直接丢弃，减少无谓绘制。
class DanmakuParser {
  const DanmakuParser();

  /// 单文件弹幕上限，防御性截断，避免异常数据把内存打满。
  static const int maxCount = 30000;

  List<Danmaku> parse(String xmlString) {
    if (xmlString.trim().isEmpty) return const [];

    final XmlDocument document;
    try {
      document = XmlDocument.parse(xmlString);
    } on XmlException {
      return const [];
    }

    final result = <Danmaku>[];
    for (final element in document.findAllElements('d')) {
      if (result.length >= maxCount) break;

      final raw = element.getAttribute('p');
      final text = element.innerText.trim();
      if (raw == null || text.isEmpty || text.length > 300) continue;

      final parts = raw.split(',');
      if (parts.length < 3) continue;

      final timeSec = double.tryParse(parts[0]);
      final modeCode = int.tryParse(parts[1]);
      final colorValue = int.tryParse(parts[2]);
      if (timeSec == null || modeCode == null || colorValue == null) continue;

      result.add(
        Danmaku(
          timeMs: (timeSec * 1000).round(),
          text: text,
          mode: _modeOf(modeCode),
          color: _colorOf(colorValue),
          fontSize: parts.length > 3 ? _fontSizeOf(parts) : 25,
        ),
      );
    }

    result.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return result;
  }

  static int _fontSizeOf(List<String> parts) {
    // 标准 XML 无字号字段；部分导出会带上第 8 段，尽量兼容。
    if (parts.length >= 8) {
      final size = int.tryParse(parts[7].trim());
      if (size != null && size > 0 && size < 100) return size;
    }
    return 25;
  }

  static DanmakuMode _modeOf(int code) {
    switch (code) {
      case 4:
        return DanmakuMode.bottom;
      case 5:
        return DanmakuMode.top;
      case 6:
        return DanmakuMode.reverse;
      case 7:
        return DanmakuMode.special;
      case 8:
        return DanmakuMode.code;
      case 9:
        return DanmakuMode.bas;
      case 1:
      case 2:
      case 3:
      default:
        return DanmakuMode.scroll;
    }
  }

  static Color _colorOf(int rgb) {
    // 弹幕颜色恒为不透明；服务端数值可能超过 0xFFFFFF，做掩码防越界。
    return Color(0xFF000000 | (rgb & 0x00FFFFFF));
  }
}
