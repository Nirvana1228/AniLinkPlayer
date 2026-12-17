import 'dart:async';

import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import 'send_danmaku_sheet.dart' show danmakuColorPresets;

/// 颜色预设的中文名，仅用于弹幕颜色菜单的可读性。
const List<String> danmakuColorNames = [
  '白色',
  '红色',
  '橙色',
  '绿色',
  '蓝色',
  '紫色',
  '珊瑚',
  '青色',
];

/// 播放器内嵌的「快发弹幕条」：颜色 + 输入框 + 发送。
///
/// 对齐 参考播放器 的 `PlayerControllerBar`：
/// 控制栏展开时，中间槽位（`weight(1f)`）就是 `DanmakuTextField`，
/// 左侧 `startActions`、右侧 `endActions`。因此全屏下不需要再点开
/// 一个底部面板才能发言，输入框和发送按钮**直接就在控制栏里**。
///
/// 与 [showSendDanmakuSheet]（完整面板：颜色 + 滚动/顶部/底部模式）的分工：
/// * 这里承担「看的时候顺手说一句」的高频路径，只有滚动弹幕；
/// * 需要选顶部/底部这类低频参数时，仍可从设置面板进完整面板。
///
/// 不变量：发送失败时**不清空**输入框，用户不用重打一遍。
class DanmakuInputBar extends StatefulWidget {
  const DanmakuInputBar({
    super.key,
    required this.onSend,
    this.onEditingChanged,
    this.textController,
    this.color,
    this.onColorChanged,
    this.maxLength = 100,
    this.enabled = true,
    this.compact = false,
    this.onVideo = true,
  });

  /// 发送回调：文本 + 颜色。返回 true 表示成功（成功才清空输入框）。
  ///
  /// 登录、暂停等前置逻辑由调用方负责，本控件只管输入与展示。
  final Future<bool> Function(String text, Color color) onSend;

  /// 输入框获得/失去焦点。调用方用它暂停视频并阻止控制栏自动隐藏。
  final ValueChanged<bool>? onEditingChanged;

  /// 外部持有的文本控制器。
  ///
  /// 竖屏与全屏是两棵不同的子树，各挂一个 [DanmakuInputBar]；
  /// 由调用方持有控制器，切换布局时草稿才不会丢。
  /// 为 null 时内部自建并在销毁时释放。
  final TextEditingController? textController;

  /// 当前弹幕颜色（受控）。为 null 时内部自管。
  final Color? color;

  final ValueChanged<Color>? onColorChanged;

  final int maxLength;
  final bool enabled;

  /// 紧凑模式：字号与内边距收一点，用于全屏控制栏。
  final bool compact;

  /// 是否**压在视频画面/深色底上**。
  ///
  /// 这个开关决定了文字与底色的取色方向：
  /// * `true`（全屏控制栏、覆盖在画面上）→ 白字 + 半透明白底。
  ///   画面上不能用主题色：浅色主题的深色文字压在亮画面上同样看不清，
  ///   而且视频区域永远是「暗环境」，白字是唯一稳的选择。
  /// * `false`（竖屏/平板下贴在页面背景上）→ 跟随主题。
  ///   之前这里硬编码了白色，于是浅色主题下输入框变成「白底白字 +
  ///   白色 12% 的填充」，几乎完全看不见。
  final bool onVideo;

  @override
  State<DanmakuInputBar> createState() => DanmakuInputBarState();
}

class DanmakuInputBarState extends State<DanmakuInputBar> {
  /// 外部未提供时自建的控制器；
  /// * 内部自建时 `dispose` 一并释放；`null` 表示用的是外部那个，不能释放。
  TextEditingController? _ownText;
  final FocusNode _focus = FocusNode();

  Color _color = danmakuColorPresets.first;
  bool _sending = false;

  TextEditingController get _text => widget.textController ?? _ownText!;

  /// 当前弹幕颜色（外部受控值优先）。
  Color get _currentColor => widget.color ?? _color;

  /// 供测试断言：输入框是否持有焦点。
  @visibleForTesting
  bool get isEditing => _focus.hasFocus;

