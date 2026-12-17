import 'package:flutter/material.dart';

import '../pages/trending_board_page.dart' show SecondaryAppBar;
import '../utils/breakpoints.dart';

/// 一条设置页的「导航项」：左栏一行 + 右栏一整页内容。
class SettingsSplitEntry {
  const SettingsSplitEntry({
    required this.icon,
    required this.title,
    required this.builder,
    this.subtitle,
    this.section,
  });

  final IconData icon;
  final String title;

  /// 一句话副标题（可空）。放在左栏标题下方与右栏页头里。
  final String? subtitle;

  /// 分组名（左栏里以小节标题出现，如「播放器」「MPV 播放器」）。
  final String? section;

  /// 右栏内容。窄屏下它会作为独立页面被 push。
  final WidgetBuilder builder;
}

/// 设置页的双栏骨架（横屏 / 平板）。
///
/// ## 为什么要双栏
///
/// 设计约定（参考设计）在横屏下从来不是「一列列表铺满整屏」：
/// 左边是导航列表、右边是选中项的完整内容，两栏并排（见它的
/// `SettingsHostScreen` + `SettingsPage` 的 split 布局）。理由是**横屏的
/// 宽度是白给的**：一列设置项在 2560×1440 上会被拉成一条两千多 dp 宽的
/// 细带，左边标题、右边开关，中间隔着一整个屏幕，读一项要来回扫。
///
/// 窄屏（< 840dp）保持原来的「列表 → 点进去」两级导航：手机竖屏上并排
/// 两栏会把每一项压到 150dp 以下，反而更难用。
///
/// 断点用 [WindowSizeClass.useTwoPane]（840dp），与详情页双栏同一个值，
/// 保证「同一台设备上，各个页面在同一个宽度切换形态」。
class SettingsSplitView extends StatefulWidget {
  const SettingsSplitView({
    super.key,
    required this.title,
    required this.entries,
    this.initialIndex = 0,
    this.navWidth = 320,
    this.embedded = false,
  });

  final String title;
  final List<SettingsSplitEntry> entries;
  final int initialIndex;
  final double navWidth;

  /// 嵌在别的壳里（例如服务器页的「设置」tab）时不再自带 `Scaffold`，
  /// 也不画标题栏——否则同一屏会出现两条标题和一个多余的返回箭头。
  final bool embedded;

  @override
  State<SettingsSplitView> createState() => _SettingsSplitViewState();
}

class _SettingsSplitViewState extends State<SettingsSplitView> {
  late int _index = widget.initialIndex.clamp(
    0,
    widget.entries.isEmpty ? 0 : widget.entries.length - 1,
  );

  @override
  Widget build(BuildContext context) {
    final wide = windowSizeOf(context).useTwoPane;
    if (!wide) return _buildNarrow(context);

    final entry = widget.entries[_index.clamp(0, widget.entries.length - 1)];
    final split = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: widget.navWidth, child: _buildNav(context)),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: Theme.of(context).dividerColor,
        ),
        Expanded(child: _buildContent(context, entry)),
      ],
    );
    if (widget.embedded) return split;
    return Scaffold(
      appBar: const SecondaryAppBar(title: '设置', showHome: false),
      body: split,
    );
  }

  /// 窄屏：一列入口，点进去 push 一个独立页面。
  Widget _buildNarrow(BuildContext context) {
    final list = ListView(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (var i = 0; i < widget.entries.length; i++) ...[
          if (_showSectionHeader(i)) _sectionLabel(widget.entries[i].section!),
          _navRow(
            context,
            widget.entries[i],
            i,
            selected: false,
            onTap: () {
              final entry = widget.entries[i];
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (pageContext) => Scaffold(
                    appBar: SecondaryAppBar(
                      title: entry.title,
                      showHome: false,
                    ),
                    body: entry.builder(pageContext),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
    if (widget.embedded) return list;
    return Scaffold(
      appBar: const SecondaryAppBar(title: '设置', showHome: false),
      body: list,
    );
  }

  bool _showSectionHeader(int index) {
    final section = widget.entries[index].section;
    if (section == null || section.isEmpty) return false;
    if (index == 0) return true;
    return widget.entries[index - 1].section != section;
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildNav(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: EdgeInsets.only(
        top: 8,
        bottom: 16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (var i = 0; i < widget.entries.length; i++) ...[
          if (_showSectionHeader(i)) _sectionLabel(widget.entries[i].section!),
          _navRow(
            context,
            widget.entries[i],
            i,
            selected: i == _index,
            onTap: () => setState(() => _index = i),
            scheme: scheme,
          ),
        ],
      ],
    );
  }

  /// 左栏的一行。
  ///
  /// 选中态用「primary 12% 药丸 + primary 图标/文字」而不是整行高亮：
  /// 设计约定的左栏就是这种「一个圆角块套住图标与文字」的样式，
  /// 整行高亮在长列表里会显得像一条被选中的表格行。
  Widget _navRow(
    BuildContext context,
    SettingsSplitEntry entry,
    int index, {
    required bool selected,
    required VoidCallback onTap,
    ColorScheme? scheme,
  }) {
    final colors = scheme ?? Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  entry.icon,
                  size: 20,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? colors.primary : colors.onSurface,
                        ),
                      ),
                      if (entry.subtitle != null &&
                          entry.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          entry.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.primary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 右栏：页头（标题 + 副标题）+ 内容。
  ///
  /// 页头是必要的：双栏里左栏的选中态只说明「选了哪一项」，
  /// 右栏如果直接从第一行设置项开始，滚动之后就看不出自己停在哪一页了。
  Widget _buildContent(BuildContext context, SettingsSplitEntry entry) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (entry.subtitle != null && entry.subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  entry.subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          // 内容自带 ListView，这里不再套滚动容器。
          child: KeyedSubtree(
            key: ValueKey('settings-pane-${entry.title}'),
            child: entry.builder(context),
          ),
        ),
      ],
    );
  }
}

/// 双栏设置页里「一屏开关」的最小实现。
///
/// 某些分组只有一个布尔项（自动续播、诊断面板），单独写一个文件不值得；
/// 这里给一个与 `SwitchListTile` 一致的样式，供各处复用。
class SettingsSwitchPane extends StatelessWidget {
  const SettingsSwitchPane({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        8,
        4,
        8,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: children,
    );
  }
}

/// 面板里用的分组标题（与播放器设置页的 `_sectionTitle` 同款）。
class SettingsPaneLabel extends StatelessWidget {
  const SettingsPaneLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Text(
        text,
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

/// 供 `PlayerSettings` 之外的分组复用：一行开关。
class SettingsPaneSwitch extends StatelessWidget {
  const SettingsPaneSwitch({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SwitchListTile(
      value: value,
      onChanged: enabled ? onChanged : null,
      secondary: Icon(
        icon,
        size: 22,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 12,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 面板里的单选列表（画面缩放、多版本策略这类）。
class SettingsPaneChoice<T> extends StatelessWidget {
  const SettingsPaneChoice({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.labelOf,
    required this.onChanged,
    this.subtitleOf,
  });

  final String title;
  final T value;
  final List<T> options;
  final String Function(T) labelOf;
  final String Function(T)? subtitleOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsPaneLabel(title),
        for (final option in options)
          ListTile(
            leading: Icon(
              option == value
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: option == value
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
            title: Text(
              labelOf(option),
              style: const TextStyle(fontSize: 14.5),
            ),
            subtitle: subtitleOf == null
                ? null
                : Text(
                    subtitleOf!(option),
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
            onTap: () => onChanged(option),
          ),
      ],
    );
  }
}
