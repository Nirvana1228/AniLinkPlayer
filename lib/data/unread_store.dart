import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/anilink_api.dart';
import 'auth_manager.dart';

/// 未读消息数（首页右上角铃铛的红点/数字）。
///
/// 与 `AuthManager` 联动：登录后才请求（未登录必然 401），
/// 登出立刻清零——否则红点会留在界面上，用户点进去却什么都看不到。
///
/// 「全部已读」之后也要清零：那是一次写操作，结果不经过服务端推送，
/// 只能由调用方手动告知（[markAllRead] 内部会调接口再刷新）。
class UnreadStore extends ValueNotifier<int> {
  UnreadStore({required this._auth, required this._api}) : super(0) {
    _auth.addListener(_onAuthChanged);
    if (_auth.value.isLoggedIn) unawaited(refresh());
  }

  final AuthManager _auth;
  AniLinkApi _api;
  bool _loading = false;
  bool _disposed = false;

  int get unread => value;
  bool get hasUnread => value > 0;

  /// 换服务器时重建绑定（token 也换了，旧计数无意义）。
  void rebind(AniLinkApi api) {
    if (identical(_api, api)) return;
    _api = api;
    value = 0;
    if (_auth.value.isLoggedIn) unawaited(refresh());
  }

  void _onAuthChanged() {
    if (_auth.value.isLoggedIn) {
      unawaited(refresh());
    } else {
      value = 0;
    }
  }

  /// 重新拉一次未读数。
  Future<void> refresh() async {
    if (_loading || !_auth.value.isLoggedIn || _disposed) return;
    _loading = true;
    final api = _api;
    final auth = _auth;
    try {
      final count = await api.fetchUnreadCount();
      // 请求期间可能登出/切服/页面销毁；晚到的计数不能覆盖新状态。
      if (_disposed || !identical(_api, api) || !auth.value.isLoggedIn) return;
      if (count != null) value = count;
    } finally {
      _loading = false;
    }
  }

  /// 一键全部已读，成功后本地清零。
  ///
  /// 不做乐观更新：这个接口很轻（一次 UPDATE），等它成功再清零更稳，
  /// 否则失败后红点消失、用户以为已经读过了。
  Future<bool> markAllRead() async {
    if (!_auth.value.isLoggedIn) return false;
    try {
      await _api.markAllMessagesRead();
      value = 0;
      return true;
    } on Object {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _auth.removeListener(_onAuthChanged);
    super.dispose();
  }
}
