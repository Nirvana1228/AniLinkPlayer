import 'dart:ui' show Color;

import '../player/playback_controller.dart';

/// 播放器可配置项。
///
/// 分组与字段**逐项对齐 参考播放器 的三页设置**
/// （设置 › 交互和界面 / 播放器 / MPV 播放器），能落到本项目的都实现了，
/// 逐项对应关系见 README 的「与 参考播放器 的配置项对照表」。
///
/// 保留但未生效的项在注释里显式标注「无对应/未接入」，
/// 不做「存了但没作用」的假开关。

/// 双击不同区域的行为。
///
/// 参考播放器 允许左/中/右三区各自配置。本项目默认三区都是暂停，
/// 因为「双击任意位置暂停」在单手操作时命中率最高（继承上一版约定）。
enum DoubleTapAction {
  playPause('暂停/继续'),
  seekForward('快进'),
  seekBackward('快退'),
  none('无操作');

  const DoubleTapAction(this.label);

  final String label;
}

/// 播放中从播放器返回桌面/切后台的行为。
enum BackgroundPlaybackAction {
  pause('暂停视频'),
  keepPlaying('继续播放'),
  none('不处理'),

  /// 返回桌面时进小窗，需要打开「小窗模式支持」。
  ///
  /// 之前只有前三项，而「小窗模式支持」只是一个孤立的开关——没有任何
  /// 行为挂在它上面，用户开启了也永远不会出现小窗。把「进小窗」做成
  /// 后台行为的一个选项之后，两者才构成一条完整的链路：
  /// 这里选「画中画」+ 小窗开 → 离开 App 时自动进小窗。
  pictureInPicture('进入画中画');

  const BackgroundPlaybackAction(this.label);

  final String label;
}

/// 多版本自动选择策略（参考播放器「多版本自动选择」）。
///
/// 本项目媒体库里同一集可能有多条不同码率的记录，
/// 选策略决定默认播哪条。
enum MultiVersionStrategy {
  bitrate('比特率'),
  filesize('文件大小'),
  name('版本名称');

  const MultiVersionStrategy(this.label);

  final String label;
}

/// 视频缩放算法（mpv `scale`，参考播放器「视频缩放」）。
enum VideoScaleMode {
  bilinear('bilinear（最快）', 'bilinear'),
  bicubic('bicubic（默认）', 'bicubic'),
  lanczos('lanczos（锐利）', 'lanczos'),
  ewaLanczos('ewa_lanczos（最高质量）', 'ewa_lanczos');

  const VideoScaleMode(this.label, this.mpvValue);

  final String label;
  final String mpvValue;
}

/// 色带消除（mpv `deband`，参考播放器「Enable deband」）。
///
/// 动画里大面积渐变（天空、光束）最容易出色带，开这个收益明显，
/// 但对 GPU 有一定开销，故默认关闭。
enum DebandMode {
  off('关闭', false),
  on('开启', true);

  const DebandMode(this.label, this.enabled);

  final String label;
  final bool enabled;
}

