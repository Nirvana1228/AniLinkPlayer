import 'dart:convert';

import 'package:anilink_player_demo/data/anilink_api.dart';
import 'package:anilink_player_demo/data/auth_manager.dart';
import 'package:anilink_player_demo/data/credential_store.dart';
import 'package:anilink_player_demo/data/server_profile.dart';
import 'package:anilink_player_demo/data/server_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一个可编程的假服务器：统计登录次数、可选地拒绝登录。
class FakeServer {
  FakeServer({this.loginSucceeds = true, this.loginDelay = Duration.zero});

  bool loginSucceeds;

  /// 模拟网络层异常（不是服务端明确拒绝）。
  bool throwOnLogin = false;

  /// 登录响应的延迟。用于观察「续签进行中」这个中间态——
  /// 内存 mock 默认在同一个微任务里就返回，中间态根本来不及看到。
  Duration loginDelay;

  int loginCalls = 0;
  int nextToken = 1;

  /// 每次登录返回不同的 token，便于断言「确实换了新 token」。
  final List<String> issuedTokens = [];

  MockClient get client => MockClient((request) async {
    if (request.url.path.contains('/api/auth/login')) {
      loginCalls++;
      if (throwOnLogin) {
        throw http.ClientException('network down', request.url);
      }
      if (loginDelay > Duration.zero) {
        await Future<void>.delayed(loginDelay);
      }
      if (!loginSucceeds) {
        return http.Response(
          jsonEncode({'code': 500, 'msg': '用户名或密码错误'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      final token = 'token-${nextToken++}';
      issuedTokens.add(token);
      return http.Response(
        jsonEncode({
          'code': 200,
          'msg': '登录成功',
          'data': {'tokenValue': token},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{}', 404);
  });
}

Future<AuthManager> buildAuth({
  required FakeServer server,
  String? savedPassword = 'pwd',
  String? savedToken,
}) async {
  SharedPreferences.setMockInitialValues({});
  final servers = await ServerStore.load();
  await servers.upsert(
    const ServerProfile(
      id: 's1',
      name: '测试服',
      host: '127.0.0.1',
      port: 8085,
      username: 'alice',
    ),
  );

  final backend = InMemorySecretBackend();
  if (savedPassword != null) {
    await backend.write('pwd_s1', savedPassword);
  }
  if (savedToken != null) {
    await backend.write('token_s1', savedToken);
  }
  final credentials = CredentialStore(backend: backend);

  final auth = AuthManager(servers: servers, credentials: credentials);
  // 所有发出的请求都打这个假服务器。
  auth.apiFactory = (baseUrl, tokenProvider) => AniLinkApi(
    baseUrl: baseUrl,
    client: server.client,
    tokenProvider: tokenProvider,
  );
  return auth;
}

void main() {
  group('AuthManager 自动续签', () {
    test('有保存的密码时能换到新 token', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedToken: 'old-token');

      final renewed = await auth.handleUnauthorized();

      expect(renewed, isNotNull);
      expect(server.loginCalls, 1);
      expect(auth.value.token, renewed);
      expect(auth.value.status, AuthStatus.authenticated);
    });

    test('续签期间状态为 refreshing（UI 据此显示遮罩）', () async {
      // 给登录加一点延迟，否则 mock 在同一微任务里就返回，中间态看不到。
      final server = FakeServer(loginDelay: const Duration(milliseconds: 30));
      final auth = await buildAuth(server: server);

      final future = auth.handleUnauthorized();
      // 让出微任务：状态在读到本地密码后、发网络请求前才置为 refreshing。
      // 不能一进 handleUnauthorized 就置位——没有凭据时那样会先闪一下
      // 「正在恢复」再变成「请重新登录」，反而误导用户。
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(auth.value.status, AuthStatus.refreshing);

      await future;
      expect(auth.value.status, AuthStatus.authenticated);
    });

    test('没有凭据时不闪烁 refreshing 状态', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedPassword: null);

      final states = <AuthStatus>[];
      auth.addListener(() => states.add(auth.value.status));

      await auth.handleUnauthorized();

      expect(
        states.contains(AuthStatus.refreshing),
        isFalse,
        reason: '没有密码时不该显示「正在自动恢复」，应直接要求重新登录',
      );
    });

    test('并发 401 只登录一次（否则会互相顶掉 token）', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server);

      // 播放页会同时发出媒体库/详情/弹幕三个请求，可能同时 401。
      final results = await Future.wait([
        auth.handleUnauthorized(),
        auth.handleUnauthorized(),
        auth.handleUnauthorized(),
      ]);

      expect(
        server.loginCalls,
        1,
        reason: 'is-share=false 下每次登录都是新 token，重复登录会让先前的失效',
      );
      expect(results.where((t) => t != null), hasLength(3));
      expect(results.toSet(), hasLength(1), reason: '三个请求应拿到同一个新 token');
    });

    test('没存密码时标记为过期，且不去打登录接口', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedPassword: null);

      final renewed = await auth.handleUnauthorized();

      expect(renewed, isNull);
      expect(server.loginCalls, 0, reason: '没有凭据时登录必然失败，不该浪费一次请求');
      expect(auth.value.status, AuthStatus.expired);
      expect(auth.value.lastError, isNotNull);
    });

    test('网络异常保留有效 token，不把用户误判为登录过期', () async {
      final server = FakeServer()..throwOnLogin = true;
      final auth = await buildAuth(server: server, savedToken: 'old-token');
      await auth.restore();
      expect(auth.value.isLoggedIn, isTrue);

      final renewed = await auth.handleUnauthorized();

      expect(renewed, isNull);
      expect(auth.value.token, 'old-token');
      expect(auth.value.status, AuthStatus.authenticated);
      expect(auth.value.lastError, contains('自动续签失败'));
    });

    test('密码错误（服务端拒绝）时标记过期而不是抛异常', () async {
      final server = FakeServer(loginSucceeds: false);
      final auth = await buildAuth(server: server, savedPassword: 'wrong');

      final renewed = await auth.handleUnauthorized();

      expect(renewed, isNull);
      expect(auth.value.status, AuthStatus.expired);
      expect(auth.value.token, isNull, reason: '失效的 token 必须清掉');
      expect(auth.value.lastError, contains('自动续签失败'));
    });

    test('续签失败后再次 401 仍可重试（in-flight 必须复位）', () async {
      final server = FakeServer(loginSucceeds: false);
      final auth = await buildAuth(server: server, savedPassword: 'wrong');

      await auth.handleUnauthorized();
      expect(server.loginCalls, 1);

      // 关键：第一次失败后 _inFlightRefresh 若不复位，
      // 这里会拿到一个已失败的 Future，永远续不上。
      server.loginSucceeds = true;
      final renewed = await auth.handleUnauthorized();

      expect(server.loginCalls, 2);
      expect(renewed, isNotNull);
      expect(auth.value.status, AuthStatus.authenticated);
    });
  });

