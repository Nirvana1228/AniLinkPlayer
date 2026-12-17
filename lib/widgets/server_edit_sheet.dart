import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../data/server_profile.dart';

/// 编辑面板返回值。
class ServerEditResult {
  const ServerEditResult({
    required this.profile,
    this.password,
    this.connectAfterSave = true,
    this.rememberPassword = false,
  });

  final ServerProfile profile;

  /// 用户新填的密码；`null` 表示没改（沿用已存的）。
  final String? password;

  final bool connectAfterSave;

  /// 是否把密码保存下来用于自动续签。默认关闭。
  final bool rememberPassword;
}

/// 添加 / 编辑服务器面板。
///
/// 字段与 参考播放器 的「添加服务器」一致：地址、协议、端口、路径、用户名、密码。
/// 地址支持**整条粘贴**（`https://nas:8443/emby`），自动拆成各字段。
/// 密码默认不保存；只有用户打开“记住密码用于自动续签”才会写入安全存储。
Future<ServerEditResult?> showServerEditSheet(
  BuildContext context, {
  ServerProfile? initial,
}) {
  return showAppSheet<ServerEditResult>(
    context: context,
    builder: (_) => _ServerEditSheet(initial: initial),
  );
}

class _ServerEditSheet extends StatefulWidget {
  const _ServerEditSheet({this.initial});

  final ServerProfile? initial;

  @override
  State<_ServerEditSheet> createState() => _ServerEditSheetState();
}

