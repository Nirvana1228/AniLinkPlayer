import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'system_channel.dart';

/// 更新源配置。发布流水线通过 `--dart-define=GITHUB_REPO=owner/repo` 注入真实仓库。
class UpdateConfig {
  static const String repository = String.fromEnvironment(
    'GITHUB_REPO',
    defaultValue: 'eventhorizonsky/AniLinkPlayer',
  );

  static const String apiBase = 'https://api.github.com';
}

@immutable
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
    this.digest,
  });

  final String name;
  final String downloadUrl;
  final int size;

  /// GitHub Release asset digest，例如 `sha256:...`。
  final String? digest;
}

@immutable
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.tagName,
    required this.releaseUrl,
    required this.notes,
    this.asset,
  });

  final String version;
  final String tagName;
  final String releaseUrl;
  final String notes;
  final UpdateAsset? asset;
}

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UpdateService {
  UpdateService._();

  static Future<String> currentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.trim().isNotEmpty) return info.version.trim();
    } on Object {
      // 测试环境 / 插件不可用时返回兜底版本。
    }
    return '0.0.0';
  }

  /// 查询 GitHub 最新正式 Release。没有新版本或没有可用资产时返回 null。
  static Future<UpdateInfo?> checkForUpdates({
    http.Client? client,
    String? currentVersion,
    String? repository,
  }) async {
    final repo = (repository ?? UpdateConfig.repository).trim();
    if (repo.isEmpty || !repo.contains('/')) return null;
    final http.Client httpClient = client ?? http.Client();
    final ownClient = client == null;
    try {
      final response = await httpClient
          .get(
            Uri.parse('${UpdateConfig.apiBase}/repos/$repo/releases/latest'),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'AniLinkPlayer',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 404) {
        throw const UpdateException('暂无可用 Release（请确认仓库已发布版本）');
      }
      if (response.statusCode == 403) {
        throw const UpdateException('GitHub API 请求受限，请稍后重试');
      }
      if (response.statusCode != 200) {
        throw UpdateException('检查更新失败：HTTP ${response.statusCode}');
      }
      final raw = jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is! Map) throw const UpdateException('更新信息格式异常');
      if (raw['draft'] == true || raw['prerelease'] == true) return null;

      final tag = raw['tag_name']?.toString() ?? '';
      final latest = normalizeVersion(tag);
      if (latest.isEmpty) return null;
      final now = currentVersion ?? await UpdateService.currentVersion();
      if (compareVersions(latest, now) <= 0) return null;

      final assetsRaw = raw['assets'];
      final assets = <UpdateAsset>[];
      if (assetsRaw is List) {
        for (final item in assetsRaw) {
          if (item is! Map) continue;
          final name = item['name']?.toString() ?? '';
          final url = item['browser_download_url']?.toString() ?? '';
          if (name.isEmpty || url.isEmpty) continue;
          assets.add(
            UpdateAsset(
              name: name,
              downloadUrl: url,
              size: (item['size'] as num?)?.toInt() ?? 0,
              digest: item['digest']?.toString(),
            ),
          );
        }
      }
      final asset = await _selectAsset(assets);
      return UpdateInfo(
        version: latest,
        tagName: tag,
        releaseUrl: raw['html_url']?.toString() ?? '',
        notes: raw['body']?.toString() ?? '',
        asset: asset,
      );
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static Future<UpdateAsset?> _selectAsset(List<UpdateAsset> assets) async {
    if (assets.isEmpty) return null;
    String? match;
    if (!kIsWeb && Platform.isAndroid) {
      final abi = await SystemChannel.primaryAbi();
      final key = abi.contains('x86_64')
          ? 'x86_64'
          : abi.contains('arm64')
          ? 'arm64-v8a'
          : abi.contains('armeabi')
          ? 'armeabi-v7a'
          : 'arm64-v8a';
      match = key;
    } else if (!kIsWeb && Platform.isWindows) {
      match = 'windows';
    } else if (!kIsWeb && Platform.isMacOS) {
      match = 'macos';
    } else if (!kIsWeb && Platform.isLinux) {
      match = 'linux';
    } else if (!kIsWeb && Platform.isIOS) {
      match = 'ios';
    }
    if (match == null) return null;
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (!lower.contains(match)) continue;
      if (!kIsWeb && Platform.isAndroid && !lower.endsWith('.apk')) continue;
      if (!kIsWeb &&
          (Platform.isWindows || Platform.isMacOS) &&
          !lower.endsWith('.zip')) {
        continue;
      }
      if (!kIsWeb &&
          Platform.isLinux &&
          !(lower.endsWith('.tar.gz') || lower.endsWith('.zip'))) {
        continue;
      }
      if (!kIsWeb &&
          Platform.isIOS &&
          !(lower.endsWith('.ipa') || lower.endsWith('.zip'))) {
        continue;
      }
      return asset;
    }
    return null;
  }

  /// 下载更新包到临时目录。先写 `.part` 再改名，避免半截文件被安装。
  static Future<File> downloadUpdate(
    UpdateInfo info, {
    http.Client? client,
    void Function(int received, int total)? onProgress,
  }) async {
    final asset = info.asset;
    if (asset == null) throw const UpdateException('当前版本没有可下载的安装包');
    final http.Client httpClient = client ?? http.Client();
    final ownClient = client == null;
    try {
      final request = http.Request('GET', Uri.parse(asset.downloadUrl))
        ..headers['User-Agent'] = 'AniLinkPlayer';
      final response = await httpClient
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateException('下载更新失败：HTTP ${response.statusCode}');
      }
      final dir = await getTemporaryDirectory();
      final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File('${dir.path}/$safeName');
      final part = File('${target.path}.part');
      if (await part.exists()) await part.delete();
      final sink = part.openWrite();
      final total = response.contentLength ?? asset.size;
      var received = 0;
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
        await sink.close();
      } on Object {
        try {
          await sink.close();
        } on Object {
          // ignore
        }
        rethrow;
      }
      if (await target.exists()) await target.delete();
      if (total > 0 && received != total) {
        await part.delete();
        throw UpdateException('更新包不完整：$received/$total 字节');
      }
      if (asset.size > 0 && received != asset.size) {
        await part.delete();
        throw UpdateException('更新包大小与 Release 声明不一致');
      }
      final expectedDigest = _sha256Of(asset.digest);
      if (expectedDigest != null) {
        final actualDigest = (await sha256.bind(part.openRead()).first)
            .toString();
        if (actualDigest.toLowerCase() != expectedDigest) {
          await part.delete();
          throw const UpdateException('更新包 SHA-256 校验失败，已删除下载文件');
        }
      }
      await part.rename(target.path);
      return target;
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  /// 只接受 `sha256:<hex>`；其它算法/格式不猜测。
  static String? _sha256Of(String? digest) {
    final value = digest?.trim();
    if (value == null || value.isEmpty) return null;
    final parts = value.split(':');
    if (parts.length != 2 || parts.first.toLowerCase() != 'sha256') return null;
    final hex = parts.last.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) return null;
    return hex;
  }

  /// Android 调起系统安装器；桌面平台用默认程序打开下载的更新包。
  static Future<bool> installDownloaded(
    File file, {
    required bool android,
  }) async {
    if (android) return SystemChannel.installApk(file.path);
    try {
      if (Platform.isWindows) {
        // 不要经过 cmd /c start：文件路径中的 & 等字符会被二次解析。
        await Process.start('explorer.exe', [file.path]);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [file.path]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [file.path]);
        return true;
      }
    } on Object {
      return false;
    }
    return false;
  }

  static String normalizeVersion(String input) {
    var value = input.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }
    final plus = value.indexOf('+');
    if (plus >= 0) value = value.substring(0, plus);
    final dash = value.indexOf('-');
    if (dash >= 0) value = value.substring(0, dash);
    return value;
  }

  /// 简单的语义化版本比较；构建号（+N）不参与比较。
  static int compareVersions(String a, String b) {
    final pa = normalizeVersion(a)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final pb = normalizeVersion(b)
        .split('.')
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
