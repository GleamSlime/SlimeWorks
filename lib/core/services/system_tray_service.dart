import 'dart:io';

import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_rust/rust/api/location.dart';
import 'package:slime_rust/rust/api/media_collection.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

class SystemTrayService extends GetxService with TrayListener {
  @override
  void onInit() {
    super.onInit();
    trayManager.addListener(this);
  }

  @override
  void onClose() {
    trayManager.removeListener(this);
    trayManager.destroy();
    super.onClose();
  }

  Future<void> init() async {
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) {
      return;
    }

    final String iconPath = Platform.isWindows
        ? 'assets/image/tray/tray_icon.ico'
        : 'assets/image/tray/tray_icon.png';

    await trayManager.setIcon(iconPath);

    await trayManager.setToolTip('SlimeWorks');

    final Menu menu = Menu(
      items: [
        MenuItem(key: 'show_window', label: '显示主窗口'),
        MenuItem.separator(),
        MenuItem(key: 'hide_window', label: '隐藏窗口'),
        MenuItem.separator(),
        MenuItem(key: 'exit_app', label: '退出'),
      ],
    );

    await trayManager.setContextMenu(menu);
    // 托盘菜单可用后再拦截原生关闭，onWindowClose 才能安全隐藏到托盘。
    await windowManager.setPreventClose(true);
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

  Future<void> _exitApp() async {
    // 清理残留的 ffmpeg/ffprobe 子进程
    try {
      killAllFfmpegProcesses();
    } catch (_) {}
    try {
      // 正常退出时停止定位模拟和隧道；仅隐藏窗口时不会走到这里。
      locationShutdown();
    } catch (_) {}
    await windowManager.destroy();
    exit(0);
  }
}
