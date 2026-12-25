import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/scheduler.dart'
    show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:go_router/go_router.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';

/// 移动端四个主落点。
///
/// 本期是占位信息架构：先把外壳与选中映射跑通，具体 tab 等真机看效果后再定。
/// 路径直接用字面量而不是路由对象，避免外壳为了几个占位 tab 反向依赖路由表。
const List<MobileNavDestination> kMobileNavDestinations =
    <MobileNavDestination>[
      (
        label: '概览',
        icon: StrokeIcons.assetMenuDistributed,
        sfSymbol: 'square.grid.2x2',
        location: '/dashboard',
      ),
      (
        label: '书库',
        icon: StrokeIcons.assetMenuCollectLibrary,
        sfSymbol: 'books.vertical',
        location: '/collection/library',
      ),
      (
        label: '媒体',
        icon: StrokeIcons.assetMenuCollectPictures,
        sfSymbol: 'photo.on.rectangle.angled',
        location: '/collection/picture',
      ),
      (
        label: '设置',
        icon: StrokeIcons.assetMenuSetting,
        sfSymbol: 'gearshape',
        location: '/settings',
      ),
    ];

typedef MobileNavDestination = ({
  String label,
  StrokeIcon icon,
  String sfSymbol,
  String location,
});

/// 底部主导航切换的一次性路由标记。
///
/// 只用于本次 `go` 的 [GoRouterState.extra]：统一页面工厂据此关闭整页转场，
/// 从侧栏、面包屑或详情页进入同一路由仍保留正常动画。
const String kMobileTabNavigationExtra = 'mobile-tab-navigation';

/// 从桌面/移动侧栏打开页面的来源标记。
///
/// 设置/关于同时是底部主 tab，但从侧栏进入时按带返回的二级页处理。
/// 该标记会随状态分支保存，因此只用于这两个页面，不能据此隐藏其他主 tab。
const String kSidebarNavigationExtra = 'sidebar-navigation';

/// 书籍阅读器路由前缀；直接 push 的页面也复用这个名字。
const String kNovelReaderRoutePath = '/novel-reader';

/// 漫画阅读器路由前缀。
const String kMangaReaderRoutePath = '/manga/read';

/// 全屏阅读器路由：全局底栏与右下角任务坞都要同步隐藏。
///
/// 只登记阅读器；音乐播放页、文档页等仍保留各自的页面级状态条与任务坞。
const List<String> kReaderImmersiveRoutePrefixes = <String>[
  kNovelReaderRoutePath,
  kMangaReaderRoutePath,
];

/// 不显示全局底部导航的全屏阅读 / 播放页。
///
/// 这些页面自己处理安全区与手势，全局 tab 条会抢走屏幕下缘并破坏沉浸感；
/// 新增同类页面时只改这一处登记。
const List<String> kMobileNavHiddenPrefixes = <String>[
  ...kReaderImmersiveRoutePrefixes,
  '/music',
  '/markdown/document',
];

bool _matchesRoutePrefix(List<String> prefixes, String location) {
  return prefixes.any(
    (base) => location == base || location.startsWith('$base/'),
  );
}

/// 全屏 / 沉浸路由：全局底栏与悬浮播放条都要同步隐藏。
bool shellFullscreenRouteForLocation(String location) {
  return _matchesRoutePrefix(kMobileNavHiddenPrefixes, location);
}

/// 书库路由前缀：书库专属 AI 解析任务只在书库页面进入任务坞。
const List<String> kLibraryRoutePrefixes = <String>[
  '/collection/library',
  '/novel-library',
];

/// 任务坞沉浸隐藏路由：仅阅读器与全屏媒体查看器；其余页面均正常显示任务坞。
const List<String> kTaskDockHiddenRoutePrefixes = <String>[
  ...kReaderImmersiveRoutePrefixes,
  '/media-viewer',
  '/manga-image-viewer',
];

/// 当前路径是否属于书库页面。
bool isLibraryRouteForTaskDock(String location) {
  return _matchesRoutePrefix(kLibraryRoutePrefixes, location);
}

/// 任务坞是否允许在 [location] 显示：除沉浸阅读/查看页外均显示。
bool taskDockVisibleForLocation(String location) {
  if (location.isEmpty) return false;
  return !_matchesRoutePrefix(kTaskDockHiddenRoutePrefixes, location);
}