/// 播放器全部可配置项。
class PlayerSettings {
  const PlayerSettings({
    // ---- 交互与界面（参考播放器「交互和界面」）----
    this.doubleTapLeft = DoubleTapAction.playPause,
    this.doubleTapCenter = DoubleTapAction.playPause,
    this.doubleTapRight = DoubleTapAction.playPause,
    this.longPressFastForward = true,
    this.longPressSpeed = 3.0,
    this.longPressSwipeToAdjustSpeed = true,
    this.leftSwipeBrightness = true,
    // 右侧纵向调音量默认开：这是几乎所有播放器的默认手势，
    // 默认关会让用户以为「手势坏了」（而且开关藏在屏幕设置里不好找）。
    this.rightSwipeVolume = true,
    this.gesturesRevision = currentGesturesRevision,
    this.horizontalSwipeSeek = true,
    this.seekBackwardSeconds = 10,
    this.seekForwardSeconds = 20,
    this.showSystemTime = false,
    this.showBufferSpeed = false,
    this.showBattery = false,
    this.backgroundAction = BackgroundPlaybackAction.pause,

    // ---- 播放器（参考播放器「播放器」）----
    this.defaultLandscape = true,
    this.forceHighRefreshRate = false,
    this.audioSoftwareDecode = false,
    this.pictureInPicture = true,
    this.rememberBrightness = true,
    this.showChapterButton = true,
    this.showSkipIntroButton = true,
    this.autoSkipIntro = false,
    this.clientSkipIntroSeconds = 0,
    this.showNextEpisodeSeconds = 30,
    this.volumeGain = 0,
    this.cacheSizeMb = 200,
    this.cacheTimeSeconds = 120,
    this.subtitleColor = const Color(0xFFFFFFFF),
    this.multiVersionStrategy = MultiVersionStrategy.bitrate,
    this.multiVersionPreferredNames = '',

    // ---- MPV / 解码渲染（参考播放器「MPV 播放器」）----
    this.forceStereoAudio = false,
    this.hwDec = HwDecMode.mediacodec,
    this.subtitleBorderSize = 1.0,
    this.subtitleShadowOffset = 1.0,
    this.gpuNextRendering = false,
    this.forceAssInBlackBars = false,
    this.stretchPgsSubtitle = false,
    this.deband = DebandMode.off,
    this.useYuv420 = false,
    this.videoScale = VideoScaleMode.bicubic,
    this.videoDownscale = VideoScaleMode.bilinear,

    // ---- 本项目扩展：画面与字幕 ----
    this.videoFit = VideoFit.contain,
    this.useLibass = true,
    this.subtitleFontScale = 1.0,
    this.subtitleFontFamily = '',
    this.subtitleMarginV = 24,
    this.subtitleMarginH = 24,
  });

  // ---- 交互与界面 ----
  final DoubleTapAction doubleTapLeft;
  final DoubleTapAction doubleTapCenter;
  final DoubleTapAction doubleTapRight;
  final bool longPressFastForward;

  /// 长按倍率。参考播放器 默认 2.5，本项目沿用 3.0（更贴近「想快速过掉」的场景）。
  final double longPressSpeed;

  /// 手势配置的 schema 版本。
  ///
  /// 用途是**一次性迁移**：`rightSwipeVolume` 曾经默认 `false`，而对应的
  /// 纵向手势在代码里根本没接（`GestureDetector` 上只有 onHorizontalDrag*），
  /// 所以老用户设置里那个 `false` 不可能是「我主动关掉了它」——那是默认值
  /// 泄漏。升到 v1 时把它打开一次；之后用户在 UI 里关掉会被正常记住。
  final int gesturesRevision;

  /// 纵向音量手势迁移完成的版本号。
  static const int currentGesturesRevision = 1;

  /// 长按并上下滑动调速（参考播放器 的「长按调速」增强）。
  final bool longPressSwipeToAdjustSpeed;
  final bool leftSwipeBrightness;
  final bool rightSwipeVolume;
  final bool horizontalSwipeSeek;

  /// 快退秒数（参考播放器 默认 10）。
  final int seekBackwardSeconds;

  /// 快进秒数（参考播放器 默认 20）。
  final int seekForwardSeconds;

  final bool showSystemTime;
  final bool showBufferSpeed;
  final bool showBattery;
  final BackgroundPlaybackAction backgroundAction;

  bool get iosBackgroundPlayback =>
      backgroundAction == BackgroundPlaybackAction.keepPlaying ||
      (pictureInPicture &&
          backgroundAction == BackgroundPlaybackAction.pictureInPicture);

  // ---- 播放器 ----
  final bool defaultLandscape;
  final bool forceHighRefreshRate;

  /// 音频优先软解（参考播放器：对 ExoPlayer 有效，禁用则优先硬解）。
  ///
  /// 本项目用 libmpv，对应 `ad-software`（音频软解）。
  final bool audioSoftwareDecode;

