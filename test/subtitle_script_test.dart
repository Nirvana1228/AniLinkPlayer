import 'dart:convert';
import 'dart:typed_data';

import 'package:anilink_player_demo/player/subtitle_script.dart';
import 'package:flutter_test/flutter_test.dart';

/// 构造一份「字幕组导出的老脚本」：直接从 `[V4+ Styles]` 开头，
/// 没有 `[Script Info]`（ffmpeg 的 `ass_probe` 因此认不出格式）。
Uint8List _headlessAss() {
  const text =
      '[V4+ Styles]\r\n'
      'Format: Name, Fontname, Fontsize\r\n'
      'Style: Default,Arial,20\r\n'
      '[Events]\r\n'
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
      'Effect, Text\r\n'
      'Dialogue: 0,00:00:01.00,00:00:02.00,Default,,0,0,0,,你好\r\n';
  return Uint8List.fromList(utf8.encode(text));
}

void main() {
  group('SubtitleScript.repair', () {
    test('缺少 [Script Info] 时补头，正文一个字节都不动', () {
      final original = _headlessAss();
      final fixed = SubtitleScript.repair(original);

      expect(fixed, isNotNull);
      expect(utf8.decode(fixed!), startsWith('[Script Info]'));
      expect(utf8.decode(fixed), contains('ScriptType: v4.00+'));

      // 补头后必须包含原始正文（逐字节保留）。
      final tail = fixed.sublist(fixed.length - original.length);
      expect(tail, equals(original));
      expect(fixed.length, greaterThan(original.length));
    });

    test('已经以 [Script Info] 开头时不改动', () {
      final bytes = Uint8List.fromList(
        utf8.encode('[Script Info]\nScriptType: v4.00+\n\n[Events]\n'),
      );
      expect(SubtitleScript.repair(bytes), isNull);
    });

    test('纯 SRT 不会被塞进 ASS 段', () {
      final bytes = Uint8List.fromList(
        utf8.encode('1\n00:00:01,000 --> 00:00:02,000\n你好\n'),
      );
      expect(SubtitleScript.repair(bytes), isNull);
    });

    test('UTF-8 BOM 会被剥掉（BOM 会让 ass_probe 首字节失配）', () {
      final body = _headlessAss();
      final withBom = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...body]);
      final fixed = SubtitleScript.repair(withBom);

      expect(fixed, isNotNull);
      // 开头必须是 `[Script Info]`，而不是 BOM（补头里的中文注释本身
      // 也会含 0xEF 字节，所以只能比较前三个字节是不是 BOM）。
      expect(fixed!.sublist(0, 13), utf8.encode('[Script Info]'));
      expect(fixed.sublist(0, 3), isNot(equals([0xEF, 0xBB, 0xBF])));
      // 正文逐字节保留。
      expect(fixed.sublist(fixed.length - body.length), equals(body));
    });

    test('UTF-16LE 文件转成 UTF-8 并补头', () {
      const text =
          '[Events]\nDialogue: 0,00:00:01.00,00:00:02.00,Default,,0,0,0,,你好\n';
      final units = <int>[];
      for (final rune in text.runes) {
        units
          ..add(rune & 0xFF)
          ..add((rune >> 8) & 0xFF);
      }
      final utf16 = Uint8List.fromList([0xFF, 0xFE, ...units]);

      final fixed = SubtitleScript.repair(utf16);
      expect(fixed, isNotNull);
      final decoded = utf8.decode(fixed!);
      expect(decoded, startsWith('[Script Info]'));
      expect(decoded, contains('你好'));
    });

    test('[V4 Styles]（SSA v4）声明 ScriptType v4.00', () {
      final bytes = Uint8List.fromList(
        utf8.encode('[V4 Styles]\nStyle: Default,Arial,20\n[Events]\n'),
      );
      final fixed = SubtitleScript.repair(bytes);
      expect(fixed, isNotNull);
      expect(utf8.decode(fixed!), contains('ScriptType: v4.00\n'));
    });

    test('SSA 旧样式表（TertiaryColour）被规范化成安全样式，对白不丢', () {
      // 段名写的是 [V4+ Styles]，字段顺序却是 SSA v4（TertiaryColour/
      // AlphaLevel）——libass 会按 ASS 顺序读，对齐/边距全错位，画面
      // 上一个字都不显示。这正是「外挂 ASS 全都不显示」的第二层原因。
      const legacy =
          '[V4+ Styles]\r\n'
          'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, '
          'TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, '
          'Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding\r\n'
          'Style: Default,Arial,20,&H00FFFFFF,&H0000FFFF,&H00000000,'
          '&H80000000,0,0,1,1,2,2,20,20,20,0,0\r\n'
          '[Events]\r\n'
          'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
          'Effect, Text\r\n'
          'Dialogue: 0,00:01:42.72,00:01:47.64,Default,,0,0,0,,（狼与新的起程）\r\n'
          'Dialogue: 0,00:02:03.62,00:02:05.62,Default,,0,0,0,,我以为这会是个感人的重逢\r\n';
      final bytes = Uint8List.fromList(utf8.encode(legacy));
      final fixed = SubtitleScript.repair(bytes);

      expect(fixed, isNotNull);
      final out = utf8.decode(fixed!);
      // 有合规的 Script Info 与 PlayRes（否则 libass 的样式覆盖会算错尺寸）。
      expect(out, startsWith('[Script Info]'));
      expect(out, contains('PlayResY: 720'));
      // 样式表被换成一份我们自己定义的、字段齐全的 Default。
      // 字体必须是**带中日韩字形**的族名：写成 Arial 时 fontconfig 会
      // 回退到只有拉丁字形的替身字体，libass 拿不到汉字字形就整条空白
      // （这正是「字幕挂上了、画面什么都没有」的第三层原因）。
      expect(out, contains('Style: Default,Noto Sans CJK SC,48,'));
      expect(out, isNot(contains('TertiaryColour')));
      // 对白文本与时间轴原样保留；时间被统一成 ASS 规范的 `H:MM:SS.cc`
      // （旧脚本的两位小时 `00:` 会让 libass 的事件解析判为非法）。
      expect(
        out,
        contains('Dialogue: 0,0:01:42.72,0:01:47.64,Default,,0,0,0,,（狼与新的起程）'),
      );
      expect(out, contains('我以为这会是个感人的重逢'));
    });

    test('事件时间被规范成 H:MM:SS.cc', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n'
          '[V4+ Styles]\n'
          'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, '
          'TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, '
          'Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding\n'
          'Style: Default,Arial,20\n'
          '[Events]\n'
          'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
          'Effect, Text\n'
          'Dialogue: 0,00:01:02.5,00:01:03.25,Default,,0,0,0,,你好\n',
        ),
      );
      final out = utf8.decode(SubtitleScript.repair(bytes)!);
      expect(out, contains('0:01:02.50,0:01:03.25'));
    });
  });

  group('SubtitleScript.shiftTiming', () {
    test('正数偏移 = 字幕整体提前（与网页端同义）', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '[Script Info]\nScriptType: v4.00+\n[Events]\n'
          'Format: Layer, Start, End, Style, Name, ML, MR, MV, Effect, Text\n'
          'Dialogue: 0,0:01:02.50,0:01:03.25,Default,,0,0,0,,hello\n',
        ),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, 1000));
      expect(out, contains('Dialogue: 0,0:01:01.50,0:01:02.25,'));
      // 文本与其余字段必须逐字节不动。
      expect(out, contains(',Default,,0,0,0,,hello'));
    });

    test('负偏移把字幕推后', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '[Script Info]\n[Events]\n'
          'Dialogue: 0,0:00:10.00,0:00:12.00,Default,,0,0,0,,x\n',
        ),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, -1500));
      expect(out, contains('0:00:11.50,0:00:13.50'));
    });

    test('偏移超过时间戳时钳到 0，不会写出负时间', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          '[Script Info]\n[Events]\n'
          'Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,x\n',
        ),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, 5000));
      expect(out, contains('0:00:00.00,0:00:00.00'));
      expect(out.contains('-'), isFalse);
    });

    test('SRT 的 --> 行被平移，逗号分隔符保留', () {
      final bytes = Uint8List.fromList(
        utf8.encode('1\n00:00:10,000 --> 00:00:12,500\nni hao\n\n'),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, 2000));
      expect(out, contains('00:00:08,000 --> 00:00:10,500'));
      expect(out, contains('ni hao'));
    });

    test('VTT 的点号分隔符同样保留', () {
      final bytes = Uint8List.fromList(
        utf8.encode('00:00:10.000 --> 00:00:12.500\nhi\n'),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, 3000));
      expect(out, contains('00:00:07.000 --> 00:00:09.500'));
    });

    test('CRLF 的 SRT 同样被平移（回归：Dart 的 . 不匹配 \\r）', () {
      // Windows 上导出的字幕几乎都是 CRLF。第一版实现用 `(.*)$` 匹配，
      // 而 Dart 的正则走 JS 语义：`.` 不匹配 `\r`、`$` 只在输入末尾匹配，
      // 于是 CRLF 文件**静默不动**——测试里必须钉住这一条。
      final bytes = Uint8List.fromList(
        utf8.encode('1\r\n00:01:33,802 --> 00:01:35,804\r\nni hao\r\n'),
      );
      final out = utf8.decode(SubtitleScript.shiftTiming(bytes, 1000));
      expect(out, contains('00:01:32,802 --> 00:01:34,804'));
      // 换行符本身必须保持 CRLF，否则 SRT 播放器可能把整份文件读成一段。
      expect(out, contains('\r\n'));
    });

    test('偏移为 0 时原样返回（同一个对象）', () {
      final bytes = Uint8List.fromList(utf8.encode('1\n00:00:01,000 --> 2\n'));
      expect(SubtitleScript.shiftTiming(bytes, 0), same(bytes));
    });

    test('非字幕内容不会被破坏', () {
      final bytes = Uint8List.fromList(utf8.encode('just some text\n'));
      expect(
        utf8.decode(SubtitleScript.shiftTiming(bytes, 1000)),
        'just some text\n',
      );
    });
  });
}
