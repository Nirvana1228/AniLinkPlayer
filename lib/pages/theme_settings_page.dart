import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_scope.dart';
import '../data/settings_store.dart';
import '../data/system_channel.dart';
import '../design/design_tokens.dart';
import '../theme.dart';
import '../utils/motion.dart';
import 'trending_board_page.dart';

/// 主题与色彩。
///
/// ## 分组原则：带预览的那组必须是「颜色」
///
/// 白天/夜间只有**三个互斥取值**，用户不需要看预览就知道「深色 = 黑的」；
/// 挤成三张手机预览卡占掉的半屏空间，反而让真正需要预览的东西
/// ——**六种主题色**——只能排成一排小圆点，看不出「选中这个色以后
/// App 长什么样」。
///
/// 所以这里反过来：
/// * **主题色**用一排缩微界面卡片（每张用它自己的 accent 实拍一遍
///   首页长什么样），点哪张整机就变成哪张；
/// * **外观模式**收进一个下拉框，选中项旁边带当前模式的小图标。
///
/// 每一项都**立即生效并落盘**，没有「确定」按钮——调外观是试错过程，
/// 多一步确认只会让用户不敢点。
class ThemeSettingsPage extends StatefulWidget {
  const ThemeSettingsPage({super.key, this.embedded = false});

  /// 只渲染内容、不带 `Scaffold`/`AppBar`。
  ///
  /// 双栏设置页（[SettingsSplitView]）的右栏需要「纯内容」：它自己已经有
  /// 页头和导航栏，再嵌一层 AppBar 会在同一屏出现两个标题和一个返回箭头。
  final bool embedded;

