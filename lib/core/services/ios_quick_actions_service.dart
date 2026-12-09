import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

/// iOS 主屏长按快捷菜单（Home Screen Quick Actions）。
///
/// iOS 最多展示 4 个菜单项，而「唤醒设备」是动态列表，所以先按设备顺序占位，
/// 剩余位置再补媒体库 / 书库 / 电力统计。设备超过 4 个时只能出现前 4 个，
/// 这是系统上限，不是漏项。
class IosQuickActionsService {
  IosQuickActionsService(this._nodes) {
    _performer = AppQuickActionPerformer(
      nodes: _nodes,
      // iOS 本身就在前台，没有“先显示主窗口”的步骤。
      showWindow: () async {},
      navigate: navigateToQuickAction,
      showMessage: showQuickActionMessage,
      refreshShortcuts: syncShortcuts,
      logger: _logger,
    );
  }

  static const MethodChannel _channel = MethodChannel('slime_works/quick_actions');
  static const int _maxShortcuts = 4;

  final NodeSettingsService _nodes;
  final Loggers _logger = Loggers(name: 'iOS快捷菜单');
  late final AppQuickActionPerformer _performer;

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

    final actions = buildAppQuickActions(_nodes.wakeDevices).take(_maxShortcuts);
    final items = <Map<String, Object?>>[
      for (final action in actions)
        {
          'id': action.id,
          'title': action.title,
          if (action.subtitle != null) 'subtitle': action.subtitle,
          if (action.icon != null) 'icon': action.icon,
        },
    ];

    try {
      await _channel.invokeMethod<void>('setShortcuts', {'items': items});
    } catch (e, st) {
      await _logger.error('同步主屏快捷菜单失败', error: e, stackTrace: st);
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
      await _logger.error('读取启动快捷菜单失败', error: e, stackTrace: st);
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
    await _performer.runId(id);
  }
}
