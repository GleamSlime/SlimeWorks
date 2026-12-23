import 'dart:async';

import 'package:flutter/foundation.dart';

import '../node/node_transport.dart';
import 'widget_bridge.dart';
import 'widget_snapshot.dart';
import 'widget_snapshot_fetcher.dart';

export 'widget_snapshot_fetcher.dart';

/// 协调器只依赖最小状态端口，便于单元测试，也避免把页面服务拉入测试。
abstract interface class WidgetNodeState {
  String get activeNodeId;
  String get localNodeName;
  int get localNodePort;
  String get localAuthCode;
  WidgetNodeEndpoint? get activeNode;
  WidgetNodeEndpoint? nodeById(String id);
  String effectiveBaseUrl(String id);
}

class WidgetNodeEndpoint {
  const WidgetNodeEndpoint({
    required this.id,
    required this.name,
    required this.apiBaseUrl,
    this.lanApiBaseUrl,
    this.authCode = '',
  });

  final String id;
  final String name;
  final String apiBaseUrl;
  final String? lanApiBaseUrl;
  final String authCode;

  String get effectiveApiBaseUrl =>
      lanApiBaseUrl?.isNotEmpty == true ? lanApiBaseUrl! : apiBaseUrl;
}

abstract interface class WidgetSelectionState {
  String get selectedNodeId;
}

abstract interface class WidgetPrivacyState {
  bool get privacyHidden;
}

/// 主 App → 共享容器/Keychain 的唯一编排点。
///
/// 切换节点严格按 clear → sync credential → update 执行，因为原生 clear
/// 会删除 Widget service 的全部 Keychain 项。
class WidgetSnapshotCoordinator {
  WidgetSnapshotCoordinator({
    required WidgetNodeState nodes,
    required WidgetSelectionState power,
    required WidgetSelectionState mijia,
    required WidgetPrivacyState prefs,
    required WidgetBridge bridge,
    required WidgetSnapshotFetcher fetcher,
    DateTime Function()? clock,
    bool? isIOS,
    this.reloadThrottle = const Duration(minutes: 1),
  }) : _nodes = nodes,
       _power = power,
       _mijia = mijia,
       _prefs = prefs,
       _bridge = bridge,
       _fetcher = fetcher,
       _clock = clock ?? DateTime.now,
       _isIOS = isIOS ?? defaultTargetPlatform == TargetPlatform.iOS;

  static const List<String> kinds = kWidgetSnapshotKinds;

  final WidgetNodeState _nodes;
  final WidgetSelectionState _power;
  final WidgetSelectionState _mijia;
  final WidgetPrivacyState _prefs;
  final WidgetBridge _bridge;
  final WidgetSnapshotFetcher _fetcher;
  final DateTime Function() _clock;
  final bool _isIOS;
  final Duration reloadThrottle;

  final Map<String, Map<String, dynamic>> _snapshots = {};
  final Map<String, DateTime> _lastReloadAt = {};
  final Map<String, Future<void>> _inFlight = {};
  final Map<String, String> _inFlightNode = {};
  final Map<String, int> _inFlightEpoch = {};
  final Map<String, String> _lastNodeByKind = {};
  final Set<String> _knownNodeIds = <String>{};
  final Set<String> _removedNodeIds = <String>{};
  final Map<String, String> _lastRemoteNodeSignature = <String, String>{};
  final Map<String, int> _requestEpochByKind = <String, int>{};
  bool _started = false;
  bool _disposed = false;
  bool _privacyHidden = false;

  static String _remoteNodeSignature(WidgetNodeEndpoint node) =>
      '${node.effectiveApiBaseUrl}|${node.lanApiBaseUrl ?? ''}|${node.authCode}';

  String _resolvedNodeId(String kind) {
    // 与 NodeSettingsService.resolveNodeSelection 同口径：全局远程节点优先，
    // 本机模式才保留页面自己的记忆节点。
    final global = _nodes.activeNodeId;
    if (global.isNotEmpty) return global;
    // 书库没有页面级节点记忆，本机模式固定取本机。
    if (kind == 'library') return '';
    return kind == 'power' ? _power.selectedNodeId : _mijia.selectedNodeId;
  }

