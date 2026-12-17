import 'package:flutter/material.dart';

import '../../design/app_sheet.dart';

import '../../models/episode_item.dart';

/// 分集 Tab：**单一**剧集列表（对齐网页端）。
///
/// 上一版同时有「横向卡片」和「全部剧集」两套列表，同一集出现两次，
/// 用户不知道该看哪个、更不知道点哪个才对——纯属冗余。现在只保留一行一条
/// 的列表，信息密度最高，滚动也最省力。
///
/// 同一集有多个视频文件时（同一部番的不同字幕组/分辨率/编码），
/// 点击弹窗让用户选，而不是在列表里铺开成多行——铺开会打乱集数顺序，
/// 「第 5 话」出现三次比出现一次更难用。
class EpisodesTab extends StatefulWidget {
  const EpisodesTab({
    super.key,
    required this.episodes,
    required this.currentEpisodeId,
    required this.onSelectEpisode,
    this.watchedEpisodeIds = const {},
    this.unavailableEpisodeIds = const {},
  });

  final List<EpisodeItem> episodes;
  final String currentEpisodeId;

  /// 点击某集时回调。同一集有多个版本时，这里传的是用户选中的那一个。
  final ValueChanged<EpisodeItem> onSelectEpisode;

  /// 已看过（本地进度接近片尾）的剧集 id。
  final Set<String> watchedEpisodeIds;

  /// 点了也播不了的剧集 id（离线时没有本地文件的那几集）。
  ///
  /// 只由播放页在「剧集表来自缓存」时传入——在线时没有本地缓存的集
  /// 依然可以拉流播放，标灰会误导。
  final Set<String> unavailableEpisodeIds;

  @override
  State<EpisodesTab> createState() => _EpisodesTabState();
}

