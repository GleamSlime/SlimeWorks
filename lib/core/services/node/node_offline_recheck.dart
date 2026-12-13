part of 'node_settings_service.dart';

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
