part of '../app_routes.dart';

/// 米家模块的路由。
///
/// 顶层只有"米家"一格（设备列表），详情/统计挂在它下面。
/// 三条路本机和远程节点都能服务：手机端自己抓取、落库、聚合，不依赖节点。
class MijiaRoute extends AppRouteData with $MijiaRoute {
  const MijiaRoute();

  @override
  String get title => '米家';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.bolt;

  @override
  String get sidebarGroupId => 'mijia';

  static const Permission routePermission = Permission.accessMijia;

  @override
  Permission get permission => MijiaRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const MijiaScreen());
  }
}

/// 单个设备的详情：开关、实时功率、电压/电流/温度与近端趋势。
/// 每台的 did 都不同，不进侧栏，只从列表卡片点进去。
@TypedGoRoute<MijiaDeviceRoute>(path: '/mijia/device/:did')
class MijiaDeviceRoute extends AppRouteData with $MijiaDeviceRoute {
  const MijiaDeviceRoute({required this.did});

  final String did;

  @override
  String get title => '设备详情';

  @override
  StrokeIcon? get sidebarIcon => null;

  @override
  String? get sidebarParent => '/mijia';

  @override
  String get sidebarGroupId => 'mijia';

  static const Permission routePermission = Permission.accessMijia;

  @override
  Permission get permission => MijiaDeviceRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, MijiaDeviceScreen(did: did));
  }
}

/// 用电量统计：自然日/周/月/年 + 功率趋势 + 汇总卡片。
/// `did` 是查询参数：从设备详情跳过来时直接选中那台。
class MijiaStatsRoute extends AppRouteData with $MijiaStatsRoute {
  const MijiaStatsRoute({this.did = ''});

  final String did;

  @override
  String get title => '用电统计';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.chartPie;

  @override
  String? get sidebarParent => '/mijia';

  @override
  String get sidebarGroupId => 'mijia';

  static const Permission routePermission = Permission.accessMijia;

  @override
  Permission get permission => MijiaStatsRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, MijiaStatsScreen(initialDid: did));
  }
}
