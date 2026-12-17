import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design/clean_palette.dart';
import 'design/design_tokens.dart';

/// 主题色预设。
///
/// 取值与网页端 `utils/themeColors.js` 一一对应（同一个 key、同一组色值），
/// 这样两端切到「青碧」时是同一个颜色。
///
/// **浅色与深色各一套**：网页端就是这么做的——浅色模式下的强调色要压暗
/// （`#c45d2b`），否则 `#e0804e` 在白底上对比度不足，按钮文字看不清；
/// 深色模式下要提亮，否则在深背景上发闷。只存一套色值再靠亮度滤镜
/// 硬调是调不准的（会偏色），所以这里老老实实存两张表。
enum AccentPreset {
  ember('ember', '赤陶', light: Color(0xFFC45D2B), dark: Color(0xFFE0804E)),
  ocean('ocean', '青碧', light: Color(0xFF1E7B6B), dark: Color(0xFF4EC9B5)),
  indigo('indigo', '靛蓝', light: Color(0xFF4F5BD5), dark: Color(0xFF7C86F0)),
  rose('rose', '樱花', light: Color(0xFFD94F70), dark: Color(0xFFF07A97)),
  violet('violet', '暮紫', light: Color(0xFF7C5CD6), dark: Color(0xFFA78BFA)),
  sky('sky', '海蓝', light: Color(0xFF0E86C8), dark: Color(0xFF5CB8EF));

  const AccentPreset(
    this.key,
    this.label, {
    required this.light,
    required this.dark,
  });

  /// 与网页端一致的稳定 key，用于持久化。
  final String key;
  final String label;

  /// 浅色模式下的强调色（网页端 `light.accent`）。
  final Color light;

  /// 深色模式下的强调色（网页端 `dark.accent`）。
  final Color dark;

  Color colorFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static AccentPreset fromKey(String? key) {
    for (final preset in AccentPreset.values) {
      if (preset.key == key) return preset;
    }
    return AccentPreset.ember;
  }
}

/// 主题模式：浅色 / 深色 / 跟随系统。
enum AppThemeMode {
  light('light', '浅色', ThemeMode.light),
  dark('dark', '深色', ThemeMode.dark),
  system('system', '自动', ThemeMode.system);

  const AppThemeMode(this.id, this.label, this.mode);

  final String id;
  final String label;
  final ThemeMode mode;

  static AppThemeMode fromId(String? id) {
    for (final value in AppThemeMode.values) {
      if (value.id == id) return value;
    }
    return AppThemeMode.system;
  }
}

