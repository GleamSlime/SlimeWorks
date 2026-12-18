import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/power_stats_service.dart';

/// 电力统计时间范围选项
class PowerStatsRange {
  final String key;
  final String label;
  const PowerStatsRange(this.key, this.label);

  static const List<PowerStatsRange> all = [
    PowerStatsRange('hour', '小时'),
    PowerStatsRange('1day', '1天'),
    PowerStatsRange('7days', '7天'),
    PowerStatsRange('15days', '15天'),
    PowerStatsRange('30days', '30天'),
  ];
}

/// 电力统计图表数据桶
class PowerStatBucket {
  final String label;
  final int timestamp;
  final double consumptionKwh;
  final double costYuan;
  final double balanceYuan;
  final double balanceKwh;

  const PowerStatBucket({
    required this.label,
    required this.timestamp,
    required this.consumptionKwh,
    required this.costYuan,
    required this.balanceYuan,
    required this.balanceKwh,
  });

  factory PowerStatBucket.fromMap(Map<String, dynamic> m) => PowerStatBucket(
    label: m['label'] as String? ?? '',
    timestamp: (m['timestamp'] as num?)?.toInt() ?? 0,
    consumptionKwh: (m['consumption_kwh'] as num?)?.toDouble() ?? 0.0,
    costYuan: (m['cost_yuan'] as num?)?.toDouble() ?? 0.0,
    balanceYuan: (m['balance_yuan'] as num?)?.toDouble() ?? 0.0,
    balanceKwh: (m['balance_kwh'] as num?)?.toDouble() ?? 0.0,
  );
}

/// 图表展示维度
enum PowerChartMetric { consumption, balance, cost }

/// 电量计量单位：卡片与图表统一按它换算显示
enum PowerUnit {
  wh('Wh', 1000),
  kwh('kWh', 1),
  mwh('MWh', 0.001);

  const PowerUnit(this.label, this.factor);

  final String label;

  /// 1 kWh 折合多少该单位
  final double factor;

  double fromKwh(double kwh) => kwh * factor;

  /// 自适应有效位：数值越大位数越少，切到 Wh 时才不会出现 "12340.00"
  String format(double kwh) {
    final v = fromKwh(kwh);
    final a = v.abs();
    if (a >= 1000) return v.toStringAsFixed(0);
    if (a >= 100) return v.toStringAsFixed(1);
    if (a >= 1) return v.toStringAsFixed(2);
    return v.toStringAsFixed(3);
  }
}

class PowerStatsViewModel extends GetxController {
  final PowerStatsService _service = GetIt.instance.get<PowerStatsService>();

  // 配置
  final RxString meterId = ''.obs;
  final RxBool isEnabled = false.obs;
  final RxInt intervalSecs = 60.obs;
  final RxString currentNodeId = ''.obs;

  /// 最近一次读取失败的原因；空串表示没有错误。
  ///
  /// 此前四处读取全是 `catch (_) {}`：节点连不上 / 模块未初始化 / 授权码错，
  /// 用户在页面上只看到「全 0 的空图表」，被误导成「还没有数据」。
  final RxString errorMessage = ''.obs;

  // 运行时状态
  final RxString meterName = ''.obs;
  final RxDouble currentKwh = 0.0.obs;
  final RxDouble currentYuan = 0.0.obs;
  final RxDouble price = 1.0.obs;
  final RxString lastFetch = ''.obs;
  final RxString lastResult = ''.obs;
  final RxInt sampleCount = 0.obs;
  final RxBool isPolling = false.obs;

  // 汇总数据
  final RxMap<String, dynamic> summary = <String, dynamic>{}.obs;

  // 聚合数据
  final RxList<PowerStatBucket> buckets = <PowerStatBucket>[].obs;
  final RxDouble totalConsumption = 0.0.obs;
  final RxDouble totalCost = 0.0.obs;
  final RxDouble avgBalance = 0.0.obs;
  final RxInt aggregatedSampleCount = 0.obs;

  // 日志
  final RxList<Map<String, dynamic>> logs = <Map<String, dynamic>>[].obs;

  // 页面状态
  final RxString selectedRange = '1day'.obs;
  final Rx<PowerChartMetric> selectedMetric = PowerChartMetric.consumption.obs;
  final Rx<PowerUnit> selectedUnit = PowerUnit.kwh.obs;
  final RxBool isFetching = false.obs;
  final RxBool isConfigLoaded = false.obs;

