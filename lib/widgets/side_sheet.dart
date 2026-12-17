import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

/// 侧边浮层：横屏从右侧滑出，竖屏从底部弹起。
///
/// 播放器在**横屏全屏**下要调参数（弹幕密度、字幕样式、解码方式），
/// 这时底部弹层会把画面下半截整个糊住，而且横屏高度只有 ~400dp，
/// DraggableScrollableSheet 里能滚的区域窄得没法用滑杆。
/// 侧边浮层在横屏下只占右半侧，左边画面完整可见 —— 这与
/// 参考播放器 的 `VideoSideSheets`、参考播放器 的播放器设置面板是同一套做法。
///
/// 竖屏下反过来：屏幕窄而高，侧边浮层会被挤成一条，改回底部弹起。
Future<T?> showSideSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
  String barrierLabel = '关闭',
}) {
  final media = MediaQuery.of(context);
  final landscape = media.size.width > media.size.height;
  if (!landscape) {
    return showAppSheet<T>(
      context: context,
      barrierColor: Colors.black54,
      builder: builder,
    );
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (dialogContext, _, _) {
      final size = MediaQuery.of(dialogContext).size;
      return Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          // 右半侧，但不超过 520dp：超宽屏/平板上再宽就浪费了。
          width: (size.width * 0.46).clamp(300.0, 520.0),
          height: size.height,
          child: builder(dialogContext),
        ),
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// 侧边浮层的内容外壳：圆角 + 背景色 + 可选标题栏。
class SideSheetShell extends StatelessWidget {
  const SideSheetShell({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    this.onClose,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final VoidCallback? onClose;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        left: false,
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  ?trailing,
                  if (onClose != null)
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      tooltip: '关闭',
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: theme.dividerColor),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
