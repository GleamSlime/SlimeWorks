import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/routes/app_routes.dart'
    show goRouter, navigatorKey;
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/pages/location/location_error_message.dart';

const String wakeDeviceActionPrefix = 'wake:';
const String locationFavoriteActionPrefix = 'location-favorite:';

/// App 图标长按与桌面托盘共用的快捷动作。
/// 固定 ID 同时用于 iOS 原生快捷项和托盘菜单，禁止两端各自拼接。
class AppQuickAction {
  const AppQuickAction({
    required this.id,
    required this.title,
    this.subtitle,
    this.icon,
    this.route,
  });

  final String id;
  final String title;
  final String? subtitle;
  final String? icon;
  final String? route;

  bool get isWakeDevice => id.startsWith(wakeDeviceActionPrefix);

  String get wakeDeviceId => id.substring(wakeDeviceActionPrefix.length);

  ({String nodeId, int placeId})? get locationFavorite {
    if (!id.startsWith(locationFavoriteActionPrefix)) return null;
    final payload = id.substring(locationFavoriteActionPrefix.length);
    final separator = payload.lastIndexOf(':');
    if (separator <= 0 || separator == payload.length - 1) return null;
    final nodeId = payload.substring(0, separator);
    final placeId = int.tryParse(payload.substring(separator + 1));
    if (placeId == null || placeId <= 0) return null;
    return (nodeId: nodeId, placeId: placeId);
  }
}

const List<AppQuickAction> fixedAppQuickActions = [
  AppQuickAction(
    id: 'route:media-library',
    title: '媒体库',
    icon: 'search',
    route: '/collection/picture',
  ),
  AppQuickAction(
    id: 'route:book-library',
    title: '书库',
    icon: 'bookmark',
    route: '/collection/library',
  ),
  AppQuickAction(
    id: 'route:power-stats',
    title: '电力统计',
    icon: 'time',
    route: '/power-stats',
  ),
];

void navigateToQuickAction(String path) {
  WidgetsBinding.instance.addPostFrameCallback((_) => goRouter.go(path));
}

void showQuickActionMessage(String text) {
  final context = navigatorKey.currentContext;
  if (context == null) {
    const Loggers(name: '快捷菜单').info(text);
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
}

List<AppQuickAction> buildAppQuickActions(
  Iterable<WakeDevice> devices, {
  LocationPlace? favoriteLocation,
  String? favoriteNodeId,
}) {
  final nodeId = favoriteNodeId?.trim() ?? '';
  return [
    if (favoriteLocation != null &&
        favoriteLocation.favorite &&
        nodeId.isNotEmpty)
      AppQuickAction(
        id: '$locationFavoriteActionPrefix$nodeId:${favoriteLocation.id}',
        title: favoriteLocation.displayTitle,
        subtitle:
            '${favoriteLocation.coordinate.latitude.toStringAsFixed(6)}, '
            '${favoriteLocation.coordinate.longitude.toStringAsFixed(6)}',
        icon: 'location',
      ),
    for (final device in devices)
      AppQuickAction(
        id: '$wakeDeviceActionPrefix${device.id}',
        title: device.name,
        subtitle: device.mac,
        icon: 'play',
      ),
    ...fixedAppQuickActions,
  ];
}

/// 执行快捷动作。窗口显示、导航与消息反馈由宿主注入，iOS 不弹窗，
/// 桌面端则先把隐藏窗口唤起，避免点击后看起来没有反应。
class AppQuickActionPerformer {
  AppQuickActionPerformer({
    required NodeSettingsService nodes,
    required Future<void> Function() showWindow,
    required void Function(String route) navigate,
    required void Function(String message) showMessage,
    required Future<void> Function() refreshShortcuts,
    LocationService Function(String nodeId)? locationService,
    String Function()? resolveNodeId,
    Loggers? logger,
  }) : _nodes = nodes,
       _showWindow = showWindow,
       _navigate = navigate,
       _showMessage = showMessage,
       _refreshShortcuts = refreshShortcuts,
       _locationService = locationService,
       _resolveNodeId = resolveNodeId,
       _logger = logger ?? const Loggers(name: '快捷菜单');

  final NodeSettingsService _nodes;
  final Future<void> Function() _showWindow;
  final void Function(String route) _navigate;
  final void Function(String message) _showMessage;
  final Future<void> Function() _refreshShortcuts;
  final LocationService Function(String nodeId)? _locationService;
  final String Function()? _resolveNodeId;
  final Loggers _logger;

  Future<void> run(AppQuickAction action) => runId(action.id);

  Future<void> runId(String id) async {
    if (id.startsWith(wakeDeviceActionPrefix)) {
      await _wakeDevice(id.substring(wakeDeviceActionPrefix.length));
      return;
    }
    if (id.startsWith(locationFavoriteActionPrefix)) {
      await _applyLocationFavorite(id);
      return;
    }

    final action = fixedAppQuickActions
        .where((item) => item.id == id)
        .firstOrNull;
    if (action?.route == null) {
      _logger.info('未知的快捷菜单项: $id');
      return;
    }

    try {
      await _showWindow();
    } catch (error, stackTrace) {
      // 窗口可能尚未初始化或已销毁；导航仍交给路由层处理并记录现场。
      await _logger.error('快捷菜单显示主窗口失败', error: error, stackTrace: stackTrace);
    }
    _navigate(action!.route!);
  }

  Future<void> _applyLocationFavorite(String actionId) async {
    final favorite = AppQuickAction(id: actionId, title: '').locationFavorite;
    if (favorite == null) {
      _logger.info('忽略无效的定位收藏快捷项: $actionId');
      return;
    }
    final resolver = _resolveNodeId;
    final factory = _locationService;
    if (resolver == null || factory == null) {
      _showMessage('当前平台不支持快捷定位，请在定位页面操作');
      return;
    }
    final nodeId = resolver();
    if (nodeId.isEmpty) {
      _showMessage('请先连接已接入目标 iPhone 的电脑节点');
      return;
    }
    if (favorite.nodeId != nodeId) {
      _showMessage('该收藏属于另一台电脑节点，已刷新快捷菜单');
      await _refreshShortcuts();
      return;
    }
    try {
      await factory(nodeId).applyFavorite(favorite.placeId);
      _showMessage('已向目标 iPhone 下发定位');
    } catch (error, stackTrace) {
      final message = locationErrorMessage(error);
      if (isRecoverableLocationError(error)) {
        _logger.info('快捷定位未执行: ${favorite.placeId} | $message');
      } else {
        await _logger.error(
          '快捷应用定位收藏失败: ${favorite.placeId}',
          error: error,
          stackTrace: stackTrace,
        );
      }
      _showMessage('定位下发失败：$message');
    }
  }

  Future<void> _wakeDevice(String deviceId) async {
    final device = _nodes.getWakeDeviceById(deviceId);
    if (device == null) {
      _showMessage('该唤醒设备已不存在');
      await _refreshShortcuts();
      return;
    }

    try {
      final report = await _nodes.wakeDevice(device.id);
      _showMessage('${device.name} ${report.summary}');
    } catch (error, stackTrace) {
      await _logger.error(
        '快捷菜单唤起设备失败: ${device.name}',
        error: error,
        stackTrace: stackTrace,
      );
      _showMessage('唤起 ${device.name} 失败');
    }
  }
}
