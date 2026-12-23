import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../data/player_settings.dart';
import '../data/system_channel.dart';
import '../player/playback_controller.dart';
import '../widgets/settings_split_view.dart';

/// 播放器设置页（分三组，逐项对齐 参考播放器 的设置结构）：
/// * 交互和界面（手势 / 双击区域 / 杂项）
/// * 播放器（默认方向 / 缓存 / 字幕样式 / 跳过片头 / 多版本）
/// * MPV 播放器（解码 / 渲染 / 音频）
///
/// ## 状态管理的关键点（上一版「点了开关不动」的根因）
///
/// 上一版把 [PlayerSettings] 当成**不可变参数**传给每个子页：
/// 子页里 `onChanged` 改的是父页的 `_draft`，但父页 `setState` 只会重建
/// 父页自己，已经 `push` 出去的子页 route 不会因此重建 —— 于是子页里
/// 的 `Switch` 永远显示构造函数传进来的那份旧快照。
/// 表现就是「点开关没反应，退出去再进来发现已经改好了」。
///
/// 现在整页与所有子页共享**同一个** [ValueNotifier]：
/// 任何一处改动都
/// 任何一处改动都 `notifier.value = next`，所有监听者立刻重建，
/// 子页里的开关当场翻转，同时通过 [onChanged] 实时回传给播放页热应用。

// ---------------------------------------------------------------------------
// 复用组件
// ---------------------------------------------------------------------------

/// 参考播放器 风格的一行设置：图标 + 标题 + 副标题 + 右侧控件。
class PlayerSettingTile extends StatelessWidget {
  const PlayerSettingTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 走 MD3 的 `ListTile`，而不是自绘 Row。
    //
    // 自绘 Row 的问题不是「不好看」，而是**它不会跟随设计规范**：
    // 行高、左右内边距、图标与文字的间距、点击水波纹的形状、
    // 无障碍语义（TalkBack 读作「按钮」还是「文本」）全部要自己维护。
    // 用 `ListTile` 之后，MD3 与液态玻璃两套风格都由 `listTileTheme`
    // 统一驱动，改一处全局生效。
    return ListTile(
      onTap: onTap,
      leading: Icon(icon, size: 22),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: (subtitle == null || subtitle!.isEmpty)
          ? null
          : Text(
              subtitle!,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
      trailing:
          trailing ??
          (onTap == null
              ? null
              : Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.6,
                  ),
                )),
    );
  }
}

