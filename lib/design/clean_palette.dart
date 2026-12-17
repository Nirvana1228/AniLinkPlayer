import 'package:flutter/material.dart';

/// 液态玻璃（Clean）风格的色板与排版。
///
/// ## 为什么不能从 seed 生成
///
/// MD3 的 `ColorScheme.fromSeed` 会让 surface 一族带明显色相
/// （偏粉、偏绿）。这在 Material 语汇里是对的——背景属于「色调面板」。
/// 但液态玻璃的语汇是「中性画布 + 彩色只出现在操作上」：
/// 背景必须是近灰的，否则半透明玻璃叠上去会变成脏色。
///
/// 所以这里写一套**固定的中性灰**，只把强调色以 1%~2% 的比例混进去。
/// 那个 1% 肉眼几乎看不出，但它让整套灰「和强调色同温」，
/// 不会出现「暖橙按钮配冷蓝灰底」的割裂感。
///
/// 数值逐项参考设计约定的 `cleanColorScheme()`。
abstract final class CleanPalette {
  // ---- 浅色 ----
  static const Color _lightSurface = Color(0xFFF4F4F7);
  static const Color _lightSurfaceDim = Color(0xFFE3E3E8);
  static const Color _lightSurfaceBright = Color(0xFFFFFFFF);
  static const Color _lightContainerLowest = Color(0xFFFFFFFF);
  static const Color _lightContainerLow = Color(0xFFFFFFFF);
  static const Color _lightContainer = Color(0xFFF9F9FB);
  static const Color _lightContainerHigh = Color(0xFFFFFFFF);
  static const Color _lightContainerHighest = Color(0xFFEAEAEF);
  static const Color _lightOnSurface = Color(0xFF1D1D1F);
  static const Color _lightOnSurfaceVariant = Color(0xFF5E5E64);
  static const Color _lightOutline = Color(0xFF85858C);
  static const Color _lightOutlineVariant = Color(0xFFE1E1E7);
  static const Color _lightInverseSurface = Color(0xFF2C2C30);
  static const Color _lightInverseOnSurface = Color(0xFFF2F2F6);

  // ---- 深色 ----
  static const Color _darkSurface = Color(0xFF0E0E10);
  static const Color _darkSurfaceDim = Color(0xFF0A0A0C);
  static const Color _darkSurfaceBright = Color(0xFF2B2B30);
  static const Color _darkContainerLowest = Color(0xFF09090B);
  static const Color _darkContainerLow = Color(0xFF17171A);
  static const Color _darkContainer = Color(0xFF1B1B1E);
  static const Color _darkContainerHigh = Color(0xFF212125);
  static const Color _darkContainerHighest = Color(0xFF2A2A2F);
  static const Color _darkOnSurface = Color(0xFFF2F2F5);
  static const Color _darkOnSurfaceVariant = Color(0xFFADADB5);
  static const Color _darkOutline = Color(0xFF8A8A93);
  static const Color _darkOutlineVariant = Color(0xFF2E2E34);
  static const Color _darkInverseSurface = Color(0xFFE6E6EB);
  static const Color _darkInverseOnSurface = Color(0xFF1C1C1F);

  /// 强调色混入中性灰的比例。深色下略高一点，否则彩色在深底上会「沉下去」。
  static double _tint(Brightness brightness) =>
      brightness == Brightness.dark ? 0.016 : 0.01;

  /// `lerp(neutral, accent, tint)`。
  static Color _neutral(Color base, Color accent, Brightness brightness) =>
      Color.lerp(base, accent, _tint(brightness))!;

  /// 构建一套 Clean 色板。
  ///
  /// [accent] 是用户选的强调色（或动态取色的结果）。
  static ColorScheme build({
    required Brightness brightness,
    required Color accent,
    bool highContrastDark = false,
  }) {
    final isDark = brightness == Brightness.dark;

    Color n(Color base) => _neutral(base, accent, brightness);

    final surface = n(isDark ? _darkSurface : _lightSurface);
    final containerLow = n(isDark ? _darkContainerLow : _lightContainerLow);
    final onSurface = isDark ? _darkOnSurface : _lightOnSurface;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      // 强调色上的前景用亮度反算，保证对比度（与 MD3 一致的处理）。
      onPrimary: _onColor(accent),
      primaryContainer: Color.alphaBlend(
        accent.withValues(alpha: isDark ? 0.22 : 0.14),
        n(isDark ? _darkContainer : _lightContainer),
      ),
      onPrimaryContainer: accent,
      // Clean 的次要容器不是「更淡的强调色」，而是「白卡 + 12%~20% 强调色」。
      secondaryContainer: Color.lerp(
        containerLow,
        accent,
        isDark ? 0.20 : 0.12,
      )!,
      onSecondaryContainer: Color.lerp(onSurface, accent, 0.12)!,
      secondary: accent,
      onSecondary: _onColor(accent),
      tertiary: accent,
      onTertiary: _onColor(accent),
      error: isDark ? const Color(0xFFFF6B6B) : const Color(0xFFC0332F),
      onError: isDark ? const Color(0xFF2B0909) : Colors.white,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: isDark ? _darkOnSurfaceVariant : _lightOnSurfaceVariant,
      surfaceContainerLowest: n(
        isDark ? _darkContainerLowest : _lightContainerLowest,
      ),
      surfaceContainerLow: containerLow,
      surfaceContainer: n(isDark ? _darkContainer : _lightContainer),
      surfaceContainerHigh: n(
        isDark ? _darkContainerHigh : _lightContainerHigh,
      ),
      surfaceContainerHighest: n(
        isDark ? _darkContainerHighest : _lightContainerHighest,
      ),
      surfaceDim: n(isDark ? _darkSurfaceDim : _lightSurfaceDim),
      surfaceBright: n(isDark ? _darkSurfaceBright : _lightSurfaceBright),
      outline: isDark ? _darkOutline : _lightOutline,
      outlineVariant: isDark ? _darkOutlineVariant : _lightOutlineVariant,
      inverseSurface: isDark ? _darkInverseSurface : _lightInverseSurface,
      onInverseSurface: isDark ? _darkInverseOnSurface : _lightInverseOnSurface,
      inversePrimary: accent,
      // Clean 不用 surfaceTint 染色，滚动时顶栏不该变色。
      surfaceTint: Colors.transparent,
      scrim: Colors.black,
    );

