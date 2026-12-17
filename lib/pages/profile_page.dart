import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../design/app_dialog.dart';
import '../design/app_surface.dart';
import '../models/paged.dart';
import '../models/user_profile.dart';
import '../utils/breakpoints.dart';
import '../widgets/login_sheet.dart';
import '../widgets/skeleton.dart';
import 'follows_page.dart';
import 'downloads_page.dart';
import 'history_page.dart';
import 'message_center_page.dart';
import 'my_danmaku_page.dart';
import 'settings_page.dart';

/// 「我的」页（对齐网页端 `Profile.vue`）。
///
/// 结构：用户卡片 → 四项统计 → 功能入口。
/// 右上角齿轮进**客户端设置**（这是用户要求的入口位置：设置属于 App
/// 而不是某个功能，放在「我的」右上角是通行做法，也省掉一个底部 Tab）。
class ProfileOverviewPage extends StatefulWidget {
  const ProfileOverviewPage({super.key});

  @override
  State<ProfileOverviewPage> createState() => _ProfileOverviewPageState();
}

class _ProfileOverviewPageState extends State<ProfileOverviewPage> {
  UserInfo? _user;
  ProfileStats _stats = const ProfileStats();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);

    final scope = AppScope.of(context);
    final api = scope.api;

    // 五项并发、各自兜底：任意一项失败不该让整页空白。
    final results = await Future.wait<Object?>([
      api.fetchCurrentUser().then<Object?>(
        (value) => value,
        onError: (Object _) => null,
      ),
      api
          .fetchFollows(status: 'active', pageSize: 1)
          .then<Object?>((value) => value, onError: (Object _) => null),
      api
          .fetchPlayHistory(pageSize: 1)
          .then<Object?>((value) => value, onError: (Object _) => null),
      api
          .fetchMyDanmakuRecords(pageSize: 1)
          .then<Object?>((value) => value, onError: (Object _) => null),
      api.fetchUnreadCount().then<Object?>(
        (value) => value,
        onError: (Object _) => null,
      ),
    ]);
    if (!mounted) return;

    int? count(Object? value) => value is Paged<Object?> ? value.total : null;

    setState(() {
      _user = results[0] as UserInfo?;
      _stats = ProfileStats(
        follows: count(results[1]),
        history: count(results[2]),
        danmaku: count(results[3]),
        unread: results[4] is int ? results[4] as int : null,
      );
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = AppScope.of(context).auth;

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的'),
        // 本页是底部导航的一个 Tab，不是被 push 出来的子页：
        // 左上角出现返回箭头会让人以为「按了会回上一页」，实际什么都没发生。
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            onPressed: () => unawaited(_openSettings()),
            icon: const Icon(Icons.settings_rounded),
            tooltip: '设置',
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ValueListenableBuilder(
        valueListenable: auth,
        builder: (context, state, _) {
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              // 底部必须让开导航栏。液态玻璃风格的底栏是**浮在内容之上**的
              // （`extendBody: true`），而 Flutter 只在 `MediaQuery.padding`
              // 里把它的高度告诉子树——不主动消费这个 padding，列表最后
              // 那几行（「媒体库管理」）就永远压在玻璃下面，既看不见也
              // 点不到，滚动到底也没用。
              padding: EdgeInsets.only(
                bottom: 32 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (_loading)
                  const ProfileSkeleton()
                else ...[
                  _buildUserCard(theme, state.isLoggedIn),
                  _buildStats(theme),
                  _buildEntries(theme),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildUserCard(ThemeData theme, bool loggedIn) {
    final user = _user;
    final name = user?.username ?? '未登录';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      // MD3 Card（filled 变体）：`surfaceContainerLow` 底色、12dp 圆角、
      // 无阴影。之前那版是自绘 `Container(surfaceContainerHighest)`，
      // 角标半径和色调都是拍脑袋定的，和系统其它卡片对不上。
      child: AppSurface(
        role: SurfaceRole.group,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(
            children: [
              // MD3 头像：`primaryContainer` 底 + `onPrimaryContainer` 字，
              // 而不是自己调 `primary.withValues(0.18)` 的透明度——
              // 半透明色压在卡片底色上会随主题变化糊成灰。
              Container(
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.primaryContainer,
                ),
                child: Text(
                  user?.initial ?? '用',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (user != null) ...[
                          const SizedBox(width: 8),
                          // 用真的 MD3 `Chip`（紧凑变体），
                          // 而不是手搓一个带圆角的彩色小方块。
                          Chip(
                            label: Text(user.roleLabel),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            labelStyle: theme.textTheme.labelSmall,
                            padding: EdgeInsets.zero,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      user?.email ?? (loggedIn ? '' : '登录后可同步追番与播放记录'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (user?.bangumiBound == true) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            Icons.link_rounded,
                            size: 12,
                            color: theme.colorScheme.tertiary,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              'Bangumi：${user!.bangumiNickname ?? user.bangumiUsername ?? '已绑定'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.tertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (!loggedIn)
                FilledButton.tonal(
                  onPressed: () => unawaited(_login()),
                  child: const Text('登录'),
                )
              else
                IconButton(
                  onPressed: () => unawaited(_logout()),
                  icon: const Icon(Icons.logout_rounded),
                  tooltip: '退出登录',
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStats(ThemeData theme) {
    final entries = <(String, String, IconData, int?, WidgetBuilder)>[
      (
        '追番',
        'active',
        Icons.bookmark_rounded,
        _stats.follows,
        (_) => const FollowsPage(),
      ),
      (
        '观看历史',
        'history',
        Icons.history_rounded,
        _stats.history,
        (_) => const HistoryPage(),
      ),
      (
        '弹幕',
        'danmaku',
        Icons.comment_rounded,
        _stats.danmaku,
        (_) => const MyDanmakuPage(),
      ),
      (
        '未读消息',
        'messages',
        Icons.notifications_rounded,
        _stats.unread,
        (_) => const MessageCenterPage(),
      ),
    ];

    // 手写两列/四列布局而不是 shrinkWrap GridView：
    //
    // `GridView(shrinkWrap: true)` 走 `ShrinkWrappingViewport`，其
    // scrollExtent 会**虚高一截**（sliver 的 geometry 修正量被算进
    // 总高度），在「我的」页表现为主内容与「功能入口」之间凭空多出
    // 一段 80dp 的空白——卡片怎么收紧都消不掉（已实测两轮）。
    // 统计卡只有 4 张、列数只有 2/4 两种，`Wrap` 的 intrinsic 高度
    // 是精确的，行为没有任何歧义。
    final crossAxisCount = windowSizeOf(context).isTabletLike ? 4 : 2;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.maxWidth;
          final cellWidth =
              (availableWidth - (crossAxisCount - 1) * 10) / crossAxisCount;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final entry in entries)
                SizedBox(
                  width: cellWidth,
                  height: 58,
                  child: _statCard(
                    theme,
                    label: entry.$1,
                    value: entry.$4,
                    icon: entry.$3,
                    onTap: () => unawaited(
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: entry.$5)),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _statCard(
    ThemeData theme, {
    required String label,
    required int? value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    // MD3 Card（filled）+ `secondaryContainer` 图标底座。
    // 之前那是 `Material` + 自绘圆角 + 半透明强调色，视觉上是一张
    // 「网页端统计块」，跟 Material 的 surface 层级体系没有关系。
    return AppSurface(
      role: SurfaceRole.card,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          // 撑满格子高度（58dp），图标与文字垂直居中——
          // 缺 stretch 时 Row 的高度只由内容决定，玻璃风格下
          // `AppSurface` 的按压高亮层会只盖住内容那一截。
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    value == null ? '--' : '$value',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEntries(ThemeData theme) {
    final entries = <(IconData, String, String, WidgetBuilder?)>[
      (
        Icons.download_for_offline_rounded,
        '下载中心',
        '离线缓存 · 断网可看',
        (_) => const DownloadsPage(),
      ),
      (Icons.history_rounded, '观看历史', '继续上次的播放', (_) => const HistoryPage()),
      (Icons.bookmark_rounded, '我的追番', '管理收藏与观看状态', (_) => const FollowsPage()),
      (Icons.comment_rounded, '我的弹幕', '查看发过的弹幕', (_) => const MyDanmakuPage()),
      (
        Icons.notifications_rounded,
        '消息中心',
        '剧集更新与系统通知',
        (_) => const MessageCenterPage(),
      ),
      (
        Icons.dns_rounded,
        '媒体端管理',
        '切换/添加服务器',
        // 服务器列表**是根路由**（冷启动入口），本项不 push 新页面，
        // 而是在点击时直接 pop 回根路由（见 _openEntry 的特判）。
        null,
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              '功能入口',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          // MD3 Card 包一列 `ListTile`：分隔线由 ListTile 自己（或
          // `Divider`）给出，点击态是标准水波纹，图标/标题/副标题
          // 全部走 Material 的排版尺度。
          AppSurface(
            role: SurfaceRole.group,
            child: Column(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, indent: 56, color: theme.dividerColor),
                  ListTile(
                    leading: Icon(
                      entries[i].$1,
                      size: 22,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(entries[i].$2),
                    subtitle: Text(entries[i].$3),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    onTap: () => unawaited(_openEntry(entries[i])),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 打开一个功能入口。
  ///
  /// 「媒体端管理」的 builder 是 null，表示**不 push 新页面**而是 pop 回根
  /// 路由（服务器列表页）。其余项正常 push。
  Future<void> _openEntry(
    (IconData, String, String, WidgetBuilder?) entry,
  ) async {
    final builder = entry.$4;
    if (builder == null) {
      // 服务器列表是冷启动根路由：回到它就等于进了服务器配置页。
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: builder));
    // 从历史/追番/弹幕页回来时统计数字可能变了，顺手刷新一次。
    if (mounted) unawaited(_load());
  }

  Future<void> _openSettings() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));
  }

  Future<void> _login() async {
    await showLoginSheet(context);
    if (mounted) unawaited(_load());
  }

  Future<void> _logout() async {
    final confirmed = await showAppConfirm(
      context,
      title: '退出登录',
      message: '退出后追番、播放记录与弹幕需要重新登录才能同步。',
      confirmLabel: '退出',
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await AppScope.of(context).auth.logout();
    if (mounted) unawaited(_load());
  }
}