/// 滑杆行：标题 + 数值 + 滑杆。
class PlayerSliderTile extends StatelessWidget {
  const PlayerSliderTile({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
    this.divisions,
    this.hint,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Text(
                display,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                hint!,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// 单选行：点击弹出选项列表。
class PlayerChoiceTile<T> extends StatelessWidget {
  const PlayerChoiceTile({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
    this.subtitle,
    this.hint,
  });

  final String title;
  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;
  final String? subtitle;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return PlayerSettingTile(
      icon: Icons.tune_rounded,
      title: title,
      subtitle: hint ?? subtitle,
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
                  // RadioListTile 的 groupValue/onChanged 在 Flutter 3.32 后
                  // 已废弃（改为 RadioGroup 管理）。这里用 ListTile + 自绘
                  // 选中态，既避开废弃 API，也不必引入 GroupRadio 作用域。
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

/// 加粗的小节标题（子页内部用）。
Widget _groupTitle(BuildContext context, String text) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 2),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

/// 说明文字。
Widget _hintText(BuildContext context, String text) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.45,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// 开关行。
Widget _switchTile({
  required IconData icon,
  required String title,
  String? subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  return PlayerSettingTile(
    icon: icon,
    title: title,
    subtitle: subtitle,
    trailing: Switch(value: value, onChanged: onChanged),
  );
}

// ---------------------------------------------------------------------------
// 交互和界面
// ---------------------------------------------------------------------------

List<Widget> _gestureItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    _switchTile(
      icon: Icons.pan_tool_rounded,
      title: '左侧屏幕上下拖动',
      subtitle: '以调整屏幕亮度',
      value: s.leftSwipeBrightness,
      onChanged: (v) => onChanged(s.copyWith(leftSwipeBrightness: v)),
    ),
    _switchTile(
      icon: Icons.volume_up_rounded,
      title: '右侧屏幕上下拖动',
      subtitle: '以调整系统音量',
      value: s.rightSwipeVolume,
      onChanged: (v) => onChanged(s.copyWith(rightSwipeVolume: v)),
    ),
    _switchTile(
      icon: Icons.swipe_rounded,
      title: '横向滑动调整视频进度',
      subtitle: '整屏宽度 ≈ 全片时长',
      value: s.horizontalSwipeSeek,
      onChanged: (v) => onChanged(s.copyWith(horizontalSwipeSeek: v)),
    ),
    const Divider(height: 24),
    _switchTile(
      icon: Icons.speed_rounded,
      title: '长按加速',
      value: s.longPressFastForward,
      onChanged: (v) => onChanged(s.copyWith(longPressFastForward: v)),
    ),
    PlayerSliderTile(
      label: '长按时的速度倍率',
      value: s.longPressSpeed,
      min: 1.5,
      max: 5,
      divisions: 14,
      display: '${s.longPressSpeed.toStringAsFixed(1)}x',
      hint: '基于当前播放速率调整倍率',
      onChanged: s.longPressFastForward
          ? (v) => onChanged(s.copyWith(longPressSpeed: (v * 2).round() / 2))
          : (_) {},
    ),
    _switchTile(
      icon: Icons.swipe_vertical_rounded,
      title: '长按时滑动调整倍速',
      value: s.longPressSwipeToAdjustSpeed,
      onChanged: (v) => onChanged(s.copyWith(longPressSwipeToAdjustSpeed: v)),
    ),
    const Divider(height: 24),
    _groupTitleLabel('播放时双击'),
    PlayerChoiceTile<DoubleTapAction>(
      title: '屏幕左侧',
      value: s.doubleTapLeft,
      options: DoubleTapAction.values,
      labelOf: (v) => v.label,
      onChanged: (v) => onChanged(s.copyWith(doubleTapLeft: v)),
    ),
    PlayerChoiceTile<DoubleTapAction>(
      title: '屏幕中间',
      value: s.doubleTapCenter,
      options: DoubleTapAction.values,
      labelOf: (v) => v.label,
      onChanged: (v) => onChanged(s.copyWith(doubleTapCenter: v)),
    ),
    PlayerChoiceTile<DoubleTapAction>(
      title: '屏幕右侧',
      value: s.doubleTapRight,
      options: DoubleTapAction.values,
      labelOf: (v) => v.label,
      onChanged: (v) => onChanged(s.copyWith(doubleTapRight: v)),
    ),
    PlayerSliderTile(
      label: '快退时间(秒)',
      value: s.seekBackwardSeconds.toDouble(),
      min: 5,
      max: 60,
      divisions: 11,
      display: '${s.seekBackwardSeconds}',
      onChanged: (v) => onChanged(s.copyWith(seekBackwardSeconds: v.round())),
    ),
    PlayerSliderTile(
      label: '快进时间(秒)',
      value: s.seekForwardSeconds.toDouble(),
      min: 5,
      max: 60,
      divisions: 11,
      display: '${s.seekForwardSeconds}',
      onChanged: (v) => onChanged(s.copyWith(seekForwardSeconds: v.round())),
    ),
  ];
}

List<Widget> _miscItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    PlayerChoiceTile<BackgroundPlaybackAction>(
      title: '播放中返回桌面行为',
      value:
          SystemChannel.isIOS &&
              s.backgroundAction == BackgroundPlaybackAction.none
          ? BackgroundPlaybackAction.pause
          : s.backgroundAction,
      options: SystemChannel.isIOS
          ? const [
              BackgroundPlaybackAction.pause,
              BackgroundPlaybackAction.keepPlaying,
              BackgroundPlaybackAction.pictureInPicture,
            ]
          : BackgroundPlaybackAction.values,
      labelOf: (v) => v.label,
      onChanged: (v) => onChanged(s.copyWith(backgroundAction: v)),
    ),
    _switchTile(
      icon: Icons.schedule_rounded,
      title: '在控制栏上显示系统时间',
      value: s.showSystemTime,
      onChanged: (v) => onChanged(s.copyWith(showSystemTime: v)),
    ),
    _switchTile(
      icon: Icons.speed_rounded,
      title: '显示缓冲速度',
      value: s.showBufferSpeed,
      onChanged: (v) => onChanged(s.copyWith(showBufferSpeed: v)),
    ),
    _switchTile(
      icon: Icons.battery_5_bar_rounded,
      title: '在控制栏上显示剩余电量',
      value: s.showBattery,
      onChanged: (v) => onChanged(s.copyWith(showBattery: v)),
    ),
    const Divider(height: 24),
    _switchTile(
      icon: Icons.screen_lock_landscape_rounded,
      title: '播放器默认方向',
      subtitle: s.defaultLandscape ? '横屏' : '竖屏',
      value: s.defaultLandscape,
      onChanged: (v) => onChanged(s.copyWith(defaultLandscape: v)),
    ),
    if (!SystemChannel.isIOS)
      _switchTile(
        icon: Icons.high_quality_rounded,
        title: '播放器页面强制使用高刷新率',
        subtitle: '开启后自适应刷新率将不会生效',
        value: s.forceHighRefreshRate,
        onChanged: (v) => onChanged(s.copyWith(forceHighRefreshRate: v)),
      ),
    _switchTile(
      icon: Icons.picture_in_picture_alt_rounded,
      title: '小窗模式支持',
      subtitle: SystemChannel.isIOS
          ? '返回桌面行为选「进入画中画」后生效'
          : '仅在 Android 10 及以上可用',
      value: s.pictureInPicture,
      onChanged: (v) => onChanged(s.copyWith(pictureInPicture: v)),
    ),
    _switchTile(
      icon: Icons.brightness_low_rounded,
      title: '记忆亮度',
      subtitle: '播放时恢复上次亮度',
      value: s.rememberBrightness,
      onChanged: (v) => onChanged(s.copyWith(rememberBrightness: v)),
    ),
  ];
}

// ---------------------------------------------------------------------------
// 播放器
// ---------------------------------------------------------------------------

List<Widget> _playbackItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    _switchTile(
      icon: Icons.book_rounded,
      title: '显示章节按钮',
      value: s.showChapterButton,
      onChanged: (v) => onChanged(s.copyWith(showChapterButton: v)),
    ),
    PlayerSliderTile(
      label: '音量增益',
      value: s.volumeGain.toDouble(),
      min: 0,
      max: 20,
      divisions: 20,
      display: '${s.volumeGain}',
      hint: '设置为 0 禁用；增加这个值可能导致音频异常',
      onChanged: (v) => onChanged(s.copyWith(volumeGain: v.round())),
    ),
    const Divider(height: 24),
    _groupTitleLabel('播放器缓存（大小或时间任一到达限制时停止缓存）'),
    PlayerSliderTile(
      label: '缓存大小 (MB)',
      value: s.cacheSizeMb.toDouble(),
      min: 32,
      max: 1024,
      divisions: 31,
      display: '${s.cacheSizeMb}',
      onChanged: (v) => onChanged(s.copyWith(cacheSizeMb: v.round())),
    ),
    PlayerSliderTile(
      label: '缓存时间 (秒)',
      value: s.cacheTimeSeconds.toDouble(),
      min: 10,
      max: 600,
      divisions: 59,
      display: '${s.cacheTimeSeconds}',
      onChanged: (v) => onChanged(s.copyWith(cacheTimeSeconds: v.round())),
    ),
    _hintTextBuilder(
      '改动缓存参数会在下一集生效：libmpv 的解复用缓冲在实例创建时确定，'
      '播放中修改需要重建播放器（会黑屏一次）。',
    ),
  ];
}

