import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import 'package:media_kit/media_kit.dart' show Tracks;

import '../data/download_manager.dart';
import '../player/playback_controller.dart';
import '../widgets/danmaku_settings.dart';
import 'side_sheet.dart';

/// 弹幕独立设置面板（第 7 项拆分出的入口）。
///
/// 从「通用设置」里独立出来的理由：弹幕是这个播放器的核心功能，
/// 可调项又最多（开关/滚动/顶部/底部/字号/透明度/区域/速度/描边/铺满）。
/// 塞进通用面板会让它和「缓存大小」这种一年改一次的项混在一起。
///
/// **横屏全屏下走侧边浮层**：调字号/透明度/密度必须看着画面调，
/// 底部弹层会把画面下半截糊住，横屏高度又只有 ~400dp，滑杆根本没法用。
///
/// 同样是**实时预览**：拖动滑杆立刻 updateOption，不用等「完成」。
Future<DanmakuSettings?> showDanmakuSettingsDialog(
  BuildContext context, {
  required DanmakuSettings settings,
  required int danmakuCount,
  ValueChanged<DanmakuSettings>? onChanged,
}) {
  final media = MediaQuery.of(context);
  final landscape = media.size.width > media.size.height;

  if (landscape) {
    return showSideSheet<DanmakuSettings>(
      context,
      barrierLabel: '关闭弹幕设置',
      builder: (sheetContext) => DanmakuSettingsSheet(
        settings: settings,
        danmakuCount: danmakuCount,
        sidePanel: true,
        onChanged: onChanged,
      ),
    );
  }

  return showAppSheet<DanmakuSettings>(
    context: context,
    builder: (_) => DanmakuSettingsSheet(
      settings: settings,
      danmakuCount: danmakuCount,
      onChanged: onChanged,
    ),
  );
}

class DanmakuSettingsSheet extends StatefulWidget {
  const DanmakuSettingsSheet({
    super.key,
    required this.settings,
    required this.danmakuCount,
    this.sidePanel = false,
    this.onChanged,
  });

  final DanmakuSettings settings;
  final int danmakuCount;

  /// true = 横屏侧边浮层（铺满给定高度）；false = 竖屏底部弹层。
  final bool sidePanel;

  /// 实时预览回调（每改一项就调一次，供播放页立刻 updateOption）。
  final ValueChanged<DanmakuSettings>? onChanged;

