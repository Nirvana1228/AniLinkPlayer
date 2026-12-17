import 'dart:async';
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

  /// GitHub Release 资产下载加速链路。构建时可用
  /// `--dart-define=UPDATE_ASSET_MIRRORS=...,...` 覆盖。
  static const String _assetMirrorsRaw = String.fromEnvironment(
    'UPDATE_ASSET_MIRRORS',
    defaultValue: 'https://gh-proxy.com/,https://ghfast.top/',
  );

  /// GitHub API 查询加速链路（仅直连失败时启用）。
  static const String _apiMirrorsRaw = String.fromEnvironment(
    'UPDATE_API_MIRRORS',
    defaultValue: 'https://gh-proxy.com/',
  );

  static List<String> get assetMirrors => parseMirrors(_assetMirrorsRaw);

  static List<String> get apiMirrors => parseMirrors(_apiMirrorsRaw);

  static List<String> parseMirrors(String raw) {
    final result = <String>[];
    for (final item in raw.split(',')) {
      var value = item.trim();
      if (value.isEmpty) continue;
      if (!value.endsWith('/')) value = '$value/';
      final uri = Uri.tryParse(value);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) continue;
      if (!result.contains(value)) result.add(value);
    }
    return result;
  }
}

/// 一条可供下载的更新源（直连或公共加速链路）。
@immutable
class UpdateDownloadSource {
  const UpdateDownloadSource({
    required this.url,
    required this.label,
    required this.isMirror,
  });

  final String url;
  final String label;
  final bool isMirror;
}

class _SourceProbe {
  const _SourceProbe({required this.source, this.elapsedMs});

  final UpdateDownloadSource source;
  final int? elapsedMs;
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

  static Future<http.Response> _getRelease(
    http.Client client,
    String repo,
  ) async {
    final official = Uri.parse(
      '${UpdateConfig.apiBase}/repos/$repo/releases/latest',
    );
    Object? lastError;
    int? lastStatus;
    try {
      final response = await client
          .get(
            official,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'AniLinkPlayer',
            },
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) return response;
      // 404 是仓库真正没有 Release，换加速链路也不会变；403/5xx
      // 可能是直连被限流/阻断，继续尝试 API 加速链路。
      if (response.statusCode == 404) {
        throw const UpdateException('暂无可用 Release（请确认仓库已发布版本）');
      }
      lastStatus = response.statusCode;
    } on UpdateException {
      rethrow;
    } on Object catch (error) {
      lastError = error;
    }

