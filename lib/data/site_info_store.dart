import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/anilink_api.dart';
import '../models/site_info.dart';

/// 当前服务器的站点信息（站点名 / 描述）。
///
/// 为什么单独成一个 ValueNotifier 而不是塞进 `AppSettings`：
/// 它**属于服务器**而不是属于本机偏好——换一台服务器站点名就变了，
/// 而且它是服务端数据（不能跟着 SharedPreferences 一起落盘）。
///
/// 缓存策略：按 baseUrl 分桶放内存。站点名是部署级常量，切换 Tab
/// 不该反复请求；但它可能被管理员改，所以不落盘，冷启动重抓一次。
class SiteInfoStore extends ValueNotifier<SiteInfo> {
  SiteInfoStore(this._api) : super(SiteInfo.empty);

  AniLinkApi _api;

  final Map<String, SiteInfo> _cache = {};
  bool _loading = false;
  bool _disposed = false;

  String get _key => _api.baseUrl;

  /// 换服务器时重建绑定。
  void rebind(AniLinkApi api) {
    if (identical(_api, api)) return;
    _api = api;
    final cached = _cache[_key];
    if (cached != null) {
      value = cached;
    } else {
      value = SiteInfo.empty;
      unawaited(load());
    }
  }

  /// 拉取站点信息；命中缓存则直接返回。
  Future<void> load({bool force = false}) async {
    if (_loading || _disposed) return;
    final api = _api;
    final key = _key;

    if (!force) {
      final cached = _cache[key];
      if (cached != null) {
        value = cached;
        return;
      }
    }

    _loading = true;
    try {
      final info = await api.fetchSiteInfo();
      // 请求期间用户可能换了服务器或销毁了 store，晚到结果直接丢弃。
      if (_disposed || info == null || !identical(_api, api)) return;
      _cache[key] = info;
      if (key == _key) value = info;
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
