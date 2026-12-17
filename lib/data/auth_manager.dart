import 'dart:async';

import 'package:flutter/foundation.dart';

import 'anilink_api.dart';
import 'credential_store.dart';
import 'server_profile.dart';
import 'server_store.dart';

enum AuthStatus { unknown, authenticated, expired, refreshing }

@immutable
class AuthState {
  const AuthState({
    this.token,
    this.username,
    this.serverId,
    this.status = AuthStatus.unknown,
    this.lastError,
  });

  final String? token;
  final String? username;
  final String? serverId;
  final AuthStatus status;
  final String? lastError;

  bool get isLoggedIn =>
      token != null && token!.isNotEmpty && status == AuthStatus.authenticated;

  bool get isRefreshing => status == AuthStatus.refreshing;

  AuthState copyWith({
    String? token,
    String? username,
    String? serverId,
    AuthStatus? status,
    String? lastError,
    bool clearToken = false,
    bool clearError = false,
  }) {
    return AuthState(
      token: clearToken ? null : (token ?? this.token),
      username: username ?? this.username,
      serverId: serverId ?? this.serverId,
      status: status ?? this.status,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }

  static const AuthState empty = AuthState();
}

/// 登录态与自动续签。所有状态都绑定到具体的 [ServerProfile.id]，
/// 续签请求只发往 token 所属的服务器，不会回落到默认服务器。
class AuthManager extends ValueNotifier<AuthState> {
  AuthManager({
    required ServerStore servers,
    required CredentialStore credentials,
  }) : _servers = servers, // ignore: prefer_initializing_formals
       _credentials = credentials, // ignore: prefer_initializing_formals
       super(AuthState.empty);

  final ServerStore _servers;
  final CredentialStore _credentials;

  /// 按服务器去重的在途续签任务。
  final Map<String, Future<String?>> _inFlightRefresh = {};

  /// 每台服务器登录响应里学到的 token 头名。
  final Map<String, String> _tokenHeaders = {};

  /// 已知 token 的内存缓存，切换服务器时无需等待 Keystore 读取。
  final Map<String, String> _tokenCache = {};

  /// 全局会话代次：登出、切服、删除服务器都会递增，
  /// 用于丢弃已经过期的在途续签结果。
  int _epoch = 0;

  /// 测试或外部注入的 API 工厂（仅用于 AuthManager 自己的登录请求）。
  AniLinkApi Function(String baseUrl, String? Function()? tokenProvider)?
  apiFactory;

  static const int maxRefreshAttempts = 1;

  /// 当前活动服务器。
  ServerProfile? get currentServer => _servers.startupServer;

  String? tokenHeaderFor(String serverId) => _tokenHeaders[serverId];

  /// 只返回属于该服务器的有效 token，避免把 A 站 token 发给 B 站。
  String? tokenForServer(String serverId) {
    final state = value;
    if (state.serverId != serverId || !state.isLoggedIn) return null;
    return state.token;
  }

  Future<void> restore() async {
    // 并行预读所有服务器的 token；逐台串行会在多服务器时拖慢冷启动。
    final servers = _servers.value.servers;
    final tokens = await Future.wait([
      for (final server in servers) _credentials.readToken(server.id),
    ]);
    for (var i = 0; i < servers.length; i++) {
      final token = tokens[i];
      if (token != null) _tokenCache[servers[i].id] = token;
    }
    final server = currentServer;
    if (server == null) {
      value = AuthState.empty.copyWith(status: AuthStatus.expired);
      return;
    }
    final token = _tokenCache[server.id];
    value = AuthState(
      token: token,
      username: server.username.isEmpty ? null : server.username,
      serverId: server.id,
      status: token == null ? AuthStatus.expired : AuthStatus.authenticated,
    );
  }

  Future<void> switchServer(ServerProfile server) async {
    if (value.serverId == server.id) return;
    final epoch = ++_epoch;
    _inFlightRefresh.clear();

    final cached = _tokenCache[server.id];
    if (cached != null) {
      value = AuthState(
        token: cached,
        username: server.username.isEmpty ? null : server.username,
        serverId: server.id,
        status: AuthStatus.authenticated,
      );
      return;
    }
    final token = await _credentials.readToken(server.id);
    // 读取凭据期间用户可能又切了服务器；晚到的结果不能覆盖新状态。
    if (epoch != _epoch) return;
    if (token != null) _tokenCache[server.id] = token;
    value = AuthState(
      token: token,
      username: server.username.isEmpty ? null : server.username,
      serverId: server.id,
      status: token == null ? AuthStatus.expired : AuthStatus.authenticated,
    );
  }

  /// 交互式登录。凭据始终按 [server] 保存；只有它恰好是活动服务器时才更新全局状态。
  Future<void> login({
    required String account,
    required String password,
    required bool remember,
    ServerProfile? server,
    bool upsertServer = true,
  }) async {
    final target = server ?? currentServer;
    if (target == null) {
      throw const AniLinkApiException('尚未添加服务器');
    }

    final api = _makeApi(target.baseUrl, null, serverId: target.id);
    try {
      final token = await api.login(account, password);
      final learnedHeader = api.learnedTokenHeader;
      if (learnedHeader != null) _tokenHeaders[target.id] = learnedHeader;
      await _credentials.saveToken(target.id, token);
      _tokenCache[target.id] = token;
      await _credentials.savePassword(target.id, remember ? password : '');
      if (upsertServer) {
        await _servers.upsert(target.copyWith(username: account));
      }

      if (currentServer?.id == target.id) {
        value = AuthState(
          token: token,
          username: account,
          serverId: target.id,
          status: AuthStatus.authenticated,
        );
      }
    } finally {
      api.dispose();
    }
  }

