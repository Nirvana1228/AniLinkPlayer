import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_profile.dart';

/// 多服务器配置：服务器列表、默认服务器与当前活动服务器。
///
/// [activeServerId] 是运行时会话真正使用的服务器；[startupServer] 以它为准，
/// 而不是永远优先默认服务器。这样从服务器列表点击任意一台进入时，
/// API、认证、下载和本地数据都会跟着切换。
class ServerStore extends ValueNotifier<ServerState> {
  ServerStore(this._prefs) : super(_load(_prefs));

  final SharedPreferences _prefs;

  static const String _key = 'server_profiles_v1';

  static Future<ServerStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ServerStore(prefs);
  }

  static ServerState _load(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const ServerState();

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const ServerState();
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));

      final profiles = <ServerProfile>[];
      final rawList = map['servers'];
      if (rawList is List) {
        for (final item in rawList) {
          if (item is Map) {
            final profile = ServerProfile.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            );
            if (profile != null && profile.isUsable) profiles.add(profile);
          }
        }
      }

      String? validId(Object? value) {
        final id = value?.toString();
        if (id == null) return null;
        return profiles.any((s) => s.id == id) ? id : null;
      }

      final defaultId =
          validId(map['defaultServerId']) ??
          (profiles.isEmpty ? null : profiles.first.id);
      final activeId =
          validId(map['activeServerId']) ??
          validId(map['lastServerId']) ??
          defaultId;

      return ServerState(
        servers: List<ServerProfile>.unmodifiable(profiles),
        defaultServerId: defaultId,
        activeServerId: activeId,
        lastServerId: validId(map['lastServerId']),
      );
    } on Object {
      return const ServerState();
    }
  }

  Future<void> _persist(ServerState next) async {
    await _prefs.setString(
      _key,
      jsonEncode({
        'servers': next.servers.map((s) => s.toJson()).toList(growable: false),
        'defaultServerId': next.defaultServerId,
        'activeServerId': next.activeServerId,
        'lastServerId': next.lastServerId,
      }),
    );
  }

  /// 新增或更新一台服务器。同 id 视为更新。
  Future<void> upsert(ServerProfile profile) async {
    final list = [...value.servers];
    final index = list.indexWhere((s) => s.id == profile.id);
    if (index >= 0) {
      list[index] = profile;
    } else {
      list.add(profile);
    }

    final hasDefault =
        value.defaultServerId != null &&
        list.any((s) => s.id == value.defaultServerId);
    final hasActive =
        value.activeServerId != null &&
        list.any((s) => s.id == value.activeServerId);
    final defaultId = hasDefault ? value.defaultServerId : profile.id;

    final next = value.copyWith(
      servers: List<ServerProfile>.unmodifiable(list),
      defaultServerId: defaultId,
      activeServerId: hasActive ? value.activeServerId : defaultId,
    );
    value = next;
    await _persist(next);
  }

  Future<void> remove(String id) async {
    final list = value.servers.where((s) => s.id != id).toList(growable: false);
    final remainingDefault = value.defaultServerId == id
        ? (list.isEmpty ? null : list.first.id)
        : value.defaultServerId;
    final remainingActive = value.activeServerId == id
        ? remainingDefault
        : value.activeServerId;

    final next = ServerState(
      servers: List<ServerProfile>.unmodifiable(list),
      defaultServerId: remainingDefault,
      activeServerId: remainingActive,
      lastServerId: value.lastServerId == id ? null : value.lastServerId,
    );
    value = next;
    await _persist(next);
  }

  /// 设为默认服务器，同时切换为当前活动服务器。
  Future<void> setDefault(String id) async {
    if (!value.servers.any((s) => s.id == id)) return;
    final next = value.copyWith(
      defaultServerId: id,
      activeServerId: id,
      lastServerId: id,
    );
    value = next;
    await _persist(next);
  }

  /// 进入某台服务器：记为活动并更新最近使用时间。
  Future<void> markUsed(String id) => activate(id);

  Future<void> activate(String id) async {
    if (!value.servers.any((s) => s.id == id)) return;
    final list = value.servers
        .map(
          (s) => s.id == id
              ? s.copyWith(lastUsedAt: DateTime.now().millisecondsSinceEpoch)
              : s,
        )
        .toList(growable: false);
    final next = value.copyWith(
      servers: List<ServerProfile>.unmodifiable(list),
      activeServerId: id,
      lastServerId: id,
    );
    value = next;
    await _persist(next);
  }

  ServerProfile? byId(String? id) {
    if (id == null) return null;
    for (final server in value.servers) {
      if (server.id == id) return server;
    }
    return null;
  }

  /// 当前应使用的服务器：活动服务器 → 默认 → 上次使用 → 列表第一台。
  ServerProfile? get startupServer => value.activeServer;
}

/// 服务器列表快照。
@immutable
class ServerState {
  const ServerState({
    this.servers = const [],
    this.defaultServerId,
    this.activeServerId,
    this.lastServerId,
  });

  final List<ServerProfile> servers;
  final String? defaultServerId;
  final String? activeServerId;
  final String? lastServerId;

  bool get isEmpty => servers.isEmpty;

  ServerProfile? get defaultServer => _find(defaultServerId);

  ServerProfile? get activeServer =>
      _find(activeServerId) ??
      _find(defaultServerId) ??
      _find(lastServerId) ??
      (servers.isEmpty ? null : servers.first);

  ServerProfile? _find(String? id) {
    if (id == null) return null;
    for (final server in servers) {
      if (server.id == id) return server;
    }
    return null;
  }

  ServerState copyWith({
    List<ServerProfile>? servers,
    String? defaultServerId,
    bool clearDefault = false,
    String? activeServerId,
    bool clearActive = false,
    String? lastServerId,
    bool clearLast = false,
  }) {
    return ServerState(
      servers: servers ?? this.servers,
      defaultServerId: clearDefault
          ? null
          : (defaultServerId ?? this.defaultServerId),
      activeServerId: clearActive
          ? null
          : (activeServerId ?? this.activeServerId),
      lastServerId: clearLast ? null : (lastServerId ?? this.lastServerId),
    );
  }
}
