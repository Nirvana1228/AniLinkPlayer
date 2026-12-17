import 'package:flutter/material.dart';

import '../../models/anime_detail.dart';
import '../../widgets/remote_image.dart';

/// 详情 Tab：简介 + 评分来源 + 标签 + 制作信息 + 相关推荐。
///
/// 这是纯展示组件，数据由父级一次性拉取后传入，自身不发请求，
/// 因此滚动时也不会有任何网络抖动。
///
/// **不放剧集控件**：剧集有独立 Tab，详情页再放一份
/// 会让用户看到两个功能重复的列表，还得判断「点哪个才能换集」。
///
/// **封面 + 标题整块可点**，进独立的番剧详情页
/// （分集全览 / 评论区 / 制作信息 / 相关作品都在那边）。
class DetailTab extends StatelessWidget {
  const DetailTab({
    super.key,
    required this.detail,
    this.onOpenSimilar,
    this.onOpenDetailPage,
  });

  final AnimeDetail? detail;
  final ValueChanged<AnimeSimilar>? onOpenSimilar;

  /// 打开完整番剧详情页；为 null 时不显示该入口。
  final VoidCallback? onOpenDetailPage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = detail;

    if (data == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            '暂无番剧详情',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        // 不再单独放一条「查看完整详情」入口：它占掉一整行高度，
        // 却只是把用户送去**这个 Tab 已经展示了七成**的内容。
        // 现在标题 + 封面本身就是入口（见 [_header]），视觉引导放在
        // 标题右侧的「完整详情 ›」上，点击面积更大也更符合直觉。
        _header(theme, data),
        if (data.tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          _tagWrap(theme, data),
        ],
        if (data.summary != null) ...[
          const SizedBox(height: 18),
          _sectionTitle('简介'),
          const SizedBox(height: 8),
          Text(
            data.summary!,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.7),
          ),
        ],
        if (data.metadata.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionTitle('制作信息'),
          const SizedBox(height: 8),
          ..._metadataRows(theme, data),
        ],
        if (data.similars.isNotEmpty) ...[
          const SizedBox(height: 20),
          _sectionTitle('相关推荐'),
          const SizedBox(height: 10),
          SizedBox(
            height: 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: data.similars.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) =>
                  _similarCard(theme, data.similars[index]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _sectionTitle(String text) {
    return Builder(
      builder: (context) => Text(
        text,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  /// 标题 + 元信息 + 聚合评分卡。
  ///
  /// ## 整块可点（有 [onOpenDetailPage] 时）
  ///
  /// 封面与标题就是「这部番」的心智锚点，点它进完整详情最符合直觉——
  /// 比在顶部塞一条「查看完整详情」横条更省空间，也更像原生播放器。
  /// 可点时给三处引导：整块水波纹、标题右侧的「完整详情 ›」小字、
  /// 以及最右端的 chevron。三者都在传达同一件事：这里能进去。
  Widget _header(ThemeData theme, AnimeDetail data) {
    final episodeCount = data.metaValue('话数');
    final subtitleParts = <String>[
      if (data.typeDescription != null) data.typeDescription!,
      if (episodeCount != null) '$episodeCount 话',
      if (data.metaValue('放送开始') != null) data.metaValue('放送开始')!,
    ];

    final openable = onOpenDetailPage != null;
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 96,
            height: 134,
            child: RemoteImage(
              url: data.imageUrl,
              fit: BoxFit.cover,
              seed: data.animeId.hashCode,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      data.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (openable)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: theme.colorScheme.primary.withValues(alpha: 0.9),
                    ),
                ],
              ),
              if (subtitleParts.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitleParts.join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (openable) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.open_in_new_rounded,
                      size: 12,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '完整详情',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              if (data.rating != null && data.rating! > 0)
                _ratingRow(theme, data),
            ],
          ),
        ),
      ],
    );

    if (!openable) return content;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onOpenDetailPage,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          // 负外边距补偿水波纹的内缩，让点击热区与视觉边界对齐。
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: content,
        ),
      ),
    );
  }

  Widget _ratingRow(ThemeData theme, AnimeDetail data) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFFFB86B).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.star_rounded,
                size: 15,
                color: Color(0xFFFFB86B),
              ),
              const SizedBox(width: 3),
              Text(
                data.rating!.toStringAsFixed(1),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFFFB86B),
                ),
              ),
            ],
          ),
        ),
        for (final entry in data.ratingDetails.entries.take(2))
          Text(
            '${entry.key} ${entry.value.toStringAsFixed(1)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _tagWrap(ThemeData theme, AnimeDetail data) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in data.tags.take(10))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              tag.name,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
            ),
          ),
      ],
    );
  }

  /// metadata 形如 `['中文名: xxx', '话数: 12', ...]`，拆成两列表格。
  List<Widget> _metadataRows(ThemeData theme, AnimeDetail data) {
    // 这几项已在别处展示，避免重复。
    const skipPrefixes = ['中文名', '话数', '别名', '放送开始'];
    final rows = <Widget>[];

    for (final entry in data.metadata) {
      final index = entry.indexOf(':');
      if (index <= 0) continue;
      final key = entry.substring(0, index).trim();
      final value = entry.substring(index + 1).trim();
      if (value.isEmpty) continue;
      if (skipPrefixes.any((prefix) => key.startsWith(prefix))) continue;

      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 84,
                child: Text(
                  key,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  value,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return rows;
  }

  Widget _similarCard(ThemeData theme, AnimeSimilar item) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpenSimilar == null ? null : () => onOpenSimilar!(item),
      child: SizedBox(
        width: 104,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 104,
                height: 142,
                child: RemoteImage(
                  url: item.imageUrl,
                  fit: BoxFit.cover,
                  seed: item.animeId.hashCode,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}
