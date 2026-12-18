import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/services/node/node_call_rate_tracker.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_rust/rust/api/system_metrics.dart' as rust_sys;

const Loggers _logger = Loggers(name: '系统指标');

/// 折线图历史点数量（每秒采样 1 次，保留 60 秒）
const int kMetricsHistoryLength = 60;

/// 系统资源监控服务
///
/// 只在概览页需要指标组件、且应用/页面处于前台时按需采集；离开概览、切后台、
/// 或概览布局里没有指标组件时立即销毁轮询，避免其它页面白白每秒请求一次。
class SystemMetricsService extends ChangeNotifier {
  SystemMetricsService({NodeSettingsService? nodeSettingsService})
    : _nodeSettingsService =
          nodeSettingsService ?? getIt<NodeSettingsService>();

  Timer? _timer;
  rust_sys.SystemResourceSnapshot? _lastSnapshot;
  final NodeSettingsService _nodeSettingsService;

  /// 历史数据缓冲区（CPU%、内存MB、下行kbps、上行kbps、节点请求数/s）
  final List<double> cpuHistory = [];
  final List<double> memHistory = [];
  final List<double> rxHistory = [];
  final List<double> txHistory = [];
  final List<double> reqHistory = [];

  /// 最新一次快照的流量与节点数据
  double _appRxKbps = 0;
  double _appTxKbps = 0;
  bool _isLocalServerRunning = false;
  int _nodeRequestCount = 0;

  /// 节点累计字节与请求数的基线；切换节点时必须重置。
  final NodeCallRateTracker _nodeCallRates = NodeCallRateTracker();
  bool _nodeStatsSupported = true;

  /// 最近一轮采集是否失败；失败时当前值显示不可用，而不是沿用旧值或显示 0。
  bool _hasError = false;

  /// 概览页当前是否需要指标：页面可见、应用在前台且至少有一个指标组件在显示。
  bool _dashboardDemand = false;

  /// 窗口是否处于最小化/隐藏到托盘等后台状态。
  bool _background = false;

  /// 当前是否正在轮询（Timer 已启动）
  bool _isRunning = false;

  /// 最后一次采集是否成功
  bool _hasData = false;

  rust_sys.SystemResourceSnapshot? get lastSnapshot => _lastSnapshot;
  double get appRxKbps => _appRxKbps;
  double get appTxKbps => _appTxKbps;
  bool get isLocalServerRunning => _isLocalServerRunning;
  int get nodeRequestCount => _nodeRequestCount;

  /// 节点版本过旧、没有累计统计字段时为 false，UI 不应把 0 当成真实值。
  bool get nodeStatsSupported => _nodeStatsSupported;
  bool get hasError => _hasError;
  bool get hasData => _hasData;

  void _appendHistory(List<double> buf, double value) {
    buf.add(value);
    if (buf.length > kMetricsHistoryLength) buf.removeAt(0);
  }

  /// 概览页报告是否仍需要系统指标（页面可见 + 应用在前台 + 存在显示的指标组件）。
  void setDashboardDemand(bool demand) {
    if (_dashboardDemand == demand) return;
    _dashboardDemand = demand;
    _syncPolling();
  }

  /// 窗口最小化/隐藏到托盘时暂停采集，回到前台再按概览页需求恢复。
  /// 后台每秒采一次 sysinfo 是纯浪费，也是常驻内存的主要抖动来源。
  void setBackground(bool background) {
    if (_background == background) return;
    _background = background;
    _syncPolling();
  }

