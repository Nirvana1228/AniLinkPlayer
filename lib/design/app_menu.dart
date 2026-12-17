import 'package:flutter/material.dart';

import 'design_tokens.dart';

/// 菜单里的一项。
class AppMenuItem<T> {
  const AppMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool enabled;
}

/// 打开一个应用统一的菜单。
///
/// ## 与 `PopupMenuButton` 默认样式的差别
///
/// 系统默认的菜单是 4dp 圆角 + 8dp 阴影，和「圆角 20+ 的卡片」放在
/// 同一个界面里会显得像另一个 App。这里改成：
///
/// * 圆角 **22dp**（玻璃风格）—— 与分组卡同级，因为菜单也是一块「面」；
/// * 阴影 **22dp**，比默认重，让它明确浮在内容之上；
/// * 菜单项最小高 **46dp**，图标在**尾部**（iOS 语汇）而不是前导；
/// * 危险项用 `error` 着色，并且图标一起染。
///
/// 设计约定还做了「从锚点胶囊半径变形到 22dp 圆角」的 morph 动画，
/// 那需要把菜单画在自定义 Overlay 里并自己驱动路径插值。这里用
/// `showMenu` 的默认入场（fade + scale），牺牲 morph 换稳定性——
/// morph 只在「从按钮里长出来」的场景有意义，而本项目多数菜单是从
/// 长按列表项弹出的，锚点本来就不是胶囊。
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<AppMenuItem<T>> items,
}) {
  final overlay = Overlay.of(context).context.findRenderObject();
  if (overlay is! RenderBox) return Future<T?>.value();
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final tokens = AppDesign.of(context);

  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
      Offset.zero & overlay.size,
    ),
    // 菜单宽度：min200 / max288（设计约定的取值）。
    constraints: const BoxConstraints(minWidth: 200, maxWidth: 288),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(tokens.isGlass ? 22 : 16),
    ),
    color: tokens.isGlass
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainer,
    elevation: tokens.isGlass ? 22 : 8,
    items: [
      for (final item in items)
        PopupMenuItem<T>(
          value: item.value,
          height: 46,
          enabled: item.enabled,
          padding: EdgeInsets.zero,
          child: _MenuRow(item: item),
        ),
    ],
  );
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({required this.item});

  final AppMenuItem<T> item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final Color color;
    if (!item.enabled) {
      color = scheme.onSurface.withValues(alpha: 0.38);
    } else if (item.destructive) {
      color = scheme.error;
    } else {
      color = scheme.onSurface;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
          if (item.icon != null) ...[
            const SizedBox(width: 12),
            SizedBox(
              width: 20,
              height: 20,
              child: Icon(item.icon, size: 20, color: color),
            ),
          ],
        ],
      ),
    );
  }
}

/// 从某个 widget 的位置弹出菜单（常用：长按列表项）。
Future<T?> showAppMenuAt<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required List<AppMenuItem<T>> items,
}) {
  final box = anchorContext.findRenderObject();
  if (box is! RenderBox) return Future<T?>.value();
  final origin = box.localToGlobal(Offset.zero);
  // 从锚点左上角偏下一点弹出，避免菜单盖住手指按的位置。
  return showAppMenu<T>(
    context: context,
    globalPosition: origin + Offset(box.size.width * 0.5, 0),
    items: items,
  );
}