/// 构建整套主题。
///
/// ## 两套风格走两条完全不同的配色路径
///
/// * **MD3** —— `ColorScheme.fromSeed` 生成 M3 色调板，但 surface 一族
///   被显式覆盖成中性灰。纯 seed 输出会带明显色相（偏粉/偏绿），
///   海报颜色会被背景污染。
/// * **液态玻璃** —— 一套固定的中性灰色板（`#F4F4F7` / `#0E0E10`），
///   只把强调色以 1%~2% 混进去。见 [CleanPalette]。
///
/// 排版同理：MD3 用 M3 默认 Typography，玻璃用一套「大字号 Bold + 负字距」
/// 的独立字阶。见 [CleanTypography]。
///
/// ## 组件圆角也必须跟着 token 走
///
/// `Card` / `Dialog` / `BottomSheet` / `Chip` / `InputDecoration` 这些框架
/// 组件的圆角写在主题里。如果只把自建组件换成 token 而漏掉这里，
/// 切到玻璃风格后会出现「自己画的卡片是 20dp，`showModalBottomSheet`
/// 弹出来还是 28dp 正圆弧」的割裂。
ThemeData buildTheme({
  required Brightness brightness,
  required AccentPreset accent,
  UiStyle uiStyle = UiStyle.material,
  Color? dynamicSeed,
  bool highContrastDark = false,
}) {
  final isDark = brightness == Brightness.dark;
  final tokens = tokensFor(uiStyle);
  final accentColor = dynamicSeed ?? accent.colorFor(brightness);

  final scheme = uiStyle.isGlass
      ? CleanPalette.build(
          brightness: brightness,
          accent: accentColor,
          highContrastDark: highContrastDark,
        )
      : _materialScheme(
          brightness: brightness,
          accentColor: accentColor,
          highContrastDark: highContrastDark,
        );

  // 玻璃风格的控件与标签是全圆角（999），MD3 是 16/12。
  final controlRadius = tokens.controlRadius;
  final chipRadius = tokens.chipRadius;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: uiStyle.isGlass
        // Clean 的按压是「整块收缩 + 7% 墨色高亮」，没有水波纹。
        // 这里先关掉水波，具体的收缩由 `AppSurface` 用 `PressFeedback`
        // 在绘制阶段实现。
        ? NoSplash.splashFactory
        : InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    // hover 遮罩的全局收敛点。M3 默认 `hoverColor` 是 onSurface@4% 左右，
    // 但 chip/导航类组件在某些主题组合下会取到 12% 的灰——玻璃风格的
    // 浅灰画布上这就是「永远被按住」的灰块。统一压到 4% / 按压 6%。
    hoverColor: scheme.onSurface.withValues(alpha: 0.04),
    splashColor: scheme.onSurface.withValues(alpha: 0.06),
    highlightColor: scheme.onSurface.withValues(alpha: 0.06),
    textTheme: uiStyle.isGlass
        ? CleanTypography.build().apply(
            bodyColor: scheme.onSurface,
            displayColor: scheme.onSurface,
          )
        : null,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      centerTitle: false,
      scrolledUnderElevation: 0,
      // 透明 AppBar 的默认亮度估算会把背景当作纯黑，浅色主题下生成
      // 白色状态栏图标，铺在浅色页面上几乎看不见。显式跟随主题亮度。
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: isDark
            ? Brightness.light
            : Brightness.dark,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
      // surfaceTint 会在滚动时把顶栏染成主题色，和「透明顶栏 + 页面自绘」冲突。
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: uiStyle.isGlass
          ? scheme.surfaceContainerLow
          : scheme.surfaceContainer,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
      ),
    ),
    listTileTheme: ListTileThemeData(
      // 设置页的行高：单行 56 / 双行 72。玻璃风格行内边距更宽。
      minVerticalPadding: uiStyle.isGlass ? 12 : 8,
      contentPadding: EdgeInsets.symmetric(
        horizontal: uiStyle.isGlass ? 16 : 16,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(uiStyle.isGlass ? 18 : 12),
      ),
      iconColor: scheme.onSurface,
      textColor: scheme.onSurface,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
    ),
    dividerTheme: DividerThemeData(
      color: uiStyle.isGlass
          // 玻璃风格的分隔线极淡，且只出现在组内。
          ? scheme.outlineVariant.withValues(alpha: 0.9)
          : scheme.outlineVariant.withValues(alpha: isDark ? 0.28 : 0.5),
      thickness: uiStyle.isGlass ? 0.5 : 1,
      space: uiStyle.isGlass ? 0.5 : 1,
    ),
    // 使用平台默认转场：Android 预测性返回、iOS/macOS 边缘返回手势、
    // 桌面淡入/缩放。不要在所有平台强制同一套滑动转场。
    pageTransitionsTheme: const PageTransitionsTheme(),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: isDark
          ? const Color(0xFF232A36)
          : const Color(0xFF2C3038),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(uiStyle.isGlass ? 16 : 12),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      // M3：底栏容器是 `surfaceContainer`。玻璃风格下由 `LiquidGlass` 自绘。
      backgroundColor: uiStyle.isGlass
          ? Colors.transparent
          : scheme.surfaceContainer,
      // 指示器 64×32dp 胶囊；玻璃风格下不画指示器（靠浮动 pill 表达）。
      indicatorColor: uiStyle.isGlass
          ? Colors.transparent
          : scheme.secondaryContainer.withValues(alpha: 0.72),
      indicatorShape: const StadiumBorder(),
      elevation: 0,
      height: 80,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: uiStyle.isGlass ? 10.5 : 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: uiStyle.isGlass ? Colors.transparent : scheme.surface,
      // Rail 指示器是 56×32dp 胶囊。玻璃风格用 12% 强调色，MD3 用 primaryContainer。
      indicatorColor: uiStyle.isGlass
          ? scheme.primary.withValues(alpha: 0.12)
          : scheme.primaryContainer,
      indicatorShape: const StadiumBorder(),
      elevation: 0,
      selectedIconTheme: IconThemeData(
        size: 24,
        color: uiStyle.isGlass ? scheme.primary : scheme.onPrimaryContainer,
      ),
      unselectedIconTheme: IconThemeData(
        size: 24,
        color: scheme.onSurfaceVariant,
      ),
      selectedLabelTextStyle: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: uiStyle.isGlass ? scheme.primary : scheme.onPrimaryContainer,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.dialogRadius),
      ),
      elevation: 0,
      titleTextStyle:
          (uiStyle.isGlass ? CleanTypography.build().titleLarge : null)
              ?.copyWith(color: scheme.onSurface),
      contentTextStyle:
          (uiStyle.isGlass ? CleanTypography.build().bodyMedium : null)
              ?.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: uiStyle.isGlass
          ? Colors.transparent
          : scheme.surfaceContainer,
      modalBackgroundColor: uiStyle.isGlass
          ? Colors.transparent
          : scheme.surfaceContainer,
      // 玻璃面板的顶部圆角是 30dp，MD3 是 28dp。
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(tokens.sheetRadius),
        ),
      ),
      dragHandleColor: uiStyle.isGlass
          ? scheme.onSurface.withValues(alpha: 0.18)
          : scheme.onSurfaceVariant.withValues(alpha: 0.4),
      dragHandleSize: uiStyle.isGlass ? const Size(36, 5) : const Size(32, 4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      // 玻璃风格：搜索框是「全圆角 + 6% 墨色填充」，聚焦时描边变强调色。
      fillColor: uiStyle.isGlass
          ? scheme.onSurface.withValues(alpha: 0.06)
          : scheme.surfaceContainerHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide(
          color: uiStyle.isGlass
              ? scheme.primary.withValues(alpha: 0.5)
              : scheme.primary,
          width: 1,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(chipRadius),
      ),
      side: uiStyle.isGlass ? BorderSide.none : null,
      backgroundColor: uiStyle.isGlass
          ? scheme.onSurface.withValues(alpha: 0.06)
          : null,
      selectedColor: uiStyle.isGlass ? scheme.primary : null,
      labelStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: scheme.onSurface,
      ),
      showCheckmark: false,
      // hover/按压遮罩显式给出。默认值取 `hoverColor`（12% 不透明度的
      // 灰色），在玻璃风格的浅灰底上会呈现「永远被按住」的灰块——
      // 这是所有 chip 类组件鼠标交互露馅的来源。
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    switchTheme: SwitchThemeData(
      // 玻璃风格：选中 thumb=onPrimary / track=primary；未选中 thumb=white /
      // track=onSurface@16%，且两状态滑块都是满尺寸。
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        final disabled = states.contains(WidgetState.disabled);
        if (uiStyle.isGlass) {
          if (disabled) {
            return Colors.white.withValues(alpha: selected ? 0.8 : 0.7);
          }
          return selected ? scheme.onPrimary : Colors.white;
        }
        if (disabled) {
          return selected
              ? scheme.surface
              : scheme.onSurface.withValues(alpha: 0.38);
        }
        return selected ? scheme.onPrimary : scheme.outline;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        final disabled = states.contains(WidgetState.disabled);
        if (uiStyle.isGlass) {
          if (disabled) {
            return selected
                ? scheme.primary.withValues(alpha: 0.38)
                : scheme.onSurface.withValues(alpha: 0.08);
          }
          return selected
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.16);
        }
        if (disabled) {
          return selected
              ? scheme.onSurface.withValues(alpha: 0.12)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.12);
        }
        return selected ? scheme.primary : scheme.surfaceContainerHighest;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (uiStyle.isGlass) return Colors.transparent;
        return states.contains(WidgetState.selected)
            ? Colors.transparent
            : scheme.outline;
      }),
    ),
  );
}