  bool _isLocal(String nodeId) => nodeId.isEmpty;

  Future<void> start({Future<void> Function()? onResume}) async {
    if (_started || _disposed) return;
    _started = true;
    _privacyHidden = _prefs.privacyHidden;
    for (final kind in kinds) {
      final nodeId = _resolvedNodeId(kind);
      _lastNodeByKind[kind] = nodeId;
      if (nodeId.isNotEmpty) {
        final node = _nodes.nodeById(nodeId);
        if (node != null) {
          _knownNodeIds.add(nodeId);
          _lastRemoteNodeSignature[nodeId] = _remoteNodeSignature(node);
        }
      }
    }
    final previousNodeIds = await _bridge.getNodeIds();
    if (previousNodeIds != null) {
      var nodeChangedWhileStopped = false;
      for (final kind in kinds) {
        final expected = _nodeAccount(_resolvedNodeId(kind));
        if (previousNodeIds[kind] != expected) nodeChangedWhileStopped = true;
      }
      if (nodeChangedWhileStopped) {
        await _bridge.clearSnapshots();
        _snapshots.clear();
      }
    }
    await _syncAllNodeConfigurations();
    await refreshAll(immediate: true);
  }

  /// 节点 active/remoteNodes/页面选择变化的统一入口；适配器可做去抖。
  Future<void> handleNodeChange() async {
    if (_disposed) return;
    final changedKinds = <String>{};
    for (final kind in kinds) {
      final next = _resolvedNodeId(kind);
      if (_lastNodeByKind[kind] != null && _lastNodeByKind[kind] != next) {
        changedKinds.add(kind);
        _requestEpochByKind[kind] = (_requestEpochByKind[kind] ?? 0) + 1;
        _removedNodeIds.clear();
      }
      _lastNodeByKind[kind] = next;
    }

    if (changedKinds.isNotEmpty) {
      await _bridge.clearSnapshots();
      _snapshots.clear();
      await _pushSnapshots();
      for (final kind in changedKinds) {
        for (final reload in WidgetReloadKind.fromSnapshotKind(kind)) {
          await _bridge.reloadKind(reload);
        }
      }
    }
    // 每个 kind 单独下发节点；同一节点的重复摘要由原生幂等覆盖。
    await _syncAllNodeConfigurations();
    // 仅刷新节点选择确实发生变化的类型，其他快照保持已有缓存。
    if (changedKinds.isNotEmpty) {
      await Future.wait(
        changedKinds.map((kind) => refresh(kind, immediate: true)),
      );
    }
  }

  Future<void> handleRemoteNodesChanged() async {
    if (_disposed) return;
    var removedSelection = false;
    final changedKinds = <String>{};
    final signatures = <String, String>{};
    for (final kind in kinds) {
      final nodeId = _resolvedNodeId(kind);
      if (nodeId.isEmpty) continue;
      final selectionKey = '$kind\n$nodeId';
      final node = _nodes.nodeById(nodeId);
      if (node != null) {
        _knownNodeIds.add(nodeId);
        _removedNodeIds.remove(selectionKey);
        final signature = _remoteNodeSignature(node);
        if (_lastRemoteNodeSignature[nodeId] != signature) {
          changedKinds.add(kind);
        }
        signatures[nodeId] = signature;
        continue;
      }
      // 只处理“曾经确认存在，随后消失”的节点，避免启动时列表尚未加载
      // 就误删缓存。同一个节点可同时服务电力和米家，必须按 kind 分别失效。
      if (_knownNodeIds.contains(nodeId) && _removedNodeIds.add(selectionKey)) {
        _snapshots.remove(kind);
        _requestEpochByKind[kind] = (_requestEpochByKind[kind] ?? 0) + 1;
        changedKinds.add(kind);
        removedSelection = true;
      }
    }
    _lastRemoteNodeSignature
      ..clear()
      ..addAll(signatures);
    if (removedSelection) {
      await _bridge.clearSnapshots();
      await _pushSnapshots();
    }
    await _syncAllNodeConfigurations();
    if (changedKinds.isNotEmpty) {
      await Future.wait(
        changedKinds.map((kind) => refresh(kind, immediate: true)),
      );
    }
  }

