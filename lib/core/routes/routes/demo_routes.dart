part of '../app_routes.dart';

@TypedGoRoute<GooeyDemoRoute>(path: '/gooey-demo')
class GooeyDemoRoute extends AppRouteData with $GooeyDemoRoute {
  const GooeyDemoRoute();

  @override
  String get title => '粘连面板测试';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuAbout;

  static const Permission routePermission = Permission.accessDemo;

  @override
  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return const MaterialPage(child: GooeyDropdownDemoPage());
  }
}

@TypedGoRoute<ViewModelDemoRoute>(path: '/viewmodel-demo')
class ViewModelDemoRoute extends AppRouteData with $ViewModelDemoRoute {
  const ViewModelDemoRoute();

  @override
  String get title => 'View Model 示例';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuAbout;

  static const Permission routePermission = Permission.accessDemo;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const ViewModelDemoScreenPage());
  }
}

@TypedGoRoute<MotionLabRoute>(path: '/motion-lab')
class MotionLabRoute extends AppRouteData with $MotionLabRoute {
  const MotionLabRoute();

  @override
  String get title => '动效实验室';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.playCircleOutline;

  @override
  String? get sidebarGroupId => 'lab';

  static const Permission routePermission = Permission.accessDemo;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const MotionLabScreen());
  }
}

@TypedGoRoute<InteractionLabRoute>(path: '/interaction-lab')
class InteractionLabRoute extends AppRouteData with $InteractionLabRoute {
  const InteractionLabRoute();

  @override
  String get title => '交互实验室';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.playCircleOutline;

  @override
  String? get sidebarGroupId => 'lab';

  static const Permission routePermission = Permission.accessDemo;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const InteractionLabScreen());
  }
}

@TypedGoRoute<SurfaceLabRoute>(path: '/surface-lab')
class SurfaceLabRoute extends AppRouteData with $SurfaceLabRoute {
  const SurfaceLabRoute();

  @override
  String get title => '表面实验室';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.playCircleOutline;

  @override
  String? get sidebarGroupId => 'lab';

  static const Permission routePermission = Permission.accessDemo;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const SurfaceLabScreen());
  }
}

@TypedGoRoute<MotionStudioLabRoute>(path: '/motion-studio-lab')
class MotionStudioLabRoute extends AppRouteData with $MotionStudioLabRoute {
  const MotionStudioLabRoute();

  @override
  String get title => '组件库实验室';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.playCircleOutline;

  @override
  String? get sidebarGroupId => 'lab';

  static const Permission routePermission = Permission.accessDemo;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const MotionStudioLabScreen());
  }
}
