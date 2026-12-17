import 'package:anilink_player_demo/design/app_sheet.dart';
import 'package:anilink_player_demo/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('竖屏底部弹窗点击面板外区域可关闭', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => const Text('弹窗内容'),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('弹窗内容'), findsOneWidget);

    // 面板从底部展开，上方 20,20 在面板外的遮罩区域。
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('弹窗内容'), findsNothing);
  });

  testWidgets('浅色主题透明 AppBar 使用深色状态栏图标，深色主题反之', (tester) async {
    final light = buildTheme(
      brightness: Brightness.light,
      accent: AccentPreset.ember,
    );
    final dark = buildTheme(
      brightness: Brightness.dark,
      accent: AccentPreset.ember,
    );

    expect(
      light.appBarTheme.systemOverlayStyle?.statusBarIconBrightness,
      Brightness.dark,
    );
    expect(
      dark.appBarTheme.systemOverlayStyle?.statusBarIconBrightness,
      Brightness.light,
    );
  });
}
