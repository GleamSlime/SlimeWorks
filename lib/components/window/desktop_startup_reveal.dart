import 'dart:async';

import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '启动窗口');

/// 桌面窗口只在位置恢复且真实首帧完成后显示，避免启动时露出空白原生表面。
class DesktopStartupReveal {
  final Future<void> placementReady;
  final Future<void> Function() firstFrameReady;
  final Future<void> Function() showWindow;
  final Duration placementTimeout;
  final Duration firstFrameTimeout;

  Future<void>? _pending;
  bool _shown = false;

  DesktopStartupReveal({
    required this.placementReady,
    required this.firstFrameReady,
    required this.showWindow,
    this.placementTimeout = const Duration(seconds: 8),
    this.firstFrameTimeout = const Duration(seconds: 12),
  });

  Future<void> showWhenReady() {
    if (_shown) return Future<void>.value();
    return _pending ??= _reveal();
  }

  Future<void> _reveal() async {
    await placementReady.timeout(placementTimeout).catchError((Object _) {});
    await firstFrameReady()
        .timeout(firstFrameTimeout)
        .catchError((Object _) {});
    if (_shown) return;
    _shown = true;
    try {
      await showWindow();
    } catch (error, stackTrace) {
      // 原生兜底仍在；不能让窗口通道异常变成未处理的异步错误。
      await _logger.error('启动首帧后显示窗口失败', error: error, stackTrace: stackTrace);
    }
  }
}
