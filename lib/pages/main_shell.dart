import 'package:flutter/material.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart' as lg;

import '../app_scope.dart';
import '../data/server_store.dart';
import '../design/design_tokens.dart';
import '../utils/breakpoints.dart';
import 'downloads_page.dart';
import 'follows_page.dart';
import 'home_page.dart';
import 'profile_page.dart';

/// 进入服务器后的主框架。
///
/// ## 导航形态的判定
///
/// 采用 Material 3 window size class：
/// * compact（<600dp）：底部导航（玻璃风格为浮动胶囊栏）；
/// * medium 及以上（≥600dp）：侧边 rail；
/// * 840dp 以上内容区可进入双栏（设置、播放页等自行按 `useTwoPane` 判断）。
///
/// 断点只在 [windowSizeOf] / [shouldUseNavigationRail] 维护，不在页面里
/// 另写 720/840 等阈值。
///
/// **没有 extended 模式**：设计约定从不在侧栏里并排显示图标与文字，
/// 标签要么常显在图标下方（玻璃风格），要么只在选中项显示（MD3）。
///
/// ## 玻璃底栏的实现选型
///
/// 用 [`liquid_glass_renderer`](https://pub.dev/packages/liquid_glass_renderer)
/// （whynotmake.it 的 iOS 27 Liquid Glass 开源实现），**不自己手搓**：
///
/// * 参数来自 `LiquidGlassSettings.ios27Regular`——按 Apple 真机截图
///   拟合的 glint（1.2pt 边缘亮线）、0.75pt 暗色描边、内 bevel 阴影；
/// * Skia / 无 Flutter GPU 时自动回退 `FakeGlass`，保留全部光照但省掉
///   折射位移——本项目的发布设备走的就是这条路径；
/// * `shadows` 给一块悬浮的柔影，玻璃的「浮在内容上」由描边+阴影共同表达，
///   而不是靠半透明度硬撑（这正是之前「不明显」的根因）。
///
/// 「发现」不占导航位，从首页右上角进入——它属于「内容检索」而不是日常入口。
class MainShell extends StatefulWidget {
  const MainShell({super.key, this.serverId, this.initialIndex = 0});

  static const String routeName = '/main';

  final String? serverId;
  final int initialIndex;

  /// 请求把导航切到首页。
  ///
  /// 用静态回调而不是 InheritedWidget：调用方是**任意深度的二级页**，
  /// 它们和主框架之间隔着若干 route，找不到共同的祖先 context。
  static void Function()? _homeTabRequest;

  static void requestHomeTab() => _homeTabRequest?.call();

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _index = widget.initialIndex;
  ServerStore? _servers;

  static const List<_Destination> _destinations = [
    _Destination(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: '首页',
    ),
    _Destination(
      icon: Icons.bookmark_border_rounded,
      selectedIcon: Icons.bookmark_rounded,
      label: '追番',
    ),
    _Destination(
      icon: Icons.download_for_offline_outlined,
      selectedIcon: Icons.download_for_offline_rounded,
      label: '下载',
    ),
    _Destination(
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
      label: '我的',
    ),
  ];

  @override
  void initState() {
    super.initState();
    MainShell._homeTabRequest = _goHome;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final servers = AppScope.of(context).servers;
    if (_servers != servers) {
      _servers?.removeListener(_onServerChanged);
      _servers = servers;
      servers.addListener(_onServerChanged);
    }
  }

