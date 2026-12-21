import 'dart:io';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/components/window/floating_player_bar.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_top_bar.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/atmosphere_backdrop.dart';
import 'package:slime_works/components/window/window_backdrop.dart';

/// 把状态分支壳提供给全局底部导航；页面内容本身不依赖它。
class NavigationShellScope extends InheritedWidget {
  const NavigationShellScope({
    super.key,
    required this.shell,
    required super.child,
  });

  final StatefulNavigationShell shell;

  static StatefulNavigationShell? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NavigationShellScope>()?.shell;

  @override
  bool updateShouldNotify(NavigationShellScope oldWidget) =>
      shell != oldWidget.shell;
}

/// 底部四个主 tab 的唯一跳转入口。
///
/// 设置/关于可能从侧栏以二级页身份进入；从底部 tab 再进入时显式使用 tab
/// 来源，避免恢复旧路由的 extra 后底栏和返回键状态错误。其他主分区恢复
/// 上次导航栈，保留模块内页面状态。
void navigateMobileTab(BuildContext context, int index, {GoRouter? router}) {
  final destination = kMobileNavDestinations[index].location;
  if (destination == '/settings' || destination == '/about') {
    (router ?? GoRouter.of(context)).go(
      destination,
      extra: kMobileTabNavigationExtra,
    );
    return;
  }

  final shell = NavigationShellScope.maybeOf(context);
  final branchIndex = shell?.route.branches.indexWhere(
    (branch) => branch.routes.any(
      (route) => route is GoRoute && route.path == destination,
    ),
  );
  if (shell != null && branchIndex != null && branchIndex >= 0) {
    shell.goBranch(branchIndex);
    return;
  }
  (router ?? GoRouter.of(context)).go(
    destination,
    extra: kMobileTabNavigationExtra,
  );
}

class DesktopLayout extends StatefulWidget {
  final Widget child;

  const DesktopLayout({super.key, required this.child});

  /// 测试里临时置 true：CI 的 `test` job 跑在 ubuntu，而桌面外壳只在 macOS /
  /// Windows 上构建，窗口操作区契约在 Linux 上就永远没人验。壳内没有平台专属调用
  /// （macOS 灯位、Windows 磨砂这些分支在别的平台上只是不画），强制走这条分支是安全的。
  static bool? debugForceDesktopShellForTest;

  static List<SidebarGroup> getDefaultSidebarGroups({bool remoteMode = false}) {
    return buildSidebarGroupsFromRoutes(remoteMode: remoteMode);
  }

  @override
  State<DesktopLayout> createState() => _DesktopLayoutState();
}

class _DesktopLayoutState extends State<DesktopLayout> {
  late final Widget _sidebar = RepaintBoundary(
    // 桌面与移动外壳共用同一个实例和同一份远程过滤规则。
    child: _buildRemoteFilteredSidebar(),
  );

  @override
  Widget build(BuildContext context) {
    final shellSupported = Platform.isMacOS || Platform.isWindows;
    if (!shellSupported &&
        DesktopLayout.debugForceDesktopShellForTest != true) {
      return MobileLayout(sidebar: _sidebar, child: widget.child);
    }

    return Obx(() {
      final provider = getIt<DesktopScreenProvider>();
      final isMobile = provider.isMobile.value;

      if (isMobile) {
        return MobileLayout(sidebar: _sidebar, child: widget.child);
      }

      return _DesktopShell(sidebar: _sidebar, child: widget.child);
    });
  }
}

class _DesktopShell extends StatelessWidget {
  final Widget sidebar;
  final Widget child;

