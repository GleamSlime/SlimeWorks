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

/// 任务坞只在书库相关路由显示。
const List<String> kTaskDockRoutePrefixes = <String>[
  '/collection/library',
  '/novel-library',
];

/// 任务坞是否允许在 [location] 显示：仅书库及其子页面。
bool taskDockVisibleForLocation(String location) {
  return _matchesRoutePrefix(kTaskDockRoutePrefixes, location);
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

/// 记录覆盖在根页之上的普通路由，供底栏判断嵌套/根 Navigator 是否压着详情。
class MobileNavRouteSignal extends ChangeNotifier {
  MobileNavRouteSignal._();

  /// 应用内共享的唯一路由信号。
  static final MobileNavRouteSignal shared = MobileNavRouteSignal._();

  final Set<Route<dynamic>> _overlayRoutes = <Route<dynamic>>{};
  bool _pendingNotify = false;

  bool _isOverlay(Route<dynamic> route) =>
      route is! PopupRoute && !route.isFirst;

  /// 构建/布局阶段触发的 Navigator 回调延后到帧尾，避免 build 期间 setState。
  void _scheduleNotify() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_pendingNotify) return;
      _pendingNotify = true;
      binding.addPostFrameCallback((_) {
        _pendingNotify = false;
        notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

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
    final s = AppSemantic.of(context);
    // 外壳只在有主 tab 归属时渲染本组件；保留 0 作为防御性默认值。
    final selectedIndex = mobileTabIndexForLocation(location) ?? 0;
    final native = NativeGlass.buildTabBar(
      currentIndex: selectedIndex,
      onTap: onTap,
      tint: s.accent,
      items: [
        for (final d in kMobileNavDestinations)
          NativeGlassTabItem(label: d.label, sfSymbol: d.sfSymbol),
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
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                for (var i = 0; i < kMobileNavDestinations.length; i++)
                  Expanded(
                    child: _NavItem(
                      destination: kMobileNavDestinations[i],
                      selected: i == mobileTabIndexForLocation(location),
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

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final MobileNavDestination destination;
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
            DrawIcon(
              destination.icon,
              size: m.iconSize20,
              color: color,
            ),
            SizedBox(height: m.kSpace2),
            Text(
              destination.label,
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