const List<Color> _subtitleColorPresets = [
  Color(0xFFFFFFFF),
  Color(0xFFFFE082),
  Color(0xFF81D4FA),
  Color(0xFFA5D6A7),
  Color(0xFFFFAB91),
  Color(0xFF000000),
];

List<Widget> _subtitleItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged, {
  List<String> fonts = const [],
}) {
  return [
    // 字号统一到 `subtitleFontScale`（mpv `sub-font-size` = 55 × 倍率）。
    //
    // 旧版这里调的是 `subtitleFontSize`——那个字段**从未被写进 mpv**，
    // 所以在高级设置里拖字号完全没反应，只有播放器抽屉里的「字幕字号」
    // （改的是 `subtitleFontScale`）才生效。两处不一致的根因就在这里。
    PlayerSliderTile(
      label: '字幕字号',
      value: s.subtitleFontScale,
      min: 0.5,
      max: 2.0,
      divisions: 15,
      display: '${(s.subtitleFontScale * 100).round()}%',
      onChanged: (v) => onChanged(s.copyWith(subtitleFontScale: v)),
    ),
    _fontFamilyRow(s, onChanged, fonts: fonts),
    _subtitleColorRow(s, onChanged),
    const Divider(height: 24),
    PlayerSliderTile(
      label: '字幕描边',
      value: s.subtitleBorderSize,
      min: 0,
      max: 5,
      divisions: 10,
      display: s.subtitleBorderSize.toStringAsFixed(1),
      onChanged: (v) => onChanged(s.copyWith(subtitleBorderSize: v)),
    ),
    PlayerSliderTile(
      label: '字幕阴影偏移',
      value: s.subtitleShadowOffset,
      min: 0,
      max: 5,
      divisions: 10,
      display: s.subtitleShadowOffset.toStringAsFixed(1),
      onChanged: (v) => onChanged(s.copyWith(subtitleShadowOffset: v)),
    ),
    _switchTile(
      icon: Icons.text_fields_rounded,
      title: '当可用时，强制 ASS 字幕在黑边渲染',
      subtitle: '交给 libass 排版，能保留原始样式；关闭则用 Flutter 渲染纯文本',
      value: s.forceAssInBlackBars,
      onChanged: (v) => onChanged(s.copyWith(forceAssInBlackBars: v)),
    ),
    _switchTile(
      icon: Icons.fit_screen_rounded,
      title: '忽略视频黑边，拉伸 PGS 图像字幕到全屏',
      value: s.stretchPgsSubtitle,
      onChanged: (v) => onChanged(s.copyWith(stretchPgsSubtitle: v)),
    ),
  ];
}

