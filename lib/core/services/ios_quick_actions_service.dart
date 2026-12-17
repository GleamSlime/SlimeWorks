import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

/// iOS 主屏长按快捷菜单（Home Screen Quick Actions）。
///
/// iOS 最多展示 4 个菜单项，顺序为「最近一个定位收藏 → 唤醒设备 →
/// 媒体库 / 书库 / 电力统计」。收藏和设备超过可用位置时只能显示前 4 个，
/// 这是系统上限，不是漏项。
class IosQuickActionsService {
  IosQuickActionsService(
    this._nodes, {
    LocationService Function(String nodeId)? locationServiceFactory,
  }) : _locationServiceFactory =
           locationServiceFactory ??
           ((nodeId) => LocationService(nodeId: nodeId)) {
    _performer = AppQuickActionPerformer(
      nodes: _nodes,
      // iOS 本身就在前台，没有“先显示主窗口”的步骤。
      showWindow: () async {},
      navigate: navigateToQuickAction,
      showMessage: showQuickActionMessage,
      refreshShortcuts: syncShortcuts,
      locationService: _locationServiceFactory,
      resolveNodeId: () => _nodes.resolveNodeSelection(''),
      logger: _logger,
    );
  }

  static const MethodChannel _channel = MethodChannel(
    'slime_works/quick_actions',
  );
  static const int _maxShortcuts = 4;

  final NodeSettingsService _nodes;
  final LocationService Function(String nodeId) _locationServiceFactory;
  final Loggers _logger = Loggers(name: 'iOS快捷菜单');
  late final AppQuickActionPerformer _performer;

  Worker? _wakeDevicesWorker;
  Worker? _activeNodeWorker;
  AppLifecycleListener? _lifecycleListener;
  bool _initialized = false;
  bool _syncing = false;
  bool _syncQueued = false;
  LocationPlace? _favoriteLocation;
  String? _favoriteNodeId;

  @visibleForTesting
  bool Function() platformProbe = () => Platform.isIOS;

  bool get isSupported => platformProbe();

  Future<void> init() async {
    if (!isSupported || _initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler(_onMethodCall);
    // 新增 / 删除 / 改名设备后立即刷新，避免长按菜单里残留已删除的设备
    _wakeDevicesWorker = ever(
      _nodes.wakeDevices,
      (_) => unawaited(syncShortcuts()),
    );
    _activeNodeWorker = ever(_nodes.activeNodeId, (_) {
      _favoriteLocation = null;
      _favoriteNodeId = null;
      unawaited(syncShortcuts());
    });
    // 不再按分钟轮询收藏；节点连接成功由启动首轮/节点切换/回前台触发同步。
    _lifecycleListener = AppLifecycleListener(
      onResume: () => unawaited(syncShortcuts()),
    );

    // 等首帧后再和原生通信：此时 Flutter 引擎与路由都已就绪
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_syncAndHandlePending());
    });
  }

  void dispose() {
    _wakeDevicesWorker?.dispose();
    _activeNodeWorker?.dispose();
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _channel.setMethodCallHandler(null);
  }

  /// 收藏来自当前全局节点；读取失败时保留上一次成功结果，避免网络抖动
  /// 把已有快捷项突然替换掉。
  Future<void> _refreshFavorite() async {
    final nodeId = _nodes.resolveNodeSelection('');
    if (nodeId.isEmpty) {
      _favoriteLocation = null;
      _favoriteNodeId = null;
      return;
    }
    try {
      final places = await _locationServiceFactory(
        nodeId,
      ).history(favoritesOnly: true, limit: 1);
      // 请求期间可能已经切换节点；旧响应的地点 ID 只在原节点有意义，
      // 绝不能写入新节点菜单，否则点击后会把 ID 发给错误的节点。
      if (_nodes.resolveNodeSelection('') != nodeId) return;
      _favoriteNodeId = nodeId;
      _favoriteLocation = places.isEmpty ? null : places.first;
    } catch (error) {
      if (_nodes.resolveNodeSelection('') != nodeId) return;
      _logger.info('同步定位收藏时保留上次菜单: $error');
    }
  }

  /// 把最近使用的一个定位收藏放在唤醒设备之前；原生侧最多取前 4 个。
  Future<void> syncShortcuts() async {
    if (!isSupported) return;
    if (_syncing) {
      _syncQueued = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncQueued = false;
        await _refreshFavorite();
        final nodeId = _nodes.resolveNodeSelection('');
        final favorite = _favoriteNodeId == nodeId ? _favoriteLocation : null;
        final actions = buildAppQuickActions(
          _nodes.wakeDevices,
          favoriteLocation: favorite,
          favoriteNodeId: nodeId,
        ).take(_maxShortcuts);
        final items = <Map<String, Object?>>[
          for (final action in actions)
            {
              'id': action.id,
              'title': action.title,
              if (action.subtitle != null) 'subtitle': action.subtitle,
              if (action.icon != null) 'icon': action.icon,
            },
        ];

        await _channel.invokeMethod<void>('setShortcuts', {'items': items});
        // 同步期间发生的收藏/节点变更再补一轮，避免最后一次更新被吞掉。
      } while (_syncQueued);
    } catch (e, st) {
      await _logger.error('同步主屏快捷菜单失败', error: e, stackTrace: st);
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncAndHandlePending() async {
    try {
      final pending = await _channel.invokeMethod<String>(
        'consumePendingShortcut',
      );
      if (pending != null && pending.isNotEmpty) {
        await _handleShortcut(pending);
      }
    } catch (e, st) {
      await _logger.error('读取启动快捷菜单失败', error: e, stackTrace: st);
    }
    // 先执行冷启动定位指令，再刷新收藏，避免历史请求延迟下发。
    await syncShortcuts();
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