  final bool pictureInPicture;
  final bool rememberBrightness;
  final bool showChapterButton;
  final bool showSkipIntroButton;
  final bool autoSkipIntro;

  /// 客户端侧跳过片头的时长（秒）。0 表示禁用。
  final int clientSkipIntroSeconds;

  /// 距离结束多少秒时显示「下一集」；0 表示禁用。
  final int showNextEpisodeSeconds;

  /// 音量增益（dB）。0 表示禁用，正值可能削波失真。
  final int volumeGain;

  /// 缓存上限（MB）与时长（秒），任一到达即停止继续缓存。
  final int cacheSizeMb;
  final int cacheTimeSeconds;

  final Color subtitleColor;

  final MultiVersionStrategy multiVersionStrategy;

  /// 逗号分隔的版本名偏好，如 `1080p,FLUX`。
  final String multiVersionPreferredNames;

  // ---- MPV / 解码渲染 ----
  final bool forceStereoAudio;

  /// 解码方式。
  ///
  /// 注意这里有一份**重复**的 hwDec：`AppSettings` 里也有一个，
  /// 供播放设置面板使用。保留两处是为了迁移期兼容（旧版本读的是
  /// AppSettings.hwDec），最终以本字段为准。
  final HwDecMode hwDec;

  final double subtitleBorderSize;
  final double subtitleShadowOffset;
  final bool gpuNextRendering;
  final bool forceAssInBlackBars;
  final bool stretchPgsSubtitle;
  final DebandMode deband;
  final bool useYuv420;
  final VideoScaleMode videoScale;
  final VideoScaleMode videoDownscale;

  // ---- 本项目扩展 ----
  /// 画面缩放方式（适应/裁剪铺满/拉伸）。
  final VideoFit videoFit;

  /// 是否用 libass 渲染字幕。
  ///
  /// ASS 是**排版脚本**而不仅是文本：它自带字体、字号、位置、描边、
  /// 旋转、卡拉 OK 特效、绘图指令。用 Flutter 侧纯文本渲染只能显示
  /// 文字内容，样式与位置全丢，和网页端差得远。
  /// 打开后交给 libass（mpv 内置），网页端看到什么样这里就是什么样。
  final bool useLibass;

  /// libass 字幕字号倍率（mpv `sub-font-size` 的相对缩放）。
  ///
  /// **这是全 App 唯一的字幕字号来源**。旧版另有一个 `subtitleFontSize`
  /// （高级设置页的 6~24 滑块），它从未被写进 mpv——于是「高级设置里
  /// 调字号没反应，抽屉里调才有效」两头不一致。现在统一到本字段，
  /// 抽屉与高级设置改的是同一个值。
  final double subtitleFontScale;

  /// 字幕字体族名（mpv `sub-font`）。空串 = 用系统默认 CJK 字体。
  ///
  /// 值必须是 fontconfig 认得的**字体族名**（如 `Noto Sans CJK SC`），
  /// 不是文件名。候选列表由 `PlaybackController.availableSubtitleFonts()`
  /// 从 mpv 的 `sub-fonts` 属性读出来，用户从下拉里选。
  final String subtitleFontFamily;

  /// 字幕距底部边距（mpv `sub-margin-y` 的像素值）。
  final double subtitleMarginV;

  /// 字幕距左右边距。
  final double subtitleMarginH;

  /// 按区域取双击行为。
  DoubleTapAction doubleTapAt(double xFraction) {
    if (xFraction < 0.33) return doubleTapLeft;
    if (xFraction > 0.67) return doubleTapRight;
    return doubleTapCenter;
  }

