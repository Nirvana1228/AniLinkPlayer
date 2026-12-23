import 'package:anilink_player_demo/data/download_store.dart';
import 'package:anilink_player_demo/data/player_settings.dart';
import 'package:anilink_player_demo/data/system_channel.dart';
import 'package:anilink_player_demo/design/design_tokens.dart';
import 'package:anilink_player_demo/pages/player_settings_page.dart';
import 'package:anilink_player_demo/player/playback_controller.dart';
import 'package:anilink_player_demo/theme.dart';
import 'package:anilink_player_demo/widgets/danmaku_settings_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('xyz.ezsky.anilink/system');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('iOS 首次启动和旧版 MediaCodec 配置都回退到自动解码', () {
    expect(const PlayerSettings().hwDec.effective, HwDecMode.autoSafe);
    expect(HwDecMode.mediacodecCopy.effective, HwDecMode.autoSafe);
    expect(HwDecMode.software.effective, HwDecMode.software);
    expect(HwDecMode.available, [HwDecMode.autoSafe, HwDecMode.software]);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(HwDecMode.mediacodec.effective, HwDecMode.mediacodec);
    expect(HwDecMode.available, HwDecMode.values);
  });

  test('后台输出只在继续播放或启用画中画时开启', () {
    const settings = PlayerSettings();
    expect(settings.iosBackgroundPlayback, isFalse);
    expect(
      settings
          .copyWith(backgroundAction: BackgroundPlaybackAction.keepPlaying)
          .iosBackgroundPlayback,
      isTrue,
    );
    final pip = settings.copyWith(
      backgroundAction: BackgroundPlaybackAction.pictureInPicture,
    );
    expect(pip.iosBackgroundPlayback, isTrue);
    expect(
      pip.copyWith(pictureInPicture: false).iosBackgroundPlayback,
      isFalse,
    );
  });

  test('iOS 播放通道转发系统能力、播放元数据和退出清理', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'getBrightness' => 0.36,
        'getBattery' => {'level': 88, 'charging': true},
        'listFontFamilies' => [' PingFang SC ', ''],
        'openPlayback' || 'isPipSupported' || 'enterPip' || 'pipActive' => true,
        _ => null,
      };
    });
    expect(await SystemChannel.openPlayback((_) async {}), isTrue);
    expect(await SystemChannel.brightness(), 0.36);
    await SystemChannel.setBrightness(0.71);
    expect(calls.last.arguments['value'], 0.71);
    await SystemChannel.setBrightness(null);
    expect(calls.last.arguments['value'], -1);
    expect(await SystemChannel.battery(), (level: 88, charging: true));
    expect(await SystemChannel.fontFamilies(), ['PingFang SC']);
    expect(await SystemChannel.isPipSupported(), isTrue);
    await SystemChannel.setPipArmed(true);
    expect(calls.last.arguments['armed'], isTrue);
    expect(await SystemChannel.enterPip(), isTrue);
    expect(await SystemChannel.pipActive(), isTrue);
    await SystemChannel.updatePlayback(
      title: '第 1 集',
      playing: true,
      position: const Duration(milliseconds: 1520),
      duration: const Duration(minutes: 24),
      rate: 1.25,
    );
    expect(calls.last.arguments, {
      'title': '第 1 集',
      'playing': true,
      'position': 1.52,
      'duration': 1440.0,
      'rate': 1.25,
    });
    await SystemChannel.closePlayback();
    expect(calls.last.method, 'closePlayback');
  });

  test('系统能力不可用时不阻断播放', () async {
    expect(await SystemChannel.brightness(), isNull);
    expect(await SystemChannel.battery(), isNull);
    expect(await SystemChannel.fontFamilies(), isEmpty);
    expect(await SystemChannel.enterPip(), isFalse);
    expect(await SystemChannel.openPlayback((_) async {}), isFalse);
    await SystemChannel.closePlayback();
  });

  test('容器路径变化后加载旧索引，再保存只写文件名', () {
    const old = '/old/serverA/26';
    final episode = <String, dynamic>{
      'videoPath': '$old/v1.mp4',
      'danmakuPath': '$old/v1.xml',
      'subtitlePaths': ['$old/v1_cn.ass', '$old/v1_en.srt'],
    };
    final anime = <String, dynamic>{
      'animeId': 26,
      'episodes': [episode],
      'coverUrl': '$old/cover.jpg',
    };
    mapIosCachePaths(anime, '/new/serverA', reading: true);
    expect(anime['coverUrl'], '/new/serverA/26/cover.jpg');
    expect(episode['videoPath'], '/new/serverA/26/v1.mp4');
    expect(episode['danmakuPath'], '/new/serverA/26/v1.xml');
    mapIosCachePaths(anime, '/new/serverA', reading: false);
    expect(anime['coverUrl'], 'cover.jpg');
    expect(episode['videoPath'], 'v1.mp4');
    expect(episode['subtitlePaths'], ['v1_cn.ass', 'v1_en.srt']);
    mapIosCachePaths(anime, '/next/serverA', reading: true);
    expect(episode['subtitlePaths'], [
      '/next/serverA/26/v1_cn.ass',
      '/next/serverA/26/v1_en.srt',
    ]);
  });

  test('不跨服务器读取旧文件，不重写网络封面', () {
    final episode = <String, dynamic>{
      'videoPath': '/old/serverB/26/v1.mp4',
      'danmakuPath': '/old/serverA/99/v1.xml',
      'subtitlePaths': ['../secret.txt', '/old/serverB/26/v1_cn.ass'],
    };
    final anime = <String, dynamic>{
      'animeId': 26,
      'episodes': [episode],
      'coverUrl': '/api/images/cover',
    };
    mapIosCachePaths(anime, '/new/serverA', reading: true);
    expect(anime['coverUrl'], '/api/images/cover');
    expect(episode['videoPath'], isNull);
    expect(episode['danmakuPath'], isNull);
    expect(episode['subtitlePaths'], isEmpty);
  });

  for (final style in UiStyle.values) {
    for (final brightness in Brightness.values) {
      testWidgets('iOS 竖屏、横屏与平板设置面板 ${style.label} ${brightness.name}', (
        tester,
      ) async {
        final draft = ValueNotifier(const PlayerSettings());
        addTearDown(draft.dispose);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.devicePixelRatio = 1;
        final entries = buildPlayerSettingsEntries(
          draft: draft,
          onChanged: null,
        );
        final theme = buildTheme(
          brightness: brightness,
          accent: AccentPreset.ocean,
          uiStyle: style,
        );
        for (final size in [
          const Size(320, 640),
          const Size(812, 375),
          const Size(1024, 768),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Builder(
                  builder: entries
                      .firstWhere((e) => e.title == '控制栏与杂项')
                      .builder,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('播放中返回桌面行为'), findsOneWidget);
          expect(find.text('播放器页面强制使用高刷新率'), findsNothing);
          expect(tester.takeException(), isNull);
        }
        await tester.tap(find.text('播放中返回桌面行为'));
        await tester.pumpAndSettle();
        expect(find.text('不处理'), findsNothing);
        await tester.tap(find.text('进入画中画'));
        await tester.pumpAndSettle();
        expect(draft.value.iosBackgroundPlayback, isTrue);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets('iPhone 解码面板只展示可用选项', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showDecoderPanel(context, current: HwDecMode.autoSafe),
            child: const Text('解码'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('解码'));
    await tester.pumpAndSettle();
    expect(find.text('MediaCodec 直通'), findsNothing);
    expect(find.text('自动（安全）'), findsOneWidget);
    expect(find.text('软件解码'), findsOneWidget);
    await tester.tap(find.text('软件解码'));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });
}
