import 'package:anilink_player_demo/widgets/danmaku_input_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 播放器内嵌弹幕输入条的回归测试。
///
/// 这几个断言对应真实踩过的坑：
/// * 发送失败不能清空输入 —— 用户重打一遍的成本远高于保留内容；
/// * 进入编辑必须通知外部（播放页据此暂停视频、冻结控制栏自动隐藏），
///   否则打字打到一半整排控件会淡出，输入框跟着消失；
/// * 发送按钮在空文本/发送中必须禁用，避免连点提交出重复弹幕。
void main() {
  Future<void> pumpBar(
    WidgetTester tester, {
    required Future<bool> Function(String text, Color color) onSend,
    ValueChanged<bool>? onEditingChanged,
    bool enabled = true,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DanmakuInputBar(
            onSend: onSend,
            onEditingChanged: onEditingChanged,
            enabled: enabled,
          ),
        ),
      ),
    );
  }

  testWidgets('空文本时点发送不会提交', (tester) async {
    var calls = 0;
    await pumpBar(
      tester,
      onSend: (_, _) async {
        calls++;
        return true;
      },
    );

    // 输入框为空 → 发送按钮处于禁用态，点它什么都不该发生。
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(calls, 0);
  });

  testWidgets('发送成功后清空输入框', (tester) async {
    String? received;
    await pumpBar(
      tester,
      onSend: (text, _) async {
        received = text;
        return true;
      },
    );

    await tester.enterText(find.byType(TextField), '  好番  ');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    // 提交的是 trim 过的文本。
    expect(received, '好番');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '',
    );
  });

  testWidgets('发送失败时保留输入内容（不要求用户重打）', (tester) async {
    await pumpBar(tester, onSend: (_, _) async => false);

    await tester.enterText(find.byType(TextField), '没发出去的弹幕');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '没发出去的弹幕',
    );
  });

  testWidgets('获得/失去焦点会通知外部（用于暂停与冻结控制栏隐藏）', (tester) async {
    final events = <bool>[];
    await pumpBar(
      tester,
      onSend: (_, _) async => true,
      onEditingChanged: events.add,
    );

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(events, contains(true));

    // 清空焦点，应收到 false。
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(events.last, isFalse);
  });

  testWidgets('enabled=false 时输入框不可编辑', (tester) async {
    await pumpBar(tester, onSend: (_, _) async => true, enabled: false);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
  });

  testWidgets('外部控制器：切布局重建控件后草稿不丢', (tester) async {
    // 竖屏与全屏各有一个输入条，切换时整个子树会重建。
    // 控制器由播放页持有，重建后文本必须还在。
    final draft = TextEditingController();

    Widget build() => MaterialApp(
      home: Scaffold(
        body: DanmakuInputBar(
          onSend: (_, _) async => true,
          textController: draft,
        ),
      ),
    );

    await tester.pumpWidget(build());
    await tester.enterText(find.byType(TextField), '打了一半的弹幕');
    await tester.pump();

    // 整棵树重建（模拟切全屏）：State 是全新的，但控制器没变。
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(build());
    await tester.pump();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '打了一半的弹幕',
    );

    draft.dispose();
  });

  testWidgets('外部控制器归调用方所有，控件 dispose 不得释放它', (tester) async {
    final draft = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DanmakuInputBar(
            onSend: (_, _) async => true,
            textController: draft,
          ),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    // 若控件误释放了外部控制器，这里会抛 "used after being disposed"。
    expect(() => draft.text = 'still alive', returnsNormally);
    expect(draft.text, 'still alive');
    draft.dispose();
  });
}
