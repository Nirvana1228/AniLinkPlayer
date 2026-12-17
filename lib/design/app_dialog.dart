import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'liquid_glass.dart';

/// 对话框里的一个动作。
class AppDialogAction {
  const AppDialogAction({
    required this.label,
    this.onPressed,
    this.isPrimary = false,
    this.isDestructive = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// 主要动作（确认）。底色是 `primary @ 14%`。
  final bool isPrimary;

  /// 破坏性动作（删除）。文字用 `error`。
  final bool isDestructive;
}

/// 打开一个应用统一的对话框。
///
/// 与 `AlertDialog` 的差别：
/// * 宽度 min280 / max420（宽屏 560）；
/// * 按钮**横排还是竖排由宽度算出来**，不是按数量猜；
/// * 按钮是 `minHeight 46` 的胶囊，主次动作靠底色区分（14% vs 6%）；
/// * 玻璃风格下面板是磨砂玻璃，MD3 下是实心 `surfaceContainerHigh`。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  String? title,
  String? message,
  IconData? icon,
  required List<AppDialogAction> actions,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) =>
        AppDialog(title: title, message: message, icon: icon, actions: actions),
  );
}

class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.title,
    this.message,
    this.icon,
    required this.actions,
  });

  final String? title;
  final String? message;
  final IconData? icon;
  final List<AppDialogAction> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = AppDesign.of(context);

    final width = MediaQuery.sizeOf(context).width;
    final maxWidth = width < 600 ? 420.0 : 560.0;
    // 有图标时整体居中（图标 + 标题 + 正文一起），无图标时左对齐。
    final centered = icon != null;

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 28, color: scheme.primary),
            const SizedBox(height: 14),
          ],
          if (title != null)
            Text(
              title!,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: theme.textTheme.titleLarge?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (title != null) const SizedBox(height: 10),
          if (message != null)
            Text(
              message!,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          // 只有标题、没有正文时补一段间距，否则按钮会贴住标题。
          if (message == null && title != null) const SizedBox(height: 12),
          const SizedBox(height: 22),
          _DialogActions(actions: actions, maxWidth: maxWidth - 48),
        ],
      ),
    );

    final surface = tokens.isGlass
        ? LiquidGlass(
            role: GlassRole.sheet,
            radius: tokens.dialogRadius,
            child: content,
          )
        : Material(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(tokens.dialogRadius),
            clipBehavior: Clip.antiAlias,
            child: content,
          );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: 280, maxWidth: maxWidth),
        child: surface,
      ),
    );
  }
}

/// 按钮区：横排还是竖排**按可用宽度算**。
///
/// 设计约定的判定：设 `slotWidth = (宽 − 10×(n−1)) / n`，
/// 只有**每个**按钮的固有宽度都 ≤ slotWidth 时才横排。
///
/// 这个判定比「两个按钮就横排、三个就竖排」准确得多：两个长按钮
/// （"以后再说" + "立即删除所有缓存"）在中文字体下也可能挤不下，
/// 按数量猜会得到一排被压扁的胶囊。
class _DialogActions extends StatelessWidget {
  const _DialogActions({required this.actions, required this.maxWidth});

  final List<AppDialogAction> actions;
  final double maxWidth;

  /// 估算一个按钮的固有宽度：文字宽 + 左右内边距 2×20。
  double _intrinsicWidth(String label, BuildContext context) {
    final style =
        Theme.of(context).textTheme.labelLarge ??
        const TextStyle(fontSize: 14.5);
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return painter.width + 40;
  }

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();

    final n = actions.length;
    final gap = 10.0;
    final slotWidth = (maxWidth - gap * (n - 1)) / n;
    final horizontal = actions.every(
      (a) => _intrinsicWidth(a.label, context) <= slotWidth,
    );

    if (horizontal) {
      return Row(
        children: [
          for (var i = 0; i < n; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Expanded(child: _DialogButton(action: actions[i])),
          ],
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: _DialogButton(action: actions[i]),
          ),
        ],
      ],
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({required this.action});

  final AppDialogAction action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppDesign.of(context);

    final Color foreground;
    if (action.isDestructive) {
      foreground = scheme.error;
    } else if (action.isPrimary) {
      foreground = scheme.primary;
    } else {
      foreground = scheme.onSurface;
    }

    final Color background;
    if (action.isPrimary) {
      background = scheme.primary.withValues(alpha: 0.14);
    } else if (action.isDestructive) {
      background = scheme.error.withValues(alpha: 0.10);
    } else {
      background = scheme.onSurface.withValues(alpha: 0.06);
    }

    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.chipRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: action.onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹出一个只有一段说明、一个「知道了」的提示框。
Future<void> showAppNotice(
  BuildContext context, {
  required String message,
  String? title,
  IconData? icon,
}) {
  return showAppDialog<void>(
    context: context,
    title: title,
    message: message,
    icon: icon,
    actions: [
      AppDialogAction(
        label: '知道了',
        isPrimary: true,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

/// 确认框：返回 true 表示用户确认。
Future<bool> showAppConfirm(
  BuildContext context, {
  required String message,
  String? title,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final result = await showAppDialog<bool>(
    context: context,
    title: title,
    message: message,
    icon: destructive ? Icons.warning_amber_rounded : null,
    actions: [
      AppDialogAction(
        label: cancelLabel,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      AppDialogAction(
        label: confirmLabel,
        isPrimary: !destructive,
        isDestructive: destructive,
        onPressed: () => Navigator.of(context).pop(true),
      ),
    ],
  );
  return result ?? false;
}

/// 从一组选项里选一个（单选列表对话框）。
Future<T?> showAppChoiceDialog<T>(
  BuildContext context, {
  required String title,
  required List<(T value, String label, IconData? icon)> options,
  T? selected,
}) {
  return showDialog<T>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final tokens = AppDesign.of(dialogContext);
      final width = MediaQuery.sizeOf(dialogContext).width;
      final maxWidth = width < 600 ? 420.0 : 560.0;

      final content = Padding(
        padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final option in options)
                    ListTile(
                      leading: option.$3 == null
                          ? null
                          : Icon(
                              option.$3,
                              color: option.$1 == selected
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                      title: Text(option.$2),
                      trailing: option.$1 == selected
                          ? Icon(
                              Icons.check_rounded,
                              color: theme.colorScheme.primary,
                            )
                          : null,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                          tokens.isGlass ? 18 : 12,
                        ),
                      ),
                      onTap: () => Navigator.of(dialogContext).pop(option.$1),
                    ),
                ],
              ),
            ),
          ],
        ),
      );

      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: 280,
            maxWidth: math.min(maxWidth, 560),
            maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.7,
          ),
          child: tokens.isGlass
              ? LiquidGlass(
                  role: GlassRole.sheet,
                  radius: tokens.dialogRadius,
                  child: content,
                )
              : Material(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(tokens.dialogRadius),
                  clipBehavior: Clip.antiAlias,
                  child: content,
                ),
        ),
      );
    },
  );
}