  PlayerSettings copyWith({
    DoubleTapAction? doubleTapLeft,
    DoubleTapAction? doubleTapCenter,
    DoubleTapAction? doubleTapRight,
    bool? longPressFastForward,
    double? longPressSpeed,
    bool? longPressSwipeToAdjustSpeed,
    bool? leftSwipeBrightness,
    bool? rightSwipeVolume,
    int? gesturesRevision,
    bool? horizontalSwipeSeek,
    int? seekBackwardSeconds,
    int? seekForwardSeconds,
    bool? showSystemTime,
    bool? showBufferSpeed,
    bool? showBattery,
    BackgroundPlaybackAction? backgroundAction,
    bool? defaultLandscape,
    bool? forceHighRefreshRate,
    bool? audioSoftwareDecode,
    bool? pictureInPicture,
    bool? rememberBrightness,
    bool? showChapterButton,
    bool? showSkipIntroButton,
    bool? autoSkipIntro,
    int? clientSkipIntroSeconds,
    int? showNextEpisodeSeconds,
    int? volumeGain,
    int? cacheSizeMb,
    int? cacheTimeSeconds,
    Color? subtitleColor,
    MultiVersionStrategy? multiVersionStrategy,
    String? multiVersionPreferredNames,
    bool? forceStereoAudio,
    HwDecMode? hwDec,
    double? subtitleBorderSize,
    double? subtitleShadowOffset,
    bool? gpuNextRendering,
    bool? forceAssInBlackBars,
    bool? stretchPgsSubtitle,
    DebandMode? deband,
    bool? useYuv420,
    VideoScaleMode? videoScale,
    VideoScaleMode? videoDownscale,
    VideoFit? videoFit,
    bool? useLibass,
    double? subtitleFontScale,
    String? subtitleFontFamily,
    double? subtitleMarginV,
    double? subtitleMarginH,
  }) {
    return PlayerSettings(
      doubleTapLeft: doubleTapLeft ?? this.doubleTapLeft,
      doubleTapCenter: doubleTapCenter ?? this.doubleTapCenter,
      doubleTapRight: doubleTapRight ?? this.doubleTapRight,
      longPressFastForward: longPressFastForward ?? this.longPressFastForward,
      longPressSpeed: longPressSpeed ?? this.longPressSpeed,
      longPressSwipeToAdjustSpeed:
          longPressSwipeToAdjustSpeed ?? this.longPressSwipeToAdjustSpeed,
      leftSwipeBrightness: leftSwipeBrightness ?? this.leftSwipeBrightness,
      rightSwipeVolume: rightSwipeVolume ?? this.rightSwipeVolume,
      gesturesRevision: gesturesRevision ?? this.gesturesRevision,
      horizontalSwipeSeek: horizontalSwipeSeek ?? this.horizontalSwipeSeek,
      seekBackwardSeconds: seekBackwardSeconds ?? this.seekBackwardSeconds,
      seekForwardSeconds: seekForwardSeconds ?? this.seekForwardSeconds,
      showSystemTime: showSystemTime ?? this.showSystemTime,
      showBufferSpeed: showBufferSpeed ?? this.showBufferSpeed,
      showBattery: showBattery ?? this.showBattery,
      backgroundAction: backgroundAction ?? this.backgroundAction,
      defaultLandscape: defaultLandscape ?? this.defaultLandscape,
      forceHighRefreshRate: forceHighRefreshRate ?? this.forceHighRefreshRate,
      audioSoftwareDecode: audioSoftwareDecode ?? this.audioSoftwareDecode,
      pictureInPicture: pictureInPicture ?? this.pictureInPicture,
      rememberBrightness: rememberBrightness ?? this.rememberBrightness,
      showChapterButton: showChapterButton ?? this.showChapterButton,
      showSkipIntroButton: showSkipIntroButton ?? this.showSkipIntroButton,
      autoSkipIntro: autoSkipIntro ?? this.autoSkipIntro,
      clientSkipIntroSeconds:
          clientSkipIntroSeconds ?? this.clientSkipIntroSeconds,
      showNextEpisodeSeconds:
          showNextEpisodeSeconds ?? this.showNextEpisodeSeconds,
      volumeGain: volumeGain ?? this.volumeGain,
      cacheSizeMb: cacheSizeMb ?? this.cacheSizeMb,
      cacheTimeSeconds: cacheTimeSeconds ?? this.cacheTimeSeconds,
      subtitleColor: subtitleColor ?? this.subtitleColor,
      multiVersionStrategy: multiVersionStrategy ?? this.multiVersionStrategy,
      multiVersionPreferredNames:
          multiVersionPreferredNames ?? this.multiVersionPreferredNames,
      forceStereoAudio: forceStereoAudio ?? this.forceStereoAudio,
      hwDec: hwDec ?? this.hwDec,
      subtitleBorderSize: subtitleBorderSize ?? this.subtitleBorderSize,
      subtitleShadowOffset: subtitleShadowOffset ?? this.subtitleShadowOffset,
      gpuNextRendering: gpuNextRendering ?? this.gpuNextRendering,
      forceAssInBlackBars: forceAssInBlackBars ?? this.forceAssInBlackBars,
      stretchPgsSubtitle: stretchPgsSubtitle ?? this.stretchPgsSubtitle,
      deband: deband ?? this.deband,
      useYuv420: useYuv420 ?? this.useYuv420,
      videoScale: videoScale ?? this.videoScale,
      videoDownscale: videoDownscale ?? this.videoDownscale,
      videoFit: videoFit ?? this.videoFit,
      useLibass: useLibass ?? this.useLibass,
      subtitleFontScale: subtitleFontScale ?? this.subtitleFontScale,
      subtitleFontFamily: subtitleFontFamily ?? this.subtitleFontFamily,
      subtitleMarginV: subtitleMarginV ?? this.subtitleMarginV,
      subtitleMarginH: subtitleMarginH ?? this.subtitleMarginH,
    );
  }