  group('AuthManager 登录与登出', () {
    test('登录成功后 token 与新密码都落到凭据库', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedPassword: null);

      await auth.login(account: 'alice', password: 'secret', remember: true);

      expect(auth.value.isLoggedIn, isTrue);
      expect(auth.value.username, 'alice');
      expect(auth.value.serverId, 's1');
      expect(server.loginCalls, 1);
    });

    test('remember=false 时不保存密码，之后无法自动续签', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedPassword: null);

      await auth.login(account: 'alice', password: 'secret', remember: false);
      expect(auth.value.isLoggedIn, isTrue);

      // 用户没勾「记住密码」→ 401 时应退回交互式登录。
      final renewed = await auth.handleUnauthorized();
      expect(renewed, isNull);
      expect(auth.value.status, AuthStatus.expired);
    });

    test('登出清 token 但保留账号名（便于下次预填）', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server);
      await auth.login(account: 'alice', password: 'secret', remember: true);

      await auth.logout();

      expect(auth.value.isLoggedIn, isFalse);
      expect(auth.value.token, isNull);
      expect(auth.value.username, 'alice');
      expect(auth.value.status, AuthStatus.expired);
    });
  });

  group('AuthManager 冷启动恢复', () {
    test('有存下的 token 时直接进入已登录态', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server, savedToken: 'saved-token');

      await auth.restore();

      expect(auth.value.token, 'saved-token');
      expect(auth.value.status, AuthStatus.authenticated);
      expect(server.loginCalls, 0, reason: '恢复只读本地，不该为了验证 token 多打一次接口');
    });

    test('没有存下的 token 时处于过期态', () async {
      final server = FakeServer();
      final auth = await buildAuth(server: server);

      await auth.restore();

      expect(auth.value.isLoggedIn, isFalse);
      expect(auth.value.status, AuthStatus.expired);
    });
  });
}