  void _onServerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _servers?.removeListener(_onServerChanged);
    if (MainShell._homeTabRequest == _goHome) {
      MainShell._homeTabRequest = null;
    }
    super.dispose();
  }

  void _goHome() {
    if (!mounted || _index == 0) return;
    setState(() => _index = 0);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppDesign.of(context);

    // 判定用的是**最短边**与**可用宽度**，不是「当前宽度」。
    // 手机横屏时当前宽度可能 900dp，但最短边只有 400dp——
    // 那种情况放侧栏会让内容只剩一条缝。
    // 与服务器页 / 设置页共用同一套导航形态判定，避免跨页翻转。
    final useRail = shouldUseNavigationRail(context);

    final body = KeyedSubtree(
      key: ValueKey(_servers?.startupServer?.id ?? 'none'),
      child: IndexedStack(
        index: _index,
        children: [
          HomePage(serverId: widget.serverId),
          const FollowsPage(embedded: true),
          const DownloadsPage(embedded: true),
          const ProfileOverviewPage(),
        ],
      ),
    );

    if (!useRail) {
      return _buildBottomNavigation(context, tokens, body);
    }
    return _buildRail(context, tokens, body);
  }

  // ---------------------------------------------------------------------------
  // 底栏 / 浮动栏
  // ---------------------------------------------------------------------------

  Widget _buildBottomNavigation(
    BuildContext context,
    AppDesignTokens tokens,
    Widget body,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // ---- 玻璃风格：liquid_glass_renderer 浮动胶囊栏 ----
    //
    // 高 64dp、左右与下方各 16dp、全圆角胶囊。`extendBody` 让内容铺到
    // 栏后面，玻璃才有东西可以透上来。
    if (tokens.isGlass) {
      final brightness = isDark ? Brightness.dark : Brightness.light;
      final bar = NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        backgroundColor: Colors.transparent,
        // 关掉框架的指示器胶囊：玻璃风格里选中态由图标填充切换 +
        // 选中色表达（设计约定的浮栏没有药丸底）。
        indicatorColor: Colors.transparent,
        // hover/按压遮罩显式给出：默认值会画一块 12% 的 `hoverColor`
        // 矩形（就是截图里「追番像被按住」的灰块）。
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return scheme.onSurface.withValues(alpha: 0.06);
          }
          if (states.contains(WidgetState.hovered)) {
            return scheme.onSurface.withValues(alpha: 0.04);
          }
          return Colors.transparent;
        }),
        elevation: 0,
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          for (final destination in _destinations)
            NavigationDestination(
              icon: _NavIcon(icon: destination.icon, selected: false),
              selectedIcon: _NavIcon(
                icon: destination.selectedIcon,
                selected: true,
              ),
              label: destination.label,
              tooltip: null,
            ),
        ],
      );

      return Scaffold(
        extendBody: true,
        body: body,
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SizedBox(
              height: 64,
              child: _RendererGlassBar(
                brightness: brightness,
                onSurface: scheme.onSurface,
                child: bar,
              ),
            ),
          ),
        ),
      );
    }

    // ---- MD3：标准 NavigationBar，贴边 ----
    final bar = NavigationBar(
      selectedIndex: _index,
      onDestinationSelected: (value) => setState(() => _index = value),
      // 配色全部走 `navigationBarTheme`，这里不重复。
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: [
        for (final destination in _destinations)
          NavigationDestination(
            icon: _NavIcon(icon: destination.icon, selected: false),
            selectedIcon: _NavIcon(
              icon: destination.selectedIcon,
              selected: true,
            ),
            label: destination.label,
            tooltip: null,
          ),
      ],
    );

    return Scaffold(body: body, bottomNavigationBar: bar);
  }

  // ---------------------------------------------------------------------------
  // 侧栏
  // ---------------------------------------------------------------------------

  Widget _buildRail(BuildContext context, AppDesignTokens tokens, Widget body) {
    if (!tokens.isGlass) {
      // ---- MD3：标准 NavigationRail，贴边、与内容同 surface ----
      //
      // 按规范：宽度 96dp（M3 Expressive 把 80 改成 96）、贴左边、
      // 未选中只显图标、选中项带 56×32 药丸指示器；容器与内容同色，
      // 不画分隔线也不投影。
      //
      // **没有 leading**：以前这里挂了一个 `play_circle_outline` 装饰图标，
      // 它长得像按钮却点不动（MD3 的 leading 是给 FAB / 品牌图标预留的位置，
      // 而我们没有任何动作要放上去）。用户第一眼就会去点它，点了没反应
      // 就以为「导航坏了」——一个不可交互的图标在这里是纯负担。
      final rail = NavigationRail(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        minWidth: 96,
        labelType: NavigationRailLabelType.selected,
        // 顶部只留安全区：rail 自己会把内容往下排。
        groupAlignment: -0.6,
        destinations: [
          for (final destination in _destinations)
            NavigationRailDestination(
              icon: _NavIcon(icon: destination.icon, selected: false),
              selectedIcon: _NavIcon(
                icon: destination.selectedIcon,
                selected: true,
              ),
              label: Text(destination.label),
              // 项目之间 4dp（Expressive 把 0dp 改成 4dp）。
              padding: const EdgeInsets.symmetric(vertical: 2),
            ),
        ],
      );
      return Scaffold(
        body: Row(
          children: [
            rail,
            Expanded(child: body),
          ],
        ),
      );
    }

    // ---- 玻璃风格：rail 是一条**贴边通栏**的玻璃侧板 ----
    //
    // ## 为什么不再做成「悬浮圆角小卡片」
    //
    // 之前是 `Padding(8, top+8, 0, 8)` + 圆角卡片，结果在竖切面上出现了
    // 一道很怪的交界：卡片右上/右下是圆角，而内容区是直角且紧贴卡片右
    // 边缘 —— 圆角缺口露出的正是同色的页面背景，于是一条弧线 + 一条竖直
    // 边缘就看起来像「接缝」。
    //
    // 规范与设计约定都不是这么做的：
    // * MD3 的 navigation rail 是**贴边通栏**容器（默认 80dp，Expressive
    //   96dp），container color = surface，elevation 0（Expressive 3dp），
    //   **没有外层圆角、没有外边距**；它和内容靠「颜色/层次」区分，
    //   而不是靠一张浮起来的卡片。
    // * 设计约定（参考设计）把玻璃直接铺在 `width(96).fillMaxHeight()`
    //   的整列上，`NavigationRail(containerColor = Transparent)`，「玻璃
    //   侧板 + 内容列」就是并排的两块，没有任何悬空边角。
    //
    // 所以这里改成：玻璃铺满整列高度（顶到底），右边缘与内容直接相接，
    // 不加圆角、不投影；安全区由**面板内部**的 SafeArea 消费，玻璃本身
    // 仍然铺到状态栏后面（这才是 iOS 26 / MD3 Expressive 的观感）。
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 96,
            child: _RendererGlassBar(
              brightness: Theme.of(context).brightness,
              onSurface: Theme.of(context).colorScheme.onSurface,
              flush: true,
              child: _GlassRailItems(
                destinations: _destinations,
                index: _index,
                onSelected: (value) => setState(() => _index = value),
              ),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// 玻璃侧栏里的导航项（自绘，替代 `NavigationRail`）。
///
/// 为什么要自己排：`NavigationRail` 会把图标从顶部一路排下来，而 MD3
/// Expressive / 设计约定都是**整组垂直居中**（设计约定用
/// `Arrangement.spacedBy(8, Alignment.CenterVertically)`）。同时我们要
/// 精确控制指标：
/// * 选中指示器 56×32、50% 圆角、`primary` 12% 填充；
/// * 图标 24dp，选中 `primary`、未选中 `onSurfaceVariant`；
/// * 标签常显（labelSmall），与指示器间距 4dp；
/// * 项目最小高度 64dp、项目间距 4dp（Expressive 把 0dp 改成 4dp）。
class _GlassRailItems extends StatelessWidget {
  const _GlassRailItems({
    required this.destinations,
    required this.index,
    required this.onSelected,
  });

  final List<_Destination> destinations;
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      left: false,
      right: false,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < destinations.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              _GlassRailItem(
                destination: destinations[i],
                selected: i == index,
                onTap: () => onSelected(i),
                scheme: scheme,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GlassRailItem extends StatelessWidget {
  const _GlassRailItem({
    required this.destination,
    required this.selected,
    required this.onTap,
    required this.scheme,
  });

  final _Destination destination;
  final bool selected;
  final VoidCallback onTap;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    // 指示器宽度 56 是 MD3 定值；侧栏 96 宽时两侧各留 20dp。
    return InkResponse(
      onTap: onTap,
      radius: 40,
      child: SizedBox(
        width: 96,
        height: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: 56,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primary.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: IconTheme(
                data: IconThemeData(
                  size: 24,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                child: _NavIcon(
                  icon: selected ? destination.selectedIcon : destination.icon,
                  selected: selected,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Destination {
  const _Destination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// liquid_glass_renderer 承载的玻璃 chrome 容器。
///
/// * Impeller + Flutter GPU：完整折射管线（本项目 Android 构建默认开
///   Impeller，GPU 管线在 manifest 未启用时走 FakeGlass 回退）；
/// * Skia / 无 GPU：`fake: true` 强制 FakeGlass——同一套 iOS 27 拟合
///   的 glint / 暗色描边 / 内 bevel 阴影，只是没有边缘折射。
///
/// `tintAmount` 用 0.5：Apple 的 Liquid Glass 滑杆中间档，frost≈6.9pt，
/// 比默认档（4.5pt）更明显，导航压在滚动内容上时可读性优先。
class _RendererGlassBar extends StatelessWidget {
  const _RendererGlassBar({
    required this.brightness,
    required this.onSurface,
    required this.child,
    this.flush = false,
  });

  final Brightness brightness;
  final Color onSurface;
  final Widget child;

  /// 贴边通栏（侧栏）：直角 + 不投影；否则是全圆角胶囊（底栏）。
  ///
  /// 投影是「浮在内容之上」的语义。侧栏与内容是**并排的两块**，给它加
  /// 阴影就会在右边缘压出一条暗线，看起来像「卡片盖在页面上」，正是
  /// 用户截图里那道怪缝的来源之一。MD3 侧栏 elevation 也只有 0（Expressive
  /// 为 3dp 但仅在它需要浮起时），贴边时不需要。
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final isDark = brightness == Brightness.dark;
    final settings = lg.LiquidGlassSettings.ios27Regular(
      brightness: brightness,
      // 中间档 tint：比 Clear 档更实，压在海报/白底上都可读。
      tintAmount: 0.5,
      // FakeGlass 上 frost 直接按给定值渲染；iOS 27 regular@0.5 = 6.9pt。
      frost: 6.9,
    );

    return lg.LiquidGlass.auto(
      settings: settings,
      // 显式走 FakeGlass 路径：本项目目标设备（MuMu/中端手机）不保证
      // Flutter GPU 可用；FakeGlass 在两条管线上的外观完全一致，
      // 且比「试探 GPU 失败再回退」少一帧闪烁。
      fake: true,
      shape: flush
          ? const lg.LiquidRoundedSuperellipse(borderRadius: 0)
          : const lg.LiquidRoundedSuperellipse(borderRadius: 999),
      shadows: flush
          ? const []
          : [
              BoxShadow(
                color: (isDark ? Colors.black : const Color(0x3A3B3F55))
                    .withValues(alpha: isDark ? 0.36 : 0.20),
                offset: const Offset(0, 8),
                blurRadius: 24,
              ),
            ],
      appearance: lg.LiquidGlassAppearance.ios27Regular(
        brightness: brightness,
        // 极轻的表面 tint：让玻璃在纯白背景上也有一层「厚度」，
        // 而不是一条几乎隐形的轮廓。
        tint: (isDark ? Colors.white : Colors.black).withValues(
          alpha: isDark ? 0.10 : 0.05,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(flush ? 0 : 64),
        child: child,
      ),
    );
  }
}

/// 导航图标：选中时轻轻放大一点。
///
/// M3 的 `NavigationBar` / `NavigationRail` 已经给了两样东西——选中项的
/// 药丸指示器，以及 `icon` → `selectedIcon` 的描边/填充切换。缺的是
/// **切换瞬间的反馈**：图标直接换成另一张，眼睛很难确认「我点中了没有」。
///
/// 这里补一层 200ms 的 `easeOutBack` 缩放（1.0 → 1.14，会略微冲过头再回落）。
/// 幅度刻意压得很小：导航是常驻控件，动得太欢会烦人。
class _NavIcon extends StatelessWidget {
  const _NavIcon({required this.icon, required this.selected});

  final IconData icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 1, end: selected ? 1.14 : 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: Icon(icon, size: 24),
    );
  }
}

/// 一个把「宽屏内容居中」包在页面根部的轻量壳。
class WidePageBody extends StatelessWidget {
  const WidePageBody({super.key, required this.child, this.maxWidth});

  final Widget child;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    return ContentWidthLimiter(maxWidth: maxWidth, child: child);
  }
}