  Map<String, dynamic> toJson() => {
    'doubleTapLeft': doubleTapLeft.name,
    'doubleTapCenter': doubleTapCenter.name,
    'doubleTapRight': doubleTapRight.name,
    'longPressFastForward': longPressFastForward,
    'longPressSpeed': longPressSpeed,
    'longPressSwipeToAdjustSpeed': longPressSwipeToAdjustSpeed,
    'leftSwipeBrightness': leftSwipeBrightness,
    'rightSwipeVolume': rightSwipeVolume,
    'gesturesRevision': gesturesRevision,
    'horizontalSwipeSeek': horizontalSwipeSeek,
    'seekBackwardSeconds': seekBackwardSeconds,
    'seekForwardSeconds': seekForwardSeconds,
    'showSystemTime': showSystemTime,
    'showBufferSpeed': showBufferSpeed,
    'showBattery': showBattery,
    'backgroundAction': backgroundAction.name,
    'defaultLandscape': defaultLandscape,
    'forceHighRefreshRate': forceHighRefreshRate,
    'audioSoftwareDecode': audioSoftwareDecode,
    'pictureInPicture': pictureInPicture,
    'rememberBrightness': rememberBrightness,
    'showChapterButton': showChapterButton,
    'showSkipIntroButton': showSkipIntroButton,
    'autoSkipIntro': autoSkipIntro,
    'clientSkipIntroSeconds': clientSkipIntroSeconds,
    'showNextEpisodeSeconds': showNextEpisodeSeconds,
    'volumeGain': volumeGain,
    'cacheSizeMb': cacheSizeMb,
    'cacheTimeSeconds': cacheTimeSeconds,
    'subtitleColor': subtitleColor.toARGB32(),
    'multiVersionStrategy': multiVersionStrategy.name,
    'multiVersionPreferredNames': multiVersionPreferredNames,
    'forceStereoAudio': forceStereoAudio,
    'hwDec': hwDec.name,
    'subtitleBorderSize': subtitleBorderSize,
    'subtitleShadowOffset': subtitleShadowOffset,
    'gpuNextRendering': gpuNextRendering,
    'forceAssInBlackBars': forceAssInBlackBars,
    'stretchPgsSubtitle': stretchPgsSubtitle,
    'deband': deband.name,
    'useYuv420': useYuv420,
    'videoScale': videoScale.name,
    'videoDownscale': videoDownscale.name,
    'videoFit': videoFit.name,
    'useLibass': useLibass,
    'subtitleFontScale': subtitleFontScale,
    'subtitleFontFamily': subtitleFontFamily,
    'subtitleMarginV': subtitleMarginV,
    'subtitleMarginH': subtitleMarginH,
  };

