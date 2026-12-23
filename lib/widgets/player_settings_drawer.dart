import 'dart:async';

import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../data/player_settings.dart';
import '../pages/player_settings_page.dart' show pickSubtitleFontFamily;
import '../player/playback_controller.dart';

/// 从右侧滑出的设置抽屉（对齐 参考播放器 / B 站播放器的侧边面板）。
///
/// ## 为什么能在全屏下打开
///
/// 这是 Ani/参考播放器 的 `VideoSideSheets` 原生行为：横屏时它只占右半侧，
/// 左侧画面完整可见。调「缩放算法 / 字幕样式 / 弹幕密度」这类项时，
/// **必须能一边调一边看画面**——退出全屏再进设置，画面变成小窗还竖着，
/// 根本判断不了效果。
///
/// 因此这里不再调 `_ensureInlineForPanel()`：抽屉自己在横屏下收窄宽度，
/// 只有「更多播放器设置」那种整页子页才需要先退出全屏（整页会盖满）。
///
/// ## 状态管理要点（这是上一版「点什么都没反应」的根因）
///
/// 抽屉与每个子页都通过 [ValueNotifier] 共享**同一个** draft，
/// 子页里改值直接
/// 现在子页与父页共享同一个 `ValueNotifier`：子页里改 `notifier.value = ...`，
/// 上一版把 `PlayerSettings` 作为不可变参数传给子页，
/// 子页 `setState` 只改自己的局部副本，父页 `push` 出去的 route
/// 不会因为父页 `setState` 而重建——于是「点了没效果」。
class PlayerSettingsDrawer extends StatefulWidget {
  const PlayerSettingsDrawer({
    super.key,
    required this.settings,
    this.onChanged,
    this.onOpenPlayerSettings,
    this.availableFonts = const [],
  });

  final PlayerSettings settings;

  /// libass 真实可用的字体族名（mpv `sub-fonts`），由播放页读好传入。
  final List<String> availableFonts;

  /// 每次改动立刻回调（播放页据此落盘并热应用 mpv 属性）。
  ///
  /// 抽屉里都是「边看边调」的项（解码/缩放/字幕样式/deband），
  /// 攒到关掉才应用等于把这个面板的意义抹掉。
  final ValueChanged<PlayerSettings>? onChanged;

  /// 打开更完整的播放器设置页（参考播放器 三组）。
  ///
  /// 这个会盖满整屏，所以播放页会先退出全屏再打开它。
  final VoidCallback? onOpenPlayerSettings;

  @override
  State<PlayerSettingsDrawer> createState() => _PlayerSettingsDrawerState();
}

class _PlayerSettingsDrawerState extends State<PlayerSettingsDrawer> {
  late final ValueNotifier<PlayerSettings> _draft = ValueNotifier(
    widget.settings,
  );

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  void _mutate(PlayerSettings next) {
    if (_draft.value == next) return;
    _draft.value = next;
    widget.onChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final landscape = media.size.width > media.size.height;
    // 横屏下只占右侧一小片，让左边画面完整可见；竖屏下占大部分宽度
    // （竖屏小窗本来就不大，抽屉再窄就没法调滑杆了）。
    final width = landscape
        ? (media.size.width * 0.44).clamp(320.0, 520.0)
        : media.size.width * 0.86;

    return ValueListenableBuilder<PlayerSettings>(
      valueListenable: _draft,
      builder: (context, settings, _) {
        return Drawer(
          width: width,
          backgroundColor: Theme.of(context).colorScheme.surface,
          // 横屏下左右都贴边会挡住画面，用左侧圆角提示「这是浮层」。
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.horizontal(left: Radius.circular(20)),
          ),
          child: PlayerSettingsListView(
            settings: settings,
            onChanged: _mutate,
            availableFonts: widget.availableFonts,
            onOpenPlayerSettings: widget.onOpenPlayerSettings,
            onApply: () => Navigator.of(context).pop(),
          ),
        );
      },
    );
  }
}

/// 播放器设置列表（不含抽屉外壳，便于复用与测试）。
class PlayerSettingsListView extends StatefulWidget {
  const PlayerSettingsListView({
    super.key,
    required this.settings,
    required this.onChanged,
    this.onOpenPlayerSettings,
    this.onApply,
    this.availableFonts = const [],
  });

