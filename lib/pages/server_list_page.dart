import 'dart:async';

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../design/app_dialog.dart';
import '../design/app_menu.dart';
import '../data/server_profile.dart';
import '../data/server_store.dart';
import '../data/site_name_resolver.dart';
import '../utils/breakpoints.dart';
import '../widgets/server_edit_sheet.dart';
import 'downloads_page.dart';
import 'settings_page.dart';
import 'trending_board_page.dart' show SecondaryAppBar;

/// 入口页：服务器管理 + 下载中心。
///
/// ## 为什么这里要有底部导航
///
/// 下载缓存是**应用级**的：视频、弹幕、字幕都躺在本地目录里，
/// 跟当前连的是哪台服务器、能不能连上，一点关系都没有。
///
/// 但这一页在导航树上是「栈底」——用户连不上任何服务器时，
/// 只能停在这里，而以前这里只有一张「添加/编辑服务器」的表。
/// 已经缓存好的 9 集番剧，反而要先成功进入一台服务器、
/// 再从主框架的「下载」tab 才够得着。离线场景下这条路走不通。
///
/// 所以把「下载」提到这一层做成并列的 tab：服务器挂了，
/// 本地缓存照样一个点击就能打开。
///
/// 布局与交互对齐 参考播放器 的服务器页：
/// * 空态显示插画 + 「添加服务器」主按钮；
/// * 有服务器时列卡片，右上角可标为默认，长按/菜单可编辑与删除；
/// * 「服务器」tab 右下角常驻「+」FAB；
/// * 只有一台服务器且是默认时，进入时**自动跳转**它的媒体库，
///   让「只有一个站」的用户感觉不到这一层。
class ServerListPage extends StatefulWidget {
  const ServerListPage({super.key, this.management = false});

  /// 作为从首页弹出的二级「服务器管理」页面显示。
  ///
  /// 根页面在已有服务器时是 `MainShell`，不再停留在服务器管理；只有
  /// 尚未配置任何服务器时，根页面才展示本页的首次配置界面。
  final bool management;

  @override
  State<ServerListPage> createState() => _ServerListPageState();
}

class _ServerListPageState extends State<ServerListPage> {
  /// 每台服务器的站点名请求只创建一次，避免每次 build 新建 Future
  /// 导致站点名在 waiting/loaded 之间闪烁。
  final Map<String, Future<String?>> _siteNameFutures = {};

  Future<String?> _siteNameFuture(String baseUrl) => _siteNameFutures
      .putIfAbsent(baseUrl, () => SiteNameResolver.resolve(baseUrl));

