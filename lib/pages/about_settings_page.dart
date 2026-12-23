import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/update_service.dart';
import '../data/system_channel.dart';

/// 设置页「关于」面板：版本信息、GitHub 更新检查与安装更新包。
class AboutSettingsPane extends StatefulWidget {
  const AboutSettingsPane({super.key});

  @override
  State<AboutSettingsPane> createState() => _AboutSettingsPaneState();
}

class _AboutSettingsPaneState extends State<AboutSettingsPane> {
  String _version = '...';
  bool _checking = false;
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  UpdateInfo? _latest;
  File? _downloadedFile;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVersion());
  }

  Future<void> _loadVersion() async {
    final version = await UpdateService.currentVersion();
    if (!mounted) return;
    setState(() => _version = version);
  }

  Future<void> _checkForUpdates() async {
    if (_checking || _downloading) return;
    setState(() {
      _checking = true;
      _error = null;
      _status = null;
      _latest = null;
    });
    try {
      final info = await UpdateService.checkForUpdates(
        currentVersion: _version,
      );
      if (!mounted) return;
      setState(() {
        _checking = false;
        _latest = info;
        _status = info == null ? '当前已是最新版本' : '发现新版本 v${info.version}';
      });
      if (info != null) unawaited(_showUpdateDialog(info));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _showUpdateDialog(UpdateInfo info) async {
    final notes = info.notes.trim();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final markdownStyle = MarkdownStyleSheet.fromTheme(theme).copyWith(
          p: theme.textTheme.bodySmall?.copyWith(height: 1.45),
          h1: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          h2: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          h3: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
          listBullet: theme.textTheme.bodySmall?.copyWith(height: 1.45),
          blockSpacing: 8,
        );
        return AlertDialog(
          title: Text('发现新版本 v${info.version}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('当前版本：v$_version'),
                  if (SystemChannel.isIOS)
                    const Text('iOS 安装包未签名，请从发布页下载并自行签名安装。'),
                  if (info.asset != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '安装包：${info.asset!.name}'
                      '${info.asset!.size > 0 ? '（${_formatBytes(info.asset!.size)}）' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (notes.isEmpty)
                    Text('暂无更新说明', style: theme.textTheme.bodySmall)
                  else
                    MarkdownBody(
                      data: notes,
                      selectable: true,
                      styleSheet: markdownStyle,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            if (info.releaseUrl.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop('release'),
                child: const Text('打开发布页'),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('稍后'),
            ),
            if (!SystemChannel.isIOS && info.asset != null)
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop('install'),
                child: const Text('下载并安装'),
              ),
          ],
        );
      },
    );
    if (!mounted) return;
    if (action == 'install') {
      await _downloadAndInstall(info);
    } else if (action == 'release' && info.releaseUrl.isNotEmpty) {
      await launchUrl(Uri.parse(info.releaseUrl));
    }
  }

  Future<void> _downloadAndInstall(UpdateInfo info) async {
    if (_downloading || info.asset == null) return;
    setState(() {
      _downloading = true;
      _received = 0;
      _total = info.asset!.size;
      _error = null;
      _status = '正在下载更新包…';
    });
    try {
      final file = await UpdateService.downloadUpdate(
        info,
        onSourceChanged: (label) {
          if (!mounted) return;
          setState(() => _status = '正在通过 $label 下载更新包…');
        },
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : _received;
          });
        },
      );
      await _installFile(file);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = '下载更新失败：$error';
      });
    }
  }

  Future<void> _installFile(File file) async {
    setState(() {
      _downloadedFile = file;
      _status = '正在调起安装…';
    });
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final opened = await UpdateService.installDownloaded(
      file,
      android: isAndroid,
    );
    if (!mounted) return;
    setState(() {
      _downloading = false;
      if (opened) {
        _status = isAndroid ? '已调起系统安装器，请按提示完成更新' : '已打开更新包：${file.path}';
      } else {
        _status = isAndroid
            ? '已下载到 ${file.path}。请在系统设置中允许「安装未知应用」后重试安装。'
            : '更新包已下载到 ${file.path}';
      }
    });
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(_status ?? '')));
  }

  Future<void> _openReleasePage(UpdateInfo info) async {
    if (info.releaseUrl.isEmpty) return;
    await launchUrl(Uri.parse(info.releaseUrl));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final latest = _latest;
    final asset = latest?.asset;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 56,
                height: 56,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AniLink Player',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '版本 $_version',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Flutter + media_kit (libmpv) · 支持弹幕、ASS 字幕与多服务器',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        if (_downloading) ...[
          LinearProgressIndicator(
            value: _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null,
          ),
          const SizedBox(height: 6),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                _status!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Text(
            _total > 0
                ? '正在下载 ${_formatBytes(_received)} / ${_formatBytes(_total)}'
                : '正在下载 ${_formatBytes(_received)}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
        ],
        if (_status != null && !_downloading)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _status!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: _checking || _downloading ? null : _checkForUpdates,
              icon: _checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_alt_rounded, size: 18),
              label: Text(_checking ? '正在检查…' : '检查更新'),
            ),
            if (!SystemChannel.isIOS && latest != null && asset != null)
              OutlinedButton.icon(
                onPressed: _downloading
                    ? null
                    : () => unawaited(_downloadAndInstall(latest)),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text('下载 v${latest.version}'),
              ),
            if (latest != null && latest.releaseUrl.isNotEmpty)
              TextButton.icon(
                onPressed: () => unawaited(_openReleasePage(latest)),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('打开 Release 页面'),
              ),
            if (_downloadedFile != null && !_downloading)
              TextButton.icon(
                onPressed: () => unawaited(_installFile(_downloadedFile!)),
                icon: const Icon(Icons.install_mobile_rounded, size: 18),
                label: const Text('重新安装已下载的更新'),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          SystemChannel.isIOS
              ? 'iOS 需自行签名安装。更新源：${UpdateConfig.repository}'
              : '更新检查读取 GitHub latest Release，并自动选择当前平台/架构的安装包。'
                    '更新源：${UpdateConfig.repository}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }
}
