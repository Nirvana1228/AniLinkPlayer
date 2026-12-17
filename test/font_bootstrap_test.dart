import 'dart:io';

import 'package:anilink_player_demo/player/subtitle_font_bootstrap.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('从 TTC 字体集解析出真实族名（不是文件名）', () {
    const candidates = [
      r'C:\Windows\Fonts\msyh.ttc',
      r'C:\Windows\Fonts\simsun.ttc',
      '/System/Library/Fonts/PingFang.ttc',
    ];
    final path = candidates.firstWhere(
      (p) => File(p).existsSync(),
      orElse: () => '',
    );
    if (path.isEmpty) {
      markTestSkipped('本机没有可用于解析的字体集');
      return;
    }
    final families = SubtitleFontBootstrap.readFamilies(path);
    expect(families, isNotEmpty, reason: '字体集里必须能解析出族名');
    // 族名不是文件名：不能以扩展名结尾，也不该带连字符权重后缀。
    for (final family in families) {
      expect(family.endsWith('.ttc'), isFalse);
      expect(family.endsWith('.ttf'), isFalse);
    }
  });
}
