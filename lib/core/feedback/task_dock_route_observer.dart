import 'package:flutter/widgets.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';

/// 跟踪不改变 GoRouter location 的根 Navigator 非书库路由。
///
/// 搜索页、远程阅读器等直接通过根 Navigator push，URL 仍停留在下层页面；
/// 任务坞除了监听 GoRouter，还要确认根导航栈顶是否仍是书库页面。Shell 内的
/// 路由由 GoRouter location 统一处理，这里只接收根 Navigator 自己的回调，
/// 避免某个后台分支保留阅读器时误隐藏当前页面的任务坞。
class TaskDockRouteObserver extends NavigatorObserver with ChangeNotifier {
  /// 应用根路由的统一观察器，在 GoRouter.observers 中注册一次。
  static final TaskDockRouteObserver shared = TaskDockRouteObserver();

  final Set<Route<dynamic>> _readers = <Route<dynamic>>{};

  /// 当前根 Navigator 是否仍有阅读器。路由重建或测试换栈后，旧 Navigator
  /// 的 route 不属于 [root]，不能继续影响新栈。
  bool readerIn(NavigatorState? root) {
    if (root == null) return false;
    _readers.removeWhere(
      (route) => !identical(route.navigator, root) || !route.isActive,
    );
    return _readers.isNotEmpty;
  }

  bool _isRootNavigator(Route<dynamic> route) =>
      identical(route.navigator, navigator);

  void _syncTop(Route<dynamic> route) {
    if (!_isRootNavigator(route) || route is PopupRoute || route.isFirst) {
      return;
    }
    final name = route.settings.name ?? '';
    // 根栈顶是书库命名路由时继续显示；其余覆盖路由（含无名页）一律隐藏。
    if (name.isNotEmpty && taskDockVisibleForLocation(name)) return;
    if (_readers.add(route)) notifyListeners();
  }

  void _remove(Route<dynamic> route) {
    if (_readers.remove(route)) notifyListeners();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _syncTop(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _remove(oldRoute);
    if (newRoute != null) _syncTop(newRoute);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _syncTop(topRoute);
  }
}