  /// 以服务层为准：演示模式下即使存有远程节点 id 也按本机处理
  bool get isLocal => _service.isLocal;

  /// 节点切换器展示用的 id：演示模式下恒为「本机」，关掉 Mock 后回到已选节点
  String get displayNodeId => _service.isLocal ? '' : currentNodeId.value;

  // 服务订阅
  StreamSubscription? _meterIdSub;
  StreamSubscription? _enabledSub;
  StreamSubscription? _intervalSub;
  StreamSubscription? _selectedNodeSub;
  StreamSubscription? _meterNameSub;
  StreamSubscription? _currentKwhSub;
  StreamSubscription? _currentYuanSub;
  StreamSubscription? _priceSub;
  StreamSubscription? _lastFetchSub;
  StreamSubscription? _lastResultSub;
  StreamSubscription? _sampleCountSub;
  StreamSubscription? _isPollingSub;
  StreamSubscription? _summarySub;
  StreamSubscription? _logsSub;

  Timer? _autoRefreshTimer;
  bool _pageVisible = true;

  /// 只在电力统计页可见时保持 30 秒刷新；切走立即销毁轮询，切回补一次刷新。
  void setPageVisible(bool visible) {
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    _syncAutoRefresh();
    if (visible && isConfigLoaded.value && !isFetching.value) {
      refreshStatus();
      refreshAggregated();
    }
  }

