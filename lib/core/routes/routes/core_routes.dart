part of '../app_routes.dart';

class DashboardRoute extends AppRouteData with $DashboardRoute {
  const DashboardRoute();

  @override
  String get title => '概览';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuDistributed;

  @override
  String get sidebarGroupId => 'core';

  static const Permission routePermission = Permission.viewDashboard;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const DashboardScreen());
  }
}

class AboutRoute extends AppRouteData with $AboutRoute {
  const AboutRoute();

  @override
  String get title => '关于（${AppInfoService.versionWithBuild}）';

  @override
  String get sidebarLabel => '关于';

  @override
  Widget? sidebarStatusWidget(BuildContext context) => Text(
    AppInfoService.versionWithBuild,
    style: AppTextStyles.role(
      context,
      fontSize: AppTheme.metrics.fontSize10,
      color: AppSemantic.of(context).textTertiary,
    ),
    // 侧栏行尾挂的是字号族内容，字号比例拉大后要能省略而不是顶破整行
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuAbout;

  @override
  String get sidebarGroupId => 'bottom';

  static const Permission routePermission = Permission.viewDashboard;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const AboutPage());
  }
}

/// 隐藏的自测实验室路由：不进侧栏，只从关于页连点版本号进入。
class AboutLabRoute extends AppRouteData with $AboutLabRoute {
  const AboutLabRoute();

  @override
  String get title => '自测实验室';

  /// 明确不进入侧栏，只能从关于页隐藏手势或直达 URL 进入。
  @override
  StrokeIcon? get sidebarIcon => null;

  /// 让侧栏选中态和面包屑都归到「关于」。
  @override
  String? get sidebarParent => '/about';

  static const Permission routePermission = Permission.viewDashboard;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const DebugLabScreen());
  }
}

class SettingsRoute extends AppRouteData with $SettingsRoute {
  const SettingsRoute();

  @override
  String get title => '设置';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuSetting;

  @override
  String get sidebarGroupId => 'bottom';

  static const Permission routePermission = Permission.accessSettings;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const SettingsPage());
  }
}