  final PlayerSettings settings;
  final ValueChanged<PlayerSettings> onChanged;
  final VoidCallback? onOpenPlayerSettings;
  final VoidCallback? onApply;

  /// libass 真实可用的字体族名（见 [PlayerSettingsDrawer.availableFonts]）。
  final List<String> availableFonts;

  @override
  State<PlayerSettingsListView> createState() => _PlayerSettingsListViewState();
}

class _PlayerSettingsListViewState extends State<PlayerSettingsListView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.settings;

    return Column(
      children: [
        // 抽屉头
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '播放器设置',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.onApply != null)
                TextButton(onPressed: widget.onApply, child: const Text('完成')),
            ],
          ),
        ),
        Divider(height: 1, color: theme.dividerColor),

        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              // ---------- 手势 ----------
              _section(theme, '手势'),
              _switchTile(
                theme,
                icon: Icons.swipe_rounded,
                title: '横向滑动调整进度',
                subtitle: '整屏宽度 ≈ 全片时长',
                value: s.horizontalSwipeSeek,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(horizontalSwipeSeek: v)),
              ),
              _switchTile(
                theme,
                icon: Icons.pan_tool_rounded,
                title: '左侧上下拖动调亮度',
                value: s.leftSwipeBrightness,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(leftSwipeBrightness: v)),
              ),
              _switchTile(
                theme,
                icon: Icons.volume_up_rounded,
                title: '右侧上下拖动调音量',
                value: s.rightSwipeVolume,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(rightSwipeVolume: v)),
              ),
              _switchTile(
                theme,
                icon: Icons.speed_rounded,
                title: '长按加速',
                subtitle: '松手恢复原速',
                value: s.longPressFastForward,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(longPressFastForward: v)),
              ),
              _sliderTile(
                theme,
                label: '长按倍率',
                value: s.longPressSpeed,
                min: 1.5,
                max: 5,
                divisions: 14,
                display: '${s.longPressSpeed.toStringAsFixed(1)}x',
                onChanged: (v) => widget.onChanged(
                  s.copyWith(longPressSpeed: (v * 2).round() / 2),
                ),
              ),

              // ---------- 双击 ----------
              _section(theme, '播放时双击'),
              _choiceTile<DoubleTapAction>(
                theme,
                title: '屏幕左侧',
                value: s.doubleTapLeft,
                options: DoubleTapAction.values,
                labelOf: (v) => v.label,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(doubleTapLeft: v)),
              ),
              _choiceTile<DoubleTapAction>(
                theme,
                title: '屏幕中间',
                value: s.doubleTapCenter,
                options: DoubleTapAction.values,
                labelOf: (v) => v.label,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(doubleTapCenter: v)),
              ),
              _choiceTile<DoubleTapAction>(
                theme,
                title: '屏幕右侧',
                value: s.doubleTapRight,
                options: DoubleTapAction.values,
                labelOf: (v) => v.label,
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(doubleTapRight: v)),
              ),
              _sliderTile(
                theme,
                label: '快退秒数',
                value: s.seekBackwardSeconds.toDouble(),
                min: 5,
                max: 60,
                divisions: 11,
                display: '${s.seekBackwardSeconds}s',
                onChanged: (v) => widget.onChanged(
                  s.copyWith(seekBackwardSeconds: v.round()),
                ),
              ),
              _sliderTile(
                theme,
                label: '快进秒数',
                value: s.seekForwardSeconds.toDouble(),
                min: 5,
                max: 60,
                divisions: 11,
                display: '${s.seekForwardSeconds}s',
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(seekForwardSeconds: v.round())),
              ),

              // ---------- 画面 ----------
              _section(theme, '画面'),
              _choiceTile<VideoFit>(
                theme,
                title: '画面缩放',
                value: s.videoFit,
                options: VideoFit.values,
                labelOf: (v) => v.label,
                onChanged: (v) => widget.onChanged(s.copyWith(videoFit: v)),
              ),
              _choiceTile<VideoScaleMode>(
                theme,
                title: '放大算法',
                value: s.videoScale,
                options: VideoScaleMode.values,
                labelOf: (v) => v.label,
                onChanged: (v) => widget.onChanged(s.copyWith(videoScale: v)),
              ),
              _switchTile(
                theme,
                icon: Icons.grain_rounded,
                title: '消除色带（deband）',
                subtitle: '渐变区域色带明显时开启，吃 GPU',
                value: s.deband.enabled,
                onChanged: (v) => widget.onChanged(
                  s.copyWith(deband: v ? DebandMode.on : DebandMode.off),
                ),
              ),

              // ---------- 解码 ----------
              _section(theme, '解码'),
              _choiceTile<HwDecMode>(
                theme,
                title: '解码方式',
                value: s.hwDec.effective,
                options: HwDecMode.available,
                labelOf: (v) => v.label,
                onChanged: (v) => widget.onChanged(s.copyWith(hwDec: v)),
              ),
              _switchTile(
                theme,
                icon: Icons.format_color_fill_rounded,
                title: 'Use YUV420',
                subtitle: '修个别编码黑屏，略降画质',
                value: s.useYuv420,
                onChanged: (v) => widget.onChanged(s.copyWith(useYuv420: v)),
              ),

              // ---------- 字幕 ----------
              _section(theme, '字幕'),
              _switchTile(
                theme,
                icon: Icons.subtitles_rounded,
                title: '用 libass 渲染 ASS',
                subtitle: '还原原片样式（字体/位置/特效），关闭则纯文本渲染',
                value: s.useLibass,
                onChanged: (v) => widget.onChanged(s.copyWith(useLibass: v)),
              ),
              _sliderTile(
                theme,
                label: '字幕字号',
                value: s.subtitleFontScale,
                min: 0.5,
                max: 2.5,
                divisions: 20,
                display: '${(s.subtitleFontScale * 100).round()}%',
                onChanged: (v) => widget.onChanged(
                  s.copyWith(subtitleFontScale: (v * 10).round() / 10),
                ),
              ),
              // 字体族与高级设置页共用同一个选择器（同一个设置字段），
              // 避免「两处设置不一致」再次出现。
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.font_download_rounded,
                  size: 21,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(
                  '字幕字体',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                subtitle: Text(
                  s.subtitleFontFamily.trim().isEmpty
                      ? '系统默认（自动）'
                      : s.subtitleFontFamily,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                onTap: () => unawaited(
                  pickSubtitleFontFamily(
                    context,
                    s,
                    (next) => widget.onChanged(next),
                    fonts: widget.availableFonts,
                  ),
                ),
              ),
              _sliderTile(
                theme,
                label: '字幕描边',
                value: s.subtitleBorderSize,
                min: 0,
                max: 5,
                divisions: 10,
                display: s.subtitleBorderSize.toStringAsFixed(1),
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(subtitleBorderSize: v)),
              ),
              _sliderTile(
                theme,
                label: '字幕底部位置',
                value: s.subtitleMarginV,
                min: 0,
                max: 120,
                divisions: 24,
                display: '${s.subtitleMarginV.round()}',
                onChanged: (v) =>
                    widget.onChanged(s.copyWith(subtitleMarginV: v)),
              ),

              // ---------- 高级 ----------
              if (widget.onOpenPlayerSettings != null) ...[
                _section(theme, '高级'),
                ListTile(
                  leading: Icon(
                    Icons.tune_rounded,
                    size: 21,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  title: const Text(
                    '更多播放器设置',
                    style: TextStyle(fontSize: 14.5),
                  ),
                  subtitle: Text(
                    '缓存 · 跳过片头 · 多版本 · 音频',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                  onTap: widget.onOpenPlayerSettings,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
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

  Widget _switchTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      value: value,
      onChanged: onChanged,
      secondary: Icon(
        icon,
        size: 21,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      title: Text(title, style: const TextStyle(fontSize: 14)),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
    );
  }

  Widget _sliderTile(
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

  Widget _choiceTile<T>(
    ThemeData theme, {
    required String title,
    required T value,
    required List<T> options,
    required String Function(T) labelOf,
    required ValueChanged<T> onChanged,
  }) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18),
      title: Text(title, style: const TextStyle(fontSize: 13.5)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            labelOf(value),
            style: TextStyle(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
        ],
      ),
      onTap: () async {
        final picked = await showAppSheet<T>(
          context: context,
          builder: (sheetContext) => SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final option in options)
                  // 不用 RadioListTile：它的 groupValue/onChanged 在
                  // Flutter 3.32 后已废弃（改由 RadioGroup 管理）。
                  ListTile(
                    leading: Icon(
                      option == value
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: option == value
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    title: Text(labelOf(option)),
                    onTap: () => Navigator.of(sheetContext).pop(option),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}