  const _DesktopShell({required this.sidebar, required this.child});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final provider = getIt<DesktopScreenProvider>();
      final isImmersive = provider.desktopImmersiveMode.value;
      final contentAlpha = WindowGlass.contentAlphaFor(
        hasGlobalBackground: provider.globalBackgroundPath.value.isNotEmpty,
      );
      final m = AppTheme.metrics;
      // 沉浸模式只把侧栏/顶栏折叠掉，**绝不更换 content 的父级链路**：
      // 页面由路由构建，换个父节点（Row → _ContentSurface）会让整页 State 重建——
      // 滚动位置回到顶部、列表重新 initAsync、封面全部重新解析。预览进出都会
      // 切换沉浸态，所以必须在同一棵树上切换可见性。
      return Row(
        children: [
          Offstage(offstage: isImmersive, child: sidebar),
          Expanded(
            // 侧栏把手压在内容区左缘上：侧栏内部有滚动条，Row 里内容区又后画
            child: Stack(
              children: [
                // 内容区必须 Positioned.fill：Stack 给非定位子件的是松约束，
                // 宽度就会按内容自己收缩，不再是铺满这一格
                Positioned.fill(
                  child: _ContentSurface(
                    alpha: contentAlpha,
                    child: Column(
                      children: [
                        Offstage(
                          offstage: isImmersive,
                          child: const DesktopTopBar(),
                        ),
                        Expanded(child: child),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Offstage(
                    offstage: isImmersive,
                    child: const SidebarResizeStrip(),
                  ),
                ),
                // 宽屏桌面外壳没有底部导航，悬浮条贴内容区底部居中浮起；
                // 与移动端共用同一个宿主与播放控制器，沉浸/全屏路由同步隐藏。
                if (!isImmersive)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(
                      top: false,
                      child: FloatingPlayerBarHost(
                        allowLocation: (location, _) =>
                            !shellFullscreenRouteForLocation(location),
                        maxWidth: scaleW(560),
                        margin: EdgeInsets.fromLTRB(
                          m.kSpace16,
                          0,
                          m.kSpace16,
                          m.kSpace16,
                        ),
                      ),
                    ),
                  ),
                // 沉浸模式把整条顶栏收走了，而 Windows 的三颗自绘灯只挂在顶栏末尾，
                // 结果就是音乐 / 看图 / 阅读这些沉浸页在 Windows 上没法最小化、最大化、
                // 关闭。macOS 用的是常驻的原生灯，不受影响。
                if (isImmersive && WindowsWindowButtons.shouldShow)
                  const Positioned(
                    right: 0,
                    top: 0,
                    child: WindowsWindowButtons(),
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }
}

/// 内容区底色。
///
/// macOS 上根 Material 已经改成透明以便透出原生振动层，所以内容区必须自己铺
/// 一层底色——页面基类 BasePage 的 Scaffold 也是 transparent，完全不铺的话文字
/// 会直接压在桌面上。
///
/// v2 起这一层不再是纯色 `canvas`，而是**全站唯一的氛围层出处**（柔彩对角底 +
/// 四团色团）。`alpha < 255`（内容区要透出桌面）时整层一起降不透明度，
/// 不是只把基色调透——那样色团会盖过基色、层次倒挂。
class _ContentSurface extends StatelessWidget {
  const _ContentSurface({
    required this.child,
    this.alpha = 255,
    this.layered = true,
  });

  final Widget child;
  final int alpha;

  /// false = 移动端/窄窗：只留单层对角渐变
  final bool layered;

  @override
  Widget build(BuildContext context) {
    return AtmosphereBackdrop(
      layered: layered,
      opacity: alpha / 255,
      child: child,
    );
  }
}

Widget _buildRemoteFilteredSidebar() {
  return Obx(() {
    final remoteMode = getIt<NodeSettingsService>().isRemoteMode;
    final data = getIt<DesktopScreenProvider>().screenChrome.value.data;
    final controller = Get.isRegistered<SidebarController>()
        ? Get.find<SidebarController>()
        : Get.put(SidebarController());
    if (controller.businessMenuAvailable.value != data.hasBusinessSidebar) {
      // build 期间不直接写 Rx，等本帧结束再同步，避免触发 Obx 重入。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!Get.isRegistered<SidebarController>()) return;
        controller.syncBusinessMenuAvailability(
          getIt<DesktopScreenProvider>().screenChrome.value.data.hasBusinessSidebar,
        );
      });
    }
    return CollapsibleSidebar(
      groups: DesktopLayout.getDefaultSidebarGroups(remoteMode: remoteMode),
      businessMenu: data.businessSidebar,
      businessMenuTitle: data.businessSidebarTitle ?? '菜单',
      businessMenuIcon: data.businessSidebarIcon ?? StrokeIcons.queueMusic,
    );
  });
}

class MobileLayout extends StatelessWidget {
  final Widget child;

  /// 由 [DesktopLayout] 传入的共享侧栏；测试单独使用时仍按同一规则构建。
  final Widget? sidebar;

  const MobileLayout({super.key, required this.child, this.sidebar});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final provider = getIt<DesktopScreenProvider>();
      final sidebarExpandScale = provider.sidebarExpandScale.value;
      final globalBackgroundPath = provider.globalBackgroundPath.value;
      final contentAlpha = WindowGlass.contentAlphaFor(
        hasGlobalBackground: globalBackgroundPath.isNotEmpty,
      );

      // 窄窗/移动端同样挂载全局背景图；存在背景图时内容区与侧栏一起降不透明度，
      // 没有背景图时保持整窗实底，避免正文直接压在桌面背景上。
      return Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: AppMotion.base,
              reverseDuration: AppMotion.fast,
              child: globalBackgroundPath.isEmpty
                  ? const SizedBox.shrink()
                  : GlobalBlurBackground(
                      key: ValueKey<String>(globalBackgroundPath),
                      coverPath: globalBackgroundPath,
                    ),
            ),
          ),
          Positioned.fill(
            child: _ContentSurface(
              alpha: contentAlpha,
              // 窄窗/移动端：颜色语言保留、四团色团裁掉（§8）
              layered: false,
              child: Stack(
                children: [
                  // 路由 Navigator 与全局导航同属一个 Shell：切页时只让正文中的
                  // 路由页面参与转场，底部栏的位置、State 和原生视图都保持不变。
                  // extendBody 让正文铺到导航背后，同时 Scaffold 会把导航高度写入
                  // MediaQuery.padding.bottom；可滚动页面据此自动留出最后一项的空间。
                  Positioned.fill(
                    child: Scaffold(
                      backgroundColor: Colors.transparent,
                      extendBody: true,
                      body: Stack(
                        children: [
                          Positioned.fill(
                            child: AnimatedScale(
                              scale: sidebarExpandScale,
                              duration:
                                  sidebarExpandScale == 1.0 ||
                                      sidebarExpandScale == 0.9
                                  ? AppMotion.base
                                  : Duration.zero,
                              curve: AppMotion.decelerate,
                              child: MobileShellScope(child: child),
                            ),
                          ),
                          // 悬浮播放条浮在全局底栏上方：Scaffold 在 extendBody 下把
                          // 底栏（含安全区）实测高度写入 body 的 MediaQuery.padding，
                          // 这里据此让出 nav 高度；底栏隐藏时 allowLocation 同步收起。
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Builder(
                              builder: (context) {
                                final navInset =
                                    MediaQuery.paddingOf(context).bottom;
                                final m = AppTheme.metrics;
                                return Padding(
                                  padding: EdgeInsets.only(bottom: navInset),
                                  child: SafeArea(
                                    top: false,
                                    bottom: false,
                                    child: FloatingPlayerBarHost(
                                      allowLocation: (location, extra) =>
                                          mobileBottomNavVisibleForLocation(
                                            location,
                                            extra: extra,
                                          ),
                                      margin: EdgeInsets.fromLTRB(
                                        m.kSpace16,
                                        0,
                                        m.kSpace16,
                                        m.kSpace8,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      bottomNavigationBar: const _MobileGlobalNavigation(),
                    ),
                  ),
                  // 侧边栏浮在正文与全局导航之上。
                  // 路由页自己的 Scaffold 只为页面区提供 Material；浮在 Navigator
                  // 之外的侧栏必须自带 Material，否则 InkWell 首帧会直接抛异常。
                  Positioned.fill(
                    child: Material(
                      type: MaterialType.transparency,
                      // 与桌面外壳共用同一份按远程节点过滤的分组：移动端不能因为
                      // 侧栏浮在 Stack 里就重新使用未过滤的本机入口。
                      child: sidebar ?? _buildRemoteFilteredSidebar(),
                    ),
                  ),
                  // Windows 移动端全出血后窗口非客户区不再保留透明缩放边，
                  // 用同宽命中带补回边缘拖拽缩放。
                  if (Platform.isWindows)
                    const Positioned.fill(child: _WindowsFullBleedResizeEdges()),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// Shell 级全局底部导航。
///
/// 监听同一份 GoRouter 状态来更新选中项，但不随某个路由页面创建/销毁。
/// 全屏阅读页按既有规则隐藏；页面自己的底部控制条仍由各页 Scaffold 承载。
class _MobileGlobalNavigation extends StatefulWidget {
  const _MobileGlobalNavigation();

  @override
  State<_MobileGlobalNavigation> createState() =>
      _MobileGlobalNavigationState();
}

class _MobileGlobalNavigationState extends State<_MobileGlobalNavigation> {
  GoRouter? _router;

  @override
  void initState() {
    super.initState();
    MobileNavRouteSignal.shared.addListener(_handleRouteChanged);
    MobileContextualNavRegistry.shared.addListener(_handleRouteChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (identical(router, _router)) return;
    _router?.routerDelegate.removeListener(_handleRouteChanged);
    _router = router;
    _router?.routerDelegate.addListener(_handleRouteChanged);
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_handleRouteChanged);
    MobileNavRouteSignal.shared.removeListener(_handleRouteChanged);
    MobileContextualNavRegistry.shared.removeListener(_handleRouteChanged);
    super.dispose();
  }

  void _handleRouteChanged() {
    if (mounted) setState(() {});
  }

  /// 取当前匹配栈对应的嵌套 Navigator（StatefulShellRoute 分支或 ShellRoute）。
  NavigatorState? _activeShellNavigator(RouteMatchList? configuration) {
    if (configuration == null || configuration.isEmpty) return null;
    RouteMatchBase current = configuration.matches.last;
    GlobalKey<NavigatorState>? navigatorKey;
    while (current is ShellRouteMatch) {
      navigatorKey = current.navigatorKey;
      if (current.matches.isEmpty) break;
      current = current.matches.last;
    }
    return navigatorKey?.currentState;
  }

  @override
  Widget build(BuildContext context) {
    final configuration = _router?.routerDelegate.currentConfiguration;
    final location = mobileNavLocationForConfiguration(configuration);
    final rootNavigator = _router?.routerDelegate.navigatorKey.currentState;
    final shellNavigator = _activeShellNavigator(configuration);
    final hasOverlayRoute =
        MobileNavRouteSignal.shared.hasOverlayRouteIn(rootNavigator) ||
        MobileNavRouteSignal.shared.hasOverlayRouteIn(shellNavigator);
    final isRootLocation = isMobileNavRootLocation(location);
    final showMainNav =
        _router != null &&
        !hasOverlayRoute &&
        mobileBottomNavVisibleForLocation(
          location,
          extra: configuration?.extra,
        );
    // 当前页面自身经 router.push 进入时也会被记为 overlay route；contextual nav
    // 由当前页按自己的 matchedLocation 声明，不能再被自身 overlay 状态挡掉。
    final contextualConfig =
        _router != null &&
            !isRootLocation &&
            !shellFullscreenRouteForLocation(location)
        ? MobileContextualNavRegistry.shared.configForLocation(location)
        : null;
    final visible = showMainNav || contextualConfig != null;
    final Widget? bar;
    if (showMainNav) {
      bar = ValueListenableBuilder<bool>(
        valueListenable: NativeGlass.enabled,
        builder: (context, _, _) => MobileBottomNav(
          location: location,
          onTap: (index) =>
              navigateMobileTab(context, index, router: _router),
        ),
      );
    } else if (contextualConfig != null) {
      bar = ValueListenableBuilder<bool>(
        valueListenable: NativeGlass.enabled,
        builder: (context, _, _) =>
            MobileContextualNavBar(config: contextualConfig),
      );
    } else {
      bar = null;
    }
    final reduceMotion = MediaQuery.maybeReduceMotionOf(context) ?? false;
    if (reduceMotion) {
      // 减少动态效果时直接切换终态，不做过渡动画。
      return visible
          ? KeyedSubtree(
              key: const ValueKey('mobile-bottom-nav'),
              child: bar!,
            )
          : const SizedBox(key: ValueKey('mobile-bottom-nav-hidden'));
    }
    final child = visible
        ? KeyedSubtree(
            key: ValueKey<String>(
              showMainNav
                  ? 'mobile-bottom-nav'
                  : 'mobile-contextual-nav:$location',
            ),
            child: bar!,
          )
        : const SizedBox(key: ValueKey('mobile-bottom-nav-hidden'));
    return AnimatedSwitcher(
      duration: AppMotion.base,
      reverseDuration: AppMotion.fast,
      switchInCurve: AppMotion.decelerate,
      switchOutCurve: AppMotion.accelerate,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          ...previousChildren,
          ?currentChild,
        ],
      ),
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: child,
    );
  }
}

/// Windows 窄屏全出血时的窗口边缘缩放命中带。
///
/// 只在 Windows 构建；视觉上完全透明，不改变布局内缩，拖拽走
/// `windowManager.startResizing` 直接进入系统缩放循环。
class _WindowsFullBleedResizeEdges extends StatelessWidget {
  const _WindowsFullBleedResizeEdges();

  @override
  Widget build(BuildContext context) {
    final double grip = AppTheme.metrics.kSpace8;
    Widget handle(
      ResizeEdge edge,
      MouseCursor cursor, {
      double? left,
      double? top,
      double? right,
      double? bottom,
      double? width,
      double? height,
    }) {
      return Positioned(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        width: width,
        height: height,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startResizing(edge),
            child: const SizedBox.expand(),
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        handle(
          ResizeEdge.left,
          SystemMouseCursors.resizeLeftRight,
          left: 0,
          top: 0,
          bottom: 0,
          width: grip,
        ),
        handle(
          ResizeEdge.right,
          SystemMouseCursors.resizeLeftRight,
          right: 0,
          top: 0,
          bottom: 0,
          width: grip,
        ),
        handle(
          ResizeEdge.top,
          SystemMouseCursors.resizeUpDown,
          left: 0,
          right: 0,
          top: 0,
          height: grip,
        ),
        handle(
          ResizeEdge.bottom,
          SystemMouseCursors.resizeUpDown,
          left: 0,
          right: 0,
          bottom: 0,
          height: grip,
        ),
        handle(
          ResizeEdge.topLeft,
          SystemMouseCursors.resizeUpLeftDownRight,
          left: 0,
          top: 0,
          width: grip,
          height: grip,
        ),
        handle(
          ResizeEdge.topRight,
          SystemMouseCursors.resizeUpRightDownLeft,
          right: 0,
          top: 0,
          width: grip,
          height: grip,
        ),
        handle(
          ResizeEdge.bottomLeft,
          SystemMouseCursors.resizeUpRightDownLeft,
          left: 0,
          bottom: 0,
          width: grip,
          height: grip,
        ),
        handle(
          ResizeEdge.bottomRight,
          SystemMouseCursors.resizeUpLeftDownRight,
          right: 0,
          bottom: 0,
          width: grip,
          height: grip,
        ),
      ],
    );
  }
}
