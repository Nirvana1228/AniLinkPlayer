import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 极小的键值存储接口，只为让凭据层可测试。
///
/// 直接依赖 [FlutterSecureStorage] 会让单元测试必须跑真机 Keystore；
/// 抽出这一层后，测试注入内存实现即可覆盖「续签读到密码」这类逻辑。
abstract class SecretBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<void> deleteAll();
}

/// 生产实现：Android Keystore / iOS Keychain。
///
/// 用插件默认的 [AndroidOptions]：v11 起默认就是
/// AES-GCM 数据加密 + RSA-OAEP 密钥包装（API 23+），
/// 已不再需要旧版的 `encryptedSharedPreferences` 开关。
class SecureStorageBackend implements SecretBackend {
  SecureStorageBackend([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(
              // Keystore 失效（刷机/恢复备份）时自动重置而不是永久报错。
              // 代价是那次会丢已存凭据，降级为「需要重新登录」——
              // 比让整个凭据层永久不可用要好。
              resetOnError: true,
            ),
          );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// 测试用内存实现。
class InMemorySecretBackend implements SecretBackend {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<void> deleteAll() async => values.clear();
}

/// 凭据存储：账号密码 + Sa-Token。
///
/// 与 `ServerStore` 的分工是刻意的：
/// * 服务器地址、用户名属于**非敏感**配置，放 SharedPreferences，
///   便于排查，也不依赖 Keystore；
/// * 密码与 token 属于**凭据**，必须走 Android Keystore（iOS Keychain）。
///   即使 `data/data` 被整体拷走，没有 Keystore 里的密钥也解不开。
///
/// 这是自动续签能成立的前提——续签得能在用户无感知的情况下
/// 重新提交一次登录表单，所以密码必须真的存下来。
/// 相应地，登录面板必须明确告知用户「凭据加密保存在本机」。
class CredentialStore {
  CredentialStore({SecretBackend? backend})
    : _backend = backend ?? SecureStorageBackend();

  final SecretBackend _backend;

  static String _passwordKey(String serverId) => 'pwd_$serverId';
  static String _tokenKey(String serverId) => 'token_$serverId';

  /// 保存密码（登录成功时调用）。空密码视为「清除」。
  Future<void> savePassword(String serverId, String password) async {
    if (serverId.isEmpty) return;
    if (password.isEmpty) {
      await _safeDelete(_passwordKey(serverId));
      return;
    }
    try {
      await _backend.write(_passwordKey(serverId), password);
    } on Object {
      // 写失败不该让登录流程失败：下次续签会退化成交互式登录。
    }
  }

  Future<String?> readPassword(String serverId) async {
    if (serverId.isEmpty) return null;
    return _safeRead(_passwordKey(serverId));
  }

  Future<void> saveToken(String serverId, String token) async {
    if (serverId.isEmpty) return;
    if (token.isEmpty) {
      await _safeDelete(_tokenKey(serverId));
      return;
    }
    try {
      await _backend.write(_tokenKey(serverId), token);
    } on Object {
      // token 落盘失败只是丢掉「免登录」体验，不影响本次会话。
    }
  }

  Future<void> clearToken(String serverId) async {
    if (serverId.isEmpty) return;
    await _safeDelete(_tokenKey(serverId));
  }

  Future<String?> readToken(String serverId) async {
    if (serverId.isEmpty) return null;
    return _safeRead(_tokenKey(serverId));
  }

  /// 清除某台服务器的凭据（删服务器 / 登出时调用）。
  Future<void> clear(String serverId) async {
    if (serverId.isEmpty) return;
    await _safeDelete(_passwordKey(serverId));
    await _safeDelete(_tokenKey(serverId));
  }

  /// 清空全部凭据。
  Future<void> clearAll() async {
    try {
      await _backend.deleteAll();
    } on Object {
      // 部分平台不支持 deleteAll，忽略。
    }
  }

  /// 读失败一律当「没存过」。
  ///
  /// Keystore 在刷机、换设备、系统大版本升级后可能失效，
  /// 此时读取会抛异常。降级成「需要重新登录」是正确行为，
  /// 绝不能让它把调用方（比如启动流程）整个打挂。
  Future<String?> _safeRead(String key) async {
    try {
      final value = await _backend.read(key);
      if (value == null || value.isEmpty) return null;
      return value;
    } on Object {
      return null;
    }
  }

  Future<void> _safeDelete(String key) async {
    try {
      await _backend.delete(key);
    } on Object {
      // 删不掉不影响功能，忽略。
    }
  }
}

/// 供 UI 观察「密码是否已保存」。
@immutable
class SavedCredential {
  const SavedCredential({this.username, this.hasPassword = false});

  final String? username;
  final bool hasPassword;
}
