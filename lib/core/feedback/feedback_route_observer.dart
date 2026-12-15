import 'package:flutter/widgets.dart';

import 'feedback_store.dart';

/// 跟踪 Dialog / BottomSheet / 菜单等 PopupRoute。
///
/// 普通页面进出场不暂停 Toast；多个弹层叠加时用计数，只有最后一个关闭
/// 才恢复。路由被系统移除（未走 didPop）时也在 didRemove 中收尾。
class FeedbackRouteObserver extends NavigatorObserver {
  FeedbackRouteObserver();

  /// 路由容器重建时复用同一计数，避免旧观察器残留导致全局提示永久暂停。
  static final FeedbackRouteObserver shared = FeedbackRouteObserver();

  int _popupCount = 0;

  bool _isPopup(Route<dynamic> route) => route is PopupRoute;

  void _sync() {
    FeedbackStore.instance.setModalOpen(_popupCount > 0);
  }

  /// 仅测试 / 应用完全重置时使用。
  void reset() {
    _popupCount = 0;
    _sync();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (_isPopup(route)) {
      _popupCount++;
      _sync();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (_isPopup(route) && _popupCount > 0) {
      _popupCount--;
      _sync();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (_isPopup(route) && _popupCount > 0) {
      _popupCount--;
      _sync();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute != null && _isPopup(oldRoute) && _popupCount > 0) {
      _popupCount--;
    }
    if (newRoute != null && _isPopup(newRoute)) {
      _popupCount++;
    }
    _sync();
  }
}