/// 字幕字体族选择行。
///
/// 提供 mpv 报上来的真实字体族名列表（`sub-fonts`），外加一个「系统默认」。
/// 列表为空时（老版本 mpv 不报 `sub-fonts`）仍可手动输入族名，不至于
/// 让这个功能彻底不可用。
Widget _fontFamilyRow(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged, {
  required List<String> fonts,
}) {
  return Builder(
    builder: (context) {
      final theme = Theme.of(context);
      final current = s.subtitleFontFamily.trim();
      return InkWell(
        onTap: () =>
            pickSubtitleFontFamily(context, s, onChanged, fonts: fonts),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
          child: Row(
            children: [
              Icon(
                Icons.font_download_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '字幕字体',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      current.isEmpty ? '系统默认（自动）' : current,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> pickSubtitleFontFamily(
  BuildContext context,
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged, {
  required List<String> fonts,
}) async {
  final theme = Theme.of(context);
  final current = s.subtitleFontFamily.trim();
  final picked = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      // 系统字体动辄 200+ 项，没有搜索就只能靠肉眼翻。
      var query = '';
      return StatefulBuilder(
        builder: (dynamicContext, setLocal) {
          final filtered = query.isEmpty
              ? fonts
              : [
                  for (final f in fonts)
                    if (f.toLowerCase().contains(query.toLowerCase())) f,
                ];
          return AlertDialog(
            title: const Text('字幕字体'),
            contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 20),
                      hintText: '搜索字体族名',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setLocal(() => query = value),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView(
                      children: [
                        ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.auto_awesome_rounded,
                            size: 20,
                          ),
                          title: const Text('系统默认（自动）'),
                          subtitle: const Text('跟随设备上软链进来的 CJK 字体'),
                          trailing: current.isEmpty
                              ? Icon(
                                  Icons.check_rounded,
                                  color: theme.colorScheme.primary,
                                )
                              : null,
                          onTap: () => Navigator.of(dialogContext).pop(''),
                        ),
                        const Divider(height: 1),
                        if (fonts.isEmpty)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(8, 16, 8, 0),
                            child: Text(
                              '当前环境没有报告可用字体族。可点下方「手动输入」直接填字体族名。',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        for (final font in filtered)
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.text_fields_rounded,
                              size: 20,
                            ),
                            title: Text(
                              font,
                              style: const TextStyle(fontSize: 14),
                            ),
                            trailing: font == current
                                ? Icon(
                                    Icons.check_rounded,
                                    color: theme.colorScheme.primary,
                                  )
                                : null,
                            onTap: () => Navigator.of(dialogContext).pop(font),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  final typed = await promptSubtitleFontFamily(
                    dialogContext,
                    current,
                  );
                  if (typed == null || !dialogContext.mounted) return;
                  Navigator.of(dialogContext).pop(typed);
                },
                child: const Text('手动输入'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
            ],
          );
        },
      );
    },
  );
  if (picked == null) return;
  onChanged(s.copyWith(subtitleFontFamily: picked.trim()));
}

Future<String?> promptSubtitleFontFamily(BuildContext context, String initial) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: const Text('字体族名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '如 Noto Sans CJK SC',
            helperText: '要填字体**内部**的族名，不是文件名',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      );
    },
  );
}

