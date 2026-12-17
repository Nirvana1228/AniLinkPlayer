import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../app_scope.dart';

/// 登录面板。
///
/// 只有「发送弹幕」这类写操作需要登录态（后端带 `@SaCheckLogin`），
/// 因此登录不做成强制的启动流程，而是在真正需要时才弹。
///
/// 面板里有一个**「记住密码」**开关，默认打开：
/// 这是自动续签的前提——服务端 Sa-Token 有效期 30 天且 `is-share=false`，
/// 后端重启就会让旧 token 立即失效；不存密码的话，用户每隔一段时间
/// 就要被弹一次这个面板。默认打开、但可关闭，并明确告知存储位置。
Future<bool?> showLoginSheet(BuildContext context, {String? hint}) {
  return showAppSheet<bool>(
    context: context,
    builder: (_) => LoginSheet(hint: hint),
  );
}

class LoginSheet extends StatefulWidget {
  const LoginSheet({super.key, this.hint});

  /// 额外提示语，例如「登录状态已过期，请重新登录」。
  final String? hint;

  @override
  State<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<LoginSheet> {
  final TextEditingController _account = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  bool _remember = false;
  String? _error;

  /// 账号预填只做一次。
  ///
  /// 不能在 `initState` 里读 `AppScope.of(context)`：那会在
  /// `dependOnInheritedWidgetOfExactType` 上触发框架断言
  /// （"dependOnInheritedWidgetOfExactType was called before
  /// initState() completed"），面板直接红屏。
  ///
  /// 正确时机是 `didChangeDependencies`——它在 `initState` 之后、
  /// 首帧之前被调用，且 InheritedWidget 依赖已经建立。
  bool _prefilled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_prefilled) return;
    _prefilled = true;
    // 预填上次用过的账号，省一次输入。
    final server = AppScope.of(context).servers.startupServer;
    if (server != null && server.username.isNotEmpty) {
      _account.text = server.username;
    }
  }

  @override
  void dispose() {
    _account.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final account = _account.text.trim();
    final password = _password.text;
    if (account.isEmpty || password.isEmpty) {
      setState(() => _error = '请填写账号和密码');
      return;
    }
    if (_loading) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    final auth = AppScope.of(context).auth;
    try {
      await auth.login(
        account: account,
        password: password,
        remember: _remember,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final server = AppScope.of(context).servers.startupServer;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              Text(
                '登录后发送弹幕',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.hint ?? (server?.displayUrl ?? '使用 AniLinkService 站点账号'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (server != null && !server.useHttps) ...[
                const SizedBox(height: 6),
                Text(
                  '当前服务器未启用 HTTPS，登录凭据将以明文传输；建议在服务端配置 HTTPS 反向代理。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _account,
                autofillHints: const [AutofillHints.username],
                decoration: const InputDecoration(
                  labelText: '账号',
                  prefixIcon: Icon(Icons.person_outline_rounded, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: '密码',
                  prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),

              // 记住密码：自动续签的前提。必须让用户看得见、关得掉。
              SwitchListTile(
                value: _remember,
                onChanged: (value) => setState(() => _remember = value),
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                title: const Text('记住密码', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  _remember
                      ? '密码加密保存在本机（Android Keystore），'
                            '登录过期时自动续签'
                      : '不保存密码：登录过期后需要手动重新登录',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _loading ? null : _submit,
                  child: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('登录'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
