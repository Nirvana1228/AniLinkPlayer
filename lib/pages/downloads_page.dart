import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../design/app_sheet.dart';

import '../app_scope.dart';
import '../design/app_dialog.dart';
import '../design/app_menu.dart';
import '../design/app_surface.dart';
import '../models/anime_item.dart';
import '../data/download_manager.dart';
import '../data/download_preference.dart';
import '../data/download_store.dart';
import '../data/settings_store.dart';
import '../utils/breakpoints.dart';
import '../utils/motion.dart';
import '../widgets/remote_image.dart';
import '../widgets/skeleton.dart';
import 'anime_detail_page.dart';
import 'player_page.dart';
import 'trending_board_page.dart';

/// 下载中心。
///
/// ## 需求对应的四件事
///
/// 1. **离线可看**：列表来自本地 `index.json`，详情页吃缓存的
///    `detail.json` + 本地剧集，全程零网络请求；
/// 2. **弹幕与字幕一起缓存**：每条剧集记录都带 `danmakuPath` /
///    `subtitlePaths`，播放时直接读本地文件；
/// 3. **可手动更新弹幕**：每集右边的菜单里有「更新弹幕 / 更新字幕」，
///    重新拉一次覆盖本地文件（服务器上的弹幕会随时间补新条，值得刷）；
/// 4. **缓存位置可改**：设置里能选目录，选完会把已有缓存整体搬过去。
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, this.embedded = false});

  /// 作为底部导航 / 侧边导航的 Tab 内嵌时，不再画返回箭头
  /// （导航已经在外面了，返回会退到上一页而不是「上一层」）。
  final bool embedded;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  /// 当前活动服务器之外的其他命名空间（包括已删除服务器留下的缓存）。
  List<DownloadStore> _otherStores = const [];
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_reloadOtherStores());
  }

  Future<void> _reloadOtherStores() async {
    if (!mounted) return;
    final active = AppScope.of(context).downloads;
    final stores = await DownloadStore.loadAllNamespaces(
      excludeServerId: active.serverId,
    );
    if (!mounted) return;
    setState(() => _otherStores = stores);
  }

  List<DownloadEntry> _entries(AppScope scope) {
    final active = scope.downloads;
    return [
      for (final anime in active.animes)
        DownloadEntry(store: active, anime: anime),
      for (final store in _otherStores)
        for (final anime in store.animes)
          DownloadEntry(store: store, anime: anime),
    ];
  }

  String? _sourceLabel(
    BuildContext context,
    AppScope scope,
    DownloadEntry entry,
  ) {
    if (identical(entry.store, scope.downloads)) return null;
    final serverId = entry.store.serverId;
    if (serverId.isEmpty) return '本地缓存';
    for (final server in scope.servers.value.servers) {
      if (server.id == serverId) {
        return server.name.isEmpty
            ? '${server.host} · 其他服务器缓存'
            : '${server.name} · 其他服务器缓存';
      }
    }
    return '已删除的服务器 · 本地缓存';
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final size = windowSizeOf(context);

    final actions = <Widget>[
      IconButton(
        onPressed: () => _showSettings(),
        icon: const Icon(Icons.tune_rounded, size: 20),
        tooltip: '缓存设置',
      ),
      const SizedBox(width: 4),
    ];

    return Scaffold(
      appBar: widget.embedded
          ? AppBar(
              title: const Text('下载中心'),
              automaticallyImplyLeading: false,
              actions: actions,
            )
          : SecondaryAppBar(title: '下载中心', actions: actions),
      body: ContentWidthLimiter(
        // 宽屏限宽：1280dp 宽的单行卡片会被拉成一条横线。
        maxWidth: contentMaxWidth(size),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            scope.downloads,
            scope.downloadManager.jobs,
            scope.downloadManager.activeVideoIds,
          ]),
          builder: (context, _) {
            final entries = _entries(scope);
            if (entries.isEmpty) {
              return _buildEmpty(context);
            }
            return RefreshIndicator(
              onRefresh: () async {
                await scope.downloads.reload();
                await _reloadOtherStores();
              },
              // 宽屏多列：一部番一张卡，单列在 1100dp 宽上会让每张卡
              // 横向拉到 1000dp 而内容只占左边一半，右边全是空白。
              // 用「最大卡宽」而不是固定 2 列——固定 2 列在 1100dp 上
              // 每张仍是 500dp，内容还是挤在左边（就是「雷霆大卡片」）。
              child: size.isTabletLike
                  ? GridView.builder(
                      // 底部 +28 之外还要让开浮动导航栏（见 profile_page
                      // 同名处的说明）：`extendBody` 的底栏高度只出现在
                      // `MediaQuery.padding.bottom`，不主动消费就会被盖住。
                      padding: EdgeInsets.fromLTRB(
                        14,
                        8,
                        14,
                        28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 300,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 10,
                            // 用固定行高而不是 aspectRatio：
                            // 卡片内容是「108dp 封面 + 上下各 10dp 内边距
                            // + 一行展开条(约 34dp)」= 172dp，与宽度无关。
                            // 多命名空间时摘要多一行来源标签，所以放宽到 196。
                            mainAxisExtent: 196,
                          ),
                      itemCount: entries.length,
                      itemBuilder: (context, index) => StaggeredFadeIn(
                        index: index,
                        child: _buildCard(scope, entries[index], grid: true),
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                        14,
                        8,
                        14,
                        28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      itemCount: entries.length + 1,
                      itemBuilder: (context, index) {
                        if (index == entries.length) {
                          return _buildStorageFooter(context, entries);
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: StaggeredFadeIn(
                            index: index,
                            child: _buildCard(
                              scope,
                              entries[index],
                              grid: false,
                            ),
                          ),
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }

  /// 一张缓存卡（手机列表与平板网格共用同一份构造，避免两处走偏）。
  Widget _buildCard(AppScope scope, DownloadEntry entry, {required bool grid}) {
    final anime = entry.anime;
    final isActive = identical(entry.store, scope.downloads);
    final manager = scope.downloadManager;
    return _CachedAnimeCard(
      key: ValueKey('cached-${entry.key}'),
      anime: anime,
      sourceLabel: _sourceLabel(context, scope, entry),
      job: isActive ? manager.jobOf(entry.animeId) : null,
      onOpen: () => unawaited(_openDetail(entry)),
      onDelete: () => unawaited(_confirmDelete(entry)),
      onCancel: isActive ? () => manager.cancel(entry.animeId) : () {},
      onRefreshAll: () => unawaited(_refreshAll(entry)),
      isEpisodeDownloading: isActive
          ? manager.isEpisodeDownloading
          : (_) => false,
      onDeleteEpisode: (episode) => unawaited(_deleteEpisode(entry, episode)),
      onRefreshEpisode: (episode) => unawaited(_refreshEpisode(entry, episode)),
      onPlayEpisode: (episode) => unawaited(_playEpisode(entry, episode)),
      // 网格单元格高度固定，就地展开会溢出，改成弹浮层。
      expandInline: !grid,
      onShowEpisodes: grid ? () => _showEpisodesSheet(entry) : null,
    );
  }

  /// 平板网格下点「查看 N 集」：弹浮层展示单集列表。
  ///
  /// 用浮层而不是就地展开：GridView 的单元格高度由固定 aspectRatio
  /// 决定，展开的内容会被裁掉；浮层还能一次看到全部集数，
  /// 比在窄卡片里滚更舒服。
  Future<void> _showEpisodesSheet(DownloadEntry entry) async {
    final scope = AppScope.of(context);
    final entryStore = entry.store;
    final isActive = identical(entryStore, scope.downloads);
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        // 弹层内容必须**订阅**下载索引。不同命名空间订阅各自的 store。
        return ListenableBuilder(
          listenable: Listenable.merge([
            entryStore,
            if (isActive) scope.downloadManager.activeVideoIds,
          ]),
          builder: (context, _) {
            final latest = entryStore.byId(entry.animeId) ?? entry.anime;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.6,
              minChildSize: 0.3,
              maxChildSize: 0.9,
              builder: (context, scrollController) => ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              latest.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${latest.downloadedCount} / ${latest.episodes.length} 集'
                              ' · ${_formatBytes(latest.totalBytes)}',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            _openDetail(
                              DownloadEntry(store: entryStore, anime: latest),
                            ),
                          );
                        },
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 32),
                        ),
                        icon: const Icon(Icons.info_outline_rounded, size: 15),
                        label: const Text(
                          '详情',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Divider(height: 1, color: theme.dividerColor),
                  _CachedEpisodeList(
                    anime: latest,
                    isEpisodeDownloading: isActive
                        ? scope.downloadManager.isEpisodeDownloading
                        : (_) => false,
                    onPlay: (episode) {
                      Navigator.of(sheetContext).pop();
                      unawaited(
                        _playEpisode(
                          DownloadEntry(store: entryStore, anime: latest),
                          episode,
                        ),
                      );
                    },
                    onDelete: (episode) => unawaited(
                      _deleteEpisode(
                        DownloadEntry(store: entryStore, anime: latest),
                        episode,
                      ),
                    ),
                    onRefresh: (episode) => unawaited(
                      _refreshEpisode(
                        DownloadEntry(store: entryStore, anime: latest),
                        episode,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.download_for_offline_outlined,
              size: 64,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 16),
            Text(
              '还没有缓存任何番剧',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '在番剧详情页点选集旁边的下载按钮，\n'
              '视频、弹幕和字幕会一起缓存到设备上。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: () => unawaited(_showSettings()),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('查看缓存位置'),
            ),
          ],
        ),
      ),
    );
  }

  /// 列表底部只留一行统计。
  ///
  /// 这里原来还挂着一行**完整缓存路径**（`/storage/emulated/0/Android/…`），
  /// 在窄屏上会折成两行小字，既占地方又没人看得懂——改目录的入口在右上角
  /// 的缓存设置里，那里才有「当前路径 + 更换」的完整语义。所以这里只保留
  /// 统计，让底部收成一行。
  Widget _buildStorageFooter(
    BuildContext context,
    List<DownloadEntry> entries,
  ) {
    final theme = Theme.of(context);
    final totalBytes = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.anime.totalBytes,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: theme.dividerColor),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.sd_storage_rounded,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                '共 ${entries.length} 部 · ${_formatBytes(totalBytes)}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openDetail(DownloadEntry entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnimeDetailPage(offlineCache: entry.anime),
      ),
    );
    if (mounted) unawaited(_reloadOtherStores());
  }

  Future<void> _confirmDelete(DownloadEntry entry) async {
    final anime = entry.anime;
    final ok = await showAppConfirm(
      context,
      title: '删除缓存',
      message:
          '将删除《${anime.title}》的全部本地文件'
          '（${_formatBytes(anime.totalBytes)}），该操作不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await entry.store.removeAnime(entry.animeId);
    if (mounted) {
      unawaited(_reloadOtherStores());
      setState(() {});
    }
  }

  /// 删除某一集（视频 + 弹幕 + 字幕），保留番剧条目。
  Future<void> _deleteEpisode(
    DownloadEntry entry,
    CachedEpisode episode,
  ) async {
    final ok = await showAppConfirm(
      context,
      title: '删除这一集',
      message:
          '将删除「${episode.episodeTitle}」的视频、弹幕与字幕'
          '（${_formatBytes(episode.sizeBytes + episode.danmakuBytes)}）。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await entry.store.removeEpisode(entry.animeId, episode.videoId);
    if (mounted) {
      unawaited(_reloadOtherStores());
      setState(() {});
    }
  }

  bool _ensureActiveStore(DownloadEntry entry, String action) {
    final scope = AppScope.of(context);
    if (identical(entry.store, scope.downloads)) return true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '该缓存属于已删除或非当前服务器，无法从当前服务器$action；'
            '可重新添加对应服务器后再同步，或直接离线播放/删除。',
          ),
        ),
      );
    return false;
  }

  /// 更新某一集的弹幕与字幕（不重下视频）。
  Future<void> _refreshEpisode(
    DownloadEntry entry,
    CachedEpisode episode,
  ) async {
    if (!_ensureActiveStore(entry, '更新弹幕与字幕')) return;
    final anime = entry.anime;
    final manager = AppScope.of(context).downloadManager;
    final ok = await manager.refreshDanmaku(anime.animeId, episode.videoId);
    final subs = await manager.refreshSubtitles(anime.animeId, episode.videoId);
    if (!mounted) return;

    final parts = <String>[
      if (ok) '弹幕已更新' else '弹幕更新失败',
      if (subs > 0) '字幕 $subs 条' else '无字幕',
    ];
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('${episode.episodeTitle}：${parts.join(' · ')}')),
      );
    setState(() {});
  }

  /// 从下载中心直接离线播放某一集。
  Future<void> _playEpisode(DownloadEntry entry, CachedEpisode episode) async {
    final anime = entry.anime;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerPage(
          item: AnimeItem(
            id: episode.videoId,
            name: episode.fileName ?? episode.episodeTitle,
            animeId: anime.animeId,
            animeTitle: anime.title,
            episodeTitle: episode.episodeTitle,
            episodeId: episode.episodeId,
            duration: episode.durationMs,
          ),
          offlineCache: anime,
          localVideoPath: episode.videoPath,
          localDanmakuPath: episode.danmakuPath,
          localSubtitlePaths: episode.subtitlePaths,
        ),
      ),
    );
  }

  /// 整部重新拉一遍弹幕 + 字幕（不重下视频）。
  Future<void> _refreshAll(DownloadEntry entry) async {
    if (!_ensureActiveStore(entry, '刷新全部弹幕与字幕')) return;
    final anime = entry.anime;
    final manager = AppScope.of(context).downloadManager;
    final withVideo = anime.episodes.where((e) => e.hasVideo).toList();
    if (withVideo.isEmpty) return;

    var danmaku = 0;
    var subtitles = 0;
    for (final episode in withVideo) {
      if (await manager.refreshDanmaku(anime.animeId, episode.videoId)) {
        danmaku++;
      }
      subtitles += await manager.refreshSubtitles(
        anime.animeId,
        episode.videoId,
      );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('已更新 $danmaku 集弹幕、$subtitles 条字幕')),
      );
    setState(() {});
  }

  Future<void> _showSettings() async {
    final scope = AppScope.of(context);
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) => _StorageSheet(
        store: scope.downloads,
        stores: [scope.downloads, ..._otherStores],
        settings: scope.settings,
      ),
    );
    if (mounted) {
      await _reloadOtherStores();
      if (mounted) setState(() {});
    }
  }
}

