import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条播放进度记录（仅本地，按服务器命名空间隔离）。
@immutable
class PlayProgress {
  const PlayProgress({
    required this.mediaId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  final String mediaId;
  final int positionMs;
  final int durationMs;
  final int updatedAt;

  double get ratio =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);

  bool get resumable => positionMs > 5000 && ratio < 0.98;

  Map<String, dynamic> toJson() => {
    'mediaId': mediaId,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'updatedAt': updatedAt,
  };

  static PlayProgress? fromJson(Map<String, dynamic> json) {
    final mediaId = json['mediaId']?.toString();
    if (mediaId == null || mediaId.isEmpty) return null;
    return PlayProgress(
      mediaId: mediaId,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 播放进度本地存储。键按服务器隔离，内存缓存避免每次读取都全量解析 JSON。
class ProgressStore {
  ProgressStore(this._prefs, {String? serverId}) {
    _serverId = _normalize(serverId);
    _cache = _readAll();
  }

  final SharedPreferences _prefs;

  String _serverId = '';
  late Map<String, PlayProgress> _cache;

  static const String _legacyKey = 'play_progress_v1';
  static const int maxEntries = 200;

  static Future<ProgressStore> load({String? serverId}) async {
    final prefs = await SharedPreferences.getInstance();
    return ProgressStore(prefs, serverId: serverId);
  }

  static String _normalize(String? serverId) {
    final value = serverId?.trim() ?? '';
    if (value.isEmpty) return '';
    return value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  }

  String get _key =>
      _serverId.isEmpty ? _legacyKey : 'play_progress_v2_$_serverId';

  /// 切换服务器命名空间；内存缓存随之重载。
  void setServer(String? serverId) {
    final next = _normalize(serverId);
    if (next == _serverId) return;
    _serverId = next;
    _cache = _readAll();
  }

  Map<String, PlayProgress> _readAll() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, PlayProgress>{};
      decoded.forEach((key, value) {
        if (value is Map) {
          final progress = PlayProgress.fromJson(
            value.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (progress != null) result[progress.mediaId] = progress;
        }
      });
      return result;
    } on Object {
      return {};
    }
  }

  PlayProgress? get(String mediaId) => _cache[mediaId];

  List<PlayProgress> get allEntries => _cache.values.toList(growable: false);

  Future<void> put(PlayProgress progress) async {
    _cache[progress.mediaId] = progress;
    if (_cache.length > maxEntries) {
      final keep = _cache.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _cache = <String, PlayProgress>{
        for (final item in keep.take(maxEntries)) item.mediaId: item,
      };
    }
    await _persist();
  }

  Future<void> remove(String mediaId) async {
    if (_cache.remove(mediaId) != null) await _persist();
  }

  Future<void> _persist() async {
    try {
      await _prefs.setString(
        _key,
        jsonEncode(_cache.map((key, value) => MapEntry(key, value.toJson()))),
      );
    } on Object {
      // 本地写入失败不影响播放。
    }
  }
}