ColorScheme _materialScheme({
  required Brightness brightness,
  required Color accentColor,
  required bool highContrastDark,
}) {
  final base = ColorScheme.fromSeed(
    seedColor: accentColor,
    brightness: brightness,
  );
  return brightness == Brightness.dark
      ? _darkScheme(base, accentColor, highContrastDark)
      : _lightScheme(base, accentColor);
}

/// 深色配色。
///
/// 三个自由度：
/// * [highContrastDark] → 纯黑背景（AMOLED 省电、高对比）；
/// * 强调色 → 用户选的预设色，不用 seed 生成的（seed 会把色相拉偏）；
/// * surface 一族 → 中性深灰蓝，而不是带粉/绿的 seed 输出。
ColorScheme _darkScheme(
  ColorScheme base,
  Color accentColor,
  bool highContrastDark,
) {
  const surface = Color(0xFF101317);
  const surfaceHigh = Color(0xFF181C22);

  return base.copyWith(
    primary: accentColor,
    onPrimary: _onColor(accentColor),
    primaryContainer: Color.lerp(surfaceHigh, accentColor, 0.30)!,
    onPrimaryContainer: Color.lerp(Colors.white, accentColor, 0.75)!,
    secondaryContainer: Color.lerp(surfaceHigh, accentColor, 0.26)!,
    onSecondaryContainer: Color.lerp(Colors.white, accentColor, 0.70)!,
    surface: highContrastDark ? Colors.black : surface,
    onSurface: const Color(0xFFE7EAF0),
    onSurfaceVariant: const Color(0xFF9BA3B0),
    surfaceContainerLowest: highContrastDark
        ? Colors.black
        : const Color(0xFF0B0E12),
    surfaceContainerLow: highContrastDark
        ? const Color(0xFF070707)
        : const Color(0xFF12161B),
    surfaceContainer: highContrastDark ? const Color(0xFF121212) : surfaceHigh,
    surfaceContainerHigh: highContrastDark
        ? const Color(0xFF1A1A1A)
        : const Color(0xFF1E232B),
    surfaceContainerHighest: highContrastDark
        ? const Color(0xFF202020)
        : const Color(0xFF252B35),
    outline: const Color(0xFF4A515C),
    outlineVariant: const Color(0xFF2C323B),
    error: const Color(0xFFFF6B6B),
    onError: const Color(0xFF2B0909),
    surfaceTint: Colors.transparent,
  );
}