/// 缓存设置弹层：缓存目录 + 片源优先顺序 + 清空。
class _StorageSheet extends StatefulWidget {
  const _StorageSheet({
    required this.store,
    required this.stores,
    required this.settings,
  });

  /// 当前活动服务器的 store（用于切换缓存根目录）。
  final DownloadStore store;

  /// 包含活动服务器与其它/已删除服务器命名空间的全部 store（统计和清空用）。
  final List<DownloadStore> stores;
  final SettingsStore settings;

  @override
  State<_StorageSheet> createState() => _StorageSheetState();
}

class _StorageSheetState extends State<_StorageSheet> {
  bool _working = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalAnimes = widget.stores.fold<int>(
      0,
      (sum, store) => sum + store.animes.length,
    );
    final totalBytes = widget.stores.fold<int>(
      0,
      (sum, store) => sum + store.totalBytes,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '缓存设置',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            // ---- 片源优先顺序 ----
            //
            // 「同一集有多个片源时取哪个」必须让用户能改：
            // 有人只要最高画质（占空间无所谓），有人只要小体积
            // （手机只剩几 GB），也有人因为老机型硬解不吃 HEVC。
            // 缓存的选集弹窗里会实时显示这个规则算出来的分辨率。
            ValueListenableBuilder<AppSettings>(
              valueListenable: widget.settings,
              builder: (context, settings, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.sort_rounded,
                          size: 15,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '片源优先顺序',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    DropdownMenu<DownloadQuality>(
                      key: ValueKey(settings.download.quality),
                      initialSelection: settings.download.quality,
                      expandedInsets: EdgeInsets.zero,
                      leadingIcon: const Icon(Icons.high_quality_rounded),
                      dropdownMenuEntries: [
                        for (final value in DownloadQuality.values)
                          DropdownMenuEntry<DownloadQuality>(
                            value: value,
                            label: value.label,
                          ),
                      ],
                      onSelected: (value) {
                        if (value == null) return;
                        unawaited(
                          widget.settings.update(
                            settings.copyWith(
                              download: settings.download.copyWith(
                                quality: value,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownMenu<DownloadCodec>(
                      key: ValueKey(settings.download.codec),
                      initialSelection: settings.download.codec,
                      expandedInsets: EdgeInsets.zero,
                      leadingIcon: const Icon(Icons.memory_rounded),
                      dropdownMenuEntries: [
                        for (final value in DownloadCodec.values)
                          DropdownMenuEntry<DownloadCodec>(
                            value: value,
                            label: value.label,
                          ),
                      ],
                      onSelected: (value) {
                        if (value == null) return;
                        unawaited(
                          widget.settings.update(
                            settings.copyWith(
                              download: settings.download.copyWith(
                                codec: value,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                  ],
                );
              },
            ),
            // 缓存目录路径不再展示：一长串
            // `/storage/emulated/0/Android/data/<pkg>/files/anilink_downloads`
            // 既看不懂也占地方，真正需要改目录的人走右上角的缓存设置。
            // 只留一行统计，让用户知道删了能省多少。
            if (totalAnimes > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '共 $totalAnimes 部 · ${_formatBytes(totalBytes)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            if (_working)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else ...[
              if (Platform.isIOS)
                const ListTile(
                  leading: Icon(Icons.folder_outlined),
                  title: Text('应用内离线缓存'),
                  subtitle: Text('保存在此设备上，删除应用后缓存也会移除。'),
                )
              else ...[
                _action(
                  theme,
                  icon: Icons.drive_folder_upload_rounded,
                  title: '更换下载文件夹',
                  subtitle: '选一个可写目录，已有缓存会自动搬过去',
                  onTap: () => unawaited(_pickDirectory()),
                ),
                _action(
                  theme,
                  icon: Icons.restart_alt_rounded,
                  title: '恢复默认位置',
                  subtitle: '应用专属外部目录，免权限',
                  onTap: () => unawaited(_resetDefault()),
                ),
              ],
              if (totalAnimes > 0)
                _action(
                  theme,
                  icon: Icons.delete_sweep_rounded,
                  title: '清空全部缓存',
                  subtitle: '删除所有已缓存的番剧与文件（含其他服务器/已删除服务器缓存）',
                  danger: true,
                  onTap: () => unawaited(_clearAll()),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _action(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool danger = false,
  }) {
    final color = danger ? theme.colorScheme.error : theme.colorScheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14)),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 19,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }

  /// 选下载文件夹。
  ///
  /// `file_picker` 的 `pickDirectory()` 在 Android 返回 `content://` tree URI，
  /// 而媒体播放器/下载器需要真实的文件系统路径；这里使用插件解析出的
  /// 文件系统路径（Android 上与 SAF tree 对应的主存储路径），再通过
  /// `changeRoot` 实际搬移验证可写性。不可写时保留原目录并提示原因。
  Future<void> _pickDirectory() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      // 需要文件系统路径供 libmpv / dart:io 读写；pickDirectory 返回
      // content:// 无法直接给播放器，这里取插件解析后的物理路径。
      // ignore: deprecated_member_use
      final path = await FilePicker.getDirectoryPath(dialogTitle: '选择下载文件夹');
      if (!mounted) return;
      if (path == null || path.trim().isEmpty) return;
      final normalized = path.trim();
      final messenger = ScaffoldMessenger.of(context);
      await widget.store.changeRoot(normalized);
      if (!mounted) return;
      Navigator.of(context).maybePop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('下载文件夹已改为 $normalized')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('切换失败：$error')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _resetDefault() async {
    setState(() => _working = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final base = await DownloadStore.defaultBaseRoot();
      await widget.store.changeRoot(base.path);
      if (!mounted) return;
      Navigator.of(context).maybePop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已恢复默认缓存位置')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('恢复失败：$error')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _clearAll() async {
    final ok = await showAppConfirm(
      context,
      title: '清空全部缓存',
      message:
          '将删除所有缓存位置中的 '
          '${widget.stores.fold<int>(0, (sum, store) => sum + store.animes.length)} '
          '部番剧的全部本地文件，该操作不可恢复。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (ok != true || !mounted) return;

    setState(() => _working = true);
    var failed = 0;
    try {
      for (final store in widget.stores) {
        for (final anime in [...store.animes]) {
          try {
            await store.removeAnime(anime.animeId);
          } on Object catch (error) {
            failed++;
            debugPrint('清空缓存失败 ${anime.animeId}: $error');
          }
        }
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!mounted) return;
    if (failed == 0) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('有 $failed 部缓存未能删除，请重试')));
    }
  }
}

/// 已缓存番剧卡片。
///
/// 默认折叠，只显示一行摘要；点开能看到**逐集状态**——哪几集下了、
/// 哪几集没下、正在下哪集。分集缓存之后必须有这一层，否则用户
/// 点了「只缓存第 3 集」却看不出到底成没成。
class _CachedAnimeCard extends StatefulWidget {
  const _CachedAnimeCard({
    super.key,
    required this.anime,
    this.sourceLabel,
    required this.onOpen,
    required this.onDelete,
    required this.onCancel,
    required this.onRefreshAll,
    required this.onDeleteEpisode,
    required this.onRefreshEpisode,
    required this.onPlayEpisode,
    required this.isEpisodeDownloading,
    this.job,
    this.expandInline = true,
    this.onShowEpisodes,
  });

  final CachedAnime anime;

  /// 非当前服务器/已删除服务器缓存的来源标签。
  final String? sourceLabel;
  final DownloadJob? job;
  final VoidCallback onOpen;
  final VoidCallback onDelete;
  final VoidCallback onCancel;
  final VoidCallback onRefreshAll;

  /// 删除某一集。
  final void Function(CachedEpisode episode) onDeleteEpisode;

  /// 更新某一集的弹幕 + 字幕。
  final void Function(CachedEpisode episode) onRefreshEpisode;

  /// 离线播放某一集。
  final void Function(CachedEpisode episode) onPlayEpisode;

  /// 这一集是否正在下载。
  final bool Function(String videoId) isEpisodeDownloading;

  /// 是否就地展开单集列表。
  ///
  /// 手机列表页为 true（卡片高度随内容伸缩）；
  /// 平板网格为 false（单元格高度固定，展开会溢出），
  /// 此时点「查看 N 集」走 [onShowEpisodes] 弹浮层。
  final bool expandInline;

  /// 弹浮层展示单集列表（[expandInline] 为 false 时使用）。
  final VoidCallback? onShowEpisodes;

  @override
  State<_CachedAnimeCard> createState() => _CachedAnimeCardState();
}

class _CachedAnimeCardState extends State<_CachedAnimeCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final anime = widget.anime;
    final job = widget.job;
    final downloading = job != null && !job.cancelled;

    return AppSurface(
      role: SurfaceRole.card,
      child: Column(
        children: [
          InkWell(
            onTap: widget.onOpen,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildCover(anime),
                  const SizedBox(width: 11),
                  Expanded(
                    child: _buildSummary(theme, anime, job, downloading),
                  ),
                  if (downloading)
                    IconButton(
                      onPressed: widget.onCancel,
                      icon: const Icon(Icons.close_rounded, size: 17),
                      tooltip: '取消下载',
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(
                        backgroundColor: theme.colorScheme.surfaceContainerHigh,
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 展开按钮：单集列表的入口。
          InkWell(
            onTap: () {
              if (widget.expandInline) {
                setState(() => _expanded = !_expanded);
              } else {
                // 网格模式下不能就地展开：GridView 的单元格高度由
                // 固定 aspectRatio 决定，展开的内容会溢出并被裁掉。
                // 改成弹出浮层，既不受高度限制，也让平板上的
                // 单集列表能占满整行宽度。
                widget.onShowEpisodes?.call();
              }
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 17,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    _expanded ? '收起剧集' : '查看 ${anime.episodes.length} 集',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    tooltip: '更多',
                    // 网格单元格高度是写死的，默认 48dp 的点击区会把
                    // 底行撑出卡片，出现黄黑相间的 overflow 条。
                    // 这里收紧到 18dp 图标 + 32dp 点击区。
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    onPressed: () async {
                      final picked = await showAppMenuAt<String>(
                        context: context,
                        anchorContext: context,
                        items: const [
                          AppMenuItem(
                            value: 'refresh',
                            label: '更新全部弹幕与字幕',
                            icon: Icons.cloud_sync_outlined,
                          ),
                          AppMenuItem(
                            value: 'delete',
                            label: '删除整部缓存',
                            icon: Icons.delete_outline_rounded,
                            destructive: true,
                          ),
                        ],
                      );
                      if (!mounted) return;
                      switch (picked) {
                        case 'refresh':
                          widget.onRefreshAll();
                        case 'delete':
                          widget.onDelete();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                children: [
                  Divider(height: 1, color: theme.dividerColor),
                  _CachedEpisodeList(
                    anime: anime,
                    isEpisodeDownloading: widget.isEpisodeDownloading,
                    onPlay: widget.onPlayEpisode,
                    onDelete: widget.onDeleteEpisode,
                    onRefresh: widget.onRefreshEpisode,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 封面：读本地缓存文件（离线可用），读不到时用渐变占位。
  Widget _buildCover(CachedAnime anime) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: 78,
        height: 108,
        child: anime.coverUrl == null
            ? const SkeletonBox(radius: 9)
            : Image.file(
                File(anime.coverUrl!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    RemoteImage(url: null, seed: anime.title.hashCode),
              ),
      ),
    );
  }

  Widget _buildSummary(
    ThemeData theme,
    CachedAnime anime,
    DownloadJob? job,
    bool downloading,
  ) {
    // `downloading` 只是「job 非空且未取消」的便利判断，编译器不会
    // 据此把 job 收窄成非空，所以这里显式取一次。
    final activeJob = downloading ? job : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          anime.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.3,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Icon(
              anime.isComplete
                  ? Icons.check_circle_rounded
                  : Icons.download_rounded,
              size: 12,
              color: anime.isComplete
                  ? const Color(0xFF4EC9B5)
                  : theme.colorScheme.primary,
            ),
            const SizedBox(width: 3),
            Text(
              '${anime.downloadedCount} / ${anime.episodes.length} 集',
              style: TextStyle(
                fontSize: 10.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 9),
            Text(
              _formatBytes(anime.totalBytes),
              style: TextStyle(
                fontSize: 10.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        if (widget.sourceLabel != null) ...[
          const SizedBox(height: 4),
          Text(
            widget.sourceLabel!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.tertiary,
            ),
          ),
        ],
        if (activeJob != null) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              // 有当前文件字节数时显示文件级进度，否则退回集数级进度。
              value: activeJob.currentTotalBytes > 0
                  ? (activeJob.currentBytes / activeJob.currentTotalBytes)
                        .clamp(0.0, 1.0)
                  : activeJob.progress,
              minHeight: 4,
              backgroundColor: theme.colorScheme.surfaceContainerHigh,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            activeJob.currentTotalBytes > 0
                ? '${activeJob.currentLabel ?? ''} · '
                      '${_formatBytes(activeJob.currentBytes)} / '
                      '${_formatBytes(activeJob.currentTotalBytes)}'
                : '${activeJob.done} / ${activeJob.total} 集 · 准备中',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9.5, color: theme.colorScheme.primary),
          ),
        ] else ...[
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: widget.onOpen,
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 11),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 15),
            label: const Text('离线播放', style: TextStyle(fontSize: 11.5)),
          ),
        ],
      ],
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}

/// 单集列表（就地展开与浮层共用）。
///
/// 抽成独立 widget 是因为它现在有两个宿主：手机上的卡片就地展开、
/// 平板网格里的浮层。两处必须长得一模一样，否则「同一个功能在
/// 两个设备上不一样」会很怪。
class _CachedEpisodeList extends StatelessWidget {
  const _CachedEpisodeList({
    required this.anime,
    required this.isEpisodeDownloading,
    required this.onPlay,
    required this.onDelete,
    required this.onRefresh,
  });

  final CachedAnime anime;
  final bool Function(String videoId) isEpisodeDownloading;
  final void Function(CachedEpisode episode) onPlay;
  final void Function(CachedEpisode episode) onDelete;
  final void Function(CachedEpisode episode) onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final episodes = _dedupedEpisodes(anime);

    if (episodes.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          '还没有缓存任何剧集',
          style: TextStyle(
            fontSize: 11.5,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final episode in episodes) _buildRow(context, theme, episode),
      ],
    );
  }

  /// 一集一行：集名 + 状态 + 播放 / 菜单。
  Widget _buildRow(
    BuildContext context,
    ThemeData theme,
    CachedEpisode episode,
  ) {
    final downloading = isEpisodeDownloading(episode.videoId);
    final ready = episode.hasVideo;

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          // 状态点：已缓存=实心，未缓存=空心，下载中=转圈。
          SizedBox(
            width: 16,
            height: 16,
            child: downloading
                ? const CircularProgressIndicator(strokeWidth: 1.7)
                : Icon(
                    ready
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 14,
                    color: ready
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.5,
                          ),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  episode.episodeTitle.isEmpty ? '第 ? 话' : episode.episodeTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: ready
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  episodeMeta(episode),
                  style: TextStyle(
                    fontSize: 9.5,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.8,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (ready)
            IconButton(
              onPressed: () => onPlay(episode),
              icon: const Icon(Icons.play_circle_outline_rounded, size: 19),
              tooltip: '播放这一集',
              visualDensity: VisualDensity.compact,
            ),
          IconButton(
            icon: Icon(
              Icons.more_vert_rounded,
              size: 17,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            tooltip: '这一集',
            onPressed: () async {
              final picked = await showAppMenuAt<String>(
                context: context,
                anchorContext: context,
                items: [
                  if (ready)
                    const AppMenuItem(
                      value: 'refresh',
                      label: '更新弹幕与字幕',
                      icon: Icons.cloud_sync_outlined,
                    ),
                  const AppMenuItem(
                    value: 'delete',
                    label: '删除这一集',
                    icon: Icons.delete_outline_rounded,
                    destructive: true,
                  ),
                ],
              );
              switch (picked) {
                case 'refresh':
                  onRefresh(episode);
                case 'delete':
                  onDelete(episode);
              }
            },
          ),
        ],
      ),
    );
  }
}

/// 按集数排序并**按集去重**（缓存里的顺序是下载顺序，不是剧集顺序）。
///
/// 去重是必要的：早期版本把同一集的多个片源都下过，索引里会留两条
/// 「第1话」。这里以「同一集数只展示一条」为准，优先保留**已下载**
/// 且体积大的那条（体积大通常意味着画质更高）。
List<CachedEpisode> _dedupedEpisodes(CachedAnime anime) {
  final byNumber = <int, CachedEpisode>{};
  final ungrouped = <CachedEpisode>[];

  for (final episode in anime.episodes) {
    final number = _episodeNumberOf(episode.episodeTitle);
    if (number >= 9999) {
      ungrouped.add(episode);
      continue;
    }
    final existing = byNumber[number];
    if (existing == null) {
      byNumber[number] = episode;
      continue;
    }
    // 保留「有视频」优先，其次体积大的。
    final keepNew =
        (episode.hasVideo && !existing.hasVideo) ||
        (episode.hasVideo == existing.hasVideo &&
            episode.sizeBytes > existing.sizeBytes);
    if (keepNew) byNumber[number] = episode;
  }

  final numbers = byNumber.keys.toList()..sort();
  return [for (final number in numbers) byNumber[number]!, ...ungrouped];
}

int _episodeNumberOf(String title) {
  final match = RegExp(r'第\s*(\d+)\s*[话話集]').firstMatch(title);
  if (match != null) return int.tryParse(match.group(1)!) ?? 9999;
  return 9999;
}

/// 「12.3 MB · 弹幕 1.2 KB · 字幕 2 条」。
String episodeMeta(CachedEpisode episode) {
  if (!episode.hasVideo) return '未缓存';
  final parts = <String>[_formatBytes(episode.sizeBytes)];
  if (episode.hasDanmaku) {
    parts.add('弹幕 ${_formatBytes(episode.danmakuBytes)}');
  } else {
    parts.add('无弹幕');
  }
  if (episode.hasSubtitles) {
    parts.add('字幕 ${episode.subtitlePaths.length} 条');
  }
  return parts.join(' · ');
}
