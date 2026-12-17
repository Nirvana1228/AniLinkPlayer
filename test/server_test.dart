import 'package:anilink_player_demo/data/credential_store.dart';
import 'package:anilink_player_demo/data/server_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ServerProfile 地址拼装', () {
    test('默认端口不显式写出', () {
      const http = ServerProfile(id: 'a', name: 'a', host: 'nas.local');
      expect(http.baseUrl, 'http://nas.local');

      const https = ServerProfile(
        id: 'b',
        name: 'b',
        host: 'nas.local',
        useHttps: true,
      );
      expect(https.baseUrl, 'https://nas.local');
    });

    test('非默认端口会带上', () {
      const profile = ServerProfile(
        id: 'a',
        name: 'a',
        host: 'nas.local',
        port: 8096,
      );
      expect(profile.baseUrl, 'http://nas.local:8096');
    });

    test('路径自动补前导斜杠并去掉尾部斜杠', () {
      const noSlash = ServerProfile(
        id: 'a',
        name: 'a',
        host: 'nas.local',
        basePath: 'emby',
      );
      expect(noSlash.baseUrl, 'http://nas.local/emby');

      const trailing = ServerProfile(
        id: 'b',
        name: 'b',
        host: 'nas.local',
        basePath: '/emby/',
      );
      expect(trailing.baseUrl, 'http://nas.local/emby');
    });

    test('从整条 URL 反解各字段', () {
      final profile = ServerProfile.fromRawUrl(
        'https://nas.example.com:8443/emby',
        id: 'x',
      );
      expect(profile.host, 'nas.example.com');
      expect(profile.useHttps, isTrue);
      expect(profile.port, 8443);
      expect(profile.basePath, '/emby');
      expect(profile.baseUrl, 'https://nas.example.com:8443/emby');
    });

    test('无协议的裸地址也能解析', () {
      final profile = ServerProfile.fromRawUrl('192.168.1.10:8096', id: 'y');
      expect(profile.host, '192.168.1.10');
      expect(profile.useHttps, isFalse);
      expect(profile.port, 8096);
      expect(profile.basePath, '');
    });

    test('没有端口时 port 为 null，回落到协议默认值', () {
      final profile = ServerProfile.fromRawUrl('http://nas.local/emby');
      expect(profile.port, isNull);
      expect(profile.effectivePort, 80);
      expect(profile.baseUrl, 'http://nas.local/emby');
    });

    test('JSON 往返不丢字段', () {
      const original = ServerProfile(
        id: 'abc',
        name: '客厅 NAS',
        host: '192.168.1.10',
        useHttps: true,
        port: 8920,
        basePath: '/emby',
        username: 'alice',
        createdAt: 1000,
        lastUsedAt: 2000,
      );
      final restored = ServerProfile.fromJson(original.toJson());
      expect(restored, isNotNull);
      expect(restored!.id, original.id);
      expect(restored.name, original.name);
      expect(restored.host, original.host);
      expect(restored.useHttps, isTrue);
      expect(restored.port, 8920);
      expect(restored.basePath, '/emby');
      expect(restored.username, 'alice');
      expect(restored.baseUrl, original.baseUrl);
    });
  });

  group('CredentialStore', () {
    test('密码与 token 按 serverId 隔离', () async {
      final backend = InMemorySecretBackend();
      final store = CredentialStore(backend: backend);

      await store.savePassword('s1', 'pwd-1');
      await store.savePassword('s2', 'pwd-2');
      await store.saveToken('s1', 'token-1');

      expect(await store.readPassword('s1'), 'pwd-1');
      expect(await store.readPassword('s2'), 'pwd-2');
      expect(await store.readToken('s1'), 'token-1');
      expect(await store.readToken('s2'), isNull);
    });

    test('保存空密码等于清除（用户关掉「记住密码」）', () async {
      final store = CredentialStore(backend: InMemorySecretBackend());

      await store.savePassword('s1', 'pwd');
      expect(await store.readPassword('s1'), 'pwd');

      await store.savePassword('s1', '');
      expect(
        await store.readPassword('s1'),
        isNull,
        reason: '关掉记住密码后必须真的删掉，否则续签仍会用旧密码',
      );
    });

    test('clear 会同时清掉密码与 token', () async {
      final store = CredentialStore(backend: InMemorySecretBackend());

      await store.savePassword('s1', 'pwd');
      await store.saveToken('s1', 'token');
      await store.clear('s1');

      expect(await store.readPassword('s1'), isNull);
      expect(await store.readToken('s1'), isNull);
    });

    test('后端读取抛异常时降级为「没存过」而不是崩溃', () async {
      final store = CredentialStore(backend: _ThrowingBackend());
      // Keystore 失效的典型表现：读抛异常。调用方必须能继续跑。
      expect(await store.readPassword('s1'), isNull);
      expect(await store.readToken('s1'), isNull);
    });
  });
}

/// 模拟 Keystore 失效：所有读操作抛异常。
class _ThrowingBackend implements SecretBackend {
  @override
  Future<String?> read(String key) async =>
      throw StateError('Keystore unavailable');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('Keystore unavailable');

  @override
  Future<void> delete(String key) async {}

  @override
  Future<void> deleteAll() async {}
}
