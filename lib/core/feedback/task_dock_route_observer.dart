import 'package:flutter/widgets.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';

/// 跟踪直接通过根 Navigator push 的沉浸路由（阅读器 / 全屏查看器）。
///
/// 这类页面不改变 GoRouter location，URL 仍停留在下层页面，所以任务坞除了
/// 监听 GoRouter，还要确认根导航栈顶是否落在沉浸隐藏路由上。普通根路由
/// （例如漫画收藏页）不隐藏任务坞；Shell 内的路由由 GoRouter location 处理，
/// 这里只接收根 Navigator 自己的回调，避免后台分支保留阅读器时误隐藏任务坞。
class TaskDockRouteObserver extends NavigatorObserver with ChangeNotifier {
  /// 应用根路由的统一观察器，在 GoRouter.observers 中注册一次。
  static final TaskDockRouteObserver shared = TaskDockRouteObserver();

  NavigatorState? _rootNavigator;
  bool _topHidden = false;

  /// 当前根 Navigator 的栈顶是否处于沉浸路由。
  ///
  /// 路由重建或测试换栈后，旧 Navigator 的栈顶状态不能继续影响新栈。
  bool readerIn(NavigatorState? root) {
    if (root == null) return false;
    if (_rootNavigator != null && !identical(_rootNavigator, root)) {
      return false;
    }
    return _topHidden;
  }

  bool _isRootNavigator(Route<dynamic> route) =>
      identical(route.navigator, navigator);

  void _updateTop(Route<dynamic>? route) {
    if (route == null || !_isRootNavigator(route)) return;
    _rootNavigator = route.navigator;
    final name = route.settings.name ?? '';
    final hidden =
        !route.isFirst &&
        route is! PopupRoute &&
        name.isNotEmpty &&
        !taskDockVisibleForLocation(name);
    if (_topHidden == hidden) return;
    _topHidden = hidden;
    notifyListeners();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _updateTop(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _updateTop(previousRoute);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _updateTop(previousRoute);
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _updateTop(newRoute);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _updateTop(topRoute);
    super.didChangeTop(topRoute, previousTopRoute);
  }
}
