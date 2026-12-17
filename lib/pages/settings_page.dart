import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../data/player_settings.dart';
import '../data/settings_store.dart';
import '../data/system_channel.dart';
import '../player/playback_controller.dart' show VideoFit;
import '../theme.dart' show AppThemeMode;
import '../widgets/danmaku_settings_sheet.dart' show showDanmakuSettingsDialog;
import '../widgets/settings_split_view.dart';
import 'about_settings_page.dart';
import 'player_settings_page.dart';
import 'theme_settings_page.dart';

/// 设置页。
///
/// ## 形态随窗口宽度切换
///
/// * **横屏 / 平板（≥ 840dp）**：左栏是分好组的导航项，右栏是选中项的完整
///   内容（[SettingsSplitView]）。这是设计约定（参考设计）在横屏下的样子，
///   也是 MD3「list-detail」的推荐布局——设置项本身不长，但**项数很多**，
///   并排两栏能让用户一屏看到「有哪些设置」和「当前这一项具体是什么」。
/// * **手机竖屏**：仍是一列入口，点进去是一个独立页面。竖屏上并排两栏会把
///   每项压到 150dp 以下，反而更难用。
///
/// 两种形态**共用同一份条目定义**：条目列表在 [build] 里构造一次，交给
/// [SettingsSplitView] 决定怎么摆。这样不会出现「横屏有的项竖屏没有」。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.embedded = false});

  /// 嵌在别的壳里（服务器页的「设置」tab）时不画标题栏。
  final bool embedded;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// 播放器设置的编辑草稿。
  ///
  /// 与播放器页共用 `PlayerSettings` 的同一份定义；这里每改一项就立刻
  /// 落盘（[SettingsStore.update]），没有「确定」按钮。
  ///
  /// 用可空 + `didChangeDependencies` 初始化而不是 `late final`：
  /// 后者在字段初始化器里读 `context`，一旦页面在首次 build 之前就被
  /// 销毁（快速返回、测试里直接 dispose），`dispose()` 会触发一次
  /// 「未初始化的 late 变量」异常。
  ValueNotifier<PlayerSettings>? _draft;

  /// libass 可用的字体族名（字幕字体下拉的数据源）。
  ///
  /// 首次进入时从原生枚举一次；拿不到就退回 mpv 报的 `sub-fonts`，
  /// 再不行还有「手动输入族名」这条路（见播放器设置页的字体行）。
  List<String> _fonts = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadFonts());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _draft ??= ValueNotifier(AppScope.of(context).settings.value.player);
  }

  Future<void> _loadFonts() async {
    final fonts = await SystemChannel.fontFamilies();
    if (!mounted) return;
    setState(() => _fonts = fonts);
  }

  @override
  void dispose() {
    _draft?.dispose();
    super.dispose();
  }

  void _applyPlayer(PlayerSettings next) {
    final store = AppScope.of(context).settings;
    unawaited(store.update(store.value.copyWith(player: next)));
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).settings;
    final draft = _draft ??= ValueNotifier(store.value.player);

    return ValueListenableBuilder<AppSettings>(
      valueListenable: store,
      builder: (context, settings, _) {
        final entries = <SettingsSplitEntry>[
          SettingsSplitEntry(
            section: '外观',
            icon: Icons.palette_rounded,
            title: '主题与色彩',
            subtitle:
                '${settings.accent.label} · ${_modeLabel(settings.themeMode)}'
                '${settings.useDynamicColor ? ' · 动态色彩' : ''}',
            builder: (_) => const ThemeSettingsPage(embedded: true),
          ),
          // 播放器的 8 个分项直接铺开（见 `buildPlayerSettingsEntries`）。
          ...buildPlayerSettingsEntries(
            draft: draft,
            onChanged: _applyPlayer,
            fonts: _fonts,
          ),
          SettingsSplitEntry(
            section: '通用',
            icon: Icons.subtitles_rounded,
            title: '弹幕设置',
            subtitle: settings.danmaku.enabled
                ? '已开启 · 字号 ${(settings.danmaku.fontSizeScale * 100).round()}%'
                : '已关闭',
            builder: (_) => _DanmakuPane(store: store),
          ),
          SettingsSplitEntry(
            icon: Icons.play_circle_outline_rounded,
            title: '自动续播',
            subtitle: '打开视频时从上次的位置继续',
            builder: (_) => SettingsSwitchPane(
              children: [
                SettingsPaneSwitch(
                  icon: Icons.play_circle_outline_rounded,
                  title: '自动续播',
                  subtitle: '打开视频时从上次的位置继续',
                  value: settings.autoResume,
                  onChanged: (value) => unawaited(
                    store.update(settings.copyWith(autoResume: value)),
                  ),
                ),
              ],
            ),
          ),
          SettingsSplitEntry(
            icon: Icons.insights_rounded,
            title: '诊断面板',
            subtitle: '解码器、丢帧、缓冲等实时数据',
            builder: (_) => SettingsSwitchPane(
              children: [
                SettingsPaneSwitch(
                  icon: Icons.insights_rounded,
                  title: '默认显示诊断面板',
                  subtitle: '显示解码器、丢帧、缓冲等实时数据',
                  value: settings.showStatsByDefault,
                  onChanged: (value) => unawaited(
                    store.update(settings.copyWith(showStatsByDefault: value)),
                  ),
                ),
              ],
            ),
          ),
          SettingsSplitEntry(
            section: '画面',
            icon: Icons.aspect_ratio_rounded,
            title: '画面缩放',
            subtitle: settings.player.videoFit.label,
            builder: (_) => SettingsPaneChoice<VideoFit>(
              title: '画面缩放',
              value: settings.player.videoFit,
              options: VideoFit.values,
              labelOf: (fit) => fit.label,
              onChanged: (fit) => unawaited(
                store.update(
                  settings.copyWith(
                    player: settings.player.copyWith(videoFit: fit),
                  ),
                ),
              ),
            ),
          ),
          SettingsSplitEntry(
            section: '关于',
            icon: Icons.info_outline_rounded,
            title: '关于',
            subtitle: 'AniLink Player',
            builder: (_) => const AboutSettingsPane(),
          ),
        ];

        return SettingsSplitView(
          title: '设置',
          entries: entries,
          embedded: widget.embedded,
        );
      },
    );
  }

  static String _modeLabel(AppThemeMode mode) => switch (mode) {
    AppThemeMode.light => '浅色',
    AppThemeMode.dark => '深色',
    AppThemeMode.system => '自动',
  };
}