    // 直连不可用（或超时）时尝试 API 加速链路，任一链路返回 200 即采用。
    for (final mirror in UpdateConfig.apiMirrors) {
      final uri = Uri.tryParse('$mirror$official');
      if (uri == null) continue;
      try {
        final response = await client
            .get(
              uri,
              headers: const {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'AniLinkPlayer',
              },
            )
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) return response;
        lastStatus = response.statusCode;
      } on Object catch (error) {
        lastError = error;
      }
    }
    if (lastStatus == 403) {
      throw const UpdateException('GitHub API 请求受限，请稍后重试');
    }
    if (lastStatus != null && lastError == null) {
      throw UpdateException('检查更新失败：HTTP $lastStatus');
    }
    throw UpdateException('检查更新失败：${lastError ?? '未知错误'}');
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
      final response = await _getRelease(httpClient, repo);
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

  /// 列出直连与公共加速链路（仅对 GitHub Release 资产生效）。
  static List<UpdateDownloadSource> _candidateSources(String downloadUrl) {
    final result = <UpdateDownloadSource>[
      UpdateDownloadSource(
        url: downloadUrl,
        label: 'GitHub 直连',
        isMirror: false,
      ),
    ];
    final uri = Uri.tryParse(downloadUrl);
    if (uri == null || uri.host != 'github.com') return result;
    for (final mirror in UpdateConfig.assetMirrors) {
      final host = Uri.tryParse(mirror)?.host ?? mirror;
      result.add(
        UpdateDownloadSource(
          url: '$mirror$downloadUrl',
          label: '$host 加速',
          isMirror: true,
        ),
      );
    }
    return result;
  }

  /// 并发探测各渠道的可达性与响应耗时，按最快优先排序。
  ///
  /// 探测只发 HEAD，不会下载整份安装包；探测失败的渠道仍保留在末尾
  /// 作为兜底，避免 HEAD 被个别代理拒绝导致完全无法下载。
  @visibleForTesting
  static Future<List<UpdateDownloadSource>> rankDownloadSources(
    String downloadUrl, {
    http.Client? client,
  }) async {
    final sources = _candidateSources(downloadUrl);
    if (sources.length <= 1) return sources;
    final httpClient = client ?? http.Client();
    final ownClient = client == null;
    try {
      final probes = await Future.wait([
        for (final source in sources) _probeSource(httpClient, source),
      ]);
      final reachable =
          probes.where((probe) => probe.elapsedMs != null).toList()
            ..sort((a, b) => a.elapsedMs!.compareTo(b.elapsedMs!));
      final unreachable = probes
          .where((probe) => probe.elapsedMs == null)
          .toList();
      return [
        for (final probe in reachable) probe.source,
        for (final probe in unreachable) probe.source,
      ];
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static Future<_SourceProbe> _probeSource(
    http.Client client,
    UpdateDownloadSource source,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final response = await client
          .head(
            Uri.parse(source.url),
            headers: const {'User-Agent': 'AniLinkPlayer', 'Accept': '*/*'},
          )
          .timeout(const Duration(seconds: 4));
      stopwatch.stop();
      if (response.statusCode >= 200 && response.statusCode < 400) {
        return _SourceProbe(
          source: source,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
      }
    } on Object {
      // 探测失败：排到末尾兜底。
    }
    return _SourceProbe(source: source);
  }

  /// 下载更新包到临时目录。先写 `.part` 再改名，避免半截文件被安装。
  ///
  /// 会自动探测 GitHub 直连和公共加速链路，优先使用响应最快且下载
  /// 完整的来源；任一路径失败会切换到下一个，并重新做大小/SHA-256 校验。
  static Future<File> downloadUpdate(
    UpdateInfo info, {
    http.Client? client,
    void Function(int received, int total)? onProgress,
    void Function(String label)? onSourceChanged,
    @visibleForTesting Directory? directory,
  }) async {
    final asset = info.asset;
    if (asset == null) throw const UpdateException('当前版本没有可下载的安装包');
    final http.Client httpClient = client ?? http.Client();
    final ownClient = client == null;
    try {
      final sources = await rankDownloadSources(
        asset.downloadUrl,
        client: httpClient,
      );
      final dir = directory ?? await getTemporaryDirectory();
      await dir.create(recursive: true);
      final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File('${dir.path}/$safeName');
      Object? lastError;
      for (final source in sources) {
        onSourceChanged?.call(source.label);
        try {
          return await _downloadFromSource(
            httpClient,
            source,
            asset,
            target,
            onProgress,
          );
        } on Object catch (error) {
          lastError = error;
          final part = File('${target.path}.part');
          try {
            if (await part.exists()) await part.delete();
          } on Object {
            // 清理失败不覆盖原始错误。
          }
        }
      }
      if (lastError is UpdateException) throw lastError;
      throw UpdateException('下载更新失败：${lastError ?? '没有可用下载链路'}');
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static Future<File> _downloadFromSource(
    http.Client httpClient,
    UpdateDownloadSource source,
    UpdateAsset asset,
    File target,
    void Function(int received, int total)? onProgress,
  ) async {
    final request = http.Request('GET', Uri.parse(source.url))
      ..headers['User-Agent'] = 'AniLinkPlayer'
      ..headers['Accept'] = '*/*';
    final response = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw UpdateException('下载更新失败：HTTP ${response.statusCode}');
    }
    final part = File('${target.path}.part');
    if (await part.exists()) await part.delete();
    final sink = part.openWrite();
    final total = response.contentLength ?? asset.size;
    var received = 0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 30),
      )) {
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
    if (total > 0 && received != total) {
      await part.delete();
      throw UpdateException('更新包不完整：$received/$total 字节');
    }
    if (asset.size > 0 && received != asset.size) {
      await part.delete();
      throw const UpdateException('更新包大小与 Release 声明不一致');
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
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    return target;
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
