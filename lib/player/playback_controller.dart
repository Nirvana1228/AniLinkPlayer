import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show BoxFit;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../data/player_settings.dart';
import '../data/system_channel.dart';
import '../utils/diag_log.dart';
import 'playback_stats.dart';
import 'subtitle_font_bootstrap.dart';

/// 硬件解码策略。
///
/// 取值来自 mpv 的 `hwdec` 选项。除 `no`（纯软解）外都是硬件解码的
/// 不同实现路径，差别在「解码帧怎么交给 GPU」：
/// * `mediacodec`      → 零拷贝直通，功耗最低，但个别编码会有绿屏；
/// * `mediacodec-copy` → 拷一次到系统内存，兼容性好一些；
/// * `auto-safe`       → 让 mpv 在已知安全的组合里自己挑。
enum HwDecMode {
  /// MediaCodec 直通（零拷贝），功耗与内存占用最低。
  mediacodec('mediacodec', 'MediaCodec 直通'),

  /// MediaCodec + 系统内存拷贝，兼容性更好，个别机型上更稳定。
  mediacodecCopy('mediacodec-copy', 'MediaCodec 拷贝'),

  /// 由 mpv 自行选择安全组合。
  autoSafe('auto-safe', '自动（安全）'),

  /// 纯软解，用于对照排查花屏/兼容性问题。
  software('no', '软件解码');

  const HwDecMode(this.mpvValue, this.label);

  static List<HwDecMode> get available =>
      SystemChannel.isIOS ? const [autoSafe, software] : values;

  // 旧设置和首次启动都可能读到 Android 专用的 MediaCodec。
  HwDecMode get effective => available.contains(this) ? this : autoSafe;

  final String mpvValue;
  final String label;
}

/// 视频缩放策略（对应 `BoxFit`）。
enum VideoFit {
  contain('适应', BoxFit.contain),
  cover('裁剪铺满', BoxFit.cover),
  fill('拉伸', BoxFit.fill);

  const VideoFit(this.label, this.fit);

  final String label;
  final BoxFit fit;
}

/// 单个媒体文件的播放控制器。
///
/// 职责边界：
/// * 只负责「播放」这一件事（解码、轨道、统计、进度窗口），不涉及 UI 布局与弹幕绘制；
/// * 高频状态用 [ValueNotifier] 暴露，避免整页 `setState` 引起重建抖动；
/// * 所有订阅、定时器、原生实例都在 [release] 中成对释放，杜绝悬挂回调。
class PlaybackController {
  PlaybackController({required this.streamUrl, this.onError});

  /// 视频流地址（服务端支持 HTTP Range，可自由 seek）。
  ///
  /// 构造时可能还没拿到服务地址，因此允许在 [initialize] 之前用
  /// [replaceStreamUrl] 改写；一旦开始播放就不再接受变更。
  String streamUrl;

  final void Function(String message)? onError;

  late Player _player;
  late VideoController _videoController;

  /// 视频渲染控制器；在 [initialize] 完成前为 `null`。
  ///
  /// 用 [ValueNotifier] 而非直接字段暴露，是因为 [Video] 组件必须在
  /// 控制器就绪后才能构建，否则会触发 `LateInitializationError`。
  final ValueNotifier<VideoController?> videoControllerNotifier = ValueNotifier(
    null,
  );

  VideoController? get videoController => videoControllerNotifier.value;

  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> buffered = ValueNotifier(Duration.zero);
  final ValueNotifier<bool> playing = ValueNotifier(false);
  final ValueNotifier<bool> buffering = ValueNotifier(false);
  final ValueNotifier<bool> completed = ValueNotifier(false);
  final ValueNotifier<PlaybackStats> stats = ValueNotifier(
    const PlaybackStats(),
  );
  final ValueNotifier<List<String>> subtitleLines = ValueNotifier(const []);

  /// 视频画面宽高比（宽/高）。用于把弹幕层精确限制在画面内，
  /// 避免弹幕飞到上下黑边上（本例竖屏播放 16:9 内容时尤其明显）。
  final ValueNotifier<double?> videoAspect = ValueNotifier(null);

  final ValueNotifier<Tracks> tracks = ValueNotifier(
    const Tracks(video: [], audio: [], subtitle: []),
  );

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _statsTimer;
  bool _disposed = false;
  bool _ready = false;
  bool _playerCreated = false;
  Map<String, String> _httpHeaders = const {};

  /// 视频/字幕/下载请求共享的鉴权头；登录后由播放页更新。
  void setHttpHeaders(Map<String, String> headers) {
    _httpHeaders = Map<String, String>.unmodifiable(headers);
  }

  Map<String, String> _mediaHeaders({bool accept = true}) => {
    if (accept) 'Accept': '*/*',
    ..._httpHeaders,
  };

  HwDecMode _hwDec = HwDecMode.mediacodec;
  VideoFit _fit = VideoFit.contain;
  double _rate = 1.0;
  double _volume = 100;
  double _subtitleDelaySeconds = 0;
  PlayerSettings _settings = const PlayerSettings();

  HwDecMode get hwDec => _hwDec;
  VideoFit get fit => _fit;
  double get rate => _rate;
  double get volume => _volume;
  double get subtitleDelaySeconds => _subtitleDelaySeconds;
  PlayerSettings get settings => _settings;
  bool get isDisposed => _disposed;
  Player get rawPlayer => _player;

  /// 在 [initialize] 之前设置真实流地址。
  void replaceStreamUrl(String url) {
    if (_ready) return;
    streamUrl = url;
  }

  /// 切换到另一个媒体（换集），在同一 [Player] 实例上重新 open。
  ///
  /// 复用播放器而非常销毁重建，原因：
  /// * `VideoController` 的创建有数秒延迟（建 EGL surface + 纹理），
  ///   换集时重建会让用户看到一次黑屏；
  /// * 复用可保留解码器与渲染目标，切换更快、内存更稳。
  ///
  /// 播放状态（位置/缓冲/完成标记）会由 mpv 的流回调自动刷新，
  /// 这里主动清零是为了让 UI 立刻回到起点，而不是等待下一次回调。
  Future<void> openMedia(String url) async {
    if (_disposed || !_ready) return;
    streamUrl = url;
    position.value = Duration.zero;
    buffered.value = Duration.zero;
    completed.value = false;
    _subtitleDelaySeconds = 0;
    _clearResumeGuard();
    // 换集：mpv 轨道表会整体重建，旧的外挂轨道 id 全部失效。
    _resetExternalSubtitleTracks();
    await _player.open(Media(url, httpHeaders: _mediaHeaders()), play: true);
    if (!_disposed) await refreshStats();
  }

