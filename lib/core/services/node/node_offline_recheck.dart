part of 'node_settings_service.dart';

/// 失败后确认探测的超时档：与业务请求的连接超时（3 秒）对齐。
/// 之前沿用 1.5 秒确认档，网络短暂抖动 1.5~3 秒时业务请求只是慢，探测却先判死，
/// 节点被误标离线并熔断，下一轮请求复探又立刻恢复，界面状态来回跳。
const Duration _failureProbeTimeout = Duration(seconds: 3);

/// 首轮确认探测全部候选地址无响应后，隔一小会再复测一次，过滤单次短抖动。
const Duration _failureProbeRetryDelay = Duration(milliseconds: 200);
const int _failureProbeAttempts = 2;

/// 离线节点复探的并发控制；具体探测与恢复处理仍由服务主体实现。
mixin _OfflineNodeRecheck {
  final SingleFlight<void> _offlineRecheck = SingleFlight<void>();

  Future<void> _recheckOfflineNodes();

  /// 复探「当前判为离线或已熔断」的启用节点，全在线时这一轮零流量。
  ///
  /// 只在真正要用远程数据时调用（媒体库进页面 / 点刷新），没有后台定时轮询：
  /// 节点长时间不可达时，定时复探会变成每 20 秒一串无意义的超时日志。
  /// 节点回来了就补预热并通知已打开的媒体库重取远程数据。
  Future<void> recheckOfflineNodes() =>
      _offlineRecheck.run(_recheckOfflineNodes);
}

/// 失败后的快速确认探测：单飞合并并发失败，失败后再复测一次才判定不可达。
/// 单次探测失败不足以说明节点离线，否则短时抖动会被放大成一轮熔断和恢复闪烁。
extension _NodeQuickProbe on NodeSettingsService {
  Future<bool> _quickProbeNode(NodeEndpoint node) {
    final pending = _quickProbeChecks[node.id] ??= _runQuickProbe(node)
        .whenComplete(() {
          _quickProbeChecks.remove(node.id);
        });
    return pending.then((result) => result != _ProbeResult.unreachable);
  }

  Future<_ProbeResult> _runQuickProbe(NodeEndpoint node) async {
    final bases = <String>{
      if (node.lanApiBaseUrl != null && node.lanApiBaseUrl!.isNotEmpty)
        node.lanApiBaseUrl!,
      node.apiBaseUrl,
    };
    for (var attempt = 1; attempt <= _failureProbeAttempts; attempt++) {
      for (final base in bases) {
        final result = await _probeNodeUrl(base, timeout: _failureProbeTimeout);
        if (result != _ProbeResult.unreachable) {
          _nodeAnsweredBase[node.id] = base;
          return _ProbeResult.ok;
        }
      }
      if (attempt < _failureProbeAttempts) {
        await Future<void>.delayed(_failureProbeRetryDelay);
      }
    }
    _logger.info('节点已熔断: ${node.name}（请求超时且全部候选地址均无响应）');
    return _ProbeResult.unreachable;
  }
}

extension NodeSettingsBaseStatus on NodeSettingsService {
  /// 节点当前实际使用的 base 地址；已禁用节点不参与请求，返回 null。
  String? activeBaseUrlFor(NodeEndpoint node) {
    if (!node.enabled) return null;
    return _baseUrlFor(node);
  }

  /// 判断节点配置的某条地址是否就是当前正在使用的一路（忽略末尾斜杠）。
  bool isNodeBaseActive(NodeEndpoint node, String baseUrl) {
    final active = activeBaseUrlFor(node);
    final target = baseUrl.trim();
    if (active == null || target.isEmpty) return false;
    String strip(String value) => value.trim().replaceFirst(RegExp(r'/+$'), '');
    return strip(active) == strip(target);
  }
}