class _EpisodesTabState extends State<EpisodesTab> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (widget.episodes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            '该番剧在媒体库中暂无剧集',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    // 按「真实集数」分组：媒体库常缺集（只有 3,4,5,6,8,9,10），
    // 用下标会错报「正在播放第 7 话」。
    final groups = _groupByEpisodeNumber(widget.episodes);

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 32),
      itemCount: groups.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) return _header(theme, groups);
        return _episodeRow(theme, groups[index - 1]);
      },
    );
  }

  Widget _header(ThemeData theme, List<_EpisodeGroup> groups) {
    final multiCount = groups.where((g) => g.items.length > 1).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Row(
        children: [
          Text(
            '共 ${groups.length} 话',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (multiCount > 0) ...[
            const SizedBox(width: 8),
            Text(
              '· $multiCount 话有多版本',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const Spacer(),
          if (widget.watchedEpisodeIds.isNotEmpty)
            Text(
              '已看 ${widget.watchedEpisodeIds.length} 话',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _episodeRow(ThemeData theme, _EpisodeGroup group) {
    // 「正在播放」以组内任一条目命中为准：切到同集另一个版本后，
    // 高亮不该消失。
    final isCurrent = group.items.any((e) => e.id == widget.currentEpisodeId);
    final isWatched = group.items.any(
      (e) => widget.watchedEpisodeIds.contains(e.id),
    );
    final hasMultiple = group.items.length > 1;
    // 组内**所有**版本都不可播才算不可播（有一个能播就还能点）。
    final isUnavailable = group.items.every(
      (e) => widget.unavailableEpisodeIds.contains(e.id),
    );

    final row = InkWell(
      onTap: () => _onTapGroup(group),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
          color: isCurrent
              ? theme.colorScheme.primary.withValues(alpha: 0.08)
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isCurrent
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                '${group.number}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isCurrent
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                      color: isCurrent
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (group.durationLabel != null)
                        Text(
                          group.durationLabel!,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (group.airDateLabel != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          group.airDateLabel!,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (hasMultiple) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.16,
                            ),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '${group.items.length} 个版本',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                      if (isUnavailable) ...[
                        const SizedBox(width: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 12,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '未缓存',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (isWatched) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 13,
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.8,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (isCurrent)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
              ),
          ],
        ),
      ),
    );

    // 不可播的整行压暗：列表结构保持不变，但一眼能看出哪些点了没反应。
    return isUnavailable ? Opacity(opacity: 0.5, child: row) : row;
  }

  Future<void> _onTapGroup(_EpisodeGroup group) async {
    // 单版本：直接切集。
    if (group.items.length == 1) {
      widget.onSelectEpisode(group.items.first);
      return;
    }

    // 多版本：弹窗让用户选，不在列表里铺开。
    final picked = await _showVersionPicker(group);
    if (picked != null) widget.onSelectEpisode(picked);
  }

  Future<EpisodeItem?> _showVersionPicker(_EpisodeGroup group) {
    return showAppSheet<EpisodeItem>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          top: false,
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择版本 · 第 ${group.number} 话',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '同一集有 ${group.items.length} 个视频文件',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final item in group.items)
                ListTile(
                  leading: Icon(
                    item.id == widget.currentEpisodeId
                        ? Icons.radio_button_checked_rounded
                        : Icons.movie_outlined,
                    color: item.id == widget.currentEpisodeId
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    (item.fileName == null || item.fileName!.isEmpty)
                        ? item.episodeTitle
                        : item.fileName!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  subtitle: _versionDetail(item) == null
                      ? null
                      : Text(
                          _versionDetail(item)!,
                          style: const TextStyle(fontSize: 11),
                        ),
                  onTap: () => Navigator.of(sheetContext).pop(item),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 版本副标题：分辨率 + 编码，帮助用户区分同一集的多个文件。
  String? _versionDetail(EpisodeItem item) {
    final parts = <String>[];
    if (item.width != null && item.height != null) {
      parts.add('${item.width}x${item.height}');
    }
    if (item.videoCodec != null) parts.add(item.videoCodec!.toUpperCase());
    final duration = formatDurationMs(item.duration);
    if (duration != null) parts.add(duration);
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// 时长文案（`23:40` / `1:02:03`）。
  ///
  /// **入参是毫秒。** `EpisodeItem.duration` 取自
  /// `/api/animes/{id}/episodes` 的 `duration` 字段，实测一集是
  /// `1420052`，正好 23 分 40 秒。之前这里当成秒来算，每集都显示成
  /// `23667:52`——一个六小时半的「剧集」，显然不是用户想看的信息。
  static String? formatDurationMs(int? ms) {
    if (ms == null || ms <= 0) return null;
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
    return '$m:$ss';
  }

  /// 按集数分组，保持原始顺序。
  List<_EpisodeGroup> _groupByEpisodeNumber(List<EpisodeItem> items) {
    final map = <int, List<EpisodeItem>>{};
    final order = <int>[];
    for (final item in items) {
      final number = _episodeNumberOf(item);
      if (!map.containsKey(number)) {
        map[number] = [];
        order.add(number);
      }
      map[number]!.add(item);
    }
    order.sort();

    return [
      for (final number in order)
        _EpisodeGroup(
          number: number,
          items: map[number]!,
          title: _cleanTitle(map[number]!.first.episodeTitle, number),
          airDate: map[number]!.first.airDate,
        ),
    ];
  }

  static int _episodeNumberOf(EpisodeItem item) {
    final match = RegExp(r'第\s*(\d+)\s*[话話集]').firstMatch(item.episodeTitle);
    final parsed = match != null ? int.tryParse(match.group(1)!) : null;
    if (parsed != null) return parsed;
    // 兜底：用 id 的哈希保证稳定，不至于所有条目挤到同一组。
    return item.id.hashCode.abs() % 100000;
  }

  /// 去掉标题里重复的「第 N 话」前缀——列表里已经有集数徽标了。
  static String _cleanTitle(String raw, int number) {
    final stripped = raw
        .replaceFirst(RegExp(r'^第\s*\d+\s*[话話集]\s*'), '')
        .trim();
    return stripped.isEmpty ? '第 $number 话' : stripped;
  }
}

/// 一集（可能对应多个视频文件）。
class _EpisodeGroup {
  const _EpisodeGroup({
    required this.number,
    required this.items,
    required this.title,
    this.airDate,
  });

  final int number;
  final List<EpisodeItem> items;
  final String title;

  /// 播出日期（来自 Bangumi 剧集表）。
  final DateTime? airDate;

  String? get durationLabel =>
      _EpisodesTabState.formatDurationMs(items.first.duration);

  /// `10/04`：与网页端选集右侧那一列一致。
  String? get airDateLabel {
    final date = airDate;
    if (date == null) return null;
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '$month-$day';
  }
}
