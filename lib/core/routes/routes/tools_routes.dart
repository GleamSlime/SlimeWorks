part of '../app_routes.dart';

@TypedGoRoute<ImageToolsRoute>(path: '/image-tools')
class ImageToolsRoute extends AppRouteData with $ImageToolsRoute {
  const ImageToolsRoute();

  static const Permission routePermission = Permission.viewDashboard;
  @override
  Permission get permission => ImageToolsRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, AppRoutes.buildPlaceholder('图片工具'));
  }
}

@TypedGoRoute<ImageToolboxRoute>(path: '/image-toolbox')
class ImageToolboxRoute extends AppRouteData with $ImageToolboxRoute {
  const ImageToolboxRoute();

  static const Permission routePermission = Permission.viewDashboard;
  @override
  Permission get permission => ImageToolboxRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, AppRoutes.buildPlaceholder('图片工具盒'));
  }
}

@TypedGoRoute<MediaLibraryRoute>(path: '/media-library')
class MediaLibraryRoute extends AppRouteData with $MediaLibraryRoute {
  const MediaLibraryRoute();

  static const Permission routePermission = Permission.viewDashboard;
  @override
  Permission get permission => MediaLibraryRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const CollectionPictureScreen());
  }
}

@TypedGoRoute<SentryLogRoute>(path: '/sentry-log')
class SentryLogRoute extends AppRouteData with $SentryLogRoute {
  const SentryLogRoute({this.deviceId = '', this.deviceOnly = false});

  /// 从诊断设置进入时默认选中当前设备，移动端无需在全部设备里查找。
  final String deviceId;

  /// 只显示设备日志，避免移动端为查看诊断日志初始化 Sentry/FFI 数据。
  final bool deviceOnly;

  @override
  String get title => deviceOnly ? '本设备诊断日志' : '日志中心';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuLog;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => true;

  static const Permission routePermission = Permission.accessSentryLog;
  @override
  Permission get permission => SentryLogRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      SentryLogScreen(initialDeviceId: deviceId, deviceOnly: deviceOnly),
    );
  }
}

@TypedGoRoute<AliyunDdnsRoute>(path: '/aliyun')
class AliyunDdnsRoute extends AppRouteData with $AliyunDdnsRoute {
  const AliyunDdnsRoute();

  @override
  String get title => '阿里云';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuAli;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => true;

  @override
  Widget? sidebarStatusWidget(BuildContext context) {
    try {
      final service = Get.find<AliyunDdnsService>();
      return Obx(() {
        final enabled = service.enabled.value;
        final s = AppSemantic.of(context);
        final color = enabled ? s.success.color : s.textDisabled.withAlpha(120);
        return Tooltip(
          message: enabled ? 'DDNS 运行中' : 'DDNS 已停止',
          child: Container(
            width: AppTheme.metrics.kSpace8,
            height: AppTheme.metrics.kSpace8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        color: color.withAlpha(80),
                        blurRadius: scaleW(4),
                        spreadRadius: scaleW(1),
                      ),
                    ]
                  : null,
            ),
          ),
        );
      });
    } catch (_) {
      return null;
    }
  }

  static const Permission routePermission = Permission.accessAliyunDdns;
  @override
  Permission get permission => AliyunDdnsRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const AliyunDdnsScreen());
  }
}

class ToolsRoute extends AppRouteData with $ToolsRoute {
  const ToolsRoute();

  @override
  String get title => '工具';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuTools;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => true;

  static const Permission routePermission = Permission.accessTools;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const ToolsScreen());
  }
}

@TypedGoRoute<AdaptiveCompressionRoute>(path: '/adaptive-compression')
class AdaptiveCompressionRoute extends AppRouteData with $AdaptiveCompressionRoute {
  const AdaptiveCompressionRoute();

  @override
  String get title => '自适应压缩';

  /// 入口来自工具页卡片（桌面）与 iOS 悬浮入口，不作为侧栏条目；
  /// 移动端只显示远程只读进度，因此不能设 desktopOnly。
  @override
  bool get desktopOnly => false;

  static const Permission routePermission = Permission.accessTools;
  @override
  Permission get permission => AdaptiveCompressionRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const AdaptiveCompressionScreen());
  }
}

@TypedGoRoute<NcmDecryptRoute>(path: '/ncm-decrypt')
class NcmDecryptRoute extends AppRouteData with $NcmDecryptRoute {
  const NcmDecryptRoute();

  @override
  String get title => 'NCM解密';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuTools;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => true;

  static const Permission routePermission = Permission.accessTools;
  @override
  Permission get permission => NcmDecryptRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const NcmDecryptScreen());
  }
}

@TypedGoRoute<PowerStatsRoute>(path: '/power-stats')
class PowerStatsRoute extends AppRouteData with $PowerStatsRoute {
  const PowerStatsRoute();

  @override
  String get title => '电力统计';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuBill;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => false;

  static const Permission routePermission = Permission.accessPowerStats;
  @override
  Permission get permission => PowerStatsRoute.routePermission;

  @override
  Widget? sidebarStatusWidget(BuildContext context) {
    try {
      if (!GetIt.instance.isRegistered<PowerStatsService>()) return null;
      final service = GetIt.instance.get<PowerStatsService>();
      return Obx(() {
        final enabled = service.enabled.value;
        final s = AppSemantic.of(context);
        final color = enabled ? s.warning.color : s.textDisabled.withAlpha(120);
        return Tooltip(
          message: enabled ? '电力统计运行中' : '电力统计已停止',
          child: Container(
            width: AppTheme.metrics.kSpace8,
            height: AppTheme.metrics.kSpace8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              boxShadow: enabled
                  ? [
                      BoxShadow(
                        color: color.withAlpha(80),
                        blurRadius: scaleW(4),
                        spreadRadius: scaleW(1),
                      ),
                    ]
                  : null,
            ),
          ),
        );
      });
    } catch (_) {
      return null;
    }
  }

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const PowerStatsScreen());
  }
}

@TypedGoRoute<LocationRoute>(path: '/location')
class LocationRoute extends AppRouteData with $LocationRoute {
  const LocationRoute();

  @override
  String get title => '虚拟定位';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.place;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => false;

  static const Permission routePermission = Permission.accessLocation;

  @override
  Permission get permission => LocationRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const LocationScreen());
  }
}

@TypedGoRoute<DeviceWakeRoute>(path: '/device-wake')
class DeviceWakeRoute extends AppRouteData with $DeviceWakeRoute {
  const DeviceWakeRoute();

  @override
  String get title => '设备唤醒';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.deviceDesktop;

  @override
  String get sidebarGroupId => 'tools';

  @override
  bool get desktopOnly => false;

  static const Permission routePermission = Permission.accessDeviceWake;
  @override
  Permission get permission => DeviceWakeRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const DeviceWakeScreen());
  }
}
