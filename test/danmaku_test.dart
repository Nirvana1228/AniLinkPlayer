import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:anilink_player_demo/data/danmaku_parser.dart';
import 'package:anilink_player_demo/models/danmaku.dart';
import 'package:anilink_player_demo/player/danmaku_dispatcher.dart';
import 'package:anilink_player_demo/widgets/player_seek_bar.dart';

void main() {
  group('DanmakuParser', () {
    const parser = DanmakuParser();

    test('解析标准弹幕 XML，按时间排序并区分模式', () {
      const xml = '''
<?xml version="1.0"?>
<i>
  <d p="10.50,1,16777215,abc">第二条</d>
  <d p="5.00,5,255,def">顶部弹幕</d>
  <d p="1.25,4,16711680,ghi">底部弹幕</d>
</i>''';

      final items = parser.parse(xml);

      expect(items, hasLength(3));
      expect(items.map((e) => e.timeMs), [1250, 5000, 10500]);
      expect(items[0].mode, DanmakuMode.bottom);
      expect(items[1].mode, DanmakuMode.top);
      expect(items[2].mode, DanmakuMode.scroll);
      expect(items[0].color, const Color(0xFFFF0000));
      expect(items[2].color, const Color(0xFFFFFFFF));
    });

    test('空文本与非法 p 的弹幕被丢弃', () {
      const xml = '''
<i>
  <d p="1.0,1,16777215,x"></d>
  <d p="bad,data">坏数据</d>
  <d p="2.0,1,16777215,x">正常</d>
</i>''';

      final items = parser.parse(xml);
      expect(items, hasLength(1));
      expect(items.single.text, '正常');
    });

    test('非法 XML 返回空列表而不抛异常', () {
      expect(parser.parse('<i><d p="1,1,1">未闭合'), isEmpty);
      expect(parser.parse(''), isEmpty);
    });

    test('超长弹幕被丢弃', () {
      final longText = 'x' * 400;
      final xml = '<i><d p="1.0,1,16777215,x">$longText</d></i>';
      expect(parser.parse(xml), isEmpty);
    });
  });

  group('DanmakuDispatcher', () {
    List<Danmaku> sample() => [
      for (var second = 0; second < 20; second++)
        Danmaku(
          timeMs: second * 1000,
          text: 'd$second',
          mode: DanmakuMode.scroll,
          color: const Color(0xFFFFFFFF),
        ),
    ];

    test('正常推进时按时间逐条上屏，不重复', () {
      final dispatcher = DanmakuDispatcher(items: sample());

      // 0ms 时 advance(0)：deadline=120，只应放出台 0 秒那条。
      expect(dispatcher.advance(0).map((e) => e.text), ['d0']);
      // 同一时刻重复调用不应再吐同一条。
      expect(dispatcher.advance(0), isEmpty);
      expect(dispatcher.advance(500), isEmpty);
      expect(dispatcher.advance(1000).map((e) => e.text), ['d1']);
    });

    test('提前量让弹幕略早于时间点上屏', () {
      final dispatcher = DanmakuDispatcher(items: sample());
      dispatcher.advance(0);
      // 900ms 时 deadline=1020，已覆盖第 1 秒那条。
      expect(dispatcher.advance(900).map((e) => e.text), ['d1']);
    });

    test('seekTo 后不会把跳转点之前的弹幕喷出来', () {
      final dispatcher = DanmakuDispatcher(items: sample());
      dispatcher.advance(0);

      dispatcher.seekTo(15000);
      // 回到 15s 应该只放出台 15s 那条（含 400ms 回溯余量）。
      final emitted = dispatcher.advance(15000);
      expect(emitted.map((e) => e.text), ['d15']);
    });

    test('时间倒退超过阈值触发自动重定位', () {
      final dispatcher = DanmakuDispatcher(items: sample());
      dispatcher.advance(10000);
      // 突然后退 5 秒：本次不吐弹幕，只重定位。
      expect(dispatcher.advance(5000), isEmpty);
      // 之后从 5s 继续推进可以正常取到。
      expect(dispatcher.advance(5000).map((e) => e.text), ['d5']);
    });

    test('空列表时任何操作都安全', () {
      final dispatcher = DanmakuDispatcher();
      expect(dispatcher.advance(0), isEmpty);
      expect(dispatcher.advance(99999), isEmpty);
      dispatcher.seekTo(5000);
      expect(dispatcher.cursor, 0);
    });

    test('单次 tick 有上限，防止长暂停后一次性爆量', () {
      // 300 条全部集中在 1 秒内。
      final burst = [
        for (var i = 0; i < 300; i++)
          Danmaku(
            timeMs: 1000,
            text: 'b$i',
            mode: DanmakuMode.scroll,
            color: const Color(0xFFFFFFFF),
          ),
      ];
      final dispatcher = DanmakuDispatcher(items: burst);
      final first = dispatcher.advance(1000);
      expect(first.length, lessThanOrEqualTo(60));
      // 后续 tick 继续消化剩余部分。
      var total = first.length;
      for (var i = 0; i < 10 && total < 300; i++) {
        total += dispatcher.advance(1000).length;
      }
      expect(total, 300);
    });
  });

  group('DanmakuDensity', () {
    test('从时间戳构建归一化密度桶', () {
      final density = DanmakuDensity.fromTimes(
        [0, 100, 200, 5000, 5000, 5000, 9000],
        durationMs: 10000,
        bucketCount: 10,
      );

      expect(density.isEmpty, isFalse);
      expect(density.buckets, hasLength(10));
      // 所有值都在 0..1 且至少有一个 1.0（峰值归一化）。
      expect(density.buckets.every((v) => v >= 0 && v <= 1), isTrue);
      expect(density.buckets.any((v) => v == 1.0), isTrue);
    });

    test('空输入或零时长返回空密度', () {
      expect(
        DanmakuDensity.fromTimes(const [], durationMs: 1000).isEmpty,
        isTrue,
      );
      expect(
        DanmakuDensity.fromTimes(const [1, 2], durationMs: 0).isEmpty,
        isTrue,
      );
    });

    test('越界时间戳被忽略', () {
      final density = DanmakuDensity.fromTimes(
        [-100, 999999],
        durationMs: 10000,
        bucketCount: 5,
      );
      expect(density.isEmpty, isTrue);
    });
  });
}