  /// 收到 401 时调用，返回可用的新 token；失败返回 null。
  Future<String?> handleUnauthorized({String? serverId}) {
    final activeId = currentServer?.id;
    if (serverId != null && activeId != serverId) return Future.value(null);
    final server = serverId == null ? currentServer : _servers.byId(serverId);
    if (server == null) return Future.value(null);

    final existing = _inFlightRefresh[server.id];
    if (existing != null) return existing;

    final task = _refresh(server, _epoch);
    _inFlightRefresh[server.id] = task;
    return task.whenComplete(() {
      if (_inFlightRefresh[server.id] == task) {
        _inFlightRefresh.remove(server.id);
      }
    });
  }

  Future<String?> _refresh(ServerProfile server, int epoch) async {
    final account = server.username.trim();
    final password = await _credentials.readPassword(server.id);
    if (account.isEmpty || password == null || password.isEmpty) {
      if (epoch == _epoch && currentServer?.id == server.id) {
        value = value.copyWith(
          serverId: server.id,
          status: AuthStatus.expired,
          clearToken: true,
          lastError: '登录状态已过期，请重新登录',
        );
      }
      await _credentials.clearToken(server.id);
      return null;
    }

    final previous = value;
    if (epoch == _epoch && currentServer?.id == server.id) {
      value = value.copyWith(
        serverId: server.id,
        status: AuthStatus.refreshing,
        clearError: true,
      );
    }

    final api = _makeApi(server.baseUrl, null, serverId: server.id);
    try {
      final token = await api.login(account, password);
      if (epoch != _epoch || currentServer?.id != server.id) return null;
      final learnedHeader = api.learnedTokenHeader;
      if (learnedHeader != null) _tokenHeaders[server.id] = learnedHeader;
      await _credentials.saveToken(server.id, token);
      if (epoch != _epoch || currentServer?.id != server.id) return null;
      _tokenCache[server.id] = token;
      value = value.copyWith(
        token: token,
        username: account,
        serverId: server.id,
        status: AuthStatus.authenticated,
        clearError: true,
      );
      return token;
    } on AniLinkApiException catch (error) {
      // 服务端已明确响应（HTTP 4xx/5xx 或业务 code 非 200，例如密码错误
      // 返回的 code=500）→ 续签失败，丢弃失效 token。网络/超时等异常
      // 走下面的 on Object，保留 token 供下次重试。
      if (epoch == _epoch && currentServer?.id == server.id) {
        value = value.copyWith(
          serverId: server.id,
          status: AuthStatus.expired,
          clearToken: true,
          lastError: '自动续签失败：$error',
        );
      }
      await _credentials.clearToken(server.id);
      _tokenCache.remove(server.id);
      return null;
    } on Object catch (error) {
      if (epoch == _epoch && currentServer?.id == server.id) {
        final restoredStatus =
            previous.token != null && previous.token!.isNotEmpty
            ? AuthStatus.authenticated
            : previous.status;
        value = value.copyWith(
          serverId: server.id,
          status: restoredStatus,
          lastError: '自动续签失败：$error',
        );
      }
      return null;
    } finally {
      api.dispose();
    }
  }

  Future<void> logout({bool forgetPassword = false}) async {
    _epoch++;
    _inFlightRefresh.clear();
    final server = currentServer;
    if (server == null) {
      value = AuthState.empty.copyWith(status: AuthStatus.expired);
      return;
    }
    _tokenCache.remove(server.id);
    if (forgetPassword) {
      await _credentials.clear(server.id);
    } else {
      await _credentials.clearToken(server.id);
    }
    value = AuthState(
      serverId: server.id,
      username: server.username.isEmpty ? null : server.username,
      status: AuthStatus.expired,
    );
  }

  Future<void> forgetServer(String serverId) async {
    _epoch++;
    _inFlightRefresh.remove(serverId);
    _tokenHeaders.remove(serverId);
    _tokenCache.remove(serverId);
    await _credentials.clear(serverId);
    if (value.serverId == serverId) {
      value = AuthState.empty.copyWith(status: AuthStatus.expired);
    }
  }

  AniLinkApi _makeApi(
    String baseUrl,
    String? Function()? tokenProvider, {
    String? serverId,
  }) {
    final factory = apiFactory;
    if (factory != null) return factory(baseUrl, tokenProvider);
    return AniLinkApi(
      baseUrl: baseUrl,
      tokenProvider:
          tokenProvider ??
          (serverId == null ? null : () => tokenForServer(serverId)),
      serverId: serverId,
      tokenHeaderProvider: serverId == null
          ? null
          : () => tokenHeaderFor(serverId),
      onUnauthorized: serverId == null
          ? null
          : () => handleUnauthorized(serverId: serverId),
    );
  }
}