  @override
  State<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends State<ThemeSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).settings;
    final theme = Theme.of(context);

    final content = ValueListenableBuilder<AppSettings>(
      valueListenable: store,
      builder: (context, settings, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            // 界面风格排在最前面：它决定「面」的材质与几何，
            // 比主题色更底层——先定是 MD3 还是玻璃，再定用什么颜色。
            _sectionLabel(theme, '界面风格'),
            const SizedBox(height: 12),
            _buildStyleCards(store, settings),

            const SizedBox(height: 24),
            _sectionLabel(theme, '主题色'),
            const SizedBox(height: 12),
            _buildAccentCards(store, settings),

            const SizedBox(height: 20),
            _sectionLabel(theme, '外观模式'),
            const SizedBox(height: 10),
            _buildModeDropdown(store, settings),

            const SizedBox(height: 20),
            Divider(color: theme.dividerColor),
            const SizedBox(height: 4),

            _switchTile(
              store,
              settings,
              icon: Icons.palette_rounded,
              title: '动态色彩',
              subtitle: SystemChannel.supportsDynamicColor
                  ? '使用系统壁纸强调色（Android 12+）'
                  : '当前系统版本不支持（需 Android 12 以上）',
              value: settings.useDynamicColor,
              enabled: SystemChannel.supportsDynamicColor,
              onChanged: (value) => settings.copyWith(useDynamicColor: value),
            ),
            _switchTile(
              store,
              settings,
              icon: Icons.contrast_rounded,
              title: 'AMOLED 纯黑背景',
              subtitle: '深色模式使用纯黑背景，省电但不等于系统高对比度模式',
              value: settings.highContrastDark,
              onChanged: (value) => settings.copyWith(highContrastDark: value),
            ),
            _switchTile(
              store,
              settings,
              icon: Icons.auto_awesome_rounded,
              title: '条目详情页使用动态主题',
              subtitle: '根据封面生成强调色，标题与按钮跟随番剧配色',
              value: settings.detailDynamicTheme,
              onChanged: (value) =>
                  settings.copyWith(detailDynamicTheme: value),
            ),
            _switchTile(
              store,
              settings,
              icon: Icons.gradient_rounded,
              title: '条目详情页动态渐变背景',
              subtitle: '根据封面生成动态渐变背景。开启后可能导致设备发热和耗电增加',
              value: settings.detailDynamicGradient,
              onChanged: (value) =>
                  settings.copyWith(detailDynamicGradient: value),
            ),
          ],
        );
      },
    );

    if (widget.embedded) return content;
    return Scaffold(
      appBar: const SecondaryAppBar(title: '主题与色彩', showHome: false),
      body: content,
    );
  }

  // ---- 界面风格：两张并排的缩微对比卡 ----

  /// 风格选择也用「实拍预览」而不是文字单选。
  ///
  /// 规格参考设计约定的 `SettingsUiStyleSelector`：
  /// * 两张 tile 横排，间距 12dp，外 padding 左右 12 / 上下 8；
  /// * 预览框 `aspectRatio 0.78`，选中时整体从 0.97 放大到 1.0；
  /// * 边框粗细 1 → 2.5dp 联动（不是换色那么简单）；
  /// * 右上角 22dp 勾选角标，`scale 0.6→1.0` + 透明度渐显；
  /// * 标题下带「预览」小徽章（仅玻璃风格），再下面是一句两行说明；
  /// * 切换时有触觉反馈，语义角色是 RadioButton。
  Widget _buildStyleCards(SettingsStore store, AppSettings settings) {
    final dark = _previewDark(settings);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            '选择界面的几何与材质语言。两种风格的圆角、间距与材质不同，切换后整体界面会立即更新。',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final style in UiStyle.values) ...[
              Expanded(
                child: _StylePreviewCard(
                  style: style,
                  accent: settings.accent.colorFor(
                    dark ? Brightness.dark : Brightness.light,
                  ),
                  dark: dark,
                  selected: style == settings.uiStyle,
                  onTap: () {
                    if (style == settings.uiStyle) return;
                    HapticFeedback.selectionClick();
                    unawaited(store.update(settings.copyWith(uiStyle: style)));
                  },
                ),
              ),
              if (style != UiStyle.values.last) const SizedBox(width: 12),
            ],
          ],
        ),
      ],
    );
  }

  Widget _sectionLabel(ThemeData theme, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: theme.colorScheme.primary,
      ),
    );
  }

  // ---- 外观模式：下拉框 ----

  /// 当前模式下预览卡该按明还是暗来画。
  bool _previewDark(AppSettings settings) {
    return switch (settings.themeMode) {
      AppThemeMode.light => false,
      AppThemeMode.dark => true,
      // 「跟随系统」在没法探测系统明暗之前的保守取值：画深的。
      // 与建主题时的默认一致，不会出现「预览是白的、实际是黑的」。
      AppThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
  }

  Widget _buildModeDropdown(SettingsStore store, AppSettings settings) {
    return DropdownMenu<AppThemeMode>(
      // 用 key 强制重建：DropdownMenu 自己缓存选中项，store 更新后
      // 不重建会显示旧的标签。
      key: ValueKey(settings.themeMode),
      initialSelection: settings.themeMode,
      expandedInsets: EdgeInsets.zero,
      label: const Text('浅色 / 深色 / 跟随系统'),
      leadingIcon: Icon(_modeIcon(settings.themeMode), size: 20),
      dropdownMenuEntries: [
        for (final mode in AppThemeMode.values)
          DropdownMenuEntry<AppThemeMode>(
            value: mode,
            label: mode.label,
            leadingIcon: Icon(_modeIcon(mode), size: 18),
          ),
      ],
      onSelected: (mode) {
        if (mode == null) return;
        unawaited(store.update(settings.copyWith(themeMode: mode)));
      },
    );
  }

  static IconData _modeIcon(AppThemeMode mode) => switch (mode) {
    AppThemeMode.light => Icons.light_mode_rounded,
    AppThemeMode.dark => Icons.dark_mode_rounded,
    AppThemeMode.system => Icons.brightness_auto_rounded,
  };

  // ---- 主题色：一排缩微界面预览卡 ----

  Widget _buildAccentCards(SettingsStore store, AppSettings settings) {
    final dark = _previewDark(settings);

    return SizedBox(
      height: 148,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: AccentPreset.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final preset = AccentPreset.values[index];
          return _AccentPreviewCard(
            preset: preset,
            dark: dark,
            selected: preset == settings.accent,
            onTap: () =>
                unawaited(store.update(settings.copyWith(accent: preset))),
          );
        },
      ),
    );
  }

  // ---- 开关行 ----

  Widget _switchTile(
    SettingsStore store,
    AppSettings settings, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required AppSettings Function(bool) onChanged,
    bool enabled = true,
  }) {
    final theme = Theme.of(context);

    return SwitchListTile(
      value: value,
      // 设备不支持时禁用而不是隐藏：隐藏会让用户以为「这个 App 没这功能」，
      // 禁用 + 说明原因才是诚实的做法。
      onChanged: enabled
          ? (next) => unawaited(store.update(onChanged(next)))
          : null,
      contentPadding: EdgeInsets.zero,
      secondary: Icon(
        icon,
        size: 21,
        color: enabled
            ? theme.colorScheme.onSurfaceVariant
            : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 14.5,
          color: enabled ? null : theme.colorScheme.onSurfaceVariant,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.4,
            color: theme.colorScheme.onSurfaceVariant.withValues(
              alpha: enabled ? 1 : 0.6,
            ),
          ),
        ),
      ),
    );
  }
}