  /// 初始化播放器并开始加载。
  ///
  /// [startAt] 用于断点续播，在首帧后执行 seek，避免开播瞬间的跳转抖动。
  /// [playerSettings] 是 参考播放器 风格的播放器配置，决定缓冲、解码、
  /// 渲染与音频处理方式——这些**必须在建 Player 之前**传进去，
  /// 因为 mpv 的多数选项只在实例创建时生效，播放中改要么无效要么需重建。
  Future<void> initialize({
    Duration? startAt,
    bool autoPlay = true,
    PlayerSettings? playerSettings,
  }) async {
    if (_disposed) return;
    if (streamUrl.isEmpty) {
      onError?.call('视频地址为空');
      return;
    }

    final options = playerSettings ?? const PlayerSettings();
    _settings = options;
    _hwDec = options.hwDec.effective;
    _fit = options.videoFit;

    // 打开 libass 前先把字体环境准备好：Android 的系统字体对 fontconfig
    // 不可见，不准备就会「字幕一个字都不显示」——而且 mpv 不会报错，
    // 只表现为空白，排查成本很高。
    if (options.useLibass) {
      await SubtitleFontBootstrap.ensureFonts();
      if (_disposed) return;
    }

    _player = Player(
      configuration: PlayerConfiguration(
        // 缓存上限：同时限大小与时长，任一到达即停。
        bufferSize: (options.cacheSizeMb * 1024 * 1024).clamp(
          8 * 1024 * 1024,
          512 * 1024 * 1024,
        ),
        libass: options.useLibass,
        pitch: false,
        title: 'AniLink Player',
        logLevel: kDebugMode ? MPVLogLevel.v : MPVLogLevel.info,
      ),
    );
    _playerCreated = true;

    _videoController = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        hwdec: _hwDec.mpvValue,
        // iOS 在后台禁止 OpenGL ES。只为后台播放模式切换到 CPU 输出，
        // 解码仍可使用 VideoToolbox，画中画直接复用 BGRA 帧。
        enableHardwareAcceleration:
            !(SystemChannel.isIOS && options.iosBackgroundPlayback),
        scale: 1.0,
      ),
    );

    try {
      _bindStreams();
      await _applyPlayerOptions(options);

      await _player.open(
        Media(
          streamUrl,
          httpHeaders: _mediaHeaders(),
          start: (startAt != null && startAt > Duration.zero) ? startAt : null,
        ),
        play: autoPlay,
      );

      _ready = true;
      videoControllerNotifier.value = _videoController;
      if (startAt != null && startAt > Duration.zero) {
        _armResumeGuard(startAt);
      }
      _startStatsPolling();
    } on Object {
      await _teardownPlayer();
      rethrow;
    }
  }

  Future<void> _teardownPlayer() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    _subDiagTimer?.cancel();
    _subDiagTimer = null;
    for (final subscription in _subscriptions) {
      try {
        await subscription.cancel();
      } on Object {
        // ignore
      }
    }
    _subscriptions.clear();
    if (_playerCreated) {
      try {
        await _player.dispose();
      } on Object {
        // 原生层已释放等异常忽略。
      }
    }
    _playerCreated = false;
    _ready = false;
  }

  // ---------------------------------------------------------------------------
  // 断点续播位置守护
  // ---------------------------------------------------------------------------

  /// 起播目标位置。用于校验「mpv 是否把进度吞回去了」。
  Duration? _resumeTarget;
  DateTime? _resumeGuardDeadline;

  void _armResumeGuard(Duration target) {
    if (target <= Duration.zero) return;
    _resumeTarget = target;
    _resumeGuardDeadline = DateTime.now().add(const Duration(seconds: 12));
  }

  void _clearResumeGuard() {
    _resumeTarget = null;
    _resumeGuardDeadline = null;
  }

  /// 校验播放位置是否被意外复位到开头，是则补一次 seek。
  ///
  /// 触发点是那些**会让 mpv 内部重载**的操作：挂外挂字幕、后台回来重连。
  /// 正常播放不会调用它，所以不会和用户的手动拖动打架——手动 seek
  /// 会主动清掉守护（见 [seek]）。
  Future<void> _verifyResumePosition() async {
    final target = _resumeTarget;
    final deadline = _resumeGuardDeadline;
    if (target == null || deadline == null) return;
    if (DateTime.now().isAfter(deadline)) {
      _clearResumeGuard();
      return;
    }

    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (_disposed) return;
    // 等待期间用户可能手动 seek / 换集：必须重新读取守卫，不能使用旧捕获值。
    if (_resumeTarget != target || _resumeGuardDeadline != deadline) return;
    if (DateTime.now().isAfter(deadline)) {
      _clearResumeGuard();
      return;
    }

    if (position.value >= target - const Duration(seconds: 3)) {
      _clearResumeGuard();
      return;
    }
    await _player.seek(target);
  }

  /// 把 参考播放器 的配置项翻译成 mpv 属性。
  ///
  /// 逐项对应关系（左侧为 参考播放器 设置项，右侧为 mpv 属性）：
  /// * 音频优先使用软解 → `ad-software`
  /// * 强制输出立体声   → `audio-channels=stereo`
  /// * 音量增益         → `volume-max`
  /// * 缓存时间(秒)     → `cache-secs` / `demuxer-max-bytes`
  /// * 视频缩放         → `scale` / `dscale`
  /// * Enable deband    → `deband`
  /// * Use YUV420       → `vf=format=yuv420p`（个别编码黑屏的绕法）
  /// * 字幕字号/边距/描边 → `sub-font-size` / `sub-margin-y` / `sub-border-size`
  ///
  /// 单条失败不影响其余项：不同 mpv 构建支持的属性集合略有差异，
  /// 一个不认的属性不该让整个初始化挂掉。
  Future<void> _applyPlayerOptions(PlayerSettings options) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    Future<void> set(String name, String value) async {
      try {
        await platform.setProperty(name, value);
      } on Object {
        // 忽略单个不支持的属性。
      }
    }

    // 缓存时长：mpv 的 cache-secs 控制「前向缓冲最多保留多少秒」。
    await set('cache-secs', '${options.cacheTimeSeconds.clamp(10, 600)}');
    // 前向缓冲上限（字节）：与上面的秒数配合，两者先到先停。
    await set(
      'demuxer-max-bytes',
      '${(options.cacheSizeMb * 1024 * 1024).clamp(8 * 1024 * 1024, 512 * 1024 * 1024)}',
    );

    await set('ad-software', options.audioSoftwareDecode ? 'yes' : 'no');
    await set('audio-channels', options.forceStereoAudio ? 'stereo' : 'auto');

    await _applyVolumeGain(options, set);

    await set('scale', options.videoScale.mpvValue);
    await set('dscale', options.videoDownscale.mpvValue);
    await set('vf', options.useYuv420 ? 'format=yuv420p' : '');

    // deband：动画大面积渐变最容易出色带，但吃 GPU，默认关。
    if (options.deband.enabled) {
      await set('deband', 'yes');
      await set('deband-iterations', '2');
      await set('deband-threshold', '48');
      await set('deband-range', '16');
      await set('deband-grain', '24');
    } else {
      await set('deband', 'no');
    }

    // YUV420 强制转换：个别 10bit/HDR 源在特定机型上黑屏时的经典解法。
    if (options.useYuv420) {
      await set('vf', 'format=yuv420p');
    }

    // gpu-next：新版渲染后端，色彩管理更强但对驱动要求更高。
    if (!SystemChannel.isIOS && options.gpuNextRendering) {
      await set('vo', 'gpu-next');
    }

    await _applySubtitleStyle(options, set);
    await _applyLibassConfig(options, set);
  }

  Future<void> _applyVolumeGain(
    PlayerSettings options,
    Future<void> Function(String, String) set,
  ) async {
    final gain = options.volumeGain.clamp(0, 150);
    final volume = (100 + gain).clamp(0, 250);
    await set('volume-max', '$volume');
    await set(
      'volume',
      SystemChannel.isIOS ? '${volume * _volume / 100}' : '$volume',
    );
  }

  /// 字幕外观（libass 生效时才有意义）。
  ///
  /// ASS 字幕的样式本该由脚本自带，但用户的观看环境差异很大
  /// （小屏手机、字幕压在画面外），因此提供整体缩放与边距覆盖。
  /// `sub-ass-override=scale` 表示：保留 ASS 的字体/颜色/位置/特效，
  /// 只按下面的缩放与边距做整体调整——这样能尽可能还原原片样式，
  /// 同时还能适配小屏。
  ///
  /// `sub-ass-override` 的取值语义（mpv 文档）：
  /// * `no`     —— 完全遵循脚本，用户的样式设置全部忽略（最还原）；
  /// * `scale`  —— 只按缩放因子调整（本项目默认，兼顾还原与小屏可用）；
  /// * `strip`  —— 剥离样式只留文本（libass 关闭时的退路）；
  /// * `force`  —— 用用户样式强制覆盖脚本（最不还原）。
  Future<void> _applySubtitleStyle(
    PlayerSettings options,
    Future<void> Function(String, String) set,
  ) async {
    await set('sub-ass-override', options.useLibass ? 'scale' : 'strip');
    // sub-font-size 是相对默认 55 的百分比；这里按倍率折算。
    await set(
      'sub-font-size',
      '${(55 * options.subtitleFontScale).round().clamp(10, 200)}',
    );
    await set('sub-border-size', options.subtitleBorderSize.toStringAsFixed(2));
    await set('sub-margin-y', '${options.subtitleMarginV.round()}');
    await set('sub-margin-x', '${options.subtitleMarginH.round()}');

    // ---- 以前只在设置里出现过、从没写进 mpv 的几项 ----
    //
    // 这四项的共同问题是「UI 有、数据有、唯独没落地」：用户在设置页拖了
    // 字幕阴影/选了字幕颜色，画面毫无变化。这里一次补齐。
    //
    // `sub-color` 的格式是 `#AARRGGBB` 或 `#RRGGBB`（mpv 认前者）；
    // `sub-shadow-offset` 是像素；`sub-ass-force-margins` 决定 ASS 是否被
    // 强行拉进黑边区域排版；`stretch-image-subs-to-screen` 是 PGS/VobSub
    // 这类**图像字幕**是否拉伸到全屏（忽略片源自带黑边）。
    final color = options.subtitleColor;
    final argb =
        '#${(color.a * 255).round().toRadixString(16).padLeft(2, '0')}'
                '${(color.r * 255).round().toRadixString(16).padLeft(2, '0')}'
                '${(color.g * 255).round().toRadixString(16).padLeft(2, '0')}'
                '${(color.b * 255).round().toRadixString(16).padLeft(2, '0')}'
            .toUpperCase();
    await set('sub-color', argb);
    await set(
      'sub-shadow-offset',
      options.subtitleShadowOffset.toStringAsFixed(2),
    );
    await set(
      'sub-ass-force-margins',
      options.forceAssInBlackBars ? 'yes' : 'no',
    );
    await set(
      'stretch-image-subs-to-screen',
      options.stretchPgsSubtitle ? 'yes' : 'no',
    );
  }

  /// 把 fontconfig 目录指给 libass。
  ///
  /// 必须在 `open()` **之前**设置：fontconfig 配置在 libass 初始化时
  /// 读取一次，起播后再改不生效（表现为字幕仍然空白）。
  ///
  /// ## `config-dir` 为什么救不了字幕（实测结论）
  ///
  /// mpv 的 `config` / `config-dir` 是 **initialize-only** 选项——
  /// media_kit 在 `mpv_initialize` 之前只注入自己认识的几项，我们
  /// 事后 `setProperty('config', 'yes')` 会被 mpv 静默忽略（没有报错，
  /// 但 fontconfig 从未加载我们的 fonts.conf，于是找不到任何字体，
  /// libass 渲染空输出——正是「sub-add 成功但画面没有字幕」的根因）。
  ///
  /// 改用 **`sub-fonts-dir`**：它是运行时可改的选项，libass 在
  /// **每条字幕轨挂载时**用它初始化字体查找。`sub-add` 发生在这
  /// 之后，所以本次挂轨就能找到字体。`sub-font` 指定默认字体族名。
  Future<void> _applyLibassConfig(
    PlayerSettings options,
    Future<void> Function(String, String) set,
  ) async {
    if (!options.useLibass) return;
    if (SystemChannel.isIOS) {
      final chosen = options.subtitleFontFamily.trim();
      await set('sub-font', chosen.isEmpty ? 'PingFang SC' : chosen);
      return;
    }
    final dir = await SubtitleFontBootstrap.ensureFonts();
    if (dir == null || _disposed) return;
    // fontconfig 的搜索目录：libass 挂轨时在这里找字形。
    await set('sub-fonts-dir', dir);
    // 字体族：libass 只按**族名**匹配，文件名不算数。
    //
    // 用户在下拉里选的可能是系统字体枚举出来的**文件名**
    // （`NotoSansCJK-Regular`），而 libass 手里只有这个字体文件，
    // 里面登记的族名是 `Noto Sans CJK SC`。以前直接把用户选的值塞给
    // `sub-font`，libass 匹配不到 → 也没有任何兜底 → 画面一个字都不画
    // （只在 verbose 日志里留 `fontselect: failed to find any fallback`）。
    //
    // 现在：只在「选中的族名确实存在于已加载字体」时采用它，否则用从
    // 字体文件解析出来的真实族名。这样用户选什么都不会再出现「字幕消失」。
    final chosen = options.subtitleFontFamily.trim();
    final known = SubtitleFontBootstrap.families;
    String? family;
    if (chosen.isNotEmpty &&
        known.any((name) => name.toLowerCase() == chosen.toLowerCase())) {
      family = chosen;
    } else {
      family = SubtitleFontBootstrap.defaultFamily;
    }
    if (family.isNotEmpty) {
      await set('sub-font', family);
      DiagLog.add('sub', 'font: sub-font=$family (chosen="$chosen")');
    } else {
      // 解析不出族名时**不要**覆盖 sub-font：写一个不存在的族名比
      // 留默认值更糟——libass 会连默认族一起丢掉。
      DiagLog.add('sub', 'font: 未能解析族名，保留 mpv 默认 sub-font');
    }
  }

  /// 当前环境里 libass 可用的**字体族名**列表。
  ///
  /// 两个数据源，按可靠性排序：
  /// 1. mpv 的 `sub-fonts` 属性——正是 libass 交给 fontconfig 的那份
  ///    列表，选项与真正能用上的字体天然一致。但**部分构建返回空**
  ///    （实测本项目的 libmpv 就是 `count=0`），所以不能只靠它。
  /// 2. 原生枚举系统字体（`/system/etc/fonts.xml` 的 `<family name>`
  ///    与 `/system/fonts` 文件名）——覆盖面广，族名真实存在。
  ///
  /// 这也是 VLC / MX Player 那类播放器做字体下拉的方式：给真实族名，
  /// 而不是让用户徒手敲。
  Future<List<String>> availableSubtitleFonts() async {
    if (_disposed || !_ready) return const [];
    final platform = _player.platform;
    if (platform is! NativePlayer) return const [];
    try {
      final raw = await platform.getProperty('sub-fonts');
      // mpv 用 `\n` 或 `\r\n` 分隔；也可能直接是单行。
      final names =
          raw
              .split(RegExp(r'[\r\n]+'))
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      debugPrint(
        'sub-fonts count=${names.length} '
        'first=${names.isEmpty ? '-' : names.first}',
      );
      if (names.isNotEmpty) return names;
    } on Object {
      // 落到下面的原生枚举。
    }
    final systemFonts = await SystemChannel.fontFamilies();
    debugPrint('font-families (native) count=${systemFonts.length}');
    return systemFonts;
  }

  /// 运行时应用一组新的播放器设置（右侧设置抽屉的实时预览）。
  ///
  /// 分两类：
  /// * **热改**：解码、缩放算法、字幕样式、deband、gpu-next 等，
  ///   直接下发 mpv 属性，用户改完立刻能看出差别；
  /// * **需重启实例**：`bufferSize`（`PlayerConfiguration` 构造参数）
  ///   与 `libass`（`VideoControllerConfiguration`/Player 构造参数），
  ///   这两项只能在下一集/下次起播生效，调用方负责提示。
  Future<void> applySettings(PlayerSettings options) async {
    if (_disposed) return;
    _settings = options;

    // 画面缩放是 Flutter 侧的 BoxFit，不走 mpv。
    _fit = options.videoFit;

    if (!_ready) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    Future<void> set(String name, String value) async {
      try {
        await platform.setProperty(name, value);
      } on Object {
        // 忽略不支持的属性。
      }
    }

    if (options.hwDec.effective != _hwDec) {
      await setHwDec(options.hwDec);
    }

    await set('scale', options.videoScale.mpvValue);
    await set('dscale', options.videoDownscale.mpvValue);
    await set('ad-software', options.audioSoftwareDecode ? 'yes' : 'no');
    await set('audio-channels', options.forceStereoAudio ? 'stereo' : 'auto');
    await _applyVolumeGain(options, set);
    await set('vf', options.useYuv420 ? 'format=yuv420p' : '');

    if (options.deband.enabled) {
      await set('deband', 'yes');
      await set('deband-iterations', '2');
      await set('deband-threshold', '48');
      await set('deband-range', '16');
      await set('deband-grain', '24');
    } else {
      await set('deband', 'no');
    }

    await _applySubtitleStyle(options, set);
    // 字体族可以热换：`sub-font` 是运行时选项，libass 在下一次
    // 字幕重排时就会用新字体（ASS 里未指定字体的行立刻变化）。
    await _applyLibassConfig(options, set);
    await refreshStats();
  }

  void _bindStreams() {
    void listen<T>(Stream<T> stream, void Function(T) handler) {
      final subscription = stream.listen((event) {
        if (_disposed) return;
        handler(event);
      }, onError: (Object error) => onError?.call(error.toString()));
      _subscriptions.add(subscription);
    }

    listen(_player.stream.position, (value) => position.value = value);
    listen(_player.stream.duration, (value) => duration.value = value);
    listen(_player.stream.buffer, (value) => buffered.value = value);
    listen(_player.stream.playing, (value) => playing.value = value);
    listen(_player.stream.buffering, (value) => buffering.value = value);
    listen(_player.stream.completed, (value) => completed.value = value);
    listen(_player.stream.subtitle, (value) => subtitleLines.value = value);
    listen(_player.stream.tracks, (value) => tracks.value = value);
    listen(_player.stream.error, (value) {
      if (value.trim().isNotEmpty) onError?.call(value);
    });

    // 记录实际画面的宽高比，供弹幕层对齐画面矩形。
    void updateAspect() {
      final w = _player.state.width;
      final h = _player.state.height;
      if (w != null && h != null && w > 0 && h > 0) {
        videoAspect.value = w / h;
      }
    }

    listen(_player.stream.width, (_) => updateAspect());
    listen(_player.stream.height, (_) => updateAspect());

    // mpv 内部日志：字幕挂载失败、fontconfig 找不到字体、libass 的
    // `fontselect` 决定，全都只出现在这里，media_kit 默认只转发 error
    // 且不打印。debug 构建全量转发（含 verbose），release 只留 warn 以上；
    // warn 以上同时落盘到诊断日志（release 里 logcat 拿不到 Dart 输出）。
    listen(
      kDebugMode
          ? _player.stream.log
          : _player.stream.log.where(
              (e) =>
                  e.level == 'warn' || e.level == 'error' || e.level == 'fatal',
            ),
      (log) {
        debugPrint('mpvlog[${log.prefix}/${log.level}] ${log.text}');
        if (log.level != 'info' && log.level != 'v' && log.level != 'debug') {
          DiagLog.add('mpv', '${log.prefix}/${log.level}: ${log.text}');
        }
      },
    );
  }

  void _startStatsPolling() {
    _statsTimer?.cancel();
    unawaited(refreshStats());
    // 2 秒一次：足够观察丢帧增长趋势，又不至于频繁跨 FFI 取属性。
    _statsTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(refreshStats()),
    );
    _startSubtitleDiagnostics();
  }

  /// 字幕「当前有没有 cue」的探针（仅 debug 构建）。
  ///
  /// `sub-text` 是 mpv 维护的**当前字幕文本**：有内容说明时间轴上确实
  /// 有一条 cue 正在生效，画面却没有字，那就只能是 libass 渲染/样式
  /// 问题；一直为空则是轨道或时间轴问题。排查字幕不显示时，这一个
  /// 属性就把两种可能彻底分开。
  String? _lastSubText;

  /// 探针只在 debug 逐条输出；release 只在挂轨后做一次「有没有 cue」
  /// 的抽样并写入诊断日志，避免刷屏。
  void _startSubtitleDiagnostics() {
    if (!kDebugMode) return;
    _subDiagTimer?.cancel();
    _subDiagTimer = Timer.periodic(const Duration(milliseconds: 900), (
      _,
    ) async {
      if (_disposed || !_ready) return;
      final platform = _player.platform;
      if (platform is! NativePlayer) return;
      try {
        final text = (await platform.getProperty('sub-text')).trim();
        if (text == _lastSubText) return;
        _lastSubText = text;
        debugPrint(
          'subdiag[sub-text] sid=${await currentSubtitleId()} '
          'len=${text.length}',
        );
        // 诊断只输出长度信息，避免把字幕正文写入日志。
      } on Object {
        // 探针失败不影响播放。
      }
    });
  }

  /// 抽样检查「当前时刻 mpv 手上有没有字幕文本」，结果写进诊断日志。
  ///
  /// 这条记录回答的是最关键的一个问题：轨道挂上了，时间轴上到底有没有
  /// 正在生效的 cue。有 cue 却看不到字 = 渲染/样式问题；没有 cue =
  /// 轨道或时间轴问题。release 里没有 logcat，只能靠这条日志。
  Future<void> probeSubtitleCue(String why) async {
    if (!kDebugMode || _disposed || !_ready) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    // 一句对白通常只有两三秒，抽一次很容易正好落在空档里。这里最多等
    // 20 秒，**一发现 cue 就立刻**结束循环去截图——否则等循环跑完，
    // 那句台词早就过去了，截出来的图里当然没有字幕。
    var hits = 0;
    var samples = 0;
    String? sid;
    for (var i = 0; i < 25 && hits == 0; i++) {
      if (_disposed) return;
      try {
        sid ??= await currentSubtitleId();
        final text = (await platform.getProperty('sub-text')).trim();
        samples++;
        if (text.isNotEmpty) {
          hits++;
        }
      } on Object {
        // 诊断失败不影响播放。
      }
      if (hits == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
    }
    DiagLog.add('sub', 'cue-probe($why) sid=$sid hits=$hits/$samples');

    // 有 cue 的时候顺带抓一张「带字幕」的截图存到诊断目录。
    //
    // 这是区分两种「看不见字幕」的唯一可靠办法：
    // * `screenshot(includeLibassSubtitles: true)` 是 **libass 自己**把
    //   字幕画进画面再导出，不经过 GL 合成路径；
    // * 如果这张图有字、屏幕上没字 ⇒ 渲染没问题，是显示合成（驱动）的锅；
    // * 如果这张图也没字 ⇒ libass 根本没画出来，是字幕文件/样式的问题。
    if (hits > 0) await captureSubtitleProbeShot(why);
  }

  /// 抓一张含字幕的截图，存到 `/sdcard/Android/data/<包名>/files/`。
  ///
  /// 仅用于诊断（用户反馈字幕问题时可直接把这个文件发出来）。
  Future<void> captureSubtitleProbeShot(String why) async {
    if (!kDebugMode) return;
    try {
      final bytes = await _player.screenshot(
        format: 'image/png',
        includeLibassSubtitles: true,
      );
      if (bytes == null || bytes.isEmpty) {
        DiagLog.add('sub', 'osd-shot($why) 截图为空');
        return;
      }
      final file = await _diagShotFile(why);
      await file.writeAsBytes(bytes, flush: true);
      DiagLog.add(
        'sub',
        'osd-shot($why) saved=${file.path} bytes=${bytes.length}',
      );
    } on Object catch (error) {
      DiagLog.add('sub', 'osd-shot($why) 失败: $error');
    }
  }

  Future<File> _diagShotFile(String why) async {
    final dir = Platform.isIOS
        ? await getTemporaryDirectory()
        : await getExternalStorageDirectory();
    final base = dir ?? Directory.systemTemp;
    final safe = why.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${base.path}/subtitle-probe-$safe.png');
  }

  Timer? _subDiagTimer;

  /// 主动拉取一次解码/渲染统计。
  Future<void> refreshStats() async {
    if (_disposed || !_ready) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    Future<String?> property(String name) async {
      try {
        final value = await platform.getProperty(name);
        final trimmed = value.trim();
        if (trimmed.isEmpty) return null;
        if (trimmed == 'no' && name != 'hwdec-current') return null;
        return trimmed;
      } on Object {
        return null;
      }
    }

    try {
      final hwdecCurrent = await property('hwdec-current');
      final videoCodec = await property('video-codec');
      final audioCodec = await property('audio-codec');
      final containerFps = await property('container-fps');
      final estimatedFps = await property('estimated-vf-fps');
      final decoderDropped = await property('decoder-frame-drop-count');
      final voDropped = await property('frame-drop-count');
      final cacheDuration = await property('demuxer-cache-duration');
      // 缓冲速度：`cache-speed` 是解复用线程当前的字节/秒。
      final cacheSpeed = await property('cache-speed');
      final bitrate = await property('video-bitrate');
      final width = await property('width');
      final height = await property('height');
      final channels = await property('audio-params/channel-count');
      final sampleRate = await property('audio-params/samplerate');

      if (_disposed) return;

      final decoderDroppedValue = int.tryParse(decoderDropped ?? '');
      final voDroppedValue = int.tryParse(voDropped ?? '');
      final bitrateValue = double.tryParse(bitrate ?? '');

      stats.value = PlaybackStats(
        hwdecCurrent: hwdecCurrent,
        videoCodec: videoCodec,
        audioCodec: audioCodec,
        containerFps: double.tryParse(containerFps ?? ''),
        estimatedFps: double.tryParse(estimatedFps ?? ''),
        decoderDroppedFrames: decoderDroppedValue,
        voDroppedFrames: voDroppedValue,
        droppedFrames: (decoderDroppedValue ?? 0) + (voDroppedValue ?? 0),
        cacheDuration: double.tryParse(cacheDuration ?? ''),
        cacheSpeedBps: double.tryParse(cacheSpeed ?? ''),
        width: int.tryParse(width ?? ''),
        height: int.tryParse(height ?? ''),
        bitrateKbps: (bitrateValue == null || bitrateValue <= 0)
            ? null
            : bitrateValue / 1000,
        audioChannels: int.tryParse(channels ?? ''),
        sampleRate: int.tryParse(sampleRate ?? ''),
      );
    } on Object {
      // 统计只是诊断信息，任何异常都不应影响播放。
    }
  }

  Future<void> playOrPause() async {
    if (_disposed) return;
    await _player.playOrPause();
  }

  Future<void> play() async {
    if (_disposed) return;
    await _player.play();
  }

  Future<void> pause() async {
    if (_disposed || !_playerCreated) return;
    await _player.pause();
  }

  Future<void> seek(Duration target) async {
    if (_disposed) return;
    // 用户主动拖动 = 放弃断点守护，否则 450ms 后会被拽回原目标。
    _clearResumeGuard();
    final max = duration.value;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (max > Duration.zero && target > max ? max : target);
    await _player.seek(clamped);
  }

  Future<void> seekBy(Duration delta) async {
    await seek(position.value + delta);
  }

  Future<void> setRate(double value) async {
    if (_disposed) return;
    _rate = value;
    await _player.setRate(value);
  }

  Future<void> setVolume(double value) async {
    if (_disposed) return;
    _volume = value.clamp(0, 100);
    final gain = SystemChannel.isIOS ? _settings.volumeGain.clamp(0, 150) : 0;
    await _player.setVolume(_volume * (100 + gain) / 100);
  }

  void setFit(VideoFit value) {
    if (_disposed || _fit == value) return;
    _fit = value;
  }

  /// 运行时切换硬解码方式（对下一个解码实例生效）。
  Future<void> setHwDec(HwDecMode mode) async {
    mode = mode.effective;
    if (_disposed || _hwDec == mode) return;
    _hwDec = mode;
    if (!_ready) return;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('hwdec', mode.mpvValue);
      } on Object {
        onError?.call('切换解码方式失败');
      }
    }
    await refreshStats();
  }

  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (_disposed || !_ready) return;
    try {
      await _player.setSubtitleTrack(track);
      // 外挂字幕需要在加载后重新应用延迟。
      await applySubtitleDelay(_subtitleDelaySeconds);
      // ASS 外挂会让 mpv 重载一次字幕管线，个别容器连带把播放位置
      // 复位到 0——这就是「断点续播先跳过去又弹回开头」的另一半原因。
      unawaited(_verifyResumePosition());
    } on Object catch (error) {
      // 以前这里是空 catch：sub-add 失败被完全吞掉，UI 照样把这一行
      // 标成「已选中」，用户看到的就是「选了没反应、画面没字幕」。
      // 真正的成功与否由 [loadExternalSubtitle] 用 `track-list` 复验，
      // 这里只负责把 mpv 的原话留下来。
      debugPrint('subdiag[sub-add-failed] uri=${track.id} err=$error');
      DiagLog.add('sub', 'sub-add 失败 uri=${track.id} err=$error');
    }
  }

  /// 把「字幕现场」整体记到日志里：挂载结果、mpv 真值、关键属性。
  ///
  /// 字幕不显示这件事光看 UI 猜不出来——libass 有没有拿到轨道、
  /// 字体目录找没找到、`sub-visibility` 是不是被谁关掉了，只有读
  /// mpv 自己的属性才知道。每次挂轨只记一次，不开定时器，不刷屏。
  Future<void> dumpSubtitleState(String tag) async {
    if (!kDebugMode) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;

    Future<String> read(String name) async {
      try {
        final value = await platform.getProperty(name);
        final trimmed = value.trim();
        return trimmed.isEmpty ? '<empty>' : trimmed;
      } on Object catch (error) {
        return '<err:$error>';
      }
    }

    final buffer = StringBuffer('subdiag[$tag]');
    for (final name in const [
      'sid',
      'sub-visibility',
      'sub-delay',
      'sub-ass-override',
      'sub-font',
      'sub-fonts-dir',
      'sub-scale',
      'sub-auto',
      'sub-pos',
      'sub-font-size',
      'sub-margin-x',
      'sub-margin-y',
      'sub-color',
      'sub-text',
    ]) {
      buffer.write(' $name=${await read(name)}');
    }
    buffer.write(' tracks=${await read('track-list')}');
    debugPrint(buffer.toString());
    DiagLog.add('sub', buffer.toString());
  }

  /// 描述一份外挂字幕的来源文件（大小 + 首行），用于确认缓存里的
  /// 到底是不是一份正常的字幕脚本。
  Future<String> describeSubtitleSource(String url) async {
    if (!url.startsWith('file:')) return 'remote:$url';
    try {
      final file = File.fromUri(Uri.parse(url));
      if (!await file.exists()) return 'missing:$url';
      final size = await file.length();
      final head = await file
          .openRead(0, size < 160 ? size : 160)
          .transform(utf8.decoder)
          .join();
      return 'size=$size head=${head.replaceAll('\r', '').replaceAll('\n', ' | ')}';
    } on Object catch (error) {
      return 'read-err:$error';
    }
  }

  /// 当前实际选中的字幕轨 id（读 mpv `sid` 属性——**唯一权威**）。
  ///
  /// 返回 `'no'` = 字幕关闭；`null` = 读取失败。
  ///
  /// ## 为什么不信任 Flutter 侧的状态变量
  ///
  /// UI 层的「当前选中字幕」只能靠各种回调拼凑，任何一条遗漏
  /// （切集重置、生命周期重连、外部 sub-add）都会让它和 mpv 实际
  /// 状态脱节——用户看到的选中态就是错的。`sid` 是 mpv 自己维护
  /// 的真值，打开面板时读一次即可对齐。
  Future<String?> currentSubtitleId() async {
    if (_disposed || !_ready) return null;
    final platform = _player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final value = await platform.getProperty('sid');
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    } on Object {
      return null;
    }
  }

  /// 当前音轨 id；`'no'` 表示关闭，`null` 表示读取失败。
  Future<String?> currentAudioId() async {
    if (_disposed || !_ready) return null;
    final platform = _player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final value = await platform.getProperty('aid');
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    } on Object {
      return null;
    }
  }

  /// 读 mpv `track-list` 的**原始 JSON**，筛出全部字幕轨。
  ///
  /// ## 为什么不能用 media_kit 的 `Tracks.subtitle`
  ///
  /// media_kit 的解析器只取 `id/type/title/lang/codec/default/...`，
  /// **丢掉了 `external`、`selected`、`external-filename` 三个关键字段**。
  /// 于是：
  /// * 我们自己用 `sub-add` 挂的外挂字幕，和 MKV 容器内嵌的字幕混在
  ///   同一个 `List<SubtitleTrack>` 里，无法区分——UI 只能靠猜；
  /// * 每挂一条外挂字幕，mpv 就多一条轨道，列表越选越长（用户实测
  ///   「每选一次外挂字幕就多一个选项」）；
  /// * 选中态没法从真值读，只能靠 UI 层拼的状态推断，必然和 mpv 脱节。
  ///
  /// `track-list` 是 NODE 类型属性，`mpv_get_property_string` 会把它
  /// 序列化成 JSON——这里直接解析 JSON，三个字段全拿到，UI 从此有真值。
  Future<List<MpvSubtitleTrack>> probeSubtitleTracks() async {
    if (_disposed || !_ready) return const [];
    final platform = _player.platform;
    if (platform is! NativePlayer) return const [];
    try {
      final raw = await platform.getProperty('track-list');
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result = <MpvSubtitleTrack>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        if (item['type'] != 'sub') continue;
        final id = item['id'];
        if (id == null) continue;
        result.add(
          MpvSubtitleTrack(
            id: id.toString(),
            title: _strOf(item['title']),
            language: _strOf(item['lang']),
            external: item['external'] == true,
            selected: item['selected'] == true,
            filename: _strOf(item['external-filename']),
            codec: _strOf(item['codec']),
          ),
        );
      }
      return result;
    } on Object {
      return const [];
    }
  }

  static String? _strOf(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// 按 mpv 轨道 id 直接切换字幕（容器内嵌轨道用）。
  ///
  /// 走 `sid` 属性而不是 `setSubtitleTrack`：后者需要手里有一条
  /// `SubtitleTrack` 对象，而 UI 拿到的轨道 id 来自 `track-list` 真值，
  /// 未必存在于 media_kit 缓存的那份 `Tracks` 列表里（外挂轨道尤其
  /// 如此）。按 id 直接切，不受缓存滞后影响。
  Future<void> selectSubtitleTrackId(String id) async {
    if (_disposed || !_ready) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('sid', id);
      await applySubtitleDelay(_subtitleDelaySeconds);
      unawaited(_verifyResumePosition());
    } on Object {
      onError?.call('切换字幕失败');
    }
  }

  Future<void> selectAudioTrackId(String id) async {
    if (_disposed || !_ready) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('aid', id);
    } on Object {
      onError?.call('切换音轨失败');
    }
  }

  /// 调整字幕延迟（正值延后）。
  ///
  /// ## 不要再用它来实现「字幕偏移」
  ///
  /// `mpv_set_property_string` 的返回值被 media_kit 丢弃，所以这里**无法**
  /// 判断属性到底有没有写进去；而播放页真正需要的「服务端偏移」现在
  /// 直接写进字幕文件的时间轴（`SubtitleScript.shiftTiming`），与 mpv
  /// 后端无关。这个入口只留给「选中内嵌轨时滑一下看看」的兜底体验。
  ///
  /// 这次补上了**回读**：写完立刻 `getProperty('sub-delay')`，把「要求值」
  /// 与「mpv 真值」一起写进诊断日志。下次再出现「拖了没反应」，日志就能
  /// 直接区分是「没写进去」还是「写进去了但渲染没跟上」。
  Future<void> applySubtitleDelay(double seconds) async {
    if (_disposed) return;
    _subtitleDelaySeconds = seconds;
    if (!_ready) return;
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('sub-delay', seconds.toStringAsFixed(2));
        final actual = seconds == 0
            ? '0'
            : (await platform.getProperty('sub-delay')).trim();
        DiagLog.add(
          'sub',
          'delay wanted=${seconds.toStringAsFixed(2)}s '
              'actual=${actual.isEmpty ? '<empty>' : actual}',
        );
      } on Object {
        DiagLog.add('sub', 'delay 写入失败 wanted=$seconds');
      }
    }
  }

  /// 读取 mpv 的章节表（`chapter-list`）。
  ///
  /// 「显示章节按钮」这项设置以前只是个开关：没有任何地方去问 mpv
  /// 「这集有没有章节」，按钮自然永远不会出现。章节表是 mpv 自己解析出来
  /// 的（MKV 的 chapters、蓝光的 index），Flutter 侧拿不到，只能读属性。
  ///
  /// 返回空列表 = 这条片子没有章节，UI 应当**整块隐藏**按钮——而不是
  /// 显示一个点了没反应的图标。
  Future<List<MpvChapter>> chapterList() async {
    if (_disposed || !_ready) return const [];
    final platform = _player.platform;
    if (platform is! NativePlayer) return const [];
    try {
      final raw = (await platform.getProperty('chapter-list')).trim();
      if (raw.isEmpty || raw == 'no') return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final chapters = <MpvChapter>[];
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final time = entry['time'];
        final seconds = time is num
            ? time.toDouble()
            : double.tryParse('$time');
        if (seconds == null) continue;
        chapters.add(
          MpvChapter(
            title: entry['title']?.toString() ?? '',
            time: Duration(milliseconds: (seconds * 1000).round()),
          ),
        );
      }
      return chapters;
    } on Object catch (error) {
      DiagLog.add('chapter', '读取 chapter-list 失败：$error');
      return const [];
    }
  }

  /// 加载外挂字幕（URL 直连，SRT/ASS 由 mpv 解析）。
  ///
  /// ## 为什么不能每次都直接 `sub-add`
  ///
  /// mpv 的 `sub-add` 每次都会**新增一条轨道**（追加到 track-list 末尾），
  /// 所以「选 SRT → 选 ASS → 再选 SRT」会在 mpv 里堆出三条外挂轨道，
  /// 面板列表里也就多出重复项（用户实测「每选一次外挂字幕就多一个选项」）。
  ///
  /// 这里按 uri 记住 mpv 分配过的轨道 id：同一文件再次选择时只把
  /// `sid` 指过去，不再重复挂载。轨道失效（换集后 id 变了）时自动
  /// 退回重新挂载。
  Future<void> loadExternalSubtitle(String url, {String? title}) async {
    if (_disposed || !_ready) return;

    final known = _externalSubtitleTracks[url];
    if (known != null) {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('sid', known);
          await applySubtitleDelay(_subtitleDelaySeconds);
          unawaited(_verifyResumePosition());
          return;
        } on Object {
          _externalSubtitleTracks.remove(url);
        }
      }
    }

    final before = await probeSubtitleTracks();
    await selectSubtitleTrack(SubtitleTrack.uri(url, title: title));

    // mpv 的 `sub-add` 是**异步**的：命令返回成功只代表任务入队，
    // 真正打开文件是在 demux 线程里做的。文件探测失败时 mpv 只在日志
    // 里留一句 `Can not open external file`，命令本身依然返回 0——
    // 于是 UI 会把这一行标成「已选中」，画面却一个字都没有。
    // 这里主动等轨道出现，等不到就抛出去，让上层提示失败而不是假装成功。
    final assigned = await _awaitSubtitleTrackAdded(
      before: before,
      timeout: const Duration(seconds: 3),
    );

    // 两个构建都记：debug 走 logcat，release 只能靠这份落盘日志。
    if (kDebugMode) {
      final source = await describeSubtitleSource(url);
      final line = 'external title=$title assigned=$assigned $source';
      debugPrint('subdiag[$line]');
      DiagLog.add('sub', line);
      await dumpSubtitleState('after-add');
    }

    if (assigned == null) {
      DiagLog.add('sub', '挂载失败：mpv 未创建字幕轨');
      throw StateError('字幕文件无法被播放器解析');
    }
    _externalSubtitleTracks[url] = assigned;

    // `sub-add` 的 `select` 标志偶发不生效（实测 `track-list` 里
    // `selected` 仍是 false，于是 `sid` 看着对、画面却什么都没有）。
    // 这里再显式把 `sid` 指过去一次，幂等且不产生新轨道。
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('sid', assigned);
      } on Object catch (error) {
        DiagLog.add('sub', '显式选中失败 sid=$assigned err=$error');
      }
    }

    // 挂轨 1.6 秒后再抽样一次「时间轴上有没有 cue」，把「轨道没挂上」
    // 和「挂上了但画不出来」分开——这两种在用户眼里一模一样。
    if (kDebugMode) {
      unawaited(
        Future<void>.delayed(
          const Duration(milliseconds: 1600),
          () => probeSubtitleCue('external:$assigned'),
        ),
      );
    }
  }

  /// 等 mpv 把新字幕轨真正加进来，返回它的 id；超时就返回 null。
  ///
  /// 判定依据是 `track-list` 里字幕轨**数量增加了**，不依赖 `sid`
  /// ——用户可能特意把 `sid` 设成别的轨道，那不该被当成失败。
  Future<String?> _awaitSubtitleTrackAdded({
    required List<MpvSubtitleTrack> before,
    required Duration timeout,
  }) async {
    final beforeIds = before.map((t) => t.id).toSet();
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_disposed) return null;
      final now = await probeSubtitleTracks();
      final fresh = now.where((t) => !beforeIds.contains(t.id)).toList();
      if (fresh.isNotEmpty) {
        // 优先返回 external 的那条（我们刚加的就是外挂）。
        final external = fresh.where((t) => t.external).toList();
        return (external.isNotEmpty ? external.last : fresh.last).id;
      }
    }
    return null;
  }

  /// 外挂字幕 uri → mpv 给它分配的轨道 id（用于复用，避免重复 sub-add）。
  final Map<String, String> _externalSubtitleTracks = <String, String>{};

  /// 清空外挂轨道记录。换集/重开流之后 mpv 的轨道表已被重置，
  /// 旧的 id 不再指向任何东西。
  void _resetExternalSubtitleTracks() {
    if (_externalSubtitleTracks.isEmpty) return;
    _externalSubtitleTracks.clear();
  }

  /// 重新连接当前媒体（从 [at] 位置起播）。
  ///
  /// ## 为什么需要它
  ///
  /// mpv 的 HTTP 流在**应用被切到后台、网络被系统断开**之后，内部缓存的
  /// DNS 解析结果和 TCP 连接都会失效。回到前台时 mpv 会拿旧的 socket
  /// 继续读，于是报 `tcp: cannot resolve host` / `Failed to open ...`。
  /// 它不会自己重连——必须重新 `open` 一次，让 mpv 重新走一遍解析。
  ///
  /// 这里复用同一个 [Player] 实例（只重新 `open` URL），避免重建
  /// `VideoController` 带来的黑屏；随后 seek 回原位，用户几乎无感。
  Future<bool> reconnect({Duration? at}) async {
    if (_disposed || !_ready) return false;
    final resumeAt = at ?? position.value;
    try {
      _resetExternalSubtitleTracks();
      await _player.open(
        Media(streamUrl, httpHeaders: _mediaHeaders()),
        play: true,
      );
      if (_disposed) return false;
      if (resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
        _armResumeGuard(resumeAt);
        unawaited(_verifyResumePosition());
      }
      await refreshStats();
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> release() async {
    if (_disposed) return;
    _disposed = true;
    await _teardownPlayer();

    position.dispose();
    duration.dispose();
    buffered.dispose();
    playing.dispose();
    buffering.dispose();
    completed.dispose();
    stats.dispose();
    subtitleLines.dispose();
    tracks.dispose();
    videoAspect.dispose();
    videoControllerNotifier.dispose();
  }
}

/// 从 mpv `track-list` 原始 JSON 解析出的一条**字幕轨**。
///
/// 与 media_kit 的 `SubtitleTrack` 相比，多了三个决定性字段：
/// [external] / [selected] / [filename]——媒体库把它们丢了，而字幕
/// 面板的「哪条是容器内嵌、哪条是我们挂的外挂、当前选中哪条」全部
/// 依赖它们。
class MpvSubtitleTrack {
  const MpvSubtitleTrack({
    required this.id,
    required this.external,
    required this.selected,
    this.title,
    this.language,
    this.filename,
    this.codec,
  });

  /// mpv 内部轨道 id（十进制字符串）。
  final String id;

  /// 是否由 `sub-add` 挂进来的**外挂**字幕（false = 容器内嵌）。
  final bool external;

  /// mpv 当前是否选中它（`track-list/N/selected`）。UI 的选中态由它决定。
  final bool selected;

  final String? title;
  final String? language;

  /// 外挂字幕的完整路径（`external-filename`）。
  ///
  /// 我们的外挂文件名是 `<服务端字幕 id>.<format>`，所以能从这里
  /// **反查出它对应哪条服务端字幕**——这是外挂轨道与服务端字幕
  /// 列表之间的唯一可靠纽带。
  final String? filename;

  final String? codec;

  /// 界面上显示的名字：优先标题，其次语言，最后退到轨道 id。
  String get displayName => title ?? language ?? '字幕 $id';

  /// 从文件名反解出服务端字幕 id（`4970.ass` → 4970）。
  ///
  /// 返回 null 表示这个外挂文件不是我们挂的（例如用户从别处来的
  /// 字幕），此时无法映射到服务端条目。
  int? get serverSubtitleId {
    final path = filename;
    if (path == null) return null;
    final name = path.split('/').last;
    // 只取**开头那段数字**：我们为「带偏移的字幕」写的文件叫
    // `<id>_<offsetMs>.ass`（见播放页的 `_subtitleFileForOffset`），
    // 用 `indexOf('.')` 截断会把 `4970_1000` 整段丢给 int.tryParse
    // 从而返回 null，面板里这条外挂字幕就再也对应不回服务端条目了。
    final match = RegExp(r'^\d+').firstMatch(name);
    return match == null ? null : int.tryParse(match.group(0)!);
  }
}

/// mpv 章节表里的一条（`chapter-list` 的 `{title, time}`）。
class MpvChapter {
  const MpvChapter({required this.title, required this.time});

  final String title;
  final Duration time;

  String get displayLabel => title.trim().isEmpty ? '未命名章节' : title.trim();
}
