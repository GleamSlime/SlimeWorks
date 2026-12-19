import 'dart:async';

import 'package:get/get.dart';

import '../node/node_models.dart';
import '../node/node_settings_service.dart';
import 'widget_snapshot_coordinator.dart';

/// 生产环境的响应式订阅集合；协调器只暴露事件入口，不依赖 GetX。
class WidgetStateSubscriptions {
  WidgetStateSubscriptions({
    required NodeSettingsService nodes,
    required RxString power,
    required RxString mijia,
    required RxMap<String, dynamic> powerSummary,
    required RxMap<String, dynamic> powerAggregated,
    required RxList<Map<String, dynamic>> mijiaOverviews,
    required RxBool privacy,
    required WidgetSnapshotCoordinator coordinator,
    RxMap<String, int>? libraryReadingSeconds,
    Duration refreshDebounce = const Duration(seconds: 2),
  }) : _refreshDebounce = refreshDebounce,
       _coordinator = coordinator,
       _subscriptions = <StreamSubscription<dynamic>>[] {
    _subscriptions.addAll([
      nodes.activeNodeId.listen((_) => coordinator.handleNodeChange()),
      nodes.remoteNodes.listen((_) => coordinator.handleRemoteNodesChanged()),
      power.listen((_) => coordinator.handleNodeChange()),
      mijia.listen((_) => coordinator.handleNodeChange()),
      // 页面仅在查询成功后替换这些 Rx 值；合并汇总/图表/列表的连续写入，
      // 让打开页面后的新统计尽快进入 Widget，同时不改变 30 秒兜底轮询。
      powerSummary.listen((_) => _scheduleRefresh('power')),
      powerAggregated.listen((_) => _scheduleRefresh('power')),
      mijiaOverviews.listen((_) => _scheduleRefresh('mijia')),
      if (libraryReadingSeconds != null)
        libraryReadingSeconds.listen((_) => _scheduleRefresh('library')),
      privacy.listen((_) => coordinator.handlePrivacyChanged()),
    ]);
  }

  final WidgetSnapshotCoordinator _coordinator;
  final Duration _refreshDebounce;
  final Map<String, Timer> _refreshTimers = <String, Timer>{};
  final List<StreamSubscription<dynamic>> _subscriptions;

  void _scheduleRefresh(String kind) {
    _refreshTimers[kind]?.cancel();
    _refreshTimers[kind] = Timer(_refreshDebounce, () {
      // 立即刷新会绕过 reload 节流；数据更新本身已由成功事件去抖，
      // 原生 WidgetCenter 仍由协调器的 10 分钟节流保护。
      unawaited(_coordinator.refresh(kind));
    });
  }

  Future<void> dispose() async {
    for (final timer in _refreshTimers.values) {
      timer.cancel();
    }
    _refreshTimers.clear();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}

class GetxWidgetNodeState implements WidgetNodeState {
  GetxWidgetNodeState(this._nodes);

  final NodeSettingsService _nodes;

  @override
  String get activeNodeId => _nodes.activeNodeId.value;

  @override
  String get localNodeName => _nodes.localNodeName.value;

  @override
  int get localNodePort => _nodes.localNodeEffectivePort;

  @override
  String get localAuthCode => _nodes.localNodeAuthCode.value;

  @override
  WidgetNodeEndpoint? get activeNode => _convert(_nodes.activeNode);

  @override
  WidgetNodeEndpoint? nodeById(String id) => _convert(_nodes.getNodeById(id));

  @override
  String effectiveBaseUrl(String id) => _nodes.getNodeEffectiveBaseUrl(id);

  static WidgetNodeEndpoint? _convert(NodeEndpoint? node) {
    if (node == null) return null;
    return WidgetNodeEndpoint(
      id: node.id,
      name: node.name,
      apiBaseUrl: node.apiBaseUrl,
      lanApiBaseUrl: node.lanApiBaseUrl,
      authCode: node.authCode,
    );
  }
}

class RxWidgetSelection implements WidgetSelectionState {
  RxWidgetSelection(this._selectedNodeId);

  final RxString _selectedNodeId;

  @override
  String get selectedNodeId => _selectedNodeId.value;
}

class RxWidgetPrivacy implements WidgetPrivacyState {
  RxWidgetPrivacy(this._privacyMode);

  final RxBool _privacyMode;

  @override
  bool get privacyHidden => _privacyMode.value;
}