/// 弹幕设置面板：总开关 + 一屏常用项，深度设置仍走原来的对话框。
///
/// 为什么不把整个弹幕设置表单搬进这里：那张表单有二十多项（色板、
/// 描边、透明度、速度、显示区域……），嵌进双栏右栏会是极长的一列，
/// 而它在播放页里是「边看边调」的，本来就更适合对话框。
class _DanmakuPane extends StatelessWidget {
  const _DanmakuPane({required this.store});

  final SettingsStore store;

  @override
  Widget build(BuildContext context) {
    final settings = store.value;
    final danmaku = settings.danmaku;
    return SettingsSwitchPane(
      children: [
        SettingsPaneSwitch(
          icon: Icons.subtitles_rounded,
          title: '开启弹幕',
          subtitle: '关闭后播放页不再拉取与渲染弹幕',
          value: danmaku.enabled,
          onChanged: (value) => unawaited(
            store.update(
              settings.copyWith(danmaku: danmaku.copyWith(enabled: value)),
            ),
          ),
        ),
        SettingsPaneSwitch(
          icon: Icons.speed_rounded,
          title: '显示滚动弹幕',
          subtitle: '关闭后只显示顶部/底部固定弹幕',
          value: danmaku.showScroll,
          onChanged: (value) => unawaited(
            store.update(
              settings.copyWith(danmaku: danmaku.copyWith(showScroll: value)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          child: OutlinedButton.icon(
            onPressed: () => showDanmakuSettingsDialogFromSettings(context),
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('打开完整弹幕设置'),
          ),
        ),
      ],
    );
  }
}

/// 便捷包装：从设置页打开弹幕设置对话框并把结果落盘。
Future<void> showDanmakuSettingsDialogFromSettings(BuildContext context) async {
  final store = AppScope.of(context).settings;
  final current = store.value;
  final updated = await showDanmakuSettingsDialog(
    context,
    settings: current.danmaku,
    danmakuCount: 0,
  );
  if (updated == null) return;
  await store.update(current.copyWith(danmaku: updated));
}