  Future<void> handlePrivacyChanged() async {
    if (_disposed) return;
    _privacyHidden = _prefs.privacyHidden;
    // 不重新拉取：隐私切换必须立即遮盖已有缓存，且不得在后台网络被禁止时卡住。
    await _pushSnapshots();
    await _bridge.reloadKind(null);
  }

  /// App 回到前台时主动刷新三类快照，让桌面/主屏小组件拿到最新状态；
  /// 后台期间仍不做任何轮询。
  Future<void> handleAppResumed() async {
    if (_disposed || !_started) return;
    await refreshAll(immediate: true);
  }

  Future<void> refreshAll({bool immediate = false}) async {
    if (_disposed) return;
    await Future.wait(kinds.map((kind) => refresh(kind, immediate: immediate)));
  }

  Future<void> refresh(String kind, {bool immediate = false}) {
    if (_disposed) return Future<void>.value();
    final nodeId = _resolvedNodeId(kind);
    if (nodeId.isNotEmpty && _nodes.nodeById(nodeId) != null) {
      _knownNodeIds.add(nodeId);
    }
    final epoch = _requestEpochByKind[kind] ?? 0;
    final existing = _inFlight[kind];
    if (existing != null &&
        _inFlightNode[kind] == nodeId &&
        _inFlightEpoch[kind] == epoch) {
      return existing;
    }

    late final Future<void> future;
    future = _refreshKind(kind, immediate: immediate).whenComplete(() {
      if (identical(_inFlight[kind], future)) {
        _inFlight.remove(kind);
        _inFlightNode.remove(kind);
        _inFlightEpoch.remove(kind);
      }
    });
    _inFlight[kind] = future;
    _inFlightNode[kind] = nodeId;
    _inFlightEpoch[kind] = epoch;
    return future;
  }

  Future<void> _refreshKind(String kind, {required bool immediate}) async {
    final nodeId = _resolvedNodeId(kind);
    final local = _isLocal(nodeId);
    final epoch = _requestEpochByKind[kind] ?? 0;
    _lastNodeByKind[kind] = nodeId;
    try {
      final snapshot = await _fetcher.fetch(
        kind: kind,
        nodeId: nodeId,
        local: local,
      );
      if (_disposed ||
          _resolvedNodeId(kind) != nodeId ||
          (_requestEpochByKind[kind] ?? 0) != epoch) {
        return;
      }
      final normalized = sanitizeWidgetSnapshot(snapshot);
      normalized.remove('refresh_error');
      normalized['stale'] = false;
      _snapshots[kind] = normalized;
    } catch (error) {
      if (_disposed ||
          _resolvedNodeId(kind) != nodeId ||
          (_requestEpochByKind[kind] ?? 0) != epoch) {
        return;
      }
      final previous = _snapshots[kind];
      if (previous != null) {
        previous['stale'] = true;
        previous['refresh_error'] = WidgetSnapshotFetchException.classify(
          error,
        );
      } else {
        _snapshots[kind] = <String, dynamic>{
          'schema_version': kWidgetSnapshotSchemaVersion,
          'kind': kind,
          'generated_at': _clock().millisecondsSinceEpoch ~/ 1000,
          'state': 'unavailable',
          'stale': true,
          'refresh_error': WidgetSnapshotFetchException.classify(error),
          'data': const <String, dynamic>{},
        };
      }
    }

    await _pushSnapshots();
    await _maybeReload(kind, immediate: immediate);
  }

  Future<void> _maybeReload(String kind, {required bool immediate}) async {
    final now = _clock();
    final last = _lastReloadAt[kind];
    if (!immediate && last != null && now.difference(last) < reloadThrottle) {
      return;
    }
    _lastReloadAt[kind] = now;
    for (final reload in WidgetReloadKind.fromSnapshotKind(kind)) {
      await _bridge.reloadKind(reload);
    }
  }

  static String _nodeAccount(String nodeId) =>
      nodeId.isEmpty ? 'local' : nodeId;

  Future<void> _syncAllNodeConfigurations() async {
    for (final kind in kinds) {
      await _syncCredential(nodeId: _resolvedNodeId(kind));
    }
    // 同一份 bundle 写入按 kind 区分的节点，供 Extension 分别后台刷新。
    await _pushSnapshots();
  }

