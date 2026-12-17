import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 逐台服务器查「站点名」的小工具。
///
/// ## 为什么不复用 `SiteInfoStore`
///
/// `SiteInfoStore` 只跟着**当前**服务器走（它的 `_api` 是单例）。
/// 但服务器列表页和首页的切换下拉需要**同时**显示好几台的站点名——
/// 那时它们都还不是「当前服务器」，`SiteInfoStore` 一个都答不上来。
///
/// 这里用 `HttpClient` 直连（不经过 `AniLinkApi`），因为：
/// * 不需要 token、不需要 401 续签——`/api/site/config` 是公开接口；
/// * 需要一个**很短的超时**（4 秒）。离线服务器不能让列表卡 30 秒；
/// * 结果按 baseUrl 缓存，切来切去不会重复请求。
class SiteNameResolver {
  SiteNameResolver._();

  static final Map<String, String?> _cache = {};

  /// 已解析的站点名（同步读缓存，未解析返回 null）。
  static String? cached(String baseUrl) => _cache[baseUrl];

  /// 查一台服务器的站点名；失败返回 null（调用方回落显示服务器名）。
  static Future<String?> resolve(String baseUrl) async {
    if (_cache.containsKey(baseUrl)) return _cache[baseUrl];

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.parse(
        '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/site/config',
      );
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != 200) {
        _cache[baseUrl] = null;
        return null;
      }
      final body = await response
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final decoded = jsonDecode(body);
      final data = decoded is Map ? decoded['data'] : null;
      final name = data is Map ? data['siteName']?.toString() : null;
      final resolved = (name == null || name.trim().isEmpty) ? null : name;
      _cache[baseUrl] = resolved;
      return resolved;
    } on Object {
      // 网络失败不缓存：服务器可能只是刚好没开，下次进列表应该重试。
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 清掉某台的缓存（改地址后重新查）。
  static void invalidate(String baseUrl) => _cache.remove(baseUrl);
}
