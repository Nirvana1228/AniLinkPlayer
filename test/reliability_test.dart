import 'dart:convert';

import 'package:anilink_player_demo/data/auth_manager.dart';
import 'package:anilink_player_demo/data/credential_store.dart';
import 'package:anilink_player_demo/data/progress_store.dart';
import 'package:anilink_player_demo/data/server_profile.dart';
import 'package:anilink_player_demo/data/server_store.dart';
import 'package:anilink_player_demo/data/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('服务器活动状态', () {
    test('标记使用的服务器成为 startupServer，而非永远回落默认站', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await ServerStore.load();
      const a = ServerProfile(id: 'a', name: 'A', host: '127.0.0.1');
      const b = ServerProfile(id: 'b', name: 'B', host: '127.0.0.2');
      await store.upsert(a);
      await store.upsert(b);
      expect(store.startupServer?.id, 'a');

      await store.markUsed('b');
      expect(store.startupServer?.id, 'b');
      expect(store.value.activeServerId, 'b');
      expect(store.value.defaultServerId, 'a');

      await store.setDefault('a');
      expect(store.startupServer?.id, 'a');
      expect(store.value.activeServerId, 'a');
    });

    test('删除活动服务器后自动回落到剩余服务器', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await ServerStore.load();
      await store.upsert(
        const ServerProfile(id: 'a', name: 'A', host: '127.0.0.1'),
      );
      await store.upsert(
        const ServerProfile(id: 'b', name: 'B', host: '127.0.0.2'),
      );
      await store.markUsed('b');
      await store.remove('b');
      expect(store.startupServer?.id, 'a');
      expect(store.value.activeServerId, 'a');
    });
  });

  group('凭据与登出', () {
    test('saveToken 传空串会真正删除 token', () async {
      final store = CredentialStore(backend: InMemorySecretBackend());
      await store.saveToken('s1', 'token-1');
      expect(await store.readToken('s1'), 'token-1');
      await store.saveToken('s1', '');
      expect(await store.readToken('s1'), isNull);
    });

    test('logout 后冷启动不会恢复旧 token', () async {
      SharedPreferences.setMockInitialValues({});
      final servers = await ServerStore.load();
      await servers.upsert(
        const ServerProfile(
          id: 's1',
          name: '测试服',
          host: '127.0.0.1',
          username: 'alice',
        ),
      );
      final backend = InMemorySecretBackend();
      final credentials = CredentialStore(backend: backend);
      await credentials.saveToken('s1', 'saved-token');

      final auth = AuthManager(servers: servers, credentials: credentials);
      await auth.restore();
      expect(auth.value.isLoggedIn, isTrue);

      await auth.logout();
      expect(auth.value.token, isNull);
      expect(await credentials.readToken('s1'), isNull);

      final fresh = AuthManager(servers: servers, credentials: credentials);
      await fresh.restore();
      expect(fresh.value.isLoggedIn, isFalse);
      expect(fresh.value.status, AuthStatus.expired);
    });
  });

  group('本地数据服务器隔离', () {
    test('ProgressStore 按 serverId 分命名空间', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = ProgressStore(prefs, serverId: 'srv-a');
      await a.put(
        const PlayProgress(
          mediaId: '1',
          positionMs: 1000,
          durationMs: 10000,
          updatedAt: 1,
        ),
      );
      final b = ProgressStore(prefs, serverId: 'srv-b');
      expect(b.get('1'), isNull);
      a.setServer('srv-b');
      expect(a.get('1'), isNull);
      a.setServer('srv-a');
      expect(a.get('1')?.positionMs, 1000);
    });

    test('损坏或类型异常的设置不会导致启动崩溃', () async {
      SharedPreferences.setMockInitialValues({
        'app_settings_v2': jsonEncode({
          'autoResume': 'not-a-bool',
          'playbackRate': 'oops',
          'player': {'hwDec': 123, 'volumeGain': 'loud'},
        }),
      });
      final store = await SettingsStore.load();
      expect(store.value.autoResume, isTrue);
      expect(store.value.playbackRate, 1.0);
      expect(store.value.player, isNotNull);
    });
  });
}