class _ServerEditSheetState extends State<_ServerEditSheet> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _path;
  late final TextEditingController _username;
  final TextEditingController _password = TextEditingController();
  late final TextEditingController _name;

  late bool _useHttps;
  bool _obscure = true;
  bool _rememberPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _host = TextEditingController(text: initial?.host ?? '');
    _port = TextEditingController(text: initial?.port?.toString() ?? '');
    _path = TextEditingController(text: initial?.basePath ?? '');
    _username = TextEditingController(text: initial?.username ?? '');
    _name = TextEditingController(text: initial?.name ?? '');
    _useHttps = initial?.useHttps ?? false;
  }

  bool get _isEditing => widget.initial != null;
  bool get _isNew => widget.initial == null;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _path.dispose();
    _username.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  /// 把「整条粘贴的 URL」拆进各字段。
  ///
  /// 只在用户显式触发（点解析按钮 / 回车 / 点别处）时调用，
  /// 不在 onChanged 里跑——逐字输入时 URL 还不完整，解析会吃掉正在输入的字符。
  void _adoptRawUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;

    final parsed = ServerProfile.fromRawUrl(
      trimmed,
      id: widget.initial?.id,
      name: widget.initial?.name,
    );
    if (parsed.host.isEmpty) return;

    // 解析不出协议/端口/路径（用户只填了主机名）时什么都不改，
    // 避免把 `nas.local` 拆成 host=`nas.local` + 空的其余字段这种无意义操作。
    final hasStructure =
        trimmed.contains('://') || trimmed.contains('/') || parsed.port != null;
    if (!hasStructure) return;

    setState(() {
      _host.text = parsed.host;
      _useHttps = parsed.useHttps;
      _port.text = parsed.port?.toString() ?? '';
      _path.text = parsed.basePath;
      _error = null;
    });
  }

  int? _parsePort() {
    final raw = _port.text.trim();
    if (raw.isEmpty) return null;
    return int.tryParse(raw);
  }

  ServerProfile _buildProfile() {
    final base = widget.initial ?? ServerProfile.create();
    final host = _host.text.trim();
    return base.copyWith(
      host: host,
      name: _name.text.trim().isEmpty
          ? (widget.initial?.name ?? host)
          : _name.text.trim(),
      useHttps: _useHttps,
      port: _parsePort(),
      clearPort: _parsePort() == null,
      basePath: _path.text.trim(),
      username: _username.text.trim(),
    );
  }

  void _submit() {
    // 用户可能直接把整条 URL 填进去就点了「连接」：先拆一次再校验，
    // 否则会存下 host="http://192.168.1.10:8085" 这种坏数据。
    _adoptRawUrl(_host.text);

    final host = _host.text.trim();
    if (host.isEmpty) {
      setState(() => _error = '请填写服务器地址');
      return;
    }
    if (host.contains('://') || host.contains('/')) {
      setState(() => _error = '地址里请只填主机名/IP');
      return;
    }
    final port = _parsePort();
    if (_port.text.trim().isNotEmpty &&
        (port == null || port <= 0 || port > 65535)) {
      setState(() => _error = '端口需为 1~65535');
      return;
    }

    Navigator.of(context).pop(
      ServerEditResult(
        profile: _buildProfile(),
        password: _password.text.isEmpty ? null : _password.text,
        rememberPassword: _rememberPassword,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      // 顶圆角与底色由外层 `AppSheetBody` 统一处理，内层不再自绘。
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 勾柄由外层 `AppSheetBody` 统一绘制——之前这里又自绘
              // 一条 40×4 的胶囊，出现上下两条横条。
              Text(
                _isEditing ? '编辑服务器' : '添加服务器',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),

              // 地址：既可直接填主机名，也可整条粘贴 URL。
              //
              // 注意**不能在 onChanged 里边输入边解析**：`adb`/输入法逐字
              // 送入时，打到 `http:/` 就已经触发了拆分，此时 URL 还不完整，
              // 解析结果会反过来覆盖用户正在输入的文本（实测会变成
              // `http: //192.168...` 这种残骸）。改为「粘贴后点解析」或
              // 收起键盘时解析，用户意图明确，也不会跟输入法抢光标。
              TextField(
                controller: _host,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _adoptRawUrl(_host.text),
                onTapOutside: (_) => _adoptRawUrl(_host.text),
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  labelText: '服务器地址',
                  hintText: '可粘贴完整 URL，如 https://nas:8443/emby',
                  prefixIcon: const Icon(Icons.dns_rounded, size: 20),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.link_rounded, size: 20),
                    tooltip: '解析为协议/端口/路径',
                    onPressed: () => _adoptRawUrl(_host.text),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<bool>(
                      initialValue: _useHttps,
                      decoration: const InputDecoration(
                        labelText: '协议',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(value: false, child: Text('HTTP')),
                        DropdownMenuItem(value: true, child: Text('HTTPS')),
                      ],
                      onChanged: (value) =>
                          setState(() => _useHttps = value ?? false),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '端口',
                        hintText: _useHttps ? '443' : '80',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              TextField(
                controller: _path,
                decoration: const InputDecoration(
                  labelText: '路径（可选，无则留空）',
                  hintText: '/emby',
                  prefixIcon: Icon(Icons.route_rounded, size: 20),
                ),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: _username,
                autofillHints: const [AutofillHints.username],
                decoration: const InputDecoration(
                  labelText: '用户名',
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
                  labelText: _isNew ? '密码' : '密码（留空则不修改）',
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
              const SizedBox(height: 8),

              SwitchListTile(
                value: _rememberPassword,
                onChanged: (value) => setState(() => _rememberPassword = value),
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                title: const Text('记住密码用于自动续签', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  _useHttps
                      ? '密码保存在系统安全存储中，登录过期时自动续签'
                      : '当前为 HTTP：密码会明文传输；仍建议在服务端配置 HTTPS',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: _useHttps
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.error,
                  ),
                ),
              ),

              // 必须明说：密码会存下来，否则用户事后发现「它怎么自己登录了」
              // 会觉得越权。
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lock_rounded,
                    size: 13,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '账号密码会加密保存在本机（Android Keystore / '
                      'iOS Keychain / 系统凭据存储），可在删除服务器时一并清除。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        height: 1.4,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),

              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _submit,
                      child: Text(_isEditing ? '保存' : '连接'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