/// 一张主题色预览卡：用它自己的强调色「实拍」一遍首页缩微图。
///
/// 这是「有预览效果的主题切换」——用户点的不是一个色点，
/// 而是「点下去以后 App 会长成的样子」。
class _AccentPreviewCard extends StatelessWidget {
  const _AccentPreviewCard({
    required this.preset,
    required this.dark,
    required this.selected,
    required this.onTap,
  });

  final AccentPreset preset;

  /// 当前外观模式是不是深色（决定预览图画明还是画暗）。
  final bool dark;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = dark ? preset.dark : preset.light;

    return Semantics(
      button: true,
      selected: selected,
      label: preset.label,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 88,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.short,
                curve: AppMotion.enter,
                height: 116,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                    width: selected ? 2.4 : 1,
                  ),
                ),
                padding: const EdgeInsets.all(6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: CustomPaint(
                    painter: _SchemePreviewPainter(accent: accent, dark: dark),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(
                      Icons.check_circle_rounded,
                      size: 13,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    preset.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一张风格预览卡：把「MD3」和「液态玻璃」的差别画出来。
///
/// 差别必须一眼可见，否则这个选择器就是装饰：
/// * MD3 —— 实心卡片、小圆角（16）、无描边、扁平；
/// * 玻璃 —— 半透明卡片透出底色、大圆角（20）、边缘高光、按压缩放。
/// 一张风格预览卡。
///
/// 规格参考设计约定的 `UiStyleTile`：预览框比例 0.78、选中时整体放大
/// 0.97→1.0、边框 1→2.5dp 联动、右上角勾选角标 scale 0.6→1.0 渐显。
/// 这些动画不是装饰——它们是「我点中了」的唯一反馈，缺一个就会觉得
/// 卡顿或者没响应。
class _StylePreviewCard extends StatelessWidget {
  const _StylePreviewCard({
    required this.style,
    required this.accent,
    required this.dark,
    required this.selected,
    required this.onTap,
  });

  final UiStyle style;
  final Color accent;
  final bool dark;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = 20.0;

    return Semantics(
      button: true,
      selected: selected,
      label: style.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 全部使用**隐式动画**（AnimatedXxx）而不是
              // TweenAnimationBuilder：隐式动画的 State 挂在 Element 上，
              // 主题切换整树重建时 Element 保留、动画从**当前值**继续，
              // 永远不会从头重放。TweenAnimationBuilder 在「动画进行中
              // 恰逢主题切换导致父级重建」时可能被重创建——角标消失
              // 又出现，就是用户录屏里「来回闪两三次」的来源。
              //
              // 预览框：选中时从 0.97 放大到 1.0。
              //
              // 高度用固定值而不是 `aspectRatio`：宽屏上两个 tile
              // 各占半屏（560dp），按 0.78 比例算出来是 718dp 高，
              // 会把整页撑爆。固定 200dp 让任何宽度下预览都只是
              // 「一块缩微图」，比例随宽度略变但不会失控。
              AnimatedScale(
                scale: selected ? 1.0 : 0.97,
                duration: AppMotion.medium,
                curve: AppMotion.smoothSpring(),
                child: AnimatedContainer(
                  height: 200,
                  duration: AppMotion.medium,
                  curve: AppMotion.smoothSpring(),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: selected ? scheme.primary : scheme.outlineVariant,
                      width: selected ? 2.5 : 1,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: style.isGlass
                              ? _CleanPreviewMock(accent: accent)
                              : _MaterialPreviewMock(
                                  accent: accent,
                                  scheme: scheme,
                                ),
                        ),
                        // 勾选角标。
                        Positioned(
                          right: 6,
                          top: 6,
                          child: AnimatedOpacity(
                            opacity: selected ? 1 : 0,
                            duration: AppMotion.medium,
                            curve: AppMotion.smoothSpring(),
                            child: AnimatedScale(
                              scale: selected ? 1.0 : 0.6,
                              duration: AppMotion.medium,
                              curve: AppMotion.smoothSpring(),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: scheme.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      style.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: selected ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                  ),
                  if (style.isGlass) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        style.tagline,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                style.description,
                maxLines: 3,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MD3 缩微图：色调面板 + 药丸导航。///
/// 底 = `lerp(surface, primary, 0.08)`——这正是 M3 的「surface 带色相」
/// 特征：强调色渗进背景 8%，整块面板于是有了温度。
class _MaterialPreviewMock extends StatelessWidget {
  const _MaterialPreviewMock({required this.accent, required this.scheme});

  final Color accent;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final surface = Color.lerp(scheme.surface, accent, 0.08)!;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: surface,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _MockBar(
                widthFactor: 0.55,
                color: scheme.onSurface.withValues(alpha: 0.7),
                height: 8,
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      accent.withValues(alpha: 0.14),
                      scheme.surfaceContainer,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              _MockBar(
                widthFactor: 0.8,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                height: 6,
              ),
              const SizedBox(height: 6),
              _MockBar(
                widthFactor: 0.6,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                height: 6,
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: 18,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == 0
                              ? Color.alphaBlend(
                                  accent.withValues(alpha: 0.14),
                                  Colors.white,
                                )
                              : scheme.onSurfaceVariant.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 液态玻璃缩微图：中性画布 + 分组白卡 + 单一强调色 + 浮动胶囊栏。
///
/// 用**硬编码**的中性色而不是当前主题色：它要预览的是「另一个世界」
/// 长什么样，跟着当前主题走就预览不出来了。
class _CleanPreviewMock extends StatelessWidget {
  const _CleanPreviewMock({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final canvas = dark ? const Color(0xFF0E0E10) : const Color(0xFFF4F4F7);
    final card = dark ? const Color(0xFF1C1C1F) : Colors.white;
    final ink = dark ? const Color(0xFFECECF0) : const Color(0xFF1C1C1F);

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: canvas,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _MockBar(widthFactor: 0.45, color: ink, height: 9),
              const SizedBox(height: 6),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: card,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      const SizedBox(height: 5),
                      _MockBar(
                        widthFactor: 0.7,
                        color: ink.withValues(alpha: 0.55),
                        height: 5,
                      ),
                      const SizedBox(height: 5),
                      _MockBar(
                        widthFactor: 0.5,
                        color: ink.withValues(alpha: 0.3),
                        height: 5,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: card.withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: ink.withValues(alpha: 0.08),
                    width: 0.5,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == 0 ? accent : ink.withValues(alpha: 0.22),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MockBar extends StatelessWidget {
  const _MockBar({
    required this.widthFactor,
    required this.color,
    required this.height,
  });

  final double widthFactor;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: widthFactor,
      alignment: Alignment.centerLeft,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class _SchemePreviewPainter extends CustomPainter {
  _SchemePreviewPainter({required this.accent, required this.dark});

  final Color accent;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    final bg = dark ? const Color(0xFF111318) : const Color(0xFFF7F5F3);
    final cardBg = dark ? const Color(0xFF1D2027) : Colors.white;
    final textBg = dark ? const Color(0xFF2C313A) : const Color(0xFFE6E2DE);

    canvas.drawRect(rect, Paint()..color = bg);

    // 顶部大色块（模拟封面/横幅）。
    final headerRect = Rect.fromLTWH(
      size.width * 0.09,
      size.height * 0.07,
      size.width * 0.82,
      size.height * 0.30,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(headerRect, const Radius.circular(7)),
      Paint()..color = accent,
    );

    // 三行文字条。
    for (var i = 0; i < 3; i++) {
      final widthFactor = [0.66, 0.5, 0.4][i];
      final top = size.height * (0.45 + 0.09 * i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            size.width * 0.13,
            top,
            size.width * widthFactor,
            size.height * 0.045,
          ),
          const Radius.circular(3),
        ),
        Paint()..color = textBg,
      );
    }

    // 底部导航条 + 一个强调色胶囊。
    final navRect = Rect.fromLTWH(
      size.width * 0.09,
      size.height * 0.80,
      size.width * 0.82,
      size.height * 0.13,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(navRect, const Radius.circular(7)),
      Paint()..color = cardBg,
    );
    canvas.drawCircle(
      Offset(size.width * 0.22, navRect.center.dy),
      size.height * 0.028,
      Paint()..color = accent,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width * 0.32,
          navRect.center.dy - size.height * 0.028,
          size.width * 0.42,
          size.height * 0.056,
        ),
        const Radius.circular(14),
      ),
      Paint()..color = accent.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(_SchemePreviewPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.dark != dark;
}