/// 当前路径是否为四个底部主导航之一的根页（精确匹配，不含二级路径）。
bool isMobileNavRootLocation(String location) {
  final normalized = location.replaceAll(RegExp(r'/+$'), '');
  return kMobileNavDestinations.any((d) => d.location == normalized);
}

bool mobileBottomNavVisibleForLocation(String location, {Object? extra}) {
  if (shellFullscreenRouteForLocation(location)) return false;
  // 只在四个主落点的根页显示；详情、模块子页与侧栏页面统一隐藏。
  if (!isMobileNavRootLocation(location)) return false;
  // 设置页从侧栏进入时按带返回的二级页处理，不显示主导航。
  if (extra == kSidebarNavigationExtra &&
      underMobileRootLocation(location, '/settings')) {
    return false;
  }
  return true;
}

/// 从 GoRouter 匹配栈解析当前实际页面路径。
///
/// `GoRouter.push` 进入嵌套 Navigator 的详情时配置的 uri 仍停留在来源页，
/// 必须读取栈顶叶子匹配的 `matchedLocation` 才能识别二级页。
String mobileNavLocationForConfiguration(RouteMatchList? configuration) {
  if (configuration == null || configuration.isEmpty) return '';
  return configuration.last.matchedLocation;
}

/// 在构建/布局阶段触发时延后到帧尾通知，避免 build 期间 setState。
class _SafeNotify {
  bool _pending = false;

  void call(VoidCallback notify) {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_pending) return;
      _pending = true;
      binding.addPostFrameCallback((_) {
        _pending = false;
        notify();
      });
      return;
    }
    notify();
  }
}

/// 记录覆盖在根页之上的普通路由，供底栏判断嵌套/根 Navigator 是否压着详情。
class MobileNavRouteSignal extends ChangeNotifier {
  MobileNavRouteSignal._();

  /// 应用内共享的唯一路由信号。
  static final MobileNavRouteSignal shared = MobileNavRouteSignal._();

  final Set<Route<dynamic>> _overlayRoutes = <Route<dynamic>>{};
  final _SafeNotify _safeNotify = _SafeNotify();

  bool _isOverlay(Route<dynamic> route) =>
      route is! PopupRoute && !route.isFirst;

  /// 构建/布局阶段触发的 Navigator 回调延后到帧尾，避免 build 期间 setState。
  void _scheduleNotify() => _safeNotify(notifyListeners);

  void _recordPush(Route<dynamic> route) {
    if (_isOverlay(route) && _overlayRoutes.add(route)) _scheduleNotify();
  }

  void _recordRemove(Route<dynamic> route) {
    if (_overlayRoutes.remove(route)) _scheduleNotify();
  }

  void _recordReplace(Route<dynamic>? oldRoute, Route<dynamic>? newRoute) {
    final removed = oldRoute != null && _overlayRoutes.remove(oldRoute);
    final added =
        newRoute != null && _isOverlay(newRoute) && _overlayRoutes.add(newRoute);
    if (removed || added) _scheduleNotify();
  }

  void _notifyTopChanged() => _scheduleNotify();

  /// [navigator] 上是否存在覆盖根页的普通路由。
  bool hasOverlayRouteIn(NavigatorState? navigator) {
    _overlayRoutes.removeWhere((route) {
      final routeNavigator = route.navigator;
      return !route.isActive ||
          routeNavigator is! NavigatorState ||
          !routeNavigator.mounted;
    });
    if (navigator == null || !navigator.mounted) return false;
    return _overlayRoutes.any(
      (route) => identical(route.navigator, navigator),
    );
  }
}

/// 把任意 Navigator 的进出栈变化转发到 [MobileNavRouteSignal]。
class MobileNavRouteObserver extends NavigatorObserver {
  MobileNavRouteObserver() : _signal = MobileNavRouteSignal.shared;

  final MobileNavRouteSignal _signal;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _signal._recordPush(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _signal._recordRemove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _signal._recordRemove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _signal._recordReplace(oldRoute, newRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    super.didChangeTop(topRoute, previousTopRoute);
    // 页面替换未走 push/pop 时也要重算一次可见性。
    if (!identical(topRoute, previousTopRoute)) {
      _signal._notifyTopChanged();
    }
  }
}

/// 标记当前子树位于移动端外壳内，供页面判断是否交给外壳渲染 contextual nav。
class MobileShellScope extends InheritedWidget {
  const MobileShellScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MobileShellScope>() != null;

