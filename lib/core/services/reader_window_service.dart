import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'reader_window_protocol.dart';

abstract class ReaderWindowHandle {
  String get id;
  String get arguments;
  Future<void> show();
  Future<void> hide();
  Future<void> requestClose();
}

abstract class ReaderDesktopWindow {
  Future<void> setAlwaysOnTop(bool value);
  Future<void> setTitle(String title);
  Future<void> setMinimumSize(Size size);
  Future<void> setSize(Size size);
  Future<void> setPreventClose(bool value);
  Future<void> hide();
  Future<void> close();
}

abstract class ReaderWindowTransport {
  bool get isSupported;
  Future<ReaderWindowHandle> create(ReaderWindowPayload payload);

  /// 隐藏主窗口和全部独立阅读窗，避免当前浮窗消失后主窗口重新抢到焦点。
  Future<void> hideAllWindows();

  ReaderDesktopWindow get currentDesktop;
}

class _PluginWindowHandle implements ReaderWindowHandle {
  _PluginWindowHandle(this._controller);

  final WindowController _controller;

  @override
  String get id => _controller.windowId;

  @override
  String get arguments => _controller.arguments;

  @override
  Future<void> show() => _controller.show();

  @override
  Future<void> hide() => _controller.hide();

  @override
  Future<void> requestClose() =>
      _controller.invokeMethod<void>('reader-window-close');
}

class _PluginDesktopWindow implements ReaderDesktopWindow {
  @override
  Future<void> setAlwaysOnTop(bool value) =>
      windowManager.setAlwaysOnTop(value);

  @override
  Future<void> setTitle(String title) => windowManager.setTitle(title);

  @override
  Future<void> setMinimumSize(Size size) => windowManager.setMinimumSize(size);

  @override
  Future<void> setSize(Size size) => windowManager.setSize(size);

  @override
  Future<void> setPreventClose(bool value) =>
      windowManager.setPreventClose(value);

  @override
  Future<void> hide() => windowManager.hide();

  @override
  Future<void> close() => windowManager.close();
}

class _PluginWindowTransport implements ReaderWindowTransport {
  @override
  bool get isSupported => Platform.isMacOS;

  @override
  Future<ReaderWindowHandle> create(ReaderWindowPayload payload) async {
    final controller = await WindowController.create(
      WindowConfiguration(
        arguments: jsonEncode(payload.toJson()),
        hiddenAtLaunch: true,
      ),
    );
    return _PluginWindowHandle(controller);
  }

  @override
  Future<void> hideAllWindows() {
    // NSApp.hide(nil) 一次隐藏本应用全部窗口，包括主窗口和其他阅读引擎。
    return const MethodChannel(
      kAppWindowVisibilityChannel,
    ).invokeMethod<void>(kHideAllWindowsMethod);
  }

  @override
  ReaderDesktopWindow get currentDesktop => _PluginDesktopWindow();
}

/// 独立阅读窗的唯一入口。主窗口负责查找/创建，第二引擎负责当前窗口配置。
class ReaderWindowService {
  ReaderWindowService({ReaderWindowTransport? transport})
    : _transport = transport ?? _PluginWindowTransport();

  static const Size initialSize = Size(480, 720);
  static const Size minimumSize = Size(360, 480);
  static const int maxOpenWindows = 3;

  final ReaderWindowTransport _transport;
  // Map 的插入顺序即最近使用顺序，末尾是最近打开/复用的窗口。
  final Map<String, ReaderWindowHandle> _opened = {};
  ReaderWindowHandle? _current;
  bool _closeRequested = false;

  bool get isSupported => _transport.isSupported;
  bool get closeRequested => _closeRequested;

  void attachCurrentWindow(ReaderWindowHandle window) {
    _current = window;
  }

  Future<ReaderWindowHandle?> openReader(ReaderWindowPayload payload) async {
    if (!_transport.isSupported) return null;
    final existing = _opened[payload.windowId];
    if (existing != null) {
      try {
        await existing.show();
        _opened.remove(payload.windowId);
        _opened[payload.windowId] = existing;
        return existing;
      } on PlatformException {
        // 窗口若已被系统销毁，旧 controller 会失效；移除后重建一个。
        _opened.remove(payload.windowId);
      }
    }
    final window = await _transport.create(payload);
    _opened[payload.windowId] = window;
    while (_opened.length > maxOpenWindows) {
      final oldestKey = _opened.keys.first;
      final oldest = _opened.remove(oldestKey);
      if (oldest != null) await _closeSafely(oldest);
    }
    return window;
  }

  Future<void> _closeSafely(ReaderWindowHandle window) async {
    try {
      await window.requestClose();
    } on Exception {
      // 第二引擎尚未注册处理器或已退出时，至少隐藏窗口，避免继续占用可见资源。
      try {
        await window.hide();
      } on Exception {
        // 已失效的窗口无需保留句柄。
      }
    }
  }

  Future<void> configureCurrentReader({bool firstLaunch = true}) async {
    await _transport.currentDesktop.setAlwaysOnTop(true);
    // 保留原生标题栏与红绿灯按钮，只清空“悬浮阅读”标题文字。
    await _transport.currentDesktop.setTitle('');
    await _transport.currentDesktop.setPreventClose(true);
    await _transport.currentDesktop.setMinimumSize(minimumSize);
    if (firstLaunch) {
      await _transport.currentDesktop.setSize(initialSize);
    }
    await _current?.show();
  }

  Future<void> hideCurrentReader() async {
    final current = _current;
    if (current != null) {
      await current.hide();
      return;
    }
    await _transport.currentDesktop.hide();
  }

  Future<void> hideAllWindows() => _transport.hideAllWindows();

  /// 仅用于 LRU 淘汰：走真实关闭流程，不能触发“关闭即隐藏”。
  Future<void> closeCurrentReader() async {
    _closeRequested = true;
    await _transport.currentDesktop.setPreventClose(false);
    await _transport.currentDesktop.close();
  }
}