/// 浅色配色。
///
/// **暖白底**（不是纯白）+ 高对比文字。纯白背景在手机上偏刺眼。
ColorScheme _lightScheme(ColorScheme base, Color accentColor) {
  return base.copyWith(
    primary: accentColor,
    onPrimary: _onColor(accentColor),
    // M3 的容器色来自色调板（浅色下约 P90），比「14% 强调色叠白」实得多。
    // 用透明度调出来的容器会淡到看不清图标，只剩一个若有若无的色块。
    primaryContainer: Color.lerp(Colors.white, accentColor, 0.24)!,
    onPrimaryContainer: Color.lerp(Colors.black, accentColor, 0.55)!,
    secondaryContainer: Color.lerp(Colors.white, accentColor, 0.20)!,
    onSecondaryContainer: Color.lerp(Colors.black, accentColor, 0.50)!,
    surface: const Color(0xFFF7F5F3),
    onSurface: const Color(0xFF1B1D21),
    onSurfaceVariant: const Color(0xFF5C6169),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: const Color(0xFFFDFCFB),
    surfaceContainer: Colors.white,
    surfaceContainerHigh: const Color(0xFFF2EFEC),
    surfaceContainerHighest: const Color(0xFFEAE6E2),
    outline: const Color(0xFF8C9099),
    outlineVariant: const Color(0xFFD9D4CF),
    error: const Color(0xFFC0332F),
    onError: Colors.white,
    surfaceTint: Colors.transparent,
  );
}

/// 取与背景对比度更高的前景色（白色或近黑色）。
Color _onColor(Color background) {
  final lum = background.computeLuminance();
  const dark = Color(0xFF120E0C);
  final whiteContrast = 1.05 / (lum + 0.05);
  final darkContrast = (lum + 0.05) / (dark.computeLuminance() + 0.05);
  return whiteContrast >= darkContrast ? Colors.white : dark;
}