  @override
  bool updateShouldNotify(MobileShellScope oldWidget) => false;
}

/// 页面声明的底部 contextual nav 配置。
@immutable
class MobileContextualNavConfig {
  const MobileContextualNavConfig({
    required this.items,
    this.selectedIndex,
    this.onSelected,
    this.controller,
  });

  final List<AppTabItem> items;
  final int? selectedIndex;
  final ValueChanged<int>? onSelected;
  final TabController? controller;

  /// 只有底栏容量内（2–4 项）且有明确交互来源的声明才生效。
  bool get isValid =>
      items.length >= 2 &&
      items.length <= 4 &&
      (controller != null || (selectedIndex != null && onSelected != null));

  bool sameAs(MobileContextualNavConfig other) {
    if (selectedIndex != other.selectedIndex ||
        !identical(controller, other.controller) ||
        onSelected != other.onSelected ||
        items.length != other.items.length) {
      return false;
    }
    for (var i = 0; i < items.length; i++) {
      if (items[i].label != other.items[i].label ||
          items[i].icon != other.items[i].icon ||
          items[i].key != other.items[i].key ||
          items[i].sfSymbol != other.items[i].sfSymbol) {
        return false;
      }
    }
    return true;
  }
}

class _MobileContextualNavEntry {
  const _MobileContextualNavEntry({
    required this.location,
    required this.active,
    required this.config,
  });

  final String location;
  final bool active;
  final MobileContextualNavConfig config;
}

/// 收集页面声明的少量页签，供移动端外壳按当前路由解析唯一的 contextual nav。
class MobileContextualNavRegistry extends ChangeNotifier {
  MobileContextualNavRegistry._();

  /// 应用内共享的唯一注册表。
  static final MobileContextualNavRegistry shared =
      MobileContextualNavRegistry._();

  final Map<Object, _MobileContextualNavEntry> _entries =
      <Object, _MobileContextualNavEntry>{};
  final _SafeNotify _safeNotify = _SafeNotify();

  void update({
    required Object token,
    required String location,
    required bool active,
    required MobileContextualNavConfig config,
  }) {
    final existing = _entries[token];
    if (existing != null &&
        existing.location == location &&
        existing.active == active &&
        existing.config.sameAs(config)) {
      return;
    }
    _entries[token] = _MobileContextualNavEntry(
      location: location,
      active: active,
      config: config,
    );
    _safeNotify(notifyListeners);
  }

  void unregister(Object token) {
    if (_entries.remove(token) != null) _safeNotify(notifyListeners);
  }

  /// 取指定路由当前有效的声明；后台保活分支不会抢占当前页。
  MobileContextualNavConfig? configForLocation(String location) {
    if (location.isEmpty) return null;
    MobileContextualNavConfig? result;
    for (final entry in _entries.values) {
      if (entry.active &&
          entry.location == location &&
          entry.config.isValid) {
        result = entry.config;
      }
    }
    return result;
  }
}

String _resolveContextualNavLocation(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  final route = ModalRoute.of(context);
  final configuration = router?.routerDelegate.currentConfiguration;
  if (router == null || route == null || route.settings is! Page<Object?>) {
    return configuration == null || configuration.isEmpty
        ? ''
        : configuration.last.matchedLocation;
  }
  try {
    return GoRouterState.of(context).matchedLocation;
  } on Object {
    return configuration == null || configuration.isEmpty
        ? ''
        : configuration.last.matchedLocation;
  }
}

/// 页面声明自己的少量 tabs：移动端外壳渲染为底部 contextual nav，顶部 tabs 由页面隐藏。
class MobileContextualNav extends StatefulWidget {
  const MobileContextualNav({
    super.key,
    required this.items,
    this.selectedIndex,
    this.onSelected,
    this.controller,
    required this.builder,
  }) : assert(
         controller != null || (selectedIndex != null && onSelected != null),
         '必须提供 controller，或同时提供 selectedIndex 与 onSelected',
       );

  final List<AppTabItem> items;
  final int? selectedIndex;
  final ValueChanged<int>? onSelected;
  final TabController? controller;

  /// [usesContextualNav] 为 true 时页面不再绘制顶部 tabs，由外壳底部接管。
  final Widget Function(BuildContext context, bool usesContextualNav) builder;

