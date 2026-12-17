import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/design_tokens.dart';
import '../models/json_value.dart';
import '../player/playback_controller.dart';
import '../theme.dart';
import '../widgets/danmaku_settings.dart';
import 'download_preference.dart';
import 'player_settings.dart';

/// 全局可持久化设置。
@immutable
class AppSettings {
  const AppSettings({
    this.player = const PlayerSettings(),
    this.playbackRate = 1.0,
    this.autoResume = true,
    this.showStatsByDefault = false,
    this.danmaku = const DanmakuSettings(),
    this.accent = AccentPreset.ember,
    this.themeMode = AppThemeMode.system,
    this.uiStyle = UiStyle.material,
    this.useDynamicColor = false,
    this.highContrastDark = false,
    this.detailDynamicTheme = false,
    this.detailDynamicGradient = false,
    this.download = const DownloadPreference(),
  });

  final PlayerSettings player;
  final double playbackRate;
  final bool autoResume;
  final bool showStatsByDefault;
  final DanmakuSettings danmaku;
  final AccentPreset accent;
  final AppThemeMode themeMode;
  final UiStyle uiStyle;
  final bool useDynamicColor;
  final bool highContrastDark;
  final bool detailDynamicTheme;
  final bool detailDynamicGradient;
  final DownloadPreference download;

  HwDecMode get hwDec => player.hwDec;

  AppSettings copyWith({
    PlayerSettings? player,
    double? playbackRate,
    bool? autoResume,
    bool? showStatsByDefault,
    DanmakuSettings? danmaku,
    HwDecMode? hwDec,
    AccentPreset? accent,
    AppThemeMode? themeMode,
    UiStyle? uiStyle,
    bool? useDynamicColor,
    bool? highContrastDark,
    bool? detailDynamicTheme,
    bool? detailDynamicGradient,
    DownloadPreference? download,
  }) {
    final nextPlayer = hwDec != null
        ? (player ?? this.player).copyWith(hwDec: hwDec)
        : (player ?? this.player);
    return AppSettings(
      player: nextPlayer,
      playbackRate: playbackRate ?? this.playbackRate,
      autoResume: autoResume ?? this.autoResume,
      showStatsByDefault: showStatsByDefault ?? this.showStatsByDefault,
      danmaku: danmaku ?? this.danmaku,
      accent: accent ?? this.accent,
      themeMode: themeMode ?? this.themeMode,
      uiStyle: uiStyle ?? this.uiStyle,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      highContrastDark: highContrastDark ?? this.highContrastDark,
      detailDynamicTheme: detailDynamicTheme ?? this.detailDynamicTheme,
      detailDynamicGradient:
          detailDynamicGradient ?? this.detailDynamicGradient,
      download: download ?? this.download,
    );
  }
}

/// 设置存储：整体 JSON 一次落盘；版本化 key 避免继承历史脏数据。
class SettingsStore extends ValueNotifier<AppSettings> {
  SettingsStore(this._prefs) : super(_load(_prefs));

  final SharedPreferences _prefs;

  static const String _key = 'app_settings_v2';

  static Future<SettingsStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsStore(prefs);
  }

  static AppSettings _load(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AppSettings();
      final map = asMap(decoded) ?? const <String, dynamic>{};
      final danmakuJson = asMap(map['danmaku']);
      final playerJson = asMap(map['player']);

      return AppSettings(
        player: playerJson == null
            ? const PlayerSettings()
            : PlayerSettings.fromJson(playerJson),
        playbackRate: _positiveDouble(
          map['playbackRate'],
          1.0,
        ).clamp(0.25, 4.0),
        autoResume: asBool(map['autoResume'], fallback: true),
        showStatsByDefault: asBool(map['showStatsByDefault']),
        danmaku: danmakuJson == null
            ? const DanmakuSettings()
            : _danmakuFrom(danmakuJson),
        accent: AccentPreset.fromKey(map['accent']?.toString()),
        themeMode: AppThemeMode.fromId(map['themeMode']?.toString()),
        uiStyle: UiStyle.fromId(map['uiStyle']?.toString()),
        useDynamicColor: asBool(map['useDynamicColor']),
        highContrastDark: asBool(map['highContrastDark']),
        detailDynamicTheme: asBool(map['detailDynamicTheme']),
        detailDynamicGradient: asBool(map['detailDynamicGradient']),
        download: DownloadPreference.fromJson(map['download']),
      );
    } on Object {
      return const AppSettings();
    }
  }

  static double _positiveDouble(Object? value, double fallback) {
    final parsed = asDouble(value);
    return parsed == null || parsed <= 0 ? fallback : parsed;
  }

  static DanmakuSettings _danmakuFrom(Map<String, dynamic> json) {
    const fallback = DanmakuSettings();
    return DanmakuSettings(
      enabled: asBool(json['enabled'], fallback: fallback.enabled),
      showScroll: asBool(json['showScroll'], fallback: fallback.showScroll),
      showTop: asBool(json['showTop'], fallback: fallback.showTop),
      showBottom: asBool(json['showBottom'], fallback: fallback.showBottom),
      fontSizeScale: _positiveDouble(
        json['fontSizeScale'],
        fallback.fontSizeScale,
      ).clamp(0.5, 3.0),
      opacity: (_positiveDouble(
        json['opacity'],
        fallback.opacity,
      )).clamp(0.2, 1.0),
      area: (_positiveDouble(json['area'], fallback.area)).clamp(0.1, 1.0),
      speedSeconds: _positiveDouble(
        json['speedSeconds'],
        fallback.speedSeconds,
      ).clamp(4.0, 16.0),
      strokeWidth: (asDouble(json['strokeWidth']) ?? fallback.strokeWidth)
          .clamp(0.0, 6.0),
      massiveMode: asBool(json['massiveMode'], fallback: fallback.massiveMode),
      showInFullArea: asBool(
        json['showInFullArea'],
        fallback: fallback.showInFullArea,
      ),
    );
  }

  Future<void> update(AppSettings next) async {
    if (value == next) return;
    value = next;
    try {
      await _prefs.setString(
        _key,
        jsonEncode({
          'player': next.player.toJson(),
          'playbackRate': next.playbackRate,
          'autoResume': next.autoResume,
          'showStatsByDefault': next.showStatsByDefault,
          'accent': next.accent.key,
          'themeMode': next.themeMode.id,
          'uiStyle': next.uiStyle.id,
          'useDynamicColor': next.useDynamicColor,
          'highContrastDark': next.highContrastDark,
          'detailDynamicTheme': next.detailDynamicTheme,
          'detailDynamicGradient': next.detailDynamicGradient,
          'download': next.download.toJson(),
          'danmaku': {
            'enabled': next.danmaku.enabled,
            'showScroll': next.danmaku.showScroll,
            'showTop': next.danmaku.showTop,
            'showBottom': next.danmaku.showBottom,
            'fontSizeScale': next.danmaku.fontSizeScale,
            'opacity': next.danmaku.opacity,
            'area': next.danmaku.area,
            'speedSeconds': next.danmaku.speedSeconds,
            'strokeWidth': next.danmaku.strokeWidth,
            'massiveMode': next.danmaku.massiveMode,
            'showInFullArea': next.danmaku.showInFullArea,
          },
        }),
      );
    } on Object {
      // 持久化失败不影响当前会话。
    }
  }
}
