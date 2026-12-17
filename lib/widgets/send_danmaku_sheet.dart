import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import 'package:flutter/services.dart';

/// 弹幕颜色预设（与 bilibili 一致的 8 种常用色）。
const List<Color> danmakuColorPresets = [
  Color(0xFFFFFFFF),
  Color(0xFFFF5252),
  Color(0xFFFFB300),
  Color(0xFF66BB6A),
  Color(0xFF42A5F5),
  Color(0xFFAB47BC),
  Color(0xFFFF7043),
  Color(0xFF26C6DA),
];

/// 弹幕模式选项。
enum DanmakuSendMode {
  scroll(1, '滚动'),
  top(5, '顶部'),
  bottom(4, '底部');

  const DanmakuSendMode(this.value, this.label);

  /// 对应弹弹/bilibili 协议的 mode 数值。
  final int value;
  final String label;
}

/// 发送弹幕面板。
///
/// 交互对齐 参考播放器：**发送时视频自动暂停**（否则打得慢弹幕就跑过点了），
/// 面板顶部显示「将发送到 00:12」让用户明确弹幕会落在哪个时间点。
class SendDanmakuSheet extends StatefulWidget {
  const SendDanmakuSheet({
    super.key,
    required this.position,
    required this.onSend,
    this.maxLength = 100,
  });

  /// 当前播放位置（弹幕将挂在这个时间点）。
  final Duration position;

  /// 回调：文本、颜色、模式。返回 true 表示发送成功。
  final Future<bool> Function(String text, Color color, DanmakuSendMode mode)
  onSend;

  final int maxLength;

  @override
  State<SendDanmakuSheet> createState() => _SendDanmakuSheetState();
}

class _SendDanmakuSheetState extends State<SendDanmakuSheet> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  Color _color = danmakuColorPresets.first;
  DanmakuSendMode _mode = DanmakuSendMode.scroll;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // 自动聚焦，省一次点击。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() => _error = '弹幕内容不能为空');
      return;
    }
    if (text.length > widget.maxLength) {
      setState(() => _error = '不能超过 ${widget.maxLength} 字');
      return;
    }
    if (_sending) return;

    setState(() {
      _sending = true;
      _error = null;
    });

    final ok = await widget.onSend(text, _color, _mode);
    if (!mounted) return;

    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _sending = false;
        _error = '发送失败，请稍后重试';
      });
    }
  }

  static String _fmt(Duration d) {
    final total = d.inSeconds;
    return '${(total ~/ 60).toString().padLeft(2, '0')}:'
        '${(total % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 顶圆角与勾柄由外层 `AppSheetBody` 统一绘制；键盘高度由面板外壳处理。
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  '发送到 ${_fmt(widget.position)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${_controller.text.length}/${widget.maxLength}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              focusNode: _focusNode,
              maxLength: widget.maxLength,
              maxLines: 3,
              minLines: 1,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                hintText: '发一条友善的弹幕吧',
                errorText: _error,
                counterText: '',
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.05),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
            const SizedBox(height: 10),
            // 颜色选择。
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: danmakuColorPresets.length,
                separatorBuilder: (_, _) => const SizedBox(width: 4),
                itemBuilder: (context, index) {
                  final color = danmakuColorPresets[index];
                  final selected = color.toARGB32() == _color.toARGB32();
                  return Semantics(
                    button: true,
                    selected: selected,
                    label: '弹幕颜色 ${index + 1}',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setState(() => _color = color),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outlineVariant,
                                width: selected ? 2.5 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final mode in DanmakuSendMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: _mode == mode,
                    onSelected: (_) => setState(() => _mode = mode),
                  ),
                FilledButton.icon(
                  onPressed: _sending ? null : _submit,
                  icon: _sending
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_rounded, size: 17),
                  label: Text(_sending ? '发送中' : '发送'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 键盘弹起时把发送面板顶上去。
Future<bool?> showSendDanmakuSheet(
  BuildContext context, {
  required Duration position,
  required Future<bool> Function(String text, Color color, DanmakuSendMode mode)
  onSend,
}) {
  return showAppSheet<bool>(
    context: context,
    builder: (_) => SendDanmakuSheet(position: position, onSend: onSend),
  );
}

/// 供 UI 层调用的键盘收起工具（发送完成后主动收起）。
Future<void> dismissKeyboard(BuildContext context) async {
  FocusScope.of(context).unfocus();
  await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
}