Widget _subtitleColorRow(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                '字幕字体颜色',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
              ),
            ),
            for (final color in _subtitleColorPresets)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: GestureDetector(
                  onTap: () => onChanged(s.copyWith(subtitleColor: color)),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.toARGB32() == s.subtitleColor.toARGB32()
                            ? theme.colorScheme.primary
                            : Colors.white.withValues(alpha: 0.25),
                        width: color.toARGB32() == s.subtitleColor.toARGB32()
                            ? 3
                            : 1,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

List<Widget> _skipItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    _switchTile(
      icon: Icons.skip_next_rounded,
      title: '显示「跳过片头」按钮',
      subtitle: '需要服务端返回片头时间点',
      value: s.showSkipIntroButton,
      onChanged: (v) => onChanged(s.copyWith(showSkipIntroButton: v)),
    ),
    _switchTile(
      icon: Icons.fast_forward_rounded,
      title: '直接跳过片头',
      subtitle: '不显示按钮，自动跳过',
      value: s.autoSkipIntro,
      onChanged: (v) => onChanged(s.copyWith(autoSkipIntro: v)),
    ),
    PlayerSliderTile(
      label: '客户端侧跳过片头（秒）',
      value: s.clientSkipIntroSeconds.toDouble(),
      min: 0,
      max: 180,
      divisions: 36,
      display: '${s.clientSkipIntroSeconds}',
      hint: '服务端没有返回片头时间点时使用；设为 0 禁用',
      onChanged: (v) =>
          onChanged(s.copyWith(clientSkipIntroSeconds: v.round())),
    ),
    PlayerSliderTile(
      label: '显示「下一集」（秒）',
      value: s.showNextEpisodeSeconds.toDouble(),
      min: 0,
      max: 120,
      divisions: 24,
      display: '${s.showNextEpisodeSeconds}',
      hint: '临近结束时提前多久显示「下一集」；设为 0 禁用',
      onChanged: (v) =>
          onChanged(s.copyWith(showNextEpisodeSeconds: v.round())),
    ),
  ];
}

// ---------------------------------------------------------------------------
// MPV / 解码渲染
// ---------------------------------------------------------------------------

List<Widget> _decodeItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    PlayerChoiceTile<HwDecMode>(
      title: '默认解码方式',
      value: s.hwDec.effective,
      options: HwDecMode.available,
      labelOf: (v) => v.label,
      hint: SystemChannel.isIOS
          ? '自动选择硬件解码，遇到黑屏可切换为软件解码'
          : '直通性能最好；遇到花屏/黑屏可切「拷贝」或「软件解码」对比',
      onChanged: (v) => onChanged(s.copyWith(hwDec: v)),
    ),
    _switchTile(
      icon: Icons.graphic_eq_rounded,
      title: '音频优先使用软解',
      subtitle: '对部分设备的音频解码兼容性更好',
      value: s.audioSoftwareDecode,
      onChanged: (v) => onChanged(s.copyWith(audioSoftwareDecode: v)),
    ),
    _switchTile(
      icon: Icons.headphones_rounded,
      title: '强制输出立体声',
      subtitle: '多声道设备不兼容时自动降混',
      value: s.forceStereoAudio,
      onChanged: (v) => onChanged(s.copyWith(forceStereoAudio: v)),
    ),
    _switchTile(
      icon: Icons.format_color_fill_rounded,
      title: 'Use YUV420',
      subtitle: '修复部分编码的黑屏问题（会略降画质）',
      value: s.useYuv420,
      onChanged: (v) => onChanged(s.copyWith(useYuv420: v)),
    ),
    _hintTextBuilder('解码方式可以播放中热切换，其余项在下一次起播时生效。'),
  ];
}

