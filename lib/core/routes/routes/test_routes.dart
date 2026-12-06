part of '../app_routes.dart';

/// 测试页面路由：HttpBridgeTest、WebSocketTest、ThemePreview
@TypedGoRoute<ThemePreviewRoute>(path: '/theme-preview')
class ThemePreviewRoute extends AppRouteData with $ThemePreviewRoute {
  const ThemePreviewRoute();

  static const Permission routePermission = Permission.accessThemePreview;
  @override
  Permission get permission => ThemePreviewRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const ThemePreviewScreen());
  }
}

@TypedGoRoute<HttpBridgeTestRoute>(path: '/http-bridge-test')
class HttpBridgeTestRoute extends AppRouteData with $HttpBridgeTestRoute {
  const HttpBridgeTestRoute();

  static const Permission routePermission = Permission.accessHttpBridgeTest;
  @override
  Permission get permission => HttpBridgeTestRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const HttpBridgeTestPage());
  }
}

@TypedGoRoute<WebSocketTestRoute>(path: '/websocket-test')
class WebSocketTestRoute extends AppRouteData with $WebSocketTestRoute {
  const WebSocketTestRoute();

  static const Permission routePermission = Permission.accessWebSocketTest;
  @override
  Permission get permission => WebSocketTestRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const WebSocketTestPage());
  }
}