  /// 只有概览页真的在显示指标组件且不在后台时才轮询；条件不满足立即销毁 Timer。
  void _syncPolling() {
    final shouldRun = _dashboardDemand && !_background;
    if (shouldRun == _isRunning) return;
    if (shouldRun) {
      _isRunning = true;
      unawaited(_refresh());
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(_refresh());
      });
    } else {
      _timer?.cancel();
      _timer = null;
      _isRunning = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _isRunning = false;
    super.dispose();
  }

  /// 连续采集失败的次数，用于限制错误日志的刷屏。
  int _consecutiveFailures = 0;

  /// 本机节点统计是附加信息，失败时与 CPU/内存分开限速记录。
  int _consecutiveNodeStatsFailures = 0;

  /// 当前数据源标识：空串=本机，否则为节点 ID。
  /// 切换后必须清空曲线，否则会拿上一个源的旧数据继续画。
  String? _sourceKey;

  /// 失败日志的节流间隔：每 30 次连续失败只写一条，避免每秒一条噪声。
  static const int _kFailureLogEvery = 30;

  /// 清空所有指标曲线与快照，供切换数据源时使用。
  void _resetSeries() {
    cpuHistory.clear();
    memHistory.clear();
    rxHistory.clear();
    txHistory.clear();
    reqHistory.clear();
    _lastSnapshot = null;
    _hasData = false;
    _nodeCallRates.reset();
    _nodeRequestCount = 0;
    _nodeStatsSupported = true;
    _hasError = false;
    _consecutiveFailures = 0;
    _consecutiveNodeStatsFailures = 0;
  }

  /// 远程节点模式：向节点要它自己机器的指标。
  Future<Map<String, dynamic>> _fetchRemoteMetrics(String nodeId) async {
    final response = await _nodeSettingsService.callNodeAction(
      nodeId: nodeId,
      action: 'get_system_metrics',
      silent: true,
    );
    final raw = response['data'];
    return Map<String, dynamic>.from(raw is Map ? raw : response);
  }

  /// 本机节点启用时，统计与远程一样来自节点 `/node/call`，
  /// 不再混用 Dart 业务层的请求计数与 Dio 估算流量。
  Future<Map<String, dynamic>> _fetchLocalNodeStats() async {
    final response = await _nodeSettingsService.callLocalNodeAction(
      action: 'get_system_metrics',
    );
    final raw = response['data'];
    return Map<String, dynamic>.from(raw is Map ? raw : response);
  }

  rust_sys.SystemResourceSnapshot _snapshotFromRemote(
    Map<String, dynamic> data,
  ) {
    double asDouble(String key) => (data[key] as num?)?.toDouble() ?? 0;
    int asInt(String key) => (data[key] as num?)?.toInt() ?? 0;
    return rust_sys.SystemResourceSnapshot(
      cpuUsagePercent: asDouble('cpu_usage_percent'),
      memoryUsedMb: BigInt.from(asInt('memory_used_mb')),
      memoryTotalMb: BigInt.from(asInt('memory_total_mb')),
      rxKbps: asDouble('rx_kbps'),
      txKbps: asDouble('tx_kbps'),
    );
  }

  /// 每个数据源最多一轮在途；切换节点后允许立即发起新源请求，
  /// 旧源响应由 [_generation] 丢弃，避免慢 A 阻塞 B 的首屏。
  final Set<String> _refreshingSources = <String>{};
  int _generation = 0;

  @visibleForTesting
  Future<void> refreshForTest() => _refresh();

  @visibleForTesting
  void notifyListenersForTest() => notifyListeners();

  Future<void> _refresh() async {
    final sourceKey = _nodeSettingsService.activeNodeId.value;
    var generation = _generation;
    // 必须先处理来源切换再做在途去重：A→B→A 时旧 A 可能仍在途，
    // 若直接 return，B 的快照和历史会在 A 名下一直保留到旧请求结束。
    if (_sourceKey != sourceKey) {
      _sourceKey = sourceKey;
      _generation++;
      generation = _generation;
      _resetSeries();
      notifyListeners();
    }
    if (!_refreshingSources.add(sourceKey)) return;
    try {
      final remoteNode = _nodeSettingsService.activeNode;
      final localNodeEnabled =
          remoteNode == null && _nodeSettingsService.localNodeEnabled.value;
      // 远程模式一次 action 同时取系统资源与节点累计流量；本机模式先取本机
      // CPU/内存，再单独查询回环节点，避免节点统计故障拖垮基础资源监控。
      Map<String, dynamic>? remoteData;
      Map<String, dynamic>? localNodeData;
      final rust_sys.SystemResourceSnapshot next;
      if (remoteNode != null) {
        remoteData = await _fetchRemoteMetrics(remoteNode.id);
        next = _snapshotFromRemote(remoteData);
      } else {
        next = rust_sys.getSystemResourceSnapshot();
        if (localNodeEnabled) {
          try {
            localNodeData = await _fetchLocalNodeStats();
          } catch (error) {
            _consecutiveNodeStatsFailures++;
            if (_consecutiveNodeStatsFailures == 1 ||
                _consecutiveNodeStatsFailures % _kFailureLogEvery == 0) {
              _logger.info('本机节点统计暂不可用 | Error: $error');
            }
          }
        }
      }
      // 请求在途时用户切了节点或开关本机节点：旧响应不能写进当前状态。
      if (generation != _generation ||
          _nodeSettingsService.activeNodeId.value != sourceKey ||
          (remoteNode == null &&
              _nodeSettingsService.localNodeEnabled.value !=
                  localNodeEnabled)) {
        return;
      }
      _nodeSettingsService.syncTrafficDisplayNow();
      var rxKbps = remoteNode == null
          ? _nodeSettingsService.appRxKbps.value
          : next.rxKbps;
      var txKbps = remoteNode == null
          ? _nodeSettingsService.appTxKbps.value
          : next.txKbps;
      var reqCount = 0;
      var reqDelta = 0.0;
      var nodeStatsAvailable = false;

      final nodeData = remoteData ?? localNodeData;
      if (remoteNode != null || localNodeEnabled) {
        final rates = nodeData == null
            ? null
            : _nodeCallRates.update(nodeData, now: DateTime.now());
        nodeStatsAvailable = rates != null;
        _nodeStatsSupported = nodeStatsAvailable;
        if (rates != null) {
          reqCount = rates.requestsTotal;
          reqDelta = rates.requestDelta.toDouble();
          rxKbps = rates.rxKbps;
          txKbps = rates.txKbps;
          _consecutiveNodeStatsFailures = 0;
        }
      } else {
        _nodeCallRates.reset();
        _nodeStatsSupported = true;
      }

      _lastSnapshot = next;
      _appRxKbps = rxKbps;
      _appTxKbps = txKbps;
      _isLocalServerRunning =
          remoteNode == null && _nodeSettingsService.isLocalServerRunning;
      _nodeRequestCount = reqCount;
      _hasData = true;
      _hasError = false;

      _appendHistory(cpuHistory, next.cpuUsagePercent);
      _appendHistory(memHistory, next.memoryUsedMb.toDouble());
      // 不可用的节点统计不能写成真实的 0 速率点，否则曲线会掉到零并误导用户。
      if (remoteNode == null && !localNodeEnabled || nodeStatsAvailable) {
        _appendHistory(rxHistory, rxKbps);
        _appendHistory(txHistory, txKbps);
      }
      if (nodeStatsAvailable) {
        _appendHistory(reqHistory, reqDelta);
      }
      // 采集成功：清零失败计数
      _consecutiveFailures = 0;
      // 通知订阅者（Dashboard 指标区）指标已更新，让 UI 按需重建
      notifyListeners();
    } catch (e) {
      // 旧节点的迟到失败只结束自己的请求，不能把当前节点标成故障。
      if (generation != _generation ||
          _nodeSettingsService.activeNodeId.value != sourceKey) {
        return;
      }
      // 采集失败不能再静默吞掉：上一次“看板停更”就是被 catch (_) {} 掩盖的。
      // 用节流计数记录，既不刷屏也留出可诊断的痕迹。
      _consecutiveFailures++;
      _hasError = true;
      notifyListeners();
      if (_consecutiveFailures == 1 ||
          _consecutiveFailures % _kFailureLogEvery == 0) {
        // 看板仍保留错误态并按周期告警；单次网络/节点波动不属于未处理异常。
        _logger.info('系统资源快照采集失败', error: e);
      }
    } finally {
      _refreshingSources.remove(sourceKey);
    }
  }
}
