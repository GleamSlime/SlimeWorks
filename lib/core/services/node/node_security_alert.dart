part of 'node_settings_service.dart';

/// 节点探测状态机与授权失效告警。
///
/// 每次探测递增版本号；节点被删除/禁用/改地址或授权码、以及更新的探测开始时，
/// 旧版本结果直接丢弃，避免恢复后迟到的 401 再次触发安全告警或覆盖新状态。
mixin _NodeSecurityAlert {
  final Map<String, int> _nodeProbeRevisions = <String, int>{};
  final Set<String> _authorizationAlertedNodes = <String>{};

  NodeSettingsService get _node => this as NodeSettingsService;

  int _bumpNodeProbeRevision(String nodeId) {
    final next = (_nodeProbeRevisions[nodeId] ?? 0) + 1;
    _nodeProbeRevisions[nodeId] = next;
    return next;
  }

  bool _isNodeProbeCurrent(
    String nodeId,
    int revision,
    NodeEndpoint snapshot,
  ) {
    if (_nodeProbeRevisions[nodeId] != revision) return false;
    final current = _node.getNodeById(nodeId);
    if (current == null || !current.enabled) return false;
    return current.apiBaseUrl == snapshot.apiBaseUrl &&
        current.lanApiBaseUrl == snapshot.lanApiBaseUrl &&
        current.authCode == snapshot.authCode;
  }

  /// 同一节点只从“正常”切到“授权失效”时发布一次，重复探活不刷屏。
  void _reportAuthorizationFailure(NodeEndpoint node, int revision) {
    if (!_authorizationAlertedNodes.add(node.id)) return;
    NodeFeedback.showAuthorizationFailed(
      nodeId: node.id,
      nodeName: node.name,
      revision: revision,
    );
  }

  /// 从业务请求的 401 补报授权失效；要求节点配置仍是请求发出时的那份。
  void _reportAuthorizationFailureFromObservation(
    NodeEndpoint observed, {
    int? revision,
  }) {
    final current = _node.getNodeById(observed.id);
    if (current == null || !current.enabled) return;
    if (current.apiBaseUrl != observed.apiBaseUrl ||
        current.lanApiBaseUrl != observed.lanApiBaseUrl ||
        current.authCode != observed.authCode) {
      return;
    }
    if (_authorizationAlertedNodes.contains(current.id)) return;
    final effectiveRevision = revision ?? _bumpNodeProbeRevision(current.id);
    _reportAuthorizationFailure(current, effectiveRevision);
  }

  /// 授权恢复或配置变化后清理告警；[invalidatePending] 同时让在途旧探测失效。
  void _clearAuthorizationAlert(
    String nodeId, {
    bool invalidatePending = false,
  }) {
    final wasAlerted = _authorizationAlertedNodes.remove(nodeId);
    if (!wasAlerted && !invalidatePending) return;
    final revision = _bumpNodeProbeRevision(nodeId);
    if (wasAlerted) {
      NodeFeedback.clearAuthorizationFailed(nodeId: nodeId, revision: revision);
    }
  }

  Future<void> checkNodeConnectivity(String nodeId) async {
    if (MockMode.enabled) return;
    final node = _node.getNodeById(nodeId);
    if (node == null) {
      _clearAuthorizationAlert(nodeId, invalidatePending: true);
      return;
    }
    if (!node.enabled) {
      _node.nodeConnectivity[nodeId] = false;
      _node.nodeConnectivityError[nodeId] = '节点已禁用';
      NodeFeedback.clearUnavailable(nodeId);
      _clearAuthorizationAlert(nodeId, invalidatePending: true);
      return;
    }
    final snapshot = node;
    final revision = _bumpNodeProbeRevision(nodeId);
    _node._circuitBreakedNodes.remove(nodeId);
    final trace = TimingTrace('节点探测', scope: node.name);

    // LAN 与 WAN 并发探：串行时「LAN 地址已失效」这一最常见的场景要把快速档超时
    // 完整付一遍才轮到 WAN，节点看起来就是慢半拍。
    final bases = <String>{
      if (node.lanApiBaseUrl != null && node.lanApiBaseUrl!.isNotEmpty)
        node.lanApiBaseUrl!,
      node.apiBaseUrl,
    }.toList(growable: false);
    final results = await Future.wait(
      bases.map(
        (base) => _node._probeNodeUrl(
          base,
          timeout: NodeSettingsService._probeFastTimeout,
        ),
      ),
    );
    trace.lap('快速档(${results.length}路并发)');
    if (!_isNodeProbeCurrent(nodeId, revision, snapshot)) {
      trace.end(note: '旧探测已丢弃');
      return;
    }

    // 任一路通了就算在线；没通的那一路不表态，不当失败证据。
    if (results.contains(_ProbeResult.ok)) {
      // bases 是 LAN 先、WAN 后，取第一个应答的就是「LAN 能用就用 LAN」。
      _node._nodeAnsweredBase[nodeId] = bases[results.indexOf(_ProbeResult.ok)];
      _node.nodeConnectivity[nodeId] = true;
      _node.nodeConnectivityError[nodeId] = '';
      NodeFeedback.clearUnavailable(nodeId);
      _clearAuthorizationAlert(nodeId);
      trace.end();
      return;
    }

    // 401 说明节点在线、只是码不对：不熔断，改完授权码刷新即可恢复
    if (results.contains(_ProbeResult.unauthorized)) {
      _node.nodeConnectivity[nodeId] = false;
      _node.nodeConnectivityError[nodeId] = '授权码错误，请核对节点授权码';
      NodeFeedback.clearUnavailable(nodeId);
      _reportAuthorizationFailure(snapshot, revision);
      trace.end();
      return;
    }

    // 两个地址在快速档都没回：先别判死。节点可能只是忙（正在解压刚上传的归档、
    // 批量生成缩略图），也可能只是 Wi-Fi 抖了一下——一次抖动就熔断要用户手动重试，代价太不对称。
    // 确认档只放宽到 1.5s 并只跑一轮，避免把启动/保存路径拖成秒级阻塞。
    final confirmed = await _node._reprobeNode(snapshot);
    trace.lap('确认档');
    if (!_isNodeProbeCurrent(nodeId, revision, snapshot)) {
      trace.end(note: '旧探测已丢弃');
      return;
    }
    if (confirmed == _ProbeResult.ok) {
      _node.nodeConnectivity[nodeId] = true;
      _node.nodeConnectivityError[nodeId] = '';
      NodeFeedback.clearUnavailable(nodeId);
      _clearAuthorizationAlert(nodeId);
      trace.end();
      return;
    }
    if (confirmed == _ProbeResult.unauthorized) {
      _node.nodeConnectivity[nodeId] = false;
      _node.nodeConnectivityError[nodeId] = '授权码错误，请核对节点授权码';
      NodeFeedback.clearUnavailable(nodeId);
      _reportAuthorizationFailure(snapshot, revision);
      trace.end();
      return;
    }

    final wasAvailable = _node.nodeConnectivity[nodeId] == true;
    _node.nodeConnectivity[nodeId] = false;
    _node.nodeConnectivityError[nodeId] = '节点不可达';
    if (wasAvailable) {
      NodeFeedback.showUnavailable(nodeId: nodeId, nodeName: node.name);
    }
    _node._circuitBreakedNodes.add(nodeId);
    trace.end(note: '判定熔断');
    _node._logger.info(
      '节点已熔断: ${node.name}（快速档+确认档均无响应 | LAN=${node.lanApiBaseUrl} WAN=${node.apiBaseUrl}）',
    );
  }
}
