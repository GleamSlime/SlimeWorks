import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_rust/rust/api/location.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/gen/assets.gen.dart';
import 'package:slime_rust/rust/api/media_collection.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

const Loggers _logger = Loggers(name: '系统托盘');

/// 按系统托盘背景明暗选图：dark 文件是白色图形，light 文件是深蓝图形。
/// Windows 使用多尺寸 ICO，其余桌面平台使用透明 PNG。
String trayIconAssetForBrightness(
  Brightness brightness, {
  required bool windows,
}) {
  final tray = Assets.image.tray;
  if (brightness == Brightness.dark) {
    return windows ? tray.trayIconDarkIco : tray.trayIconDarkPng.path;
  }
  return windows ? tray.trayIconIco : tray.trayIconPng.path;
}

/// 窗口操作是托盘额外项；中间的设备与页面入口与 App 长按菜单完全共用。
Menu buildSystemTrayMenu(List<AppQuickAction> actions) {
  return Menu(
    items: [
      MenuItem(key: 'show_window', label: '显示主窗口'),
      MenuItem(key: 'hide_window', label: '隐藏窗口'),
      MenuItem.separator(),
      for (final action in actions)
        MenuItem(key: action.id, label: action.title, toolTip: action.subtitle),
      MenuItem.separator(),
      MenuItem(key: 'exit_app', label: '退出'),
    ],
  );
}

class SystemTrayService extends GetxService
    with TrayListener, WidgetsBindingObserver {
  String? _iconPath;
  bool _updatingIcon = false;
  bool _iconUpdateQueued = false;
  bool _preparingExit = false;
  Worker? _wakeDevicesWorker;
  late final AppQuickActionPerformer _quickActions;

  @override
  void onInit() {
    super.onInit();
    trayManager.addListener(this);
  }

  @override
  void onClose() {
    _wakeDevicesWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    trayManager.removeListener(this);
    unawaited(trayManager.destroy().then<void>((_) {}, onError: (_) {}));
    super.onClose();
  }

  @override
  void didChangePlatformBrightness() {
    // 只跟系统菜单栏/任务栏外观，不跟应用内手动主题：应用为深色但系统
    // 仍是浅色菜单栏时，白色图标反而会消失。
    unawaited(_updateIcon());
  }

  Future<void> init() async {
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) {
      return;
    }

    WidgetsBinding.instance.addObserver(this);
    await _updateIcon();

    await trayManager.setToolTip('SlimeWorks');

    final nodes = getIt<NodeSettingsService>();
    _quickActions = AppQuickActionPerformer(
      nodes: nodes,
      showWindow: _showWindow,
      navigate: navigateToQuickAction,
      showMessage: showQuickActionMessage,
      refreshShortcuts: _rebuildContextMenu,
      logger: _logger,
    );
    _wakeDevicesWorker = ever(
      nodes.wakeDevices,
      (_) => unawaited(_rebuildContextMenu()),
    );
    await _rebuildContextMenu();
    // 托盘菜单可用后再拦截原生关闭，onWindowClose 才能安全隐藏到托盘。
    await windowManager.setPreventClose(true);
  }

  Future<void> _updateIcon() async {
    // 系统明暗可能在一次 setIcon 途中连续切换；合并为一次最新状态刷新，
    // 避免旧请求后返回把新外观的图标覆盖回去。
    if (_updatingIcon) {
      _iconUpdateQueued = true;
      return;
    }
    _updatingIcon = true;
    try {
      do {
        _iconUpdateQueued = false;
        final brightness =
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        final path = trayIconAssetForBrightness(
          brightness,
          windows: Platform.isWindows,
        );
        if (path == _iconPath) continue;
        try {
          await trayManager.setIcon(path);
          _iconPath = path;
        } catch (error, stackTrace) {
          await _logger.error(
            '更新托盘图标失败: $path',
            error: error,
            stackTrace: stackTrace,
          );
        }
      } while (_iconUpdateQueued);
    } finally {
      _updatingIcon = false;
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (Platform.isMacOS) {
      trayManager.popUpContextMenu();
    } else {
      _showWindow();
    }
  }

  @override
  void onTrayIconRightMouseDown() {
    if (Platform.isWindows) {
      trayManager.popUpContextMenu();
    }
  }

  @override
  void onTrayIconRightMouseUp() {
    if (Platform.isMacOS) {
      trayManager.popUpContextMenu();
    }
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show_window':
        _showWindow();
        break;
      case 'hide_window':
        _hideWindow();
        break;
      case 'exit_app':
        _exitApp();
        break;
      default:
        unawaited(_quickActions.runId(menuItem.key ?? ''));
    }
  }

  Future<void> _rebuildContextMenu() async {
    final actions = buildAppQuickActions(
      getIt<NodeSettingsService>().wakeDevices,
    );
    try {
      await trayManager.setContextMenu(buildSystemTrayMenu(actions));
    } catch (error, stackTrace) {
      await _logger.error('更新托盘菜单失败', error: error, stackTrace: stackTrace);
    }
  }

  Future<void> _showWindow() async {
    await windowManager.show();
    await windowManager.focus();
    getIt<SystemMetricsService>().setBackground(false);
  }

  Future<void> _hideWindow() async {
    getIt<SystemMetricsService>().setBackground(true);
    await windowManager.hide();
  }

  /// 托盘由 GetX 注册；未初始化或已销毁时不需要清理。
  static Future<void> prepareForExitIfRegistered() async {
    if (Get.isRegistered<SystemTrayService>()) {
      await Get.find<SystemTrayService>().prepareForExit();
    }
  }

  /// 所有主动退出路径共用：先停止压缩任务，再移除托盘图标。
  /// `exit()` 和被强杀都不会执行 GetX 的 onClose，漏调 destroy 会留下失效图标。
  Future<void> prepareForExit() async {
    if (_preparingExit) return;
    _preparingExit = true;
    if (getIt.isRegistered<NodeSettingsService>()) {
      await getIt<NodeSettingsService>().shutdownEmbeddedNode();
    }
    if (getIt.isRegistered<CompressionService>()) {
      try {
        final compression = getIt<CompressionService>();
        if (!compression.isRemoteMode && compression.localBackendReady) {
          await compression.shutdownLocal();
        }
      } catch (error) {
        await _logger.error('退出时停止压缩模块失败', error: error);
      }
    }
    _wakeDevicesWorker?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    trayManager.removeListener(this);
    try {
      await trayManager.destroy();
    } catch (error, stackTrace) {
      await _logger.error('退出时销毁托盘图标失败', error: error, stackTrace: stackTrace);
    }
  }

  Future<void> _exitApp() async {
    // 清理残留的 ffmpeg/ffprobe 子进程
    try {
      killAllFfmpegProcesses();
    } catch (_) {}
    try {
      // 正常退出时停止定位模拟和隧道；仅隐藏窗口时不会走到这里。
      locationShutdown();
    } catch (_) {}
    await prepareForExit();
    await windowManager.destroy();
    exit(0);
  }
}