  void _syncAutoRefresh() {
    if (_pageVisible) {
      _autoRefreshTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
        if (!isFetching.value) {
          refreshStatus();
          refreshAggregated();
        }
      });
    } else {
      _autoRefreshTimer?.cancel();
      _autoRefreshTimer = null;
    }
  }

  /// 聚合刷新代际：每次发起自增，旧请求返回后据此丢弃结果，
  /// 避免切范围/切节点时旧数据覆盖当前图表。
  int _aggregatedGeneration = 0;

  @override
  void onInit() {
    super.onInit();
    _service.ensureInitialized().then((_) {
      _onServiceInitialized();
      // 首次加载聚合数据
      refreshAggregated();
    });
  }

  void _onServiceInitialized() {
    if (isConfigLoaded.value) return;
    _bindService();
    _loadFromService();
    currentNodeId.value = _service.selectedNodeId.value;
    isConfigLoaded.value = true;
    // 唯一的 30 秒调度源：同时刷新状态与聚合图表；页面隐藏时销毁。
    _syncAutoRefresh();
  }

  void _bindService() {
    _meterIdSub = _service.meterId.listen((v) => meterId.value = v);
    _enabledSub = _service.enabled.listen((v) => isEnabled.value = v);
    _intervalSub = _service.intervalSecs.listen((v) => intervalSecs.value = v);
    _selectedNodeSub = _service.selectedNodeId.listen((v) => currentNodeId.value = v);
    _meterNameSub = _service.meterName.listen((v) => meterName.value = v);
    _currentKwhSub = _service.currentKwh.listen((v) => currentKwh.value = v);
    _currentYuanSub = _service.currentYuan.listen((v) => currentYuan.value = v);
    _priceSub = _service.price.listen((v) => price.value = v);
    _lastFetchSub = _service.lastFetch.listen((v) => lastFetch.value = v);
    _lastResultSub = _service.lastResult.listen((v) => lastResult.value = v);
    _sampleCountSub = _service.sampleCount.listen((v) => sampleCount.value = v);
    _isPollingSub = _service.isPolling.listen((v) => isPolling.value = v);
    _summarySub = _service.summary.listen((v) => summary.value = v);
    _logsSub = _service.logs.listen((v) => logs.value = v);
  }

  void _loadFromService() {
    meterId.value = _service.meterId.value;
    isEnabled.value = _service.enabled.value;
    intervalSecs.value = _service.intervalSecs.value;
    meterName.value = _service.meterName.value;
    currentKwh.value = _service.currentKwh.value;
    currentYuan.value = _service.currentYuan.value;
    price.value = _service.price.value;
    lastFetch.value = _service.lastFetch.value;
    lastResult.value = _service.lastResult.value;
    sampleCount.value = _service.sampleCount.value;
    isPolling.value = _service.isPolling.value;
    summary.value = Map<String, dynamic>.from(_service.summary);
    logs.value = List<Map<String, dynamic>>.from(_service.logs);
  }

  /// 切换节点
  Future<void> switchNode(String nodeId) async {
    currentNodeId.value = nodeId;
    await _service.setSelectedNodeId(nodeId);
    // 清空缓存状态
    meterName.value = '';
    currentKwh.value = 0.0;
    currentYuan.value = 0.0;
    lastFetch.value = '';
    lastResult.value = '';
    sampleCount.value = 0;
    buckets.clear();
    summary.clear();
    logs.clear();
    await refreshAll();
  }

  /// 切换时间范围
  Future<void> setRange(String range) async {
    selectedRange.value = range;
    await refreshAggregated();
  }

  /// 切换图表维度
  void setMetric(PowerChartMetric metric) {
    selectedMetric.value = metric;
  }

  /// 切换电量计量单位
  void setUnit(PowerUnit unit) {
    selectedUnit.value = unit;
  }

  /// 刷新全部数据
  Future<void> refreshAll({bool throwOnError = false}) async {
    await _service.ensureInitialized();
    _onServiceInitialized();
    await _service.refreshRemoteConfig();
    if (!throwOnError) {
      await Future.wait([
        refreshStatus(),
        refreshSummary(),
        refreshLogs(),
        refreshAggregated(),
      ]);
      return;
    }

    Object? firstError;
    await Future.wait([
      for (final future in <Future<void>>[
        refreshStatus(throwOnError: true),
        refreshSummary(throwOnError: true),
        refreshLogs(throwOnError: true),
        refreshAggregated(throwOnError: true),
      ])
        future.catchError((Object error) {
          firstError ??= error;
        }),
    ]);
    if (firstError != null) {
      errorMessage.value = '刷新电力统计失败: $firstError';
      throw firstError!;
    }
    errorMessage.value = '';
  }

  Future<void> refreshStatus({bool throwOnError = false}) async {
    if (!_service.isInitialized) return;
    try {
      await _service.refreshStatus(throwOnError: throwOnError);
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取电力统计状态失败: $e';
      if (throwOnError) rethrow;
    }
  }

  Future<void> refreshSummary({bool throwOnError = false}) async {
    if (!_service.isInitialized) return;
    try {
      await _service.refreshSummary(throwOnError: throwOnError);
      summary.value = Map<String, dynamic>.from(_service.summary);
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取电力统计汇总失败: $e';
      if (throwOnError) rethrow;
    }
  }

  Future<void> refreshAggregated({bool throwOnError = false}) async {
    if (!_service.isInitialized) return;
    final generation = ++_aggregatedGeneration;
    // 以发起时的范围为准：await 期间用户可能已切到别的范围
    final range = selectedRange.value;
    try {
      await _service.refreshAggregated(range, throwOnError: throwOnError);
      // 期间又发起了新请求（切范围/切节点）：本次结果已过时，不再写共享图表状态
      if (generation != _aggregatedGeneration) return;
      final data = _service.aggregated;
      final list = data['buckets'] as List<dynamic>? ?? [];
      buckets.value = list.map((e) => PowerStatBucket.fromMap(e as Map<String, dynamic>)).toList();
      totalConsumption.value = (data['total_consumption'] as num?)?.toDouble() ?? 0.0;
      totalCost.value = (data['total_cost'] as num?)?.toDouble() ?? 0.0;
      avgBalance.value = (data['avg_balance'] as num?)?.toDouble() ?? 0.0;
      aggregatedSampleCount.value = (data['sample_count'] as num?)?.toInt() ?? 0;
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取电力统计图表失败: $e';
      if (throwOnError) rethrow;
    }
  }

  Future<void> refreshLogs({bool throwOnError = false}) async {
    if (!_service.isInitialized) return;
    try {
      await _service.refreshLogs(throwOnError: throwOnError);
      logs.value = List<Map<String, dynamic>>.from(_service.logs);
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取电力统计日志失败: $e';
      if (throwOnError) rethrow;
    }
  }

  /// 手动抓取一次
  Future<String> fetchOnce() async {
    isFetching.value = true;
    try {
      final result = await _service.fetchOnce();
      await refreshAll();
      return result;
    } finally {
      isFetching.value = false;
    }
  }

  /// 切换启用状态
  Future<void> toggleEnabled(bool value) async {
    if (!isLocal) return;
    await _service.setEnabled(value);
  }

  /// 保存表号
  Future<void> saveMeterId(String value) async {
    if (!isLocal) return;
    await _service.setMeterId(value.trim());
  }

  /// 保存轮询间隔
  Future<void> saveIntervalSecs(int value) async {
    if (!isLocal) return;
    await _service.setIntervalSecs(value);
  }

  /// 启动定时轮询
  Future<void> startPolling() async {
    if (!isLocal) return;
    await _service.startPolling();
  }

  /// 停止定时轮询
  Future<void> stopPolling() async {
    if (!isLocal) return;
    await _service.stopPolling();
  }

  /// 清空日志
  Future<void> clearLogs() async {
    if (!isLocal) return;
    await _service.clearLogs();
  }

  /// 检查节点是否支持电力统计
  Future<bool> checkNodePowerStatsAvailable(String baseUrl) async {
    return _service.checkNodePowerStatsAvailable(baseUrl);
  }

  /// 获取汇总中的耗电量字段
  double getSummaryConsumption(String key) {
    return (summary[key] as num?)?.toDouble() ?? 0.0;
  }

  /// 获取汇总中的电费字段
  double getSummaryCost(String key) {
    return (summary[key] as num?)?.toDouble() ?? 0.0;
  }

  /// 当前所选范围的展示名称。
  String get selectedRangeLabel {
    for (final range in PowerStatsRange.all) {
      if (range.key == selectedRange.value) return range.label;
    }
    return selectedRange.value;
  }

  /// 把当前区间数据导出为 JSON 文本，包含汇总、分桶与抓取日志。
  String exportDataJson({DateTime? now}) {
    final bucketList = [
      for (final b in buckets)
        {
          'label': b.label,
          'timestamp': b.timestamp,
          'consumption_kwh': b.consumptionKwh,
          'cost_yuan': b.costYuan,
          'balance_yuan': b.balanceYuan,
          'balance_kwh': b.balanceKwh,
        },
    ];
    return const JsonEncoder.withIndent('  ').convert({
      'schema': 'slimeworks.power_stats/v1',
      'exported_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'range': selectedRange.value,
      'range_label': selectedRangeLabel,
      'summary': Map<String, dynamic>.from(summary),
      'total_consumption': totalConsumption.value,
      'total_cost': totalCost.value,
      'avg_balance': avgBalance.value,
      'sample_count': aggregatedSampleCount.value,
      'buckets': bucketList,
      'logs': [for (final log in logs) Map<String, dynamic>.from(log)],
    });
  }

  String _csvCell(Object? value) {
    final text = (value ?? '').toString().replaceAll('"', '""');
    return text.contains(',') ||
            text.contains('"') ||
            text.contains('\n') ||
            text.contains('\r')
        ? '"$text"'
        : text;
  }

  /// 把当前区间数据导出为 CSV 文本，按汇总/分桶/日志分区排列。
  String exportDataCsv() {
    final buffer = StringBuffer();
    buffer
      ..writeln('# 汇总')
      ..writeln('key,value');
    final summaryKeys = summary.keys.toList()..sort();
    for (final key in summaryKeys) {
      buffer.writeln('${_csvCell(key)},${_csvCell(summary[key])}');
    }
    buffer
      ..writeln('# 区间分桶 (${selectedRange.value} / $selectedRangeLabel)')
      ..writeln(
        'label,timestamp,consumption_kwh,cost_yuan,balance_yuan,balance_kwh',
      );
    for (final b in buckets) {
      buffer.writeln([
        b.label,
        b.timestamp,
        b.consumptionKwh,
        b.costYuan,
        b.balanceYuan,
        b.balanceKwh,
      ].map(_csvCell).join(','));
    }
    buffer
      ..writeln('# 抓取日志')
      ..writeln('timestamp,success,kwh,message');
    for (final log in logs) {
      buffer.writeln([
        log['timestamp'],
        log['success'],
        log['kwh'],
        log['message'],
      ].map(_csvCell).join(','));
    }
    return buffer.toString().trimRight();
  }

  @override
  void onClose() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _meterIdSub?.cancel();
    _enabledSub?.cancel();
    _intervalSub?.cancel();
    _selectedNodeSub?.cancel();
    _meterNameSub?.cancel();
    _currentKwhSub?.cancel();
    _currentYuanSub?.cancel();
    _priceSub?.cancel();
    _lastFetchSub?.cancel();
    _lastResultSub?.cancel();
    _sampleCountSub?.cancel();
    _isPollingSub?.cancel();
    _summarySub?.cancel();
    _logsSub?.cancel();
    super.onClose();
  }
}
