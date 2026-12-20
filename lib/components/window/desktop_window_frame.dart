import 'dart:io';

import 'package:window_manager/window_manager.dart';

import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '窗口外框');

/// Windows 桌面窗口外框模式：窄屏移动端全出血，宽屏桌面维持现有外观。
///
/// `window_manager` 的 `TitleBarStyle.hidden` 会为边缘拖拽缩放在 Windows 上
/// 预留左/右/下各 8px 的透明非客户区；系统任务栏缩略图会把整块窗口连透明区域
/// 一起截进来，显示成白边。窄屏移动端切到 frameless 并显式开启 DWM 阴影，让
/// Flutter 内容铺满窗口边界，圆角与阴影交给系统（Windows 11 走 DWM 圆角，
/// Windows 10 为直角）；宽屏桌面恢复原隐藏标题栏模式，外观不变。
class DesktopWindowFrame {
  DesktopWindowFrame._();

  /// 测试里模拟 Windows 平台，避免非 Windows CI 走不到平台通道分支。
  static bool? debugForceWindowsForTest;

  static bool? _lastFullBleed;

  static bool get _isWindows => debugForceWindowsForTest ?? Platform.isWindows;

  /// 按当前是否为窄屏移动模式同步窗口外框；仅 Windows 生效。
  static Future<void> sync({required bool narrowMobile}) async {
    if (!_isWindows) return;
    if (_lastFullBleed == narrowMobile) return;
    _lastFullBleed = narrowMobile;
    try {
      if (narrowMobile) {
        await windowManager.setAsFrameless();
        await windowManager.setHasShadow(true);
      } else {
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
        // 恢复隐藏标题栏会清掉 DWM 材质扩展，磨砂桌面模式需要重新挂回。
        await WindowsBackdrop.reapply();
      }
    } catch (error, stackTrace) {
      _lastFullBleed = null;
      await _logger.error(
        '同步 Windows 窗口外框模式失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// 测试隔离：清掉缓存与平台覆盖。
  static void debugResetForTest() {
    _lastFullBleed = null;
    debugForceWindowsForTest = null;
  }
}