  @override
  State<DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<DanmakuSettingsSheet> {
  late DanmakuSettings _draft = widget.settings;

  void _mutate(DanmakuSettings next) {
    if (_draft == next) return;
    // 实时预览：不等「完成」，改一项立刻回传给播放页。
    setState(() => _draft = next);
    widget.onChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _draft;

    final items = <Widget>[
      SwitchListTile(
        value: s.enabled,
        onChanged: (v) => _mutate(s.copyWith(enabled: v)),
        secondary: Icon(
          s.enabled ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
          size: 21,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        title: const Text('显示弹幕', style: TextStyle(fontSize: 14)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      ),
      _section(theme, '显示内容'),
      SwitchListTile(
        value: s.showScroll,
        onChanged: (v) => _mutate(s.copyWith(showScroll: v)),
        title: const Text('滚动弹幕', style: TextStyle(fontSize: 14)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        dense: true,
      ),
      SwitchListTile(
        value: s.showTop,
        onChanged: (v) => _mutate(s.copyWith(showTop: v)),
        title: const Text('顶部弹幕', style: TextStyle(fontSize: 14)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        dense: true,
      ),
      SwitchListTile(
        value: s.showBottom,
        onChanged: (v) => _mutate(s.copyWith(showBottom: v)),
        title: const Text('底部弹幕', style: TextStyle(fontSize: 14)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        dense: true,
      ),
      SwitchListTile(
        value: s.showInFullArea,
        onChanged: (v) => _mutate(s.copyWith(showInFullArea: v)),
        title: const Text('铺满整个播放区域', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          '关闭后弹幕只出现在视频画面内，不进黑边',
          style: TextStyle(
            fontSize: 11,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        dense: true,
      ),
      SwitchListTile(
        value: s.massiveMode,
        onChanged: (v) => _mutate(s.copyWith(massiveMode: v)),
        title: const Text('海量弹幕模式', style: TextStyle(fontSize: 14)),
        subtitle: Text(
          '轨道占满后允许叠加，高能段落不丢弹幕',
          style: TextStyle(
            fontSize: 11,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        dense: true,
      ),

      _section(theme, '样式'),
      _slider(
        theme,
        label: '字号',
        value: s.fontSizeScale,
        min: 0.5,
        max: 3.0,
        divisions: 25,
        display: '${(s.fontSizeScale * 100).round()}%',
        onChanged: (v) =>
            _mutate(s.copyWith(fontSizeScale: (v * 20).round() / 20)),
      ),
      _slider(
        theme,
        label: '不透明度',
        value: s.opacity,
        min: 0.2,
        max: 1.0,
        divisions: 16,
        display: '${(s.opacity * 100).round()}%',
        onChanged: (v) => _mutate(s.copyWith(opacity: v)),
      ),
      _slider(
        theme,
        label: '显示区域',
        value: s.area,
        min: 0.1,
        max: 1.0,
        divisions: 18,
        display: '${(s.area * 100).round()}%',
        onChanged: (v) => _mutate(s.copyWith(area: v)),
      ),
      _slider(
        theme,
        label: '滚动时长',
        value: s.speedSeconds,
        min: 4,
        max: 16,
        divisions: 24,
        display: '${s.speedSeconds.toStringAsFixed(1)}s',
        onChanged: (v) =>
            _mutate(s.copyWith(speedSeconds: (v * 2).round() / 2)),
      ),
      _slider(
        theme,
        label: '描边宽度',
        value: s.strokeWidth,
        min: 0,
        max: 4,
        divisions: 16,
        display: s.strokeWidth.toStringAsFixed(1),
        onChanged: (v) => _mutate(s.copyWith(strokeWidth: (v * 4).round() / 4)),
      ),
    ];

    if (widget.sidePanel) {
      return SideSheetShell(
        title: '弹幕设置',
        subtitle: widget.danmakuCount > 0
            ? '已加载 ${widget.danmakuCount} 条 · 实时生效'
            : '暂无弹幕数据',
        onClose: () => Navigator.of(context).pop(_draft),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: items,
        ),
      );
    }

    // 竖屏底部弹层：与字幕/音轨面板同一结构（标题行 + Divider + ListView）。
    //
    // ## 为什么不能用 `DraggableScrollableSheet`
    //
    // 面板由 `showAppSheet` → `HalfExpandableSheet` 承载，外层已经把
    // 高度约束死了。`DraggableScrollableSheet` 需要**无界高度**才能
    // 正确锚定——塞进有界容器后它仍按 initialChildSize 0.72 *屏幕高*
    // 给自己定位，内容被推到下半屏，上方留出一大段空白（用户实测
    // 「点弹幕设置上方有很高的空白」正是这个）。
    //
    // 这里不再自绘顶圆角与底色：外层 `AppSheetBody` 已统一处理圆角 +
    // 勾柄 + 表面材质。之前内层再包一层 Radius 22 的 Container，
    // 形成用户截图里的「两个圆角顶部」。
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '弹幕设置',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          widget.danmakuCount > 0
                              ? '已加载 ${widget.danmakuCount} 条 · 实时生效'
                              : '暂无弹幕数据',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(_draft),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 24),
                children: items,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 2),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _slider(
    ThemeData theme, {
    required String label,
    required double value,
    required double min,
    required double max,
    required String display,
    required ValueChanged<double> onChanged,
    int? divisions,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 13.5)),
              ),
              Text(
                display,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// 解码方式选择面板。
///
/// 横屏全屏下走右侧浮层，竖屏走底部弹层。
/// 切解码必须能盯着画面看效果（花屏/绿屏/掉帧有没有消失），
/// 底部弹层在横屏会盖住画面下半截，所以这里也不排除侧边方案。
Future<HwDecMode?> showDecoderPanel(
  BuildContext context, {
  required HwDecMode current,
}) {
  final media = MediaQuery.of(context);
  final landscape = media.size.width > media.size.height;

  ListView content(BuildContext sheetContext) {
    final theme = Theme.of(sheetContext);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        for (final mode in HwDecMode.available)
          ListTile(
            leading: Icon(
              mode == current
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: mode == current
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            title: Text(mode.label, style: const TextStyle(fontSize: 14)),
            subtitle: Text(
              mode.mpvValue,
              style: TextStyle(
                fontSize: 10.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            onTap: () => Navigator.of(sheetContext).pop(mode),
          ),
      ],
    );
  }

  if (landscape) {
    return showSideSheet<HwDecMode>(
      context,
      barrierLabel: '关闭解码设置',
      builder: (sheetContext) => SideSheetShell(
        title: '解码方式',
        subtitle: '切换后立刻生效',
        onClose: () => Navigator.of(sheetContext).pop(),
        child: content(sheetContext),
      ),
    );
  }

  return showAppSheet<HwDecMode>(
    context: context,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '解码方式',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          content(sheetContext),
        ],
      ),
    ),
  );
}

/// 字幕与音轨面板。
///
/// 这些是**按当前视频**的临时选择（选哪条字幕/哪个音轨/延迟多少），
/// 不属于跨视频保留的偏好，因此独立于右侧设置抽屉。
///
/// 横屏全屏下同样走侧边浮层：字幕切换要看画面确认，底部弹层会糊住画面。
///
/// ## 两层字幕
///
/// * `tracks.subtitle` —— libmpv 自己解析出来的**容器内轨道**
///   （MKV 里真正编码进去的那几条）；
/// * `serverSubtitles` —— 服务端 `/api/media-files/{id}/subtitles` 给的
///   **完整字幕表**，包含外挂 .ass/.srt 与抽取出来的内封。
///
/// 用户只关心「有哪些字幕能选」，所以两组合并成一个列表，
/// 用来源标签区分。选服务端的由调用方下载后再挂给 mpv。
Future<TrackSheetResult?> showTrackSheet(
  BuildContext context, {
  required Tracks tracks,
  required double currentRate,
  required double subtitleDelay,
  List<SubtitleTrackInfo> serverSubtitles = const [],
  int selectedServerSubtitleId = -1,

  /// mpv `track-list` 的**真值**（见 `PlaybackController.probeSubtitleTracks`）。
  ///
  /// 字幕区完全由它渲染：容器内嵌轨道取自这里（外部轨道除外），
  /// 选中态取自每条的 `selected` 字段，外挂轨道靠 `filename` 反查
  /// 到对应的服务端字幕。传空列表时退回旧的 `tracks.subtitle`。
  List<MpvSubtitleTrack> mpvSubtitleTracks = const [],

  /// 字幕被点选时的**即时提交**回调。
  ///
  /// 面板可能以三种方式关闭：点「完成」（带 result）、拖勾柄 /
  /// 点遮罩（`maybePop`，result 为 null）。字幕选择不能依赖关闭
  /// 路径——选了就必须挂上。走这个回调，点选即提交。
  void Function(TrackSheetResult result)? onPicked,

  /// 字幕延迟滑杆的**实时**回调（拖动过程中就触发）。
  ///
  /// 面板可以通过「完成 / 拖柄 / 点遮罩」三种方式关闭，只有第一种会带回
  /// result。把延迟做成实时应用，用户无论怎么关面板，调过的偏移都已经
  /// 生效——这也是「字幕延迟调了没反应」的直接原因。
  ValueChanged<double>? onSubtitleDelayChanged,

  /// 倍速点选的实时回调；面板以任何方式关闭都不会丢失选择。
  ValueChanged<double>? onRateChanged,

  /// 选择音轨的回调。
  ValueChanged<String>? onAudioPicked,
}) {
  final media = MediaQuery.of(context);
  final landscape = media.size.width > media.size.height;
  final sheet = _TrackSheet(
    tracks: tracks,
    currentRate: currentRate,
    subtitleDelay: subtitleDelay,
    serverSubtitles: serverSubtitles,
    selectedServerSubtitleId: selectedServerSubtitleId,
    mpvSubtitleTracks: mpvSubtitleTracks,
    sidePanel: landscape,
    onPicked: onPicked,
    onSubtitleDelayChanged: onSubtitleDelayChanged,
    onRateChanged: onRateChanged,
    onAudioPicked: onAudioPicked,
  );

  if (landscape) {
    return showSideSheet<TrackSheetResult>(
      context,
      barrierLabel: '关闭字幕与音轨',
      builder: (_) => sheet,
    );
  }

  return showAppSheet<TrackSheetResult>(
    context: context,
    builder: (_) => sheet,
  );
}

/// 轨道面板返回结果。
class TrackSheetResult {
  const TrackSheetResult({
    this.rate,
    this.subtitleTrackId,
    this.subtitleDelaySeconds,
    this.serverSubtitleId,
  });

  final double? rate;
  final String? subtitleTrackId;
  final double? subtitleDelaySeconds;

  /// 选中的服务端字幕 id；-1 表示「关闭字幕」；null 表示没改。
  final int? serverSubtitleId;
}

/// 字幕选择的**单一来源**。
///
/// 之前服务端 id 与 mpv 轨道 id 是两个互相独立的状态位：切到 mpv
/// 轨道时服务端 id 残留旧值，`onPicked` 的「服务端优先」判定就一直
/// 命中旧字幕——mpv 轨道怎么点都「没效果」。枚举强制互斥，切换
/// 时另一侧自动清空。
enum _SubtitlePick {
  /// 未改动（初始态）。
  none,

  /// 关闭字幕。
  off,

  /// 服务端字幕（内封抽取 / 外挂 / 上传）。
  server,

  /// mpv 容器内轨道。
  mpv,
}

/// 面板里要显示的一条**容器内嵌**字幕轨。
///
/// 「内嵌」是与「外挂」相对的概念：外挂是我们自己 `sub-add` 进去的，
/// 已经由上面的服务端字幕列表表达，不能再在内嵌区重复列出——那正是
/// 「每选一次外挂字幕就多一个选项」的表象来源。
class _EmbeddedTrack {
  const _EmbeddedTrack({required this.id, required this.label});

  final String id;
  final String label;
}

class _TrackSheet extends StatefulWidget {
  const _TrackSheet({
    required this.tracks,
    required this.currentRate,
    required this.subtitleDelay,
    this.serverSubtitles = const [],
    this.selectedServerSubtitleId = -1,
    this.mpvSubtitleTracks = const [],
    this.sidePanel = false,
    this.onPicked,
    this.onSubtitleDelayChanged,
    this.onRateChanged,
    this.onAudioPicked,
  });

  final Tracks tracks;
  final double currentRate;
  final double subtitleDelay;
  final List<SubtitleTrackInfo> serverSubtitles;
  final int selectedServerSubtitleId;

  /// mpv `track-list` 真值（见 `showTrackSheet.mpvSubtitleTracks`）。
  final List<MpvSubtitleTrack> mpvSubtitleTracks;
  final bool sidePanel;

  /// 点选字幕的即时提交回调（见 `showTrackSheet.onPicked`）。
  final void Function(TrackSheetResult result)? onPicked;

  /// 字幕延迟滑杆的实时回调（见 `showTrackSheet.onSubtitleDelayChanged`）。
  final ValueChanged<double>? onSubtitleDelayChanged;

  final ValueChanged<double>? onRateChanged;

  final ValueChanged<String>? onAudioPicked;

  @override
  State<_TrackSheet> createState() => _TrackSheetState();
}

class _TrackSheetState extends State<_TrackSheet> {
  static const List<double> _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  late double _rate = widget.currentRate;
  late double _delay = widget.subtitleDelay;

  /// 当前选择（单一来源，见 [_SubtitlePick]）。
  late _SubtitlePick _pick;

  /// [_SubtitlePick.server] 时选中的服务端字幕 id。
  late int _serverSubtitleId = widget.selectedServerSubtitleId;

  /// [_SubtitlePick.mpv] 时选中的容器内轨道 id。
  String? _mpvTrackId;

  /// 容器内轨道列表（已剔除外挂轨道）。
  ///
  /// 优先用 mpv `track-list` 真值里的 `external == false` 项。
  /// **只要真值可用就不再退回** media_kit 的 `tracks.subtitle`：那份列表
  /// 把 `sub-add` 进来的外挂轨道也当成普通字幕轨，于是面板里会冒出一条
  /// 「标题带『外挂』、标签写着『内嵌轨道』」的错位行（用户实测截图）。
  /// 只有在 mpv 完全没给数据（老容器/探测失败）时才用它兜底。
  List<_EmbeddedTrack> _embeddedTracks() {
    final mpv = widget.mpvSubtitleTracks;
    if (mpv.isNotEmpty) {
      return [
        for (final t in mpv)
          if (!t.external) _EmbeddedTrack(id: t.id, label: t.displayName),
      ];
    }
    return [
      for (final t in widget.tracks.subtitle)
        if (t.id != 'auto' && t.id != 'no')
          _EmbeddedTrack(id: t.id, label: t.title ?? t.language ?? t.id),
    ];
  }

  /// 已挂载、但**服务端字幕列表里没有对应条目**的外挂轨道。
  ///
  /// 典型来源是「本地缓存字幕」：`_loadSubtitleTracks` 发现本地已经有
  /// 字幕文件就直接挂上去、不再请求服务端列表，于是 `serverSubtitles`
  /// 为空，而 mpv 里确实有一条外挂在播。不把它列出来，用户就会看到
  /// 「画面有字幕、面板一个选项都没选中」——这正是改版前的问题现场。
  List<MpvSubtitleTrack> _unmappedExternalTracks() {
    final serverIds = {for (final t in widget.serverSubtitles) t.id};
    return [
      for (final t in widget.mpvSubtitleTracks)
        if (t.external && !serverIds.contains(t.serverSubtitleId)) t,
    ];
  }

  /// 某条服务端字幕当前是否正在生效（由 mpv 真值判定）。
  ///
  /// 服务端字幕挂载后是一条 `external` 轨道，`external-filename` 就是
  /// `<服务端 id>.<format>`——据此把「服务端条目」与「mpv 外挂轨道」
  /// 精确对上，既不会漏高亮，也不会多列一条。
  bool _isServerRowActive(int serverId) {
    for (final t in widget.mpvSubtitleTracks) {
      if (t.external && t.selected && t.serverSubtitleId == serverId) {
        return true;
      }
    }
    // 真值不可用时退回面板内的选择。
    return _pick == _SubtitlePick.server && _serverSubtitleId == serverId;
  }

  @override
  void initState() {
    super.initState();
    _pick = _resolvePick();
  }

  /// 从 **mpv 真值**推断初始选中态。
  ///
  /// `track-list` 里每条轨道都带 `selected` 字段——mpv 当前到底在播哪条，
  /// 它说了算。UI 层自己拼的「上次选了谁」在切集/重连/外部挂载之后
  /// 必然漂移，那正是「面板高亮错项」「关了还显示」的来源。
  ///
  /// * 某条 `external` 被选中 → 我们挂的外挂字幕生效；用它的
  ///   `external-filename` 反查出对应的服务端字幕 id 并高亮那一条。
  /// * 某条内嵌轨道被选中 → 高亮那条内嵌轨道。
  /// * 一条都没选中 → 字幕处于关闭状态。
  _SubtitlePick _resolvePick() {
    final mpv = widget.mpvSubtitleTracks;
    if (mpv.isNotEmpty) {
      for (final track in mpv) {
        if (!track.selected) continue;
        if (track.external) {
          // 外挂轨道：能对应到服务端条目就高亮那条；对不上（本地缓存
          // 字幕等）就把它自己当成一条独立的外挂行高亮。
          final mapped = track.serverSubtitleId;
          final inList =
              mapped != null &&
              widget.serverSubtitles.any((s) => s.id == mapped);
          if (inList) {
            _serverSubtitleId = mapped;
            return _SubtitlePick.server;
          }
          _mpvTrackId = track.id;
          return _SubtitlePick.mpv;
        }
        _mpvTrackId = track.id;
        return _SubtitlePick.mpv;
      }
      // 有轨道表但没有任何一条处于选中 → 字幕是关的。
      return _SubtitlePick.off;
    }
    // mpv 真值读不到：只能退回 UI 层的记录。
    return switch (widget.selectedServerSubtitleId) {
      >= 0 => _SubtitlePick.server,
      -1 => _SubtitlePick.off,
      _ => _SubtitlePick.none,
    };
  }

  TrackSheetResult result() {
    if (_pick == _SubtitlePick.none) {
      return TrackSheetResult(rate: _rate, subtitleDelaySeconds: _delay);
    }
    return TrackSheetResult(
      rate: _rate,
      subtitleDelaySeconds: _delay,
      serverSubtitleId:
          (_pick == _SubtitlePick.server || _pick == _SubtitlePick.off)
          ? _serverSubtitleId
          : null,
      subtitleTrackId: _pick == _SubtitlePick.mpv
          ? (_mpvTrackId ?? 'no')
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 侧边浮层：铺满给定高度，标题栏关掉用 X。
    if (widget.sidePanel) {
      return SideSheetShell(
        title: '字幕 / 音轨 / 速度',
        subtitle: '按当前视频生效',
        onClose: () => Navigator.of(context).pop(result()),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 20),
          children: _buildItems(theme),
        ),
      );
    }

    // 竖屏底部弹层。顶圆角与底色由外层 `AppSheetBody` 统一处理——
    // 内层再包一层 Radius 22 会画出「两个圆角顶部」。
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '字幕 / 音轨 / 速度',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(result()),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 20),
                children: _buildItems(theme),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 字幕条目总数：内嵌轨道、服务端字幕、已挂载外挂任一非空即可选。
  bool get _hasAnySubtitle =>
      _embeddedTracks().isNotEmpty ||
      widget.serverSubtitles.isNotEmpty ||
      _unmappedExternalTracks().isNotEmpty;

  /// 选中一条字幕并**立即提交 + 关闭面板**。
  ///
  /// ## 为什么不等「完成」按钮
  ///
  /// 面板由 `HalfExpandableSheet` 承载：拖勾柄 / 点遮罩关闭走
  /// `maybePop()`（不带返回值），`showTrackSheet` 就拿到 null——
  /// 之前的实现把选择存在本地 state、只靠「完成」提交，用户按
  /// 底部面板的自然习惯（选完直接关）操作时切换就被吞掉了，
  /// 重开面板还显示旧选择（「只有选框变了、退出再点开又变回去」）。
  /// 现在点条目 = 通过 [widget.onPicked] 即时提交 + 关闭，
  /// 关闭路径无论走哪条都不丢结果。
  void _pickSubtitle({
    required _SubtitlePick pick,
    int? serverId,
    String? trackId,
  }) {
    setState(() {
      _pick = pick;
      // 单一来源：切到哪一侧，另一侧的 id 一并清掉。
      switch (pick) {
        case _SubtitlePick.none:
          break;
        case _SubtitlePick.off:
          _serverSubtitleId = -1;
          _mpvTrackId = null;
        case _SubtitlePick.server:
          _serverSubtitleId = serverId ?? _serverSubtitleId;
          _mpvTrackId = null;
        case _SubtitlePick.mpv:
          _mpvTrackId = trackId ?? _mpvTrackId;
          _serverSubtitleId = -1;
      }
    });
    final picked = result();
    widget.onPicked?.call(picked);
    Navigator.of(context).pop(picked);
  }

  List<Widget> _buildItems(ThemeData theme) {
    return [
      _section(theme, '播放速度'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Wrap(
          spacing: 8,
          children: [
            for (final rate in _rates)
              ChoiceChip(
                label: Text('${rate}x'),
                selected: _rate == rate,
                onSelected: (_) {
                  setState(() => _rate = rate);
                  widget.onRateChanged?.call(rate);
                },
              ),
          ],
        ),
      ),

      _section(theme, '字幕'),
      if (!_hasAnySubtitle)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Text(
            '当前视频没有可用字幕（内封与外挂都没有）',
            style: TextStyle(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        )
      else ...[
        _subtitleTile(
          theme,
          selected: _pick == _SubtitlePick.off,
          title: '关闭字幕',
          onTap: () => _pickSubtitle(pick: _SubtitlePick.off),
        ),
        // 服务端字幕（内封抽取 / 外挂 / 上传）排在前面：它们更全，
        // 而且带「内封/外挂」来源标签，用户挑起来更有依据。
        // 高亮判定走 mpv 真值（`_isServerRowActive`），不再依赖面板里
        // 自己记的 id——那条路径在「本地字幕直接挂载」时是空的。
        for (final track in widget.serverSubtitles)
          _subtitleTile(
            theme,
            selected: _isServerRowActive(track.id),
            title: track.trackName.isEmpty ? '字幕 ${track.id}' : track.trackName,
            badge: '${track.format.toUpperCase()} · ${track.sourceLabel}',
            onTap: () =>
                _pickSubtitle(pick: _SubtitlePick.server, serverId: track.id),
          ),
        // 已挂载但服务端列表没有的外挂轨道（本地缓存字幕、用户上传等）。
        // 它们是 mpv 里真实存在的轨道，必须列出来才能承载选中态。
        for (final track in _unmappedExternalTracks())
          _subtitleTile(
            theme,
            selected: _pick == _SubtitlePick.mpv && _mpvTrackId == track.id,
            title: track.filename?.split('/').last ?? track.displayName,
            badge: '外挂',
            onTap: () =>
                _pickSubtitle(pick: _SubtitlePick.mpv, trackId: track.id),
          ),
        // 容器内嵌轨道。来源是 mpv `track-list` 里 `external == false`
        // 的那些——**不再遍历 media_kit 的 tracks.subtitle**：后者把
        // 我们自己 sub-add 的外挂轨道也混进来，于是每选一次外挂字幕
        // 列表就多一条同名「内嵌轨道」（用户截图红框）。
        for (final track in _embeddedTracks())
          _subtitleTile(
            theme,
            selected: _pick == _SubtitlePick.mpv && _mpvTrackId == track.id,
            title: track.label,
            badge: '内嵌轨道',
            onTap: () =>
                _pickSubtitle(pick: _SubtitlePick.mpv, trackId: track.id),
          ),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
        child: Row(
          children: [
            const Expanded(
              child: Text('字幕偏移', style: TextStyle(fontSize: 13.5)),
            ),
            Text(
              // 符号语义与网页端一致：**正数 = 字幕整体提前**（网页播放器
              // 的 SubtitlesOctopus 是 `setCurrentTime(t + offset)`）。
              // 以前这里写「延迟」，而底层调的 mpv `sub-delay` 是「推迟」，
              // 方向正好相反，两端调同一个值反而越调越偏。
              _delay == 0
                  ? '0.0s'
                  : '${_delay > 0 ? '提前' : '推迟'} '
                        '${_delay.abs().toStringAsFixed(1)}s',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
      ),
      Slider(
        value: _delay,
        min: -5,
        max: 5,
        divisions: 20,
        // **边拖边生效**：面板可能被拖柄/遮罩关闭（那条路径没有 result），
        // 只有「松开才应用」的旧写法会让用户觉得「怎么调都没反应」。
        onChanged: (v) {
          setState(() => _delay = v);
          widget.onSubtitleDelayChanged?.call(v);
        },
      ),

      _section(theme, '音轨'),
      if (widget.tracks.audio.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Text(
            '当前视频没有可选音轨',
            style: TextStyle(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        )
      else
        for (final track in widget.tracks.audio)
          ListTile(
            dense: true,
            enabled: widget.onAudioPicked != null,
            onTap: widget.onAudioPicked == null
                ? null
                : () {
                    widget.onAudioPicked!(track.id);
                    Navigator.of(context).pop(result());
                  },
            leading: const Icon(Icons.audiotrack_rounded, size: 20),
            title: Text(
              track.title ?? track.language ?? track.id,
              style: const TextStyle(fontSize: 14),
            ),
          ),
    ];
  }

  /// 一条字幕选项：主标题 + 可选的来源徽标。
  Widget _subtitleTile(
    ThemeData theme, {
    required bool selected,
    required String title,
    String? badge,
    required VoidCallback onTap,
  }) {
    return ListTile(
      dense: true,
      onTap: onTap,
      leading: Icon(
        selected
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_unchecked_rounded,
        color: selected
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurfaceVariant,
      ),
      title: Text(title, style: const TextStyle(fontSize: 14)),
      trailing: badge == null
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  fontSize: 9.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
    );
  }

  Widget _section(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
