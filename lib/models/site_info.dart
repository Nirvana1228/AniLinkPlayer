import 'json_value.dart';

/// 站点信息（`GET /api/site/config`）。
///
/// 服务端把「这套部署叫什么」放在这里：`siteName` 是站点名（如「事件视界」），
/// 界面上作为首页标题展示，比裸的服务地址有辨识度得多。
class SiteInfo {
  const SiteInfo({
    required this.siteName,
    this.siteDescription,
    this.siteUrl,
    this.logoUrl,
  });

  /// 站点名；服务端没配时为空串，由 UI 兜底成服务器名。
  final String siteName;
  final String? siteDescription;

  /// 站点对外地址（可能与客户端连的地址不同，仅作展示/跳转）。
  final String? siteUrl;
  final String? logoUrl;

  bool get hasName => siteName.trim().isNotEmpty;

  static SiteInfo? fromJson(Object? raw) {
    final map = asMap(raw);
    if (map == null) return null;
    return SiteInfo(
      siteName: asString(map['siteName']) ?? '',
      siteDescription: asString(map['siteDescription']),
      siteUrl: asString(map['siteUrl']),
      logoUrl: asString(map['logo'] ?? map['logoUrl']),
    );
  }

  static const SiteInfo empty = SiteInfo(siteName: '');
}

/// 按服务器缓存站点信息。
///
/// 站点名是「部署级」的常量，切换 Tab 不该每次都请求一次；
/// 但服务器可以切换，所以按 serverId（没传 id 时按 baseUrl）分桶。
/// 100% 内存缓存，不落盘：站点名改了应该尽快反映出来，
/// 而它只有几百字节，冷启动多抓一次不算代价。
class SiteInfoCache {
  SiteInfoCache();

  final Map<String, SiteInfo> _byKey = {};

  SiteInfo? get(String key) => _byKey[key];

  void put(String key, SiteInfo info) => _byKey[key] = info;

  void clear() => _byKey.clear();
}