  @override
  State<MobileContextualNav> createState() => _MobileContextualNavState();
}

class _MobileContextualNavState extends State<MobileContextualNav> {
  final Object _token = Object();
  String _location = '';
  bool _inShell = false;

  bool get _eligible =>
      _inShell &&
      widget.items.length >= 2 &&
      widget.items.length <= 4 &&
      _location.isNotEmpty &&
      !isMobileNavRootLocation(_location) &&
      !shellFullscreenRouteForLocation(_location) &&
      (widget.controller != null ||
          (widget.selectedIndex != null && widget.onSelected != null));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inShell = MobileShellScope.of(context);
    _location = _resolveContextualNavLocation(context);
    _syncRegistration();
  }

  @override
  void didUpdateWidget(covariant MobileContextualNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRegistration();
  }

  @override
  void dispose() {
    MobileContextualNavRegistry.shared.unregister(_token);
    super.dispose();
  }

  void _syncRegistration() {
    final registry = MobileContextualNavRegistry.shared;
    if (!_eligible) {
      registry.unregister(_token);
      return;
    }
    registry.update(
      token: _token,
      location: _location,
      active: true,
      config: MobileContextualNavConfig(
        items: widget.items,
        selectedIndex: widget.selectedIndex,
        onSelected: widget.onSelected,
        controller: widget.controller,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _eligible);
}

/// 外壳底部渲染的 contextual nav：复用主 nav 的原生液态玻璃与 Flutter 降级样式。
class MobileContextualNavBar extends StatefulWidget {
  const MobileContextualNavBar({super.key, required this.config});

  final MobileContextualNavConfig config;

  @override
  State<MobileContextualNavBar> createState() => _MobileContextualNavBarState();
}

class _MobileContextualNavBarState extends State<MobileContextualNavBar> {
  TabController? _controller;
  int? _localIndex;

  @override
  void initState() {
    super.initState();
    _attachController();
  }

  @override
  void didUpdateWidget(covariant MobileContextualNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextController = widget.config.controller;
    if (!identical(_controller, nextController)) {
      _detachController();
      _attachController();
    }
    if (oldWidget.config.selectedIndex != widget.config.selectedIndex) {
      _localIndex = null;
    }
  }

  @override
  void dispose() {
    _detachController();
    super.dispose();
  }

  void _attachController() {
    _controller = widget.config.controller;
    _controller?.addListener(_handleControllerChanged);
  }

  void _detachController() {
    _controller?.removeListener(_handleControllerChanged);
    _controller = null;
  }

  void _handleControllerChanged() {
    if (mounted) setState(() {});
  }

  int get _selectedIndex {
    final controller = widget.config.controller;
    if (controller != null) return controller.index;
    return _localIndex ?? widget.config.selectedIndex ?? 0;
  }

  void _handleTap(int index) {
    final controller = widget.config.controller;
    if (controller != null) {
      if (controller.index != index) controller.animateTo(index);
      widget.config.onSelected?.call(index);
      return;
    }
    setState(() => _localIndex = index);
    widget.config.onSelected?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: const ValueKey('mobile-contextual-nav-tabs'),
      child: _MobileNavBar(
        entries: [
          for (final item in widget.config.items)
            _MobileTabEntry(
              label: item.label,
              icon: item.icon,
              sfSymbol: item.sfSymbol,
              itemKey: item.key,
            ),
        ],
        selectedIndex: _selectedIndex,
        onTap: _handleTap,
      ),
    );
  }
}

/// 路径是否属于某个主分区。
bool underMobileRootLocation(String location, String base) =>
    location == base || location.startsWith('$base/');

/// 允许保留页面级底栏的路由白名单。
///
/// 页面状态条与播放控制条不属于主导航，不能借 `bottomBar` 把第二套模块导航
/// 又挂回外壳。新增例外必须在此登记理由：
/// - `/lan-transfer`：本机接收地址与传输进度，是任务状态而不是导航；
/// - `/music`：播放控制条，且该页同时隐藏全局 tab。
const List<String> kMobilePageBottomBarAllowedPrefixes = <String>[
  '/lan-transfer',
  '/music',
];

bool mobilePageBottomBarAllowedForLocation(String location) =>
    kMobilePageBottomBarAllowedPrefixes.any(
      (base) => location == base || location.startsWith('$base/'),
    );

/// 当前路径落在哪个主 tab。
///
/// 详情页与模块子页按所属分区跟随主 tab；没有归属的工具/模块返回 null，
/// 由可见性规则隐藏整条主导航，而不是错误地点亮概览。
int? mobileTabIndexForLocation(String location) {
  bool under(String base) => underMobileRootLocation(location, base);
  if (under('/dashboard')) return 0;
  if (under('/collection/library') ||
      under('/manga') ||
      under('/novel-library') ||
      under('/novel-reader')) {
    return 1;
  }
  if (under('/collection/picture') ||
      under('/music') ||
      under('/media-library')) {
    return 2;
  }
  if (under('/settings') || under('/about')) return 3;
  return null;
}

/// 主导航与 contextual nav 共用的底部导航条目。
class _MobileTabEntry {
  const _MobileTabEntry({
    required this.label,
    this.icon,
    this.sfSymbol,
    this.itemKey,
  });