List<Widget> _renderItems(
  PlayerSettings s,
  ValueChanged<PlayerSettings> onChanged,
) {
  return [
    PlayerChoiceTile<VideoScaleMode>(
      title: '视频放大算法',
      value: s.videoScale,
      options: VideoScaleMode.values,
      labelOf: (v) => v.label,
      hint: 'lanczos 以上更锐利，但 GPU 开销明显增加',
      onChanged: (v) => onChanged(s.copyWith(videoScale: v)),
    ),
    PlayerChoiceTile<VideoScaleMode>(
      title: '视频缩小算法',
      value: s.videoDownscale,
      options: VideoScaleMode.values,
      labelOf: (v) => v.label,
      onChanged: (v) => onChanged(s.copyWith(videoDownscale: v)),
    ),
    _switchTile(
      icon: Icons.grain_rounded,
      title: 'Enable deband',
      subtitle: '消除渐变区域色带，动画天空/光束效果明显',
      value: s.deband.enabled,
      onChanged: (v) =>
          onChanged(s.copyWith(deband: v ? DebandMode.on : DebandMode.off)),
    ),
    if (!SystemChannel.isIOS)
      _switchTile(
        icon: Icons.auto_awesome_rounded,
        title: "使用 'gpu-next' 渲染视频",
        subtitle: '禁用则用 gpu；色彩管理更强但对驱动要求更高',
        value: s.gpuNextRendering,
        onChanged: (v) => onChanged(s.copyWith(gpuNextRendering: v)),
      ),
  ];
}

// ---------------------------------------------------------------------------
// 双栏设置页用的分项列表
// ---------------------------------------------------------------------------
//
// 横屏 / 平板上设置页是「左栏导航 + 右栏内容」（见 SettingsSplitView）：
// 这时不再需要「播放器设置 → 点进去 → 子页」这两级——左栏直接把 8 个分项
// 铺开，和设计约定的设置页一致。桌面级的窗口宽度足够这么排。
//
// 注意这里复用 `_gestureItems` 等同一批构建函数：单栏形态（手机竖屏、
// 播放器抽屉里）与双栏形态必须**共用同一份 UI 定义**，否则两边会各自
// 漂移，出现「这个开关只在某一处存在」的问题。