  @override
  void initState() {
    super.initState();
    if (widget.textController == null) _ownText = TextEditingController();
    _focus.addListener(_onFocusChanged);
    _text.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(DanmakuInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部换了控制器：把监听挂到新对象上，旧的自建控制器回收。
    if (oldWidget.textController != widget.textController) {
      oldWidget.textController?.removeListener(_onTextChanged);
      _ownText?.removeListener(_onTextChanged);
      _ownText?.dispose();
      _ownText = widget.textController == null ? TextEditingController() : null;
      _text.addListener(_onTextChanged);
    }
  }

  void _onFocusChanged() {
    widget.onEditingChanged?.call(_focus.hasFocus);
    // 焦点变化要重绘发送按钮的可用态（空文本时置灰）。
    if (mounted) setState(() {});
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    // 顺序：先摘监听再释放，避免 dispose 期间回调进 setState。
    _focus.removeListener(_onFocusChanged);
    // 外部的控制器归调用方所有，这里只摘监听，绝不 dispose。
    widget.textController?.removeListener(_onTextChanged);
    _ownText?.removeListener(_onTextChanged);
    _ownText?.dispose();
    _text.removeListener(_onTextChanged);
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    var ok = false;
    try {
      ok = await widget.onSend(text, _currentColor);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (!mounted || !ok) return;

    // 成功：清空并收起键盘，把画面还给视频。
    _text.clear();
    _focus.unfocus();
  }

  void _setColor(Color value) {
    widget.onColorChanged?.call(value);
    setState(() => _color = value);
  }

  void _pickColor() {
    final theme = Theme.of(context);
    showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (var i = 0; i < danmakuColorPresets.length; i++)
                  Semantics(
                    label: danmakuColorNames[i],
                    button: true,
                    selected:
                        danmakuColorPresets[i].toARGB32() ==
                        _currentColor.toARGB32(),
                    child: GestureDetector(
                      onTap: () {
                        _setColor(danmakuColorPresets[i]);
                        Navigator.of(sheetContext).pop();
                        // 选完颜色直接把焦点还给输入框，少点一次。
                        _focus.requestFocus();
                      },
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: danmakuColorPresets[i],
                          shape: BoxShape.circle,
                          border: Border.all(
                            color:
                                danmakuColorPresets[i].toARGB32() ==
                                    _currentColor.toARGB32()
                                ? theme.colorScheme.primary
                                : Colors.white.withValues(alpha: 0.22),
                            width:
                                danmakuColorPresets[i].toARGB32() ==
                                    _currentColor.toARGB32()
                                ? 3
                                : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontSize = widget.compact ? 13.0 : 14.0;
    final height = widget.compact ? 38.0 : 42.0;

    // 取色方向：压画面用白色系，贴页面背景用主题色。
    final onVideo = widget.onVideo;
    final textColor = onVideo ? Colors.white : theme.colorScheme.onSurface;
    final hintColor = onVideo
        ? Colors.white.withValues(alpha: 0.42)
        : theme.colorScheme.onSurfaceVariant;
    final fillColor = onVideo
        ? Colors.white.withValues(alpha: 0.12)
        : theme.colorScheme.surfaceContainerHighest;
    final dotBorder = onVideo
        ? Colors.white.withValues(alpha: 0.45)
        : theme.colorScheme.outlineVariant;

    return Row(
      children: [
        // 颜色入口：一个圆点比一个调色盘图标更直白（当前颜色就是内容本身）。
        Tooltip(
          message: '弹幕颜色',
          child: InkResponse(
            onTap: widget.enabled ? _pickColor : null,
            radius: height / 2,
            child: Container(
              width: height,
              height: height,
              alignment: Alignment.center,
              child: Container(
                width: widget.compact ? 18 : 20,
                height: widget.compact ? 18 : 20,
                decoration: BoxDecoration(
                  color: _currentColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: dotBorder),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SizedBox(
            height: height,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              enabled: widget.enabled,
              maxLength: widget.maxLength,
              maxLines: 1,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => unawaited(_submit()),
              // 点输入框以外的任何地方都收起键盘。
              //
              // 之前没有这一条：输入框一旦获得焦点，只有按「发送」或
              // 系统返回键才收得掉。而播放页在编辑态把画面手势全屏蔽了，
              // 于是用户点画面、点控制栏、点哪里都没反应，
              // 视频还停在「因编辑而暂停」的状态上。
              onTapOutside: (_) => _focus.unfocus(),
              style: TextStyle(
                fontSize: fontSize,
                color: textColor,
                height: 1.2,
              ),
              cursorColor: theme.colorScheme.primary,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: '发一条友善的弹幕吧',
                hintStyle: TextStyle(fontSize: fontSize, color: hintColor),
                filled: true,
                fillColor: fillColor,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: widget.compact ? 9 : 11,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(height / 2),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(height / 2),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(height / 2),
                  borderSide: BorderSide(
                    color: theme.colorScheme.primary.withValues(alpha: 0.7),
                    width: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _sendButton(height),
      ],
    );
  }

  Widget _sendButton(double height) {
    final theme = Theme.of(context);
    final canSend = widget.enabled && !_sending && _text.text.trim().isNotEmpty;
    // 禁用态也要跟取色方向走：白色 14% 在浅色页面上等于没有按钮。
    final disabledFill = widget.onVideo
        ? Colors.white.withValues(alpha: 0.14)
        : theme.colorScheme.surfaceContainerHighest;
    final disabledIcon = widget.onVideo
        ? Colors.white.withValues(alpha: 0.45)
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6);

    return Tooltip(
      message: '发送弹幕',
      child: Material(
        color: canSend ? theme.colorScheme.primary : disabledFill,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: canSend ? () => unawaited(_submit()) : null,
          child: SizedBox(
            width: height,
            height: height,
            child: _sending
                ? const Center(
                    child: SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : Icon(
                    Icons.send_rounded,
                    size: widget.compact ? 17 : 18,
                    color: canSend ? theme.colorScheme.onPrimary : disabledIcon,
                  ),
          ),
        ),
      ),
    );
  }
}
