/// 节点 `/node/call` 累计统计的一次速率快照。
class NodeCallRateSnapshot {
  const NodeCallRateSnapshot({
    required this.supported,
    required this.requestsTotal,
    required this.requestDelta,
    required this.rxKbps,
    required this.txKbps,
  });

  /// 旧节点没有累计字段时为 false，界面应显示不可用而不是 0。
  final bool supported;
  final int requestsTotal;
  final int requestDelta;

  /// 节点响应体字节换算的下行速率（KB/s）。
  final double rxKbps;

  /// 节点请求体字节换算的上行速率（KB/s）。
  final double txKbps;
}

/// 将节点累计请求/字节转换为速率，并在节点重启或切换后重置基线。
///
/// 每个节点应使用独立实例；切换节点时调用 [reset]，防止把 A 的基线用于 B。
class NodeCallRateTracker {
  int _lastRequests = 0;
  int _lastUplink = 0;
  int _lastDownlink = 0;
  DateTime? _lastSampleAt;
  bool _hasBaseline = false;

  void reset() {
    _hasBaseline = false;
    _lastSampleAt = null;
    _lastRequests = 0;
    _lastUplink = 0;
    _lastDownlink = 0;
  }

  NodeCallRateSnapshot? update(
    Map<String, dynamic> data, {
    required DateTime now,
  }) {
    final rawRequests = data['node_requests_total'];
    final rawUplink = data['node_uplink_bytes'];
    final rawDownlink = data['node_downlink_bytes'];
    if (rawRequests is! num || rawUplink is! num || rawDownlink is! num) {
      reset();
      return null;
    }

    final requests = rawRequests.toInt();
    final uplink = rawUplink.toInt();
    final downlink = rawDownlink.toInt();
    if (requests < 0 || uplink < 0 || downlink < 0) {
      reset();
      return null;
    }

    final previousAt = _lastSampleAt;
    final elapsedSeconds = previousAt == null
        ? 0.0
        : now.difference(previousAt).inMicroseconds / 1000000;
    final countersRegressed =
        _hasBaseline &&
        (requests < _lastRequests ||
            uplink < _lastUplink ||
            downlink < _lastDownlink);

    var requestDelta = 0;
    var rxKbps = 0.0;
    var txKbps = 0.0;
    if (_hasBaseline && !countersRegressed && elapsedSeconds > 0.2) {
      requestDelta = requests - _lastRequests;
      rxKbps = (downlink - _lastDownlink) / elapsedSeconds / 1024;
      txKbps = (uplink - _lastUplink) / elapsedSeconds / 1024;
    }

    _lastRequests = requests;
    _lastUplink = uplink;
    _lastDownlink = downlink;
    _lastSampleAt = now;
    _hasBaseline = true;

    return NodeCallRateSnapshot(
      supported: true,
      requestsTotal: requests,
      requestDelta: requestDelta,
      rxKbps: rxKbps,
      txKbps: txKbps,
    );
  }
}