  Future<void> _syncCredential({required String nodeId}) async {
    final node = nodeId.isEmpty ? null : _nodes.nodeById(nodeId);
    final authCode = nodeId.isEmpty
        ? _nodes.localAuthCode
        : (node?.authCode ?? '');
    final credentialId = _nodeAccount(nodeId);
    final digest = authCode.isEmpty ? '' : NodeAuth.digest(authCode);
    await _bridge.syncNodeCredential(nodeId: credentialId, digest: digest);
  }

  Map<String, dynamic> _nodePayload(String kind, String nodeId) {
    final account = _nodeAccount(nodeId);
    // 名称和 URL 也属于可识别信息：隐私态不发布，但保留随机节点 id
    // 用于启动时核对缓存归属（id 不是展示内容，也不是凭据）。
    if (_privacyHidden) {
      return <String, dynamic>{
        'id': account,
        'name': '',
        'base_url': '',
        'candidate_base_urls': const <String>[],
        'is_local': nodeId.isEmpty,
        'auth_required': true,
      };
    }
    if (nodeId.isEmpty) {
      final loopback = 'http://127.0.0.1:${_nodes.localNodePort}';
      return <String, dynamic>{
        'id': account,
        'name': _nodes.localNodeName,
        // iOS 本机模式的 127.0.0.1 是手机自身，不能作为后台节点地址。
        'base_url': _isIOS ? '' : loopback,
        'candidate_base_urls': _isIOS ? const <String>[] : <String>[loopback],
        'is_local': true,
        'auth_required': _nodes.localAuthCode.isNotEmpty,
      };
    }

    final node = _nodes.nodeById(nodeId) ?? _nodes.activeNode;
    if (node == null || node.id != nodeId) {
      return <String, dynamic>{
        'id': account,
        'name': '',
        'base_url': '',
        'candidate_base_urls': const <String>[],
        'is_local': false,
        'auth_required': true,
      };
    }
    final bases = <String>{
      _nodes.effectiveBaseUrl(node.id),
      node.effectiveApiBaseUrl,
      node.lanApiBaseUrl ?? '',
      node.apiBaseUrl,
    }..removeWhere((value) => value.isEmpty);
    return <String, dynamic>{
      'id': node.id,
      'name': node.name,
      'base_url': bases.isEmpty ? '' : bases.first,
      'candidate_base_urls': bases.toList(growable: false),
      'is_local': false,
      'auth_required': node.authCode.isNotEmpty,
    };
  }

  Future<void> _pushSnapshots() async {
    Map<String, dynamic>? visible(String kind) {
      final raw = _snapshots[kind];
      if (raw == null) return null;
      if (_privacyHidden) return buildPrivateWidgetSnapshot(raw);
      return sanitizeWidgetSnapshot(raw);
    }

    await _bridge.updateSnapshots(
      power: visible('power'),
      mijia: visible('mijia'),
      library: visible('library'),
      nodes: <String, Map<String, dynamic>>{
        for (final kind in kinds)
          kind: _nodePayload(kind, _resolvedNodeId(kind)),
      },
      privacyHidden: _privacyHidden,
    );
  }

  /// 仅在用户打开设备统计页时按当前 did 获取一次；不枚举、不逐台轮询。
  /// 返回 (did, 已脱敏/校验的快照)，隐私态不请求也不发布。
  Future<(String, String, Map<String, dynamic>)?> fetchDeviceSnapshot(
    String did,
  ) async {
    if (_disposed || did.isEmpty || _privacyHidden) return null;
    final nodeId = _resolvedNodeId('mijia');
    try {
      final raw = await _fetcher.fetch(
        kind: 'mijia',
        nodeId: nodeId,
        local: _isLocal(nodeId),
        did: did,
      );
      // await 期间节点或隐私可能变化；旧响应不得写入新节点缓存。
      if (_disposed ||
          _privacyHidden ||
          _resolvedNodeId('mijia') != nodeId) {
        return null;
      }
      final snapshot = sanitizeWidgetSnapshot(raw);
      if (snapshot['state'] == 'device_unavailable') return null;
      return (did, _nodeAccount(nodeId), snapshot);
    } catch (_) {
      return null;
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
  }
}
