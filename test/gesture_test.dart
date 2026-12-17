import 'package:anilink_player_demo/data/player_settings.dart';
import 'package:anilink_player_demo/widgets/player_gesture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 400, height: 400, child: child)),
    ),
  );
}

/// 取出只关心手势类型的序列。
List<PlayerGesture> kinds(List<PlayerGestureEvent> events) =>
    events.map((e) => e.gesture).toList(growable: false);

void main() {
  group('PlayerHud 提示必须自动消失', () {
    testWidgets('show 后会淡出（回归：曾经永久停留）', (tester) async {
      final key = GlobalKey<PlayerHudState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerHud(key: key, child: const SizedBox()),
          ),
        ),
      );

      // 停留时间要明显长于淡入（160ms），否则 pump 到停留时长时
      // 控制器已经在 reverse 了，断言会撞在动画中间态上。
      key.currentState!.show(
        '前进 10 秒',
        duration: const Duration(milliseconds: 600),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(key.currentState!.isShowing, isTrue);

      // 越过自动淡出时刻。
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(key.currentState!.isShowing, isFalse, reason: '提示出现后必须自行消失');
    });

    testWidgets('连续触发时以最后一次为准，旧定时器不会提前关掉新提示', (tester) async {
      final key = GlobalKey<PlayerHudState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerHud(key: key, child: const SizedBox()),
          ),
        ),
      );

      key.currentState!.show(
        '第一条',
        duration: const Duration(milliseconds: 600),
      );
      await tester.pump(const Duration(milliseconds: 100));
      key.currentState!.show(
        '第二条',
        duration: const Duration(milliseconds: 600),
      );
      // 重新 forward 后需要一次空 pump 让 ticker 重新挂上，再推进时间。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(key.currentState!.isShowing, isTrue, reason: '第一条的定时器不该把第二条提前关掉');

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(key.currentState!.isShowing, isFalse);
    });

    testWidgets('showPersistent 常驻，hide 才消失（长按加速用）', (tester) async {
      final key = GlobalKey<PlayerHudState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerHud(key: key, child: const SizedBox()),
          ),
        ),
      );

      key.currentState!.showPersistent('3.0x 快进中');
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));

      expect(key.currentState!.isShowing, isTrue, reason: '长按加速期间提示必须常驻到松手');

      key.currentState!.hide();
      await tester.pumpAndSettle();
      expect(key.currentState!.isShowing, isFalse);
    });
  });

  group('PlayerGestureLayer 手势判定', () {
    testWidgets('单击只派发 singleTap（不派发 doubleTap）', (tester) async {
      final events = <PlayerGestureEvent>[];
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            onGesture: events.add,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      await tester.tap(find.byType(PlayerGestureLayer));
      // 单击要等过双击窗口才派发。
      await tester.pump(const Duration(milliseconds: 320));

      expect(kinds(events), [PlayerGesture.singleTap]);
    });

    testWidgets('双击派发 doubleTap，且不残留 singleTap', (tester) async {
      final events = <PlayerGestureEvent>[];
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            onGesture: events.add,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      await tester.tap(find.byType(PlayerGestureLayer));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byType(PlayerGestureLayer));
      await tester.pump(const Duration(milliseconds: 400));

      expect(kinds(events), [
        PlayerGesture.doubleTap,
      ], reason: '双击应撤销待派的单击，否则控制栏会闪一下');
    });

    testWidgets('双击带上横向位置，供区域判定使用', (tester) async {
      // 三个位置各双击一次，校验携带的 xFraction 落在预期区间。
      final cases = <double, List<double>>{
        40: [0.0, 0.33],
        200: [0.33, 0.67],
        380: [0.67, 1.0],
      };

      for (final entry in cases.entries) {
        final events = <PlayerGestureEvent>[];
        await tester.pumpWidget(
          host(
            PlayerGestureLayer(
              onGesture: events.add,
              child: const SizedBox(width: 400, height: 400),
            ),
          ),
        );

        final origin = tester.getTopLeft(find.byType(PlayerGestureLayer));
        final target = Offset(origin.dx + entry.key, origin.dy + 200);
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 400));

        expect(events, hasLength(1), reason: 'x=${entry.key}');
        final x = events.single.xFraction;
        expect(
          x,
          greaterThanOrEqualTo(entry.value[0]),
          reason: 'x=${entry.key} 的 xFraction 太小',
        );
        expect(
          x,
          lessThanOrEqualTo(entry.value[1]),
          reason: 'x=${entry.key} 的 xFraction 太大',
        );
      }
    });

    testWidgets('长按派发 longPressStart / longPressEnd，不派发点击', (tester) async {
      final events = <PlayerGestureEvent>[];
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            onGesture: events.add,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PlayerGestureLayer)),
      );
      await tester.pump(const Duration(milliseconds: 700)); // 触发长按
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 400));

      expect(kinds(events), [
        PlayerGesture.longPressStart,
        PlayerGesture.longPressEnd,
      ]);
      expect(kinds(events).contains(PlayerGesture.singleTap), isFalse);
      expect(kinds(events).contains(PlayerGesture.doubleTap), isFalse);
    });

    testWidgets('关掉长按加速后不进入长按态', (tester) async {
      final events = <PlayerGestureEvent>[];
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            settings: const PlayerSettings(longPressFastForward: false),
            onGesture: events.add,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PlayerGestureLayer)),
      );
      await tester.pump(const Duration(milliseconds: 700));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        kinds(events).contains(PlayerGesture.longPressStart),
        isFalse,
        reason: '关闭长按加速后不应进入长按态',
      );
    });

    testWidgets('enabled=false 时忽略所有手势', (tester) async {
      final events = <PlayerGestureEvent>[];
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            enabled: false,
            onGesture: events.add,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      await tester.tap(find.byType(PlayerGestureLayer));
      await tester.pump(const Duration(milliseconds: 400));

      expect(events, isEmpty);
    });

    testWidgets('横向拖动按「整屏=全片」映射换算目标位置', (tester) async {
      Duration? committed;
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            position: const Duration(minutes: 10),
            duration: const Duration(minutes: 20),
            onGesture: (_) {},
            onSeekCommit: (target) => committed = target,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      // 向右拖半个屏宽 ≈ 前进一半时长（10 分钟）→ 约 20 分钟处。
      // 注意 Flutter 会先吞掉 kTouchSlop(18px) 才开始派发拖动事件，
      // 所以实际位移小于 200px，断言用容差而不是精确值。
      await tester.drag(find.byType(PlayerGestureLayer), const Offset(200, 0));
      await tester.pumpAndSettle();

      expect(committed, isNotNull);
      final seconds = committed!.inSeconds;
      expect(
        seconds,
        closeTo(20 * 60, 60),
        reason: '半屏拖动应约为全片一半的偏移（允许 touch slop 造成的误差）',
      );
    });

    testWidgets('关掉横向拖动后不再派发 seek', (tester) async {
      Duration? committed;
      await tester.pumpWidget(
        host(
          PlayerGestureLayer(
            settings: const PlayerSettings(horizontalSwipeSeek: false),
            position: const Duration(minutes: 10),
            duration: const Duration(minutes: 20),
            onGesture: (_) {},
            onSeekCommit: (target) => committed = target,
            child: const SizedBox(width: 400, height: 400),
          ),
        ),
      );

      await tester.drag(find.byType(PlayerGestureLayer), const Offset(200, 0));
      await tester.pumpAndSettle();

      expect(committed, isNull);
    });
  });

  group('双击区域映射', () {
    test('按 x 位置取对应区域的配置', () {
      const settings = PlayerSettings(
        doubleTapLeft: DoubleTapAction.seekBackward,
        doubleTapCenter: DoubleTapAction.playPause,
        doubleTapRight: DoubleTapAction.seekForward,
      );

      expect(settings.doubleTapAt(0.0), DoubleTapAction.seekBackward);
      expect(settings.doubleTapAt(0.2), DoubleTapAction.seekBackward);
      expect(settings.doubleTapAt(0.5), DoubleTapAction.playPause);
      expect(settings.doubleTapAt(0.8), DoubleTapAction.seekForward);
      expect(settings.doubleTapAt(1.0), DoubleTapAction.seekForward);
    });

    test('默认三区都是暂停（延续上一版单手操作约定）', () {
      const settings = PlayerSettings();
      for (final x in [0.1, 0.5, 0.9]) {
        expect(settings.doubleTapAt(x), DoubleTapAction.playPause);
      }
    });
  });
}