  /// 右侧纵向调音量的迁移规则。
  ///
  /// 历史：这个开关默认 `false`，而对应的纵向手势**从未被实现**
  /// （`PlayerGestureLayer` 只注册了 onHorizontalDrag*）。也就是说老用户
  /// 存下来的 `false` 不是「我主动关掉了音量手势」，而是默认值泄漏——
  /// 他们甚至没有机会验证它好不好用。
  ///
  /// 所以在手势版本升到 v1 时统一打开一次；此后用户在新 UI 里关掉
  /// 会写入 `gesturesRevision = v1`，不再被覆盖。
  static bool _migrateRightSwipeVolume(
    Map<String, dynamic> json,
    PlayerSettings fallback,
  ) {
    final revision = (json['gesturesRevision'] as num?)?.toInt() ?? 0;
    if (revision >= currentGesturesRevision) {
      return json['rightSwipeVolume'] as bool? ?? fallback.rightSwipeVolume;
    }
    return true;
  }

  static PlayerSettings fromJson(Map<String, dynamic> json) {
    const fallback = PlayerSettings();
    T enumOr<T extends Enum>(List<T> values, String? name, T or) {
      for (final value in values) {
        if (value.name == name) return value;
      }
      return or;
    }

    return PlayerSettings(
      doubleTapLeft: enumOr(
        DoubleTapAction.values,
        json['doubleTapLeft']?.toString(),
        fallback.doubleTapLeft,
      ),
      doubleTapCenter: enumOr(
        DoubleTapAction.values,
        json['doubleTapCenter']?.toString(),
        fallback.doubleTapCenter,
      ),
      doubleTapRight: enumOr(
        DoubleTapAction.values,
        json['doubleTapRight']?.toString(),
        fallback.doubleTapRight,
      ),
      longPressFastForward:
          json['longPressFastForward'] as bool? ??
          fallback.longPressFastForward,
      longPressSpeed:
          (json['longPressSpeed'] as num?)?.toDouble() ??
          fallback.longPressSpeed,
      longPressSwipeToAdjustSpeed:
          json['longPressSwipeToAdjustSpeed'] as bool? ??
          fallback.longPressSwipeToAdjustSpeed,
      leftSwipeBrightness:
          json['leftSwipeBrightness'] as bool? ?? fallback.leftSwipeBrightness,
      rightSwipeVolume: _migrateRightSwipeVolume(json, fallback),
      gesturesRevision: currentGesturesRevision,
      horizontalSwipeSeek:
          json['horizontalSwipeSeek'] as bool? ?? fallback.horizontalSwipeSeek,
      seekBackwardSeconds:
          (json['seekBackwardSeconds'] as num?)?.toInt() ??
          fallback.seekBackwardSeconds,
      seekForwardSeconds:
          (json['seekForwardSeconds'] as num?)?.toInt() ??
          fallback.seekForwardSeconds,
      showSystemTime:
          json['showSystemTime'] as bool? ?? fallback.showSystemTime,
      showBufferSpeed:
          json['showBufferSpeed'] as bool? ?? fallback.showBufferSpeed,
      showBattery: json['showBattery'] as bool? ?? fallback.showBattery,
      backgroundAction: enumOr(
        BackgroundPlaybackAction.values,
        json['backgroundAction']?.toString(),
        fallback.backgroundAction,
      ),
      defaultLandscape:
          json['defaultLandscape'] as bool? ?? fallback.defaultLandscape,
      forceHighRefreshRate:
          json['forceHighRefreshRate'] as bool? ??
          fallback.forceHighRefreshRate,
      audioSoftwareDecode:
          json['audioSoftwareDecode'] as bool? ?? fallback.audioSoftwareDecode,
      pictureInPicture:
          json['pictureInPicture'] as bool? ?? fallback.pictureInPicture,
      rememberBrightness:
          json['rememberBrightness'] as bool? ?? fallback.rememberBrightness,
      showChapterButton:
          json['showChapterButton'] as bool? ?? fallback.showChapterButton,
      showSkipIntroButton:
          json['showSkipIntroButton'] as bool? ?? fallback.showSkipIntroButton,
      autoSkipIntro: json['autoSkipIntro'] as bool? ?? fallback.autoSkipIntro,
      clientSkipIntroSeconds:
          (json['clientSkipIntroSeconds'] as num?)?.toInt() ??
          fallback.clientSkipIntroSeconds,
      showNextEpisodeSeconds:
          (json['showNextEpisodeSeconds'] as num?)?.toInt() ??
          fallback.showNextEpisodeSeconds,
      volumeGain: (json['volumeGain'] as num?)?.toInt() ?? fallback.volumeGain,
      cacheSizeMb:
          (json['cacheSizeMb'] as num?)?.toInt() ?? fallback.cacheSizeMb,
      cacheTimeSeconds:
          (json['cacheTimeSeconds'] as num?)?.toInt() ??
          fallback.cacheTimeSeconds,
      subtitleColor: json['subtitleColor'] is num
          ? Color((json['subtitleColor'] as num).toInt())
          : fallback.subtitleColor,
      multiVersionStrategy: enumOr(
        MultiVersionStrategy.values,
        json['multiVersionStrategy']?.toString(),
        fallback.multiVersionStrategy,
      ),
      multiVersionPreferredNames:
          json['multiVersionPreferredNames']?.toString() ??
          fallback.multiVersionPreferredNames,
      forceStereoAudio:
          json['forceStereoAudio'] as bool? ?? fallback.forceStereoAudio,
      hwDec: enumOr(
        HwDecMode.values,
        json['hwDec']?.toString(),
        fallback.hwDec,
      ),
      subtitleBorderSize:
          (json['subtitleBorderSize'] as num?)?.toDouble() ??
          fallback.subtitleBorderSize,
      subtitleShadowOffset:
          (json['subtitleShadowOffset'] as num?)?.toDouble() ??
          fallback.subtitleShadowOffset,
      gpuNextRendering:
          json['gpuNextRendering'] as bool? ?? fallback.gpuNextRendering,
      forceAssInBlackBars:
          json['forceAssInBlackBars'] as bool? ?? fallback.forceAssInBlackBars,
      stretchPgsSubtitle:
          json['stretchPgsSubtitle'] as bool? ?? fallback.stretchPgsSubtitle,
      deband: enumOr(
        DebandMode.values,
        json['deband']?.toString(),
        fallback.deband,
      ),
      useYuv420: json['useYuv420'] as bool? ?? fallback.useYuv420,
      videoScale: enumOr(
        VideoScaleMode.values,
        json['videoScale']?.toString(),
        fallback.videoScale,
      ),
      videoDownscale: enumOr(
        VideoScaleMode.values,
        json['videoDownscale']?.toString(),
        fallback.videoDownscale,
      ),
      videoFit: enumOr(
        VideoFit.values,
        json['videoFit']?.toString(),
        fallback.videoFit,
      ),
      useLibass: json['useLibass'] as bool? ?? fallback.useLibass,
      subtitleFontScale:
          (json['subtitleFontScale'] as num?)?.toDouble() ??
          fallback.subtitleFontScale,
      subtitleFontFamily:
          (json['subtitleFontFamily'] as String?) ??
          fallback.subtitleFontFamily,
      subtitleMarginV:
          (json['subtitleMarginV'] as num?)?.toDouble() ??
          fallback.subtitleMarginV,
      subtitleMarginH:
          (json['subtitleMarginH'] as num?)?.toDouble() ??
          fallback.subtitleMarginH,
    );
  }
}