List<SettingsSplitEntry> buildPlayerSettingsEntries({
  required ValueNotifier<PlayerSettings> draft,
  required ValueChanged<PlayerSettings>? onChanged,
  List<String> fonts = const [],
}) {
  void mutate(PlayerSettings next) {
    if (draft.value == next) return;
    draft.value = next;
    onChanged?.call(next);
  }

  Widget pane(
    List<Widget> Function(PlayerSettings, ValueChanged<PlayerSettings>) items,
  ) {
    return ValueListenableBuilder<PlayerSettings>(
      valueListenable: draft,
      builder: (context, settings, _) => ListView(
        padding: EdgeInsets.fromLTRB(
          8,
          4,
          8,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: items(settings, mutate),
      ),
    );
  }

  return [
    SettingsSplitEntry(
      section: '交互和界面',
      icon: Icons.touch_app_rounded,
      title: '手势与双击',
      subtitle: '点击 / 双击 / 长按 / 滑动',
      builder: (_) => pane(_gestureItems),
    ),
    SettingsSplitEntry(
      icon: Icons.tune_rounded,
      title: '控制栏与杂项',
      subtitle: '时间、电量、缓冲速度、方向、小窗',
      builder: (_) => pane(_miscItems),
    ),
    SettingsSplitEntry(
      section: '播放器',
      icon: Icons.movie_rounded,
      title: '播放与缓存',
      subtitle: '章节按钮 · 音量增益 · 缓存大小与时长',
      builder: (_) => pane(_playbackItems),
    ),
    SettingsSplitEntry(
      icon: Icons.subtitles_rounded,
      title: '字幕样式',
      subtitle: '字号 · 字体 · 颜色 · 描边 · 阴影',
      builder: (_) => pane(
        (settings, onChanged) =>
            _subtitleItems(settings, onChanged, fonts: fonts),
      ),
    ),
    SettingsSplitEntry(
      icon: Icons.skip_next_rounded,
      title: '跳过片头片尾',
      subtitle: '片头按钮 · 自动跳过 · 下一集提示',
      builder: (_) => pane(_skipItems),
    ),
    SettingsSplitEntry(
      section: 'MPV 播放器',
      icon: Icons.memory_rounded,
      title: '解码',
      subtitle: '硬解 / 软解 · 音频 · YUV420',
      builder: (_) => pane(_decodeItems),
    ),
    SettingsSplitEntry(
      icon: Icons.gradient_rounded,
      title: '渲染与画面',
      subtitle: '放大/缩小算法 · deband · gpu-next',
      builder: (_) => pane(_renderItems),
    ),
  ];
}

// ---------------------------------------------------------------------------
// 侧边栏形态：完整播放器设置（「更多播放器设置」）
// ---------------------------------------------------------------------------
//
// 为什么不再 push 一整页
// ----------------------
// 整页会盖满屏幕：横屏下它按竖屏排版被拉成两倍宽，而且**必须**先退出全屏
// 再转竖屏才能看——用户在全屏里想改一项缓存/跳过片头，代价是先被踢回小窗。
// 而播放器设置的每一项都是「改了要立刻看画面」的：缓存、解码、缩放、
// 字幕样式、deband 全是热生效的。
//
// 所以它改成和抽屉同一个形态：右侧浮层，左边画面完整可见，改完直接看到
// 效果。内容仍是**全部 8 组**（不是抽屉那 6 个常用项），分组标题 + 全展开，
// 一列滚到底。
class PlayerSettingsSheet extends StatefulWidget {
  const PlayerSettingsSheet({
    super.key,
    required this.settings,
    this.onChanged,
    this.availableFonts = const [],
  });

  final PlayerSettings settings;
  final ValueChanged<PlayerSettings>? onChanged;
  final List<String> availableFonts;

  @override
  State<PlayerSettingsSheet> createState() => _PlayerSettingsSheetState();
}

class _PlayerSettingsSheetState extends State<PlayerSettingsSheet> {
  late final ValueNotifier<PlayerSettings> _draft = ValueNotifier(
    widget.settings,
  );

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: SafeArea(
        left: false,
        child: ValueListenableBuilder<PlayerSettings>(
          valueListenable: _draft,
          builder: (context, settings, _) {
            void mutate(PlayerSettings next) {
              if (_draft.value == next) return;
              _draft.value = next;
              widget.onChanged?.call(next);
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '更多播放器设置',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        tooltip: '关闭',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.only(
                      bottom: 20 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      _sectionHeader(context, '交互和界面'),
                      ..._gestureItems(settings, mutate),
                      ..._miscItems(settings, mutate),
                      _sectionHeader(context, '播放器'),
                      ..._playbackItems(settings, mutate),
                      ..._subtitleItems(
                        settings,
                        mutate,
                        fonts: widget.availableFonts,
                      ),
                      ..._skipItems(settings, mutate),
                      _sectionHeader(context, 'MPV 播放器'),
                      ..._decodeItems(settings, mutate),
                      ..._renderItems(settings, mutate),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 延迟求值的小工具
// ---------------------------------------------------------------------------
//
// 上面几个 `_xxxItems` 是纯函数（没有 BuildContext），但小节标题与说明
// 需要主题色。做成「返回 Widget 的函数」而不是「Widget 实例」，
// 这样 context 在真正 build 时才拿得到。

Widget _groupTitleLabel(String text) =>
    _Deferred(builder: (context) => _groupTitle(context, text));

Widget _hintTextBuilder(String text) =>
    _Deferred(builder: (context) => _hintText(context, text));

class _Deferred extends StatelessWidget {
  const _Deferred({required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => builder(context);
}
