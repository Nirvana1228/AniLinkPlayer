import 'package:flutter/material.dart';

import '../data/auth_manager.dart';

/// 自动续签期间的全局遮罩。
///
/// 为什么需要遮罩而不是静默续签：续签要发一次网络请求（登录接口），
/// 在国内网络 + 反代场景下可能要 1~3 秒。这期间用户的「发送弹幕」
/// 已经点了、UI 却毫无反应，看起来就像卡死。
/// 遮罩至少告诉他「正在恢复登录状态」，并**阻断输入**——否则用户
/// 会以为第一次没点上，再点几次，续签成功后连发多条重复弹幕。
///
/// 挂在 `MaterialApp.builder` 上，所以任何页面（包括全屏播放）都盖得住。
class AuthRefreshOverlay extends StatelessWidget {
  const AuthRefreshOverlay({
    super.key,
    required this.auth,
    required this.child,
  });

  final AuthManager auth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthState>(
      valueListenable: auth,
      builder: (context, state, _) {
        return Stack(
          children: [
            child,
            // 用 IgnorePointer 包住而不是条件挂载：条件挂载会让整个
            // Stack 的 children 数量变化，child 子树被重建一次，
            // 正在播放的视频会闪一下。
            IgnorePointer(
              ignoring: !state.isRefreshing,
              child: AnimatedOpacity(
                opacity: state.isRefreshing ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: const _RefreshScrim(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RefreshScrim extends StatelessWidget {
  const _RefreshScrim();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0x99000000),
      child: Center(
        child: DecoratedBox(
          // 用一个固定色调的卡片，不依赖 Theme：
          // 全屏播放时 Theme 可能是纯黑背景，浅色卡片会更清楚。
          decoration: BoxDecoration(
            color: Color(0xFF1B2028),
            borderRadius: BorderRadius.all(Radius.circular(18)),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 28, vertical: 22),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                ),
                SizedBox(width: 16),
                Text(
                  '登录状态已过期，正在自动恢复…',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
