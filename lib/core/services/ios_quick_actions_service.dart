import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/routes/app_routes.dart' show goRouter, navigatorKey;
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

/// iOS 主屏长按快捷菜单（Home Screen Quick Actions）。
///
/// iOS 最多展示 4 个菜单项，而「唤醒设备」是动态列表，所以先按设备顺序占位，
/// 剩余位置再补媒体库 / 书库 / 电力统计。设备超过 4 个时只能出现前 4 个，
/// 这是系统上限，不是漏项。
class IosQuickActionsService {
  IosQuickActionsService(this._nodes);

  static const MethodChannel _channel = MethodChannel('slime_works/quick_actions');
  static const int _maxShortcuts = 4;
  static const String _wakePrefix = 'wake:';

  final NodeSettingsService _nodes;
  final Loggers _logger = Loggers(name: 'iOS快捷菜单');

  Worker? _wakeDevicesWorker;
  bool _initialized = false;

  bool get isSupported => Platform.isIOS;

  Future<void> init() async {
    if (!isSupported || _initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler(_onMethodCall);
    // 新增 / 删除 / 改名设备后立即刷新，避免长按菜单里残留已删除的设备
    _wakeDevicesWorker = ever(
      _nodes.wakeDevices,
      (_) => unawaited(syncShortcuts()),
    );

    // 等首帧后再和原生通信：此时 Flutter 引擎与路由都已就绪
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_syncAndHandlePending());
    });
  }

  void dispose() {
    _wakeDevicesWorker?.dispose();
    _channel.setMethodCallHandler(null);
  }

  /// 把当前唤醒设备与固定入口写给原生侧（原生侧最多取前 4 个）
  Future<void> syncShortcuts() async {
    if (!isSupported) return;

    final items = <Map<String, Object?>>[];
    for (final device in _nodes.wakeDevices) {
      if (items.length >= _maxShortcuts) break;
      items.add({
        'id': '$_wakePrefix${device.id}',
        'title': device.name,
        'subtitle': device.mac,
        'icon': 'play',
      });
    }
    for (final fixed in _fixedShortcuts) {
      if (items.length >= _maxShortcuts) break;
      items.add({'id': fixed.id, 'title': fixed.title, 'icon': fixed.icon});
    }

    try {
      await _channel.invokeMethod<void>('setShortcuts', {'items': items});
    } catch (e, st) {
      _logger.error('同步主屏快捷菜单失败', error: e, stackTrace: st);
    }
  }

  Future<void> _syncAndHandlePending() async {
    await syncShortcuts();
    try {
      final pending = await _channel.invokeMethod<String>('consumePendingShortcut');
      if (pending != null && pending.isNotEmpty) {
        await _handleShortcut(pending);
      }
    } catch (e, st) {
      _logger.error('读取启动快捷菜单失败', error: e, stackTrace: st);
    }
  }

  Future<void> _onMethodCall(MethodCall call) async {
    if (call.method != 'shortcut') return;
    final id = call.arguments;
    if (id is String && id.isNotEmpty) {
      await _handleShortcut(id);
    }
  }

  Future<void> _handleShortcut(String id) async {
    _logger.info('主屏快捷菜单触发: $id');

    if (id.startsWith(_wakePrefix)) {
      await _wakeDevice(id.substring(_wakePrefix.length));
      return;
    }

    switch (id) {
      case 'route:media-library':
        _navigate('/collection/picture');
        break;
      case 'route:book-library':
        _navigate('/collection/library');
        break;
      case 'route:power-stats':
        _navigate('/power-stats');
        break;
      default:
        _logger.info('未知的快捷菜单项: $id');
    }
  }

  Future<void> _wakeDevice(String deviceId) async {
    final device = _nodes.getWakeDeviceById(deviceId);
    if (device == null) {
      _showMessage('该唤醒设备已不存在');
      await syncShortcuts();
      return;
    }

    try {
      final report = await _nodes.wakeDevice(device.id);
      _showMessage('${device.name} ${report.summary}');
    } catch (e) {
      _logger.error('快捷菜单唤起设备失败: ${device.name}', error: e);
      _showMessage('唤起 ${device.name} 失败');
    }
  }

  void _navigate(String path) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      goRouter.go(path);
    });
  }

  void _showMessage(String text) {
    final context = navigatorKey.currentContext;
    if (context == null) {
      _logger.info(text);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
  }
}

class _FixedShortcut {
  const _FixedShortcut(this.id, this.title, this.icon);

  final String id;
  final String title;
  final String icon;
}

const List<_FixedShortcut> _fixedShortcuts = [
  _FixedShortcut('route:media-library', '媒体库', 'search'),
  _FixedShortcut('route:book-library', '书库', 'bookmark'),
  _FixedShortcut('route:power-stats', '电力统计', 'time'),
];
