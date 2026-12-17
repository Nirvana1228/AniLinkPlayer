import 'package:flutter/foundation.dart';

/// 一个媒体服务器的连接配置。
///
/// 字段划分刻意对齐 参考播放器 的「添加服务器」表单：
/// 地址、协议、端口、路径四段分开存，而不是塞进一个 URL 字符串。
/// 原因是用户在输入 `192.168.1.10:8096/emby` 时经常漏协议、写错端口，
/// 拆成独立字段后可以分别校验与纠正，改端口也不用重打整条地址。
@immutable
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.host,
    this.useHttps = false,
    this.port,
    this.basePath = '',
    this.username = '',
    this.createdAt = 0,
    this.lastUsedAt = 0,
  });

  /// 稳定标识（本地生成，不参与网络请求）。
  final String id;

  /// 展示名。默认取主机名，用户可改。
  final String name;

  /// 主机名或 IP，不含协议与端口。
  final String host;

  final bool useHttps;

  /// 端口；`null` 表示跟随协议默认值（http→80，https→443）。
  final int? port;

  /// 反代子路径，例如 `/emby`。空串表示根路径。
  final String basePath;

  /// 上次登录用的账号（仅用于预填，密码不落在这里）。
  final String username;

  final int createdAt;
  final int lastUsedAt;

  /// 协议默认端口。
  int get effectivePort => port ?? (useHttps ? 443 : 80);

  /// 拼出可用的 baseUrl（不带尾部斜杠）。
  ///
  /// 只在端口非默认时显式写端口：`https://a.com` 比 `https://a.com:443`
  /// 更干净，也避免某些反代把 `:443` 当成非法 Host。
  String get baseUrl {
    final scheme = useHttps ? 'https' : 'http';
    final isDefaultPort = useHttps ? effectivePort == 443 : effectivePort == 80;
    final hostPart = isDefaultPort ? host : '$host:$effectivePort';
    final path = basePath.trim();
    final normalizedPath = path.isEmpty || path == '/'
        ? ''
        : '/${_trimSlashes(path)}';
    return '$scheme://$hostPart$normalizedPath';
  }

  static String _trimSlashes(String value) {
    var out = value.trim();
    while (out.startsWith('/')) {
      out = out.substring(1);
    }
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  /// 反解一个用户粘贴的完整 URL，尽量填满各字段。
  ///
  /// 用户常见的输入形态：`https://nas.example.com:8443/emby`、
  /// `192.168.1.10:8096`、`nas.local`。能解多少解多少，解析失败时
  /// 整串当作 host，让用户自己再改。
  static ServerProfile fromRawUrl(String raw, {String? id, String? name}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return ServerProfile(id: id ?? _newId(), name: name ?? '', host: '');
    }

    var rest = trimmed;
    var https = false;
    if (rest.toLowerCase().startsWith('https://')) {
      https = true;
      rest = rest.substring(8);
    } else if (rest.toLowerCase().startsWith('http://')) {
      rest = rest.substring(7);
    }

    // 去掉路径部分，留到最后处理。
    String path = '';
    final slashIndex = rest.indexOf('/');
    if (slashIndex >= 0) {
      path = rest.substring(slashIndex);
      rest = rest.substring(0, slashIndex);
    }

    // 只在「最后一段确实是数字」时才当端口，避免把 IPv6 的冒号误判。
    int? parsedPort;
    final colonIndex = rest.lastIndexOf(':');
    if (colonIndex > 0) {
      final maybePort = rest.substring(colonIndex + 1);
      final port = int.tryParse(maybePort);
      if (port != null && port > 0 && port <= 65535) {
        parsedPort = port;
        rest = rest.substring(0, colonIndex);
      }
    }

    final fallbackName = rest;
    return ServerProfile(
      id: id ?? _newId(),
      name: name ?? fallbackName,
      host: rest,
      useHttps: https,
      port: parsedPort,
      basePath: path,
    );
  }

  static String _newId() =>
      'srv_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  factory ServerProfile.create() =>
      ServerProfile(id: _newId(), name: '', host: '');

  ServerProfile copyWith({
    String? name,
    String? host,
    bool? useHttps,
    int? port,
    bool clearPort = false,
    String? basePath,
    String? username,
    int? lastUsedAt,
  }) {
    return ServerProfile(
      id: id,
      name: name ?? this.name,
      host: host ?? this.host,
      useHttps: useHttps ?? this.useHttps,
      port: clearPort ? null : (port ?? this.port),
      basePath: basePath ?? this.basePath,
      username: username ?? this.username,
      createdAt: createdAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  bool get isUsable => host.trim().isNotEmpty;

  /// 供 UI 显示的完整地址。
  String get displayUrl => baseUrl;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'useHttps': useHttps,
    'port': port,
    'basePath': basePath,
    'username': username,
    'createdAt': createdAt,
    'lastUsedAt': lastUsedAt,
  };

  static ServerProfile? fromJson(Map<String, dynamic> json) {
    final host = json['host']?.toString() ?? '';
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return ServerProfile(
      id: id,
      name: json['name']?.toString() ?? host,
      host: host,
      useHttps: json['useHttps'] as bool? ?? false,
      port: (json['port'] as num?)?.toInt(),
      basePath: json['basePath']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      lastUsedAt: (json['lastUsedAt'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ServerProfile &&
      other.id == id &&
      other.name == name &&
      other.host == host &&
      other.useHttps == useHttps &&
      other.port == port &&
      other.basePath == basePath &&
      other.username == username;

  @override
  int get hashCode =>
      Object.hash(id, name, host, useHttps, port, basePath, username);
}
