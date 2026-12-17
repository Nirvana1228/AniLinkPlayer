import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../data/download_preference.dart';
import '../models/episode_item.dart';

/// 选集弹窗里的一行。
@immutable
class EpisodePickOption {
  const EpisodePickOption({
    required this.number,
    required this.title,
    required this.versions,
    this.cachedVideoIds = const {},
    this.cachedNumbers = const {},
  });

  /// 集号（1、2、3…）。
  final int number;

  /// 展示用标题（已去掉「第 N 话」前缀）。
  final String title;

  /// 这一集在媒体库里的全部片源。
  final List<EpisodeItem> versions;

  /// 已经在本地缓存过的 videoId。
  final Set<String> cachedVideoIds;

  /// 已经在本地缓存过的集号（按集号判断比按 videoId 更稳：
  /// 用户可能换了片源重下，集号却没变）。
  final Set<int> cachedNumbers;

  bool get isCached => cachedNumbers.contains(number);
}

/// 缓存选集弹窗。返回用户勾选的集号集合；取消时返回 null。
///
/// ## 为什么不是一个「缓存整季」按钮
///
/// 番剧动辄 12～24 集、每集 300 MB。用户经常只想补最近几集、
/// 或者先下一集试试画质。直接「整季」= 一次 4 GB 起步，
/// 中途想反悔还得去下载中心逐集取消。
///
/// 默认全选，是因为**大多数情况下用户就是要整季**——所以这是一个
/// 「反常时再改」的默认值，而不是让人每次都勾 12 个框。
Future<Set<int>?> showEpisodePickerSheet(
  BuildContext context, {
  required List<EpisodePickOption> options,
  required DownloadPreference preference,
  Set<int>? initiallySelected,
}) {
  return showAppSheet<Set<int>>(
    context: context,
    builder: (sheetContext) => _EpisodePickerSheet(
      options: options,
      preference: preference,
      initiallySelected: initiallySelected,
    ),
  );
}

class _EpisodePickerSheet extends StatefulWidget {
  const _EpisodePickerSheet({
    required this.options,
    required this.preference,
    this.initiallySelected,
  });

  final List<EpisodePickOption> options;
  final DownloadPreference preference;
  final Set<int>? initiallySelected;

  @override
  State<_EpisodePickerSheet> createState() => _EpisodePickerSheetState();
}

class _EpisodePickerSheetState extends State<_EpisodePickerSheet> {
  late final Set<int> _selected = {
    // 默认全选。已经缓存过的也保持勾选：用户可能是想「重新下载」
    // （换了清晰度偏好后重跑一遍），全不选反而更让人困惑。
    for (final option in widget.options)
      if (widget.initiallySelected?.contains(option.number) ?? true)
        option.number,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;

    final estimatedBytes = <int>[];
    for (final option in widget.options) {
      if (!_selected.contains(option.number)) continue;
      final picked = widget.preference.pick(option.versions);
      final size = picked?.sizeBytes ?? 0;
      if (size > 0) estimatedBytes.add(size);
    }
    final knownBytes = estimatedBytes.fold<int>(0, (sum, value) => sum + value);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '缓存剧集',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          // 体积只在服务端给了 size 时才估算，否则不瞎猜。
                          knownBytes > 0
                              ? '已选 ${_selected.length}/${widget.options.length} 集 · 约 ${_formatBytes(knownBytes)}'
                              : '已选 ${_selected.length}/${widget.options.length} 集',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final all = widget.options
                          .map((option) => option.number)
                          .toSet();
                      if (_selected.length == all.length) {
                        _selected.clear();
                      } else {
                        _selected
                          ..clear()
                          ..addAll(all);
                      }
                      setState(() {});
                    },
                    child: Text(
                      _selected.length == widget.options.length ? '全不选' : '全选',
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: widget.options.length,
                itemBuilder: (context, index) {
                  final option = widget.options[index];
                  return _buildRow(theme, option);
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      // 把「多版本怎么取」讲清楚，用户才知道去设置里改。
                      '每集按「${widget.preference.quality.label}」'
                      '${widget.preference.codec == DownloadCodec.any ? '' : ' · ${widget.preference.codec.label}'}'
                      '自动选一个片源',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(_selected),
                    child: Text('缓存 ${_selected.length} 集'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(ThemeData theme, EpisodePickOption option) {
    final selected = _selected.contains(option.number);
    final picked = widget.preference.pick(option.versions);
    final resolution = (picked?.width != null && picked?.height != null)
        ? '${picked!.width}x${picked.height}'
        : null;

    return InkWell(
      onTap: () => setState(() {
        if (selected) {
          _selected.remove(option.number);
        } else {
          _selected.add(option.number);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 16, 4),
        child: Row(
          children: [
            Checkbox(
              value: selected,
              onChanged: (_) => setState(() {
                if (selected) {
                  _selected.remove(option.number);
                } else {
                  _selected.add(option.number);
                }
              }),
            ),
            SizedBox(
              width: 34,
              child: Text(
                '${option.number}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    option.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (resolution != null)
                        Text(
                          resolution,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (option.versions.length > 1) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${option.versions.length} 个片源',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (option.isCached) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '已缓存',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 || unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}