  final String label;
  final StrokeIcon? icon;
  final String? sfSymbol;
  final Key? itemKey;
}

const String _defaultGlassSymbol = 'circle';

/// 主导航与 contextual nav 共用的玻璃 / 降级渲染入口。
///
/// iOS 26+ 复用 [NativeGlass.buildTabBar] 的原生 `UITabBar`，其余平台复用同一套
/// Flutter 回退布局与尺寸，保证高度、圆角、置底位置和字号完全一致。
class _MobileNavBar extends StatelessWidget {
  const _MobileNavBar({
    required this.entries,
    required this.selectedIndex,
    required this.onTap,
  });

  final List<_MobileTabEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final native = NativeGlass.buildTabBar(
      currentIndex: selectedIndex,
      onTap: onTap,
      tint: s.accent,
      items: [
        for (final entry in entries)
          NativeGlassTabItem(
            label: entry.label,
            sfSymbol: entry.sfSymbol ?? _defaultGlassSymbol,
          ),
      ],
    );
    if (native != null) {
      // 原生标签栏可能在根 Localizations 就绪前完成首次构建；局部提供一份
      // Cupertino 本地化，避免启动瞬时“无 CupertinoLocalizations”异常。
      return Localizations(
        locale:
            Localizations.maybeLocaleOf(context) ?? const Locale('zh', 'CN'),
        delegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        child: native,
      );
    }

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(
          context,
        ).clamp(maxScaleFactor: 1.15),
      ),
      child: Material(
        color: AppTheme.mobileChromeColor(s.isDark),
        child: SafeArea(
          top: false,
          // 高度随全局字号档自然撑开且不低于 56，大字号下不裁切导航项。
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: m.kSpace56),
            child: Row(
              children: [
                for (var i = 0; i < entries.length; i++)
                  Expanded(
                    child: _NavItem(
                      key: entries[i].itemKey,
                      entry: entries[i],
                      selected: i == selectedIndex,
                      onTap: () => onTap(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 平台能力层：Flutter 回退导航。
///
/// iOS 26+ 的原生 `UITabBar` 由 `native_glass.dart` 在探测成功后替换，
/// 页面和外壳只认这一个入口，不直接 import 三方插件。
class MobileBottomNav extends StatelessWidget {
  const MobileBottomNav({
    super.key,
    required this.location,
    required this.onTap,
  });

  final String location;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    // 外壳只在有主 tab 归属时渲染本组件；保留 0 作为防御性默认值。
    final selectedIndex = mobileTabIndexForLocation(location) ?? 0;
    return _MobileNavBar(
      entries: [
        for (final d in kMobileNavDestinations)
          _MobileTabEntry(
            label: d.label,
            icon: d.icon,
            sfSymbol: d.sfSymbol,
          ),
      ],
      selectedIndex: selectedIndex,
      onTap: onTap,
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.entry,
    required this.selected,
    required this.onTap,
  });

  final _MobileTabEntry entry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final color = selected ? s.accent : s.textTertiary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: m.kSpace4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (entry.icon != null) ...[
              DrawIcon(entry.icon!, size: m.iconSize20, color: color),
              SizedBox(height: m.kSpace2),
            ],
            Text(
              entry.label,
              maxLines: 1,
              style: AppTextStyles.caption(context).copyWith(
                fontSize: m.fontSize12,
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