  /// 0 = 服务器，1 = 下载中心，2 = 设置。
  ///
  /// 「设置」放在这一层而不是主框架里：主框架的四个 tab 是**内容**导航
  /// （首页/追番/下载/我的），而设置属于**应用级**配置，和「连哪台服务器」
  /// 同一层级。原来这里的第 0 项是一个「首页」动作（点一下就进媒体库），
  /// 它挤在一个导航栏里却不是一个页面，选中态还得靠 +1 偏移去对齐——
  /// 用户看到的是一排里有一项永远不亮，像坏了。
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    return ValueListenableBuilder(
      valueListenable: scope.servers,
      builder: (context, state, _) {
        if (widget.management) {
          return Scaffold(
            appBar: const SecondaryAppBar(title: '服务器管理', showHome: false),
            body: state.isEmpty
                ? _buildEmpty(theme)
                : _buildList(state.servers, state.defaultServerId),
            floatingActionButton: state.isEmpty ? null : _buildFab(theme),
          );
        }

        // 下载 tab 不放英文/重复的标题栏：`DownloadsPage` 自带一条
        // （里面有缓存设置按钮），外层再画一条就是两条 AppBar 叠着。
        // 设置 tab 同理——`SettingsPage` 自己带标题栏。
        final appBar = switch (_tab) {
          0 => _buildAppBar(state),
          2 => const SecondaryAppBar(title: '设置', showHome: false),
          _ => null,
        };

        final body = IndexedStack(
          index: _tab,
          children: [
            state.isEmpty
                ? _buildEmpty(theme)
                : _buildList(state.servers, state.defaultServerId),
            const DownloadsPage(embedded: true),
            const SettingsPage(embedded: true),
          ],
        );

        final fab = _tab == 0 && !state.isEmpty ? _buildFab(theme) : null;

        if (!shouldUseNavigationRail(context)) {
          return Scaffold(
            appBar: appBar,
            body: body,
            floatingActionButton: fab,
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (value) => setState(() => _tab = value),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dns_outlined),
                  selectedIcon: Icon(Icons.dns_rounded),
                  label: '服务器',
                ),
                NavigationDestination(
                  icon: Icon(Icons.download_for_offline_outlined),
                  selectedIcon: Icon(Icons.download_for_offline_rounded),
                  label: '下载',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: '设置',
                ),
              ],
            ),
          );
        }

        // ---- 平板 / 横屏：侧边导航栏（与主框架同一套规则）----
        // 与 `MainShell` 保持一致：extended 只在 large 及以上展开。
        final size = windowSizeOf(context);
        final extended =
            size == WindowSizeClass.large || size == WindowSizeClass.extraLarge;
        return Scaffold(
          appBar: appBar,
          floatingActionButton: fab,
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: _tab,
                onDestinationSelected: (value) => setState(() => _tab = value),
                extended: extended,
                minWidth: extended ? null : 88,
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.selected,
                // 配色走 `navigationRailTheme`（容器 surface、指示器
                // secondaryContainer），不在这里覆盖。
                //
                // **没有 leading**：以前这里挂了一个 home 图标当「进媒体库」
                // 快捷方式，但导航栏里混一个动作项会让「选中的是哪一页」
                // 变得含混（它永远不亮）。进媒体库就是点服务器卡片，
                // 一个动作不需要占导航位。
                groupAlignment: -0.6,
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.dns_outlined),
                    selectedIcon: Icon(Icons.dns_rounded),
                    label: Text('服务器'),
                    padding: EdgeInsets.symmetric(vertical: 4),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.download_for_offline_outlined),
                    selectedIcon: Icon(Icons.download_for_offline_rounded),
                    label: Text('下载'),
                    padding: EdgeInsets.symmetric(vertical: 4),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings_rounded),
                    label: Text('设置'),
                    padding: EdgeInsets.symmetric(vertical: 4),
                  ),
                ],
              ),
              // 不画分隔线：MD3 的 rail 与内容同底色。
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar(ServerState state) {
    return AppBar(
      title: const Text('服务器'),
      actions: [
        if (state.servers.isNotEmpty)
          TextButton.icon(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加'),
          ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// 添加服务器的主操作按钮。
  ///
  /// ## 为什么颜色要显式指定
  ///
  /// M3 的 `FloatingActionButton` 默认取 `primaryContainer` 当底色、
  /// `onPrimaryContainer` 当前景。而本项目的 `primaryContainer` 是
  /// `accent.withValues(alpha: 0.20)`——一个**半透明**的主题色。
  /// 它压在米白背景上，混出来是一块灰褐色，配上纯橙色的加号，
  /// 看起来就像一个「不可点的禁用按钮」。
  ///
  /// 这个按钮是整页唯一的主动作，用 `primary` 实心底 + `onPrimary`
  /// 图标，与顶部「添加」文字按钮、卡片图标保持同一套强调色。
  Widget _buildFab(ThemeData theme) {
    return FloatingActionButton(
      onPressed: () => _edit(),
      tooltip: '添加服务器',
      backgroundColor: theme.colorScheme.primary,
      foregroundColor: theme.colorScheme.onPrimary,
      elevation: 2,
      child: const Icon(Icons.add_rounded),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    // 没有服务器时「下载」tab 依然可用——缓存是应用级的，躺在本地目录里，
    // 跟连的是哪台服务器无关。
    //
    // 这条提示只在**确实有东西可看**时出现：对一个空目录吆喝「也能看下载」
    // 只会浪费一次点击。用 `ListenableBuilder` 订阅下载索引，
    // 缓存被清空/新增时这个入口会自己出现或消失。
    final downloads = AppScope.of(context).downloads;

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final hasCache = downloads.animes.isNotEmpty;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.inbox_rounded,
                size: 86,
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.5,
                ),
              ),
              const SizedBox(height: 22),
              FilledButton(
                onPressed: () => _edit(),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Text('添加服务器'),
                ),
              ),
              if (hasCache) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => setState(() => _tab = 1),
                  icon: const Icon(
                    Icons.download_for_offline_rounded,
                    size: 18,
                  ),
                  label: const Text('已下载的内容可以直接播放'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildList(List<ServerProfile> servers, String? defaultId) {
    final theme = Theme.of(context);

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      itemCount: servers.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final server = servers[index];
        final isDefault = server.id == defaultId;

        return FutureBuilder<String?>(
          // 每张卡各自去问自己的站点名；解析结果按 baseUrl 缓存，
          // 所以来回滚动不会反复请求。
          future: _siteNameFuture(server.baseUrl),
          builder: (context, snapshot) => _buildCard(
            theme,
            server,
            isDefault: isDefault,
            siteName: snapshot.data,
          ),
        );
      },
    );
  }

  static String _fallbackName(ServerProfile server) =>
      server.name.isEmpty ? server.host : server.name;

  Widget _buildCard(
    ThemeData theme,
    ServerProfile server, {
    required bool isDefault,
    String? siteName,
  }) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => unawaited(_enter(server)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  server.useHttps ? Icons.lock_rounded : Icons.dns_rounded,
                  size: 21,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            // 主标题用**站点名**而不是地址：地址在下一行
                            // 已经展示了，把 IP 顶到主标题上等于让用户
                            // 去认一串数字。站点名取不到时才退回服务器名。
                            siteName ?? _fallbackName(server),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isDefault) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.18,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '默认',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      // 副标题：服务器备注（如果与站点名不同）+ 地址。
                      server.name.isNotEmpty && server.name != siteName
                          ? '${server.name} · ${server.displayUrl}'
                          : server.displayUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (server.username.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '账号 ${server.username}',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onPressed: () async {
                  final picked = await showAppMenuAt<String>(
                    context: context,
                    anchorContext: context,
                    items: [
                      const AppMenuItem(
                        value: 'enter',
                        label: '进入媒体库',
                        icon: Icons.video_library_outlined,
                      ),
                      const AppMenuItem(
                        value: 'edit',
                        label: '编辑',
                        icon: Icons.edit_outlined,
                      ),
                      if (!isDefault)
                        const AppMenuItem(
                          value: 'default',
                          label: '设为默认',
                          icon: Icons.star_outline_rounded,
                        ),
                      const AppMenuItem(
                        value: 'delete',
                        label: '删除',
                        icon: Icons.delete_outline_rounded,
                        destructive: true,
                      ),
                    ],
                  );
                  if (picked != null) await _onMenu(picked, server);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onMenu(String action, ServerProfile server) async {
    switch (action) {
      case 'enter':
        await _enter(server);
      case 'edit':
        await _edit(server: server);
      case 'default':
        await AppScope.of(context).servers.setDefault(server.id);
      case 'delete':
        await _confirmDelete(server);
    }
  }

  Future<void> _confirmDelete(ServerProfile server) async {
    final scope = AppScope.of(context);
    final confirmed = await showAppConfirm(
      context,
      title: '删除服务器',
      message:
          '将移除「${server.name.isEmpty ? server.host : server.name}」'
          '及其保存的登录凭据。\n\n已下载的本地缓存不会删除，仍可在下载中心查看和管理。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;

    // 顺序很重要：先清凭据再删配置。
    // 反过来的话，删配置会触发 listener 重建 API，而凭据清理是异步的，
    // 中途若用户立刻添加同地址服务器，可能读到上一台的残留密码。
    await scope.auth.forgetServer(server.id);
    await scope.servers.remove(server.id);
    if (!mounted) return;
    // 管理页里删掉最后一台服务器后，根页面会自动变回首次配置界面；
    // 这里把管理页 pop 掉，避免两层服务器列表叠在一起。
    if (widget.management && scope.servers.value.isEmpty) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _edit({ServerProfile? server}) async {
    final result = await showServerEditSheet(context, initial: server);
    if (result == null || !mounted) return;

    final scope = AppScope.of(context);
    final profile = result.profile;
    final password = result.password;
    String? loginError;
    var loggedIn = false;

    // 首次配置或编辑后直接填了账号密码：先登录成功再写入服务器列表，
    // 避免根页面在登录尚未完成时就把服务器页替换掉。
    if (password != null &&
        password.isNotEmpty &&
        profile.username.trim().isNotEmpty) {
      try {
        await scope.auth.login(
          account: profile.username.trim(),
          password: password,
          remember: result.rememberPassword,
          server: profile,
          // 登录成功后再由下面统一 upsert，保证根页面切换是最后一步。
          upsertServer: false,
        );
        loggedIn = true;
      } on Object catch (error) {
        loginError = error.toString();
      }
      if (!mounted) return;
    } else if (password != null && result.rememberPassword) {
      await scope.credentials.savePassword(profile.id, password);
    }

    // 登录成功/编辑已有服务器时先同步认证状态到目标服务器。
    // 必须在 upsert/markUsed 触发根页面重建之前完成。
    await scope.auth.switchServer(profile);
    if (!mounted) return;

    await scope.servers.upsert(profile);
    if (!mounted) {
      // 首次添加服务器时根页面会从首次配置页切换到主框架；
      // 此时登录与 upsert 都已完成，无需再执行后续导航。
      return;
    }

    if (loginError != null) {
      _toast('自动登录失败：$loginError');
    } else if (loggedIn) {
      _toast('已登录 ${profile.username}');
    }

    if (result.connectAfterSave) {
      await _enter(profile);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _enter(ServerProfile server) async {
    final scope = AppScope.of(context);
    // 先恢复该服务器自己的登录态，再切换活动服务器并进入主框架，
    // 避免首屏请求裸奔/带错 token。
    await scope.auth.switchServer(server);
    if (!mounted) return;
    await scope.servers.markUsed(server.id);
    if (!mounted) return;

    if (widget.management) {
      Navigator.of(context).maybePop();
    }
  }
}
