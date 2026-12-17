import 'dart:convert';

import 'package:anilink_player_demo/data/player_settings.dart';
import 'package:anilink_player_demo/player/playback_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayerSettings 默认值与 Yamby 对齐', () {
    test('快进/快退默认秒数分别为 20 / 10（同 Yamby）', () {
      const settings = PlayerSettings();
      expect(settings.seekForwardSeconds, 20);
      expect(settings.seekBackwardSeconds, 10);
    });

    test('缓存默认 200MB / 120s（同 Yamby）', () {
      const settings = PlayerSettings();
      expect(settings.cacheSizeMb, 200);
      expect(settings.cacheTimeSeconds, 120);
    });

    test('「下一集」提前 30 秒显示（同 Yamby）', () {
      expect(const PlayerSettings().showNextEpisodeSeconds, 30);
    });

    test('长按倍率默认 3.0x（本项目沿用 Animeko 的取值）', () {
      expect(const PlayerSettings().longPressSpeed, 3.0);
    });
  });

  group('PlayerSettings 序列化', () {
    test('JSON 往返保留全部字段', () {
      const original = PlayerSettings(
        doubleTapLeft: DoubleTapAction.seekBackward,
        doubleTapCenter: DoubleTapAction.playPause,
        doubleTapRight: DoubleTapAction.seekForward,
        longPressFastForward: false,
        longPressSpeed: 2.5,
        seekBackwardSeconds: 15,
        seekForwardSeconds: 25,
        cacheSizeMb: 512,
        cacheTimeSeconds: 300,
        subtitleFontScale: 1.4,
        subtitleFontFamily: 'Noto Sans CJK SC',
        multiVersionStrategy: MultiVersionStrategy.filesize,
        hwDec: HwDecMode.software,
        deband: DebandMode.on,
        useYuv420: true,
        videoScale: VideoScaleMode.lanczos,
        videoDownscale: VideoScaleMode.bicubic,
      );

      final restored = PlayerSettings.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(restored.doubleTapLeft, DoubleTapAction.seekBackward);
      expect(restored.doubleTapCenter, DoubleTapAction.playPause);
      expect(restored.doubleTapRight, DoubleTapAction.seekForward);
      expect(restored.longPressFastForward, isFalse);
      expect(restored.longPressSpeed, 2.5);
      expect(restored.seekBackwardSeconds, 15);
      expect(restored.seekForwardSeconds, 25);
      expect(restored.cacheSizeMb, 512);
      expect(restored.cacheTimeSeconds, 300);
      expect(restored.subtitleFontScale, 1.4);
      expect(restored.subtitleFontFamily, 'Noto Sans CJK SC');
      expect(restored.multiVersionStrategy, MultiVersionStrategy.filesize);
      expect(restored.hwDec, HwDecMode.software);
      expect(restored.deband, DebandMode.on);
      expect(restored.useYuv420, isTrue);
      expect(restored.videoScale, VideoScaleMode.lanczos);
      expect(restored.videoDownscale, VideoScaleMode.bicubic);
    });

    test('未知枚举名回落到默认值而不是抛异常', () {
      // 旧版本写下的配置在新版本里可能含有已删除的枚举值，
      // 直接崩掉会让用户升级后无法启动。
      final restored = PlayerSettings.fromJson({
        'hwDec': 'some_removed_mode',
        'deband': 'unknown',
        'videoScale': 'nope',
      });

      expect(restored.hwDec, HwDecMode.mediacodec);
      expect(restored.deband, DebandMode.off);
      expect(restored.videoScale, VideoScaleMode.bicubic);
    });

    test('空 JSON 得到默认配置', () {
      final restored = PlayerSettings.fromJson(const {});
      expect(restored.seekForwardSeconds, 20);
      expect(restored.cacheSizeMb, 200);
    });
  });

  group('双击区域', () {
    test('三区边界：0.33 / 0.67 为分界', () {
      const settings = PlayerSettings(
        doubleTapLeft: DoubleTapAction.seekBackward,
        doubleTapCenter: DoubleTapAction.none,
        doubleTapRight: DoubleTapAction.seekForward,
      );

      expect(settings.doubleTapAt(0.32), DoubleTapAction.seekBackward);
      expect(settings.doubleTapAt(0.34), DoubleTapAction.none);
      expect(settings.doubleTapAt(0.66), DoubleTapAction.none);
      expect(settings.doubleTapAt(0.68), DoubleTapAction.seekForward);
    });
  });
}