    if (!isDark || !highContrastDark) return scheme;
    return scheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: const Color(0xFF000000),
      surfaceContainerLow: const Color(0xFF08080A),
      surfaceContainer: const Color(0xFF0E0E10),
      surfaceContainerHigh: const Color(0xFF141416),
      surfaceContainerHighest: const Color(0xFF1B1B1E),
      surfaceDim: const Color(0xFF050506),
    );
  }

  static Color _onColor(Color background) {
    final lum = background.computeLuminance();
    const dark = Color(0xFF120E0C);
    final whiteContrast = 1.05 / (lum + 0.05);
    final darkContrast = (lum + 0.05) / (dark.computeLuminance() + 0.05);
    return whiteContrast >= darkContrast ? Colors.white : dark;
  }
}

/// 液态玻璃（Clean）风格的排版。
///
/// 与 M3 默认 Typography 的差别不只是字号：
///
/// * 大字号用 **Bold + 负字距**，让标题像一块「压紧的金属」而不是
///   M3 那种「均匀铺开」的观感；
/// * 正文字号略大（bodyMedium 14 而非 13）、行高更紧（20/14 ≈ 1.43），
///   因为 Clean 的卡片留白更大，正文可以密一点；
/// * `labelSmall` 是**正字距**（+0.01em），用于徽章与辅助标签，
///   在视觉上把它们和正文区分开。
///
/// 设计约定的 tracking 单位是 em，Flutter 的 `letterSpacing` 是逻辑像素，
/// 所以这里统一乘 fontSize。
abstract final class CleanTypography {
  static TextStyle _style({
    required double size,
    required double height,
    required FontWeight weight,
    required double trackingEm,
  }) {
    return TextStyle(
      fontSize: size,
      height: height / size,
      fontWeight: weight,
      letterSpacing: size * trackingEm,
    );
  }

  static const FontWeight _bold = FontWeight.w700;
  static const FontWeight _semiBold = FontWeight.w600;
  static const FontWeight _medium = FontWeight.w500;
  static const FontWeight _normal = FontWeight.w400;

  static TextTheme build() {
    return TextTheme(
      displayLarge: _style(
        size: 52,
        height: 58,
        weight: _bold,
        trackingEm: -0.022,
      ),
      displayMedium: _style(
        size: 42,
        height: 48,
        weight: _bold,
        trackingEm: -0.02,
      ),
      displaySmall: _style(
        size: 34,
        height: 40,
        weight: _bold,
        trackingEm: -0.018,
      ),
      headlineLarge: _style(
        size: 30,
        height: 36,
        weight: _bold,
        trackingEm: -0.016,
      ),
      headlineMedium: _style(
        size: 26,
        height: 32,
        weight: _bold,
        trackingEm: -0.014,
      ),
      headlineSmall: _style(
        size: 22,
        height: 28,
        weight: _semiBold,
        trackingEm: -0.012,
      ),
      titleLarge: _style(
        size: 20,
        height: 26,
        weight: _semiBold,
        trackingEm: -0.01,
      ),
      titleMedium: _style(
        size: 16.5,
        height: 22,
        weight: _semiBold,
        trackingEm: -0.006,
      ),
      titleSmall: _style(
        size: 14.5,
        height: 20,
        weight: _medium,
        trackingEm: -0.004,
      ),
      bodyLarge: _style(
        size: 16,
        height: 23,
        weight: _normal,
        trackingEm: -0.006,
      ),
      bodyMedium: _style(
        size: 14,
        height: 20,
        weight: _normal,
        trackingEm: -0.002,
      ),
      bodySmall: _style(size: 12.5, height: 17, weight: _normal, trackingEm: 0),
      labelLarge: _style(
        size: 14.5,
        height: 20,
        weight: _semiBold,
        trackingEm: -0.004,
      ),
      labelMedium: _style(
        size: 12.5,
        height: 16,
        weight: _medium,
        trackingEm: 0,
      ),
      labelSmall: _style(
        size: 11,
        height: 14,
        weight: _medium,
        trackingEm: 0.01,
      ),
    );
  }
}
