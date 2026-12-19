import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

class DeviceLogEvent {
  DeviceLogEvent.fromJson(Map<String, dynamic> json)
    : timestampMs = _int(json['timestamp_ms']) ?? 0,
      receivedAtMs = _int(json['received_at_ms']) ?? 0,
      level = (json['level'] ?? 'info').toString(),
      category = (json['category'] ?? '').toString(),
      message = (json['message'] ?? '').toString(),
      deviceId = (json['device_id'] ?? '').toString(),
      deviceName = (json['device_name'] ?? '').toString(),
      page = (json['page'] ?? '').toString(),
      module = (json['module'] ?? '').toString(),
      error = (json['error'] ?? '').toString(),
      stack = (json['stack'] ?? '').toString(),
      extra = json['extra'] is Map
          ? (json['extra'] as Map).cast<String, dynamic>()
          : const <String, dynamic>{};

  final int timestampMs;
  final int receivedAtMs;
  final String level;
  final String category;
  final String message;
  final String deviceId;
  final String deviceName;
  final String page;
  final String module;
  final String error;
  final String stack;
  final Map<String, dynamic> extra;

  String get detail => [
    if (page.isNotEmpty) '页面：$page',
    if (module.isNotEmpty) '模块：$module',
    if (error.isNotEmpty) '错误：$error',
    if (stack.isNotEmpty) stack,
    if (extra.isNotEmpty)
      '上下文：\n${const JsonEncoder.withIndent('  ').convert(extra)}',
  ].join('\n');

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }
}

class DeviceLogDevice {
  DeviceLogDevice.empty(this.id, {required this.name})
    : platform = '',
      appVersion = '',
      lastSeenMs = 0,
      dates = const [];

  DeviceLogDevice.fromJson(Map<String, dynamic> json)
    : id = (json['id'] ?? '').toString(),
      name = (json['name'] ?? json['id'] ?? '').toString(),
      platform = (json['platform'] ?? '').toString(),
      appVersion = (json['app_version'] ?? '').toString(),
      lastSeenMs = DeviceLogEvent._int(json['last_seen_ms']) ?? 0,
      dates = (json['dates'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();

  final String id;
  final String name;
  final String platform;
  final String appVersion;
  final int lastSeenMs;
  final List<String> dates;
}

/// PC 设备日志查询。所有数据都来自当前节点，不读取本机文件冒充远程数据。
class DeviceLogViewModel extends GetxController {
  DeviceLogViewModel({
    DebugLogService? service,
    NodeSettingsService? nodeSettings,
    String initialDeviceId = '',
  }) : // 这两个服务按约定注册在 GetIt，不是 GetX。用 Get.find 会直接抛
       // “DebugLogService not found”，导致日志中心整页渲染失败。
       _service = service ?? GetIt.instance.get<DebugLogService>(),
       _nodeSettings =
           nodeSettings ?? GetIt.instance.get<NodeSettingsService>() {
    selectedDeviceId.value = initialDeviceId;
    if (initialDeviceId.isNotEmpty) {
      devices.add(DeviceLogDevice.empty(initialDeviceId, name: '本机（加载中…）'));
    }
  }

  final DebugLogService _service;
  final NodeSettingsService _nodeSettings;

  final RxList<DeviceLogDevice> devices = <DeviceLogDevice>[].obs;
  final RxList<DeviceLogEvent> events = <DeviceLogEvent>[].obs;
  final RxString selectedNodeId = ''.obs;
  final RxString selectedDeviceId = ''.obs;
  final RxString selectedDate = ''.obs;
  final RxString keyword = ''.obs;
  final RxSet<String> levels = <String>{'debug', 'info', 'warn', 'error'}.obs;
  final RxBool loading = false.obs;
  final RxBool loadingMore = false.obs;
  final RxString errorText = ''.obs;
  final RxBool hasMore = false.obs;
  final RxBool autoRefresh = true.obs;
  final RxBool descending = true.obs;
  final RxBool truncated = false.obs;
  final RxMap<String, int> levelCounts = <String, int>{}.obs;
  final RxInt totalCount = 0.obs;
  final RxBool countsTruncated = false.obs;

  /// 实时刷新间隔。统计和列表使用同一次查询响应，避免两个请求口径不一致。
  static const Duration refreshInterval = Duration(seconds: 5);

  String? _cursor;
  int _generation = 0;
  Timer? _timer;
  bool _pageActive = true;
  bool _refreshing = false;
  Worker? _nodeWorker;
  DateTime? _start;
  DateTime? _end;
  Duration? _quickRange;

  /// 自定义开始时间；直接赋值会退出快捷时间范围。
  DateTime? get start => _start;
  set start(DateTime? value) {
    _quickRange = null;
    _start = value;
  }

  /// 自定义结束时间；直接赋值会退出快捷时间范围。
  DateTime? get end => _end;
  set end(DateTime? value) {
    _quickRange = null;
    _end = value;
  }

  NodeSettingsService get nodeSettings => _nodeSettings;

  Future<Uri> createWebLogUri() =>
      _service.createWebLogUri(nodeId: _effectiveNodeId());

  @override
  void onInit() {
    super.onInit();
    selectedNodeId.value = _nodeSettings.activeNode?.id ?? '';
    _nodeWorker = ever<String>(_nodeSettings.activeNodeId, (id) {
      selectedNodeId.value = id;
      _clearResultsForNodeChange();
      loadInitial();
    });
    toggleAutoRefresh(true);
  }

  Future<void> loadInitial() async {
    final generation = ++_generation;
    loading.value = true;
    errorText.value = '';
    _cursor = null;
    try {
      final nodeId = _effectiveNodeId();
      // App 内查询走已授权的 /node/call，不依赖浏览器 /logs/api 公开开关。
      final data = await _service.listDevices(nodeId: nodeId);
      if (generation != _generation) return;
      final list = (data['devices'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => DeviceLogDevice.fromJson(e.cast<String, dynamic>()))
          .where((e) => e.id.isNotEmpty)
          .toList();
      // 本机可能还没有成功上报首批日志；保留入口指定的设备，避免下拉值不存在，
      // 也让用户能看到明确的“暂无日志”而不是被静默切回全部设备。
      if (selectedDeviceId.value.isNotEmpty &&
          !list.any((e) => e.id == selectedDeviceId.value)) {
        list.insert(
          0,
          DeviceLogDevice.empty(selectedDeviceId.value, name: '本机（等待首次上报）'),
        );
      }
      devices.assignAll(list);
      if (selectedDate.value.isNotEmpty) {
        final selected = devices
            .where((e) => e.id == selectedDeviceId.value)
            .firstOrNull;
        if (selected == null || !selected.dates.contains(selectedDate.value)) {
          selectedDate.value = '';
        }
      }
      await _queryEvents(reset: true, generation: generation);
    } catch (e) {
      if (generation == _generation) errorText.value = _friendlyError(e);
    } finally {
      if (generation == _generation) loading.value = false;
    }
  }

  Future<void> query() async {
    _cursor = null;
    await loadInitial();
  }

  /// 定时任务只刷新第一页和统计，不重复读取节点设置与设备列表。
  Future<void> refreshEvents() async {
    if (_refreshing || loading.value || loadingMore.value) return;
    _refreshing = true;
    final generation = _generation;
    final previousCursor = _cursor;
    try {
      _cursor = null;
      await _queryEvents(reset: true, generation: generation);
    } catch (_) {
      if (generation == _generation) _cursor = previousCursor;
      // 后台轮询失败保留现有列表，下一轮继续；不要每 5 秒打断用户阅读。
    } finally {
      _refreshing = false;
    }
  }

  Future<void> loadMore() async {
    if (_refreshing || loadingMore.value || !hasMore.value || _cursor == null) {
      return;
    }
    loadingMore.value = true;
    final generation = _generation;
    try {
      await _queryEvents(reset: false, generation: generation);
    } finally {
      if (generation == _generation) loadingMore.value = false;
    }
  }

  Future<void> _queryEvents({
    required bool reset,
    required int generation,
  }) async {
    final params = <String, dynamic>{
      ...filterParams(),
      'limit': 100,
      if (!reset && _cursor != null) 'cursor': _cursor,
    };
    final data = await _service.queryEvents(
      nodeId: _effectiveNodeId(),
      params: params,
    );
    if (generation != _generation) return;
    final list = (data['events'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => DeviceLogEvent.fromJson(e.cast<String, dynamic>()))
        .toList();
    if (reset) {
      events.assignAll(list);
    } else {
      final existing = events
          .map((e) => '${e.timestampMs}:${e.message}:${e.deviceId}')
          .toSet();
      events.addAll(
        list.where(
          (e) =>
              !existing.contains('${e.timestampMs}:${e.message}:${e.deviceId}'),
        ),
      );
    }
    _cursor = data['next_cursor']?.toString();
    hasMore.value = data['has_more'] == true && _cursor != null;
    truncated.value = data['truncated'] == true;
    final counts = data['counts'];
    if (counts is Map) {
      for (final level in const ['debug', 'info', 'warn', 'error']) {
        levelCounts[level] = _countValue(counts[level]);
      }
      totalCount.value = _countValue(counts['total']);
      countsTruncated.value = counts['truncated'] == true;
    }
  }

  int _countValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  /// 导出与查询共用筛选条件，但不带分页游标。
  Map<String, dynamic> filterParams() {
    // 快捷时间范围按每次查询时刻滑动，避免页面停留后新日志落在固定 end 之外。
    if (_quickRange != null) {
      _end = DateTime.now();
      _start = _end!.subtract(_quickRange!);
    }
    return <String, dynamic>{
      if (selectedDeviceId.value.isNotEmpty)
        'device_id': selectedDeviceId.value,
      if (selectedDate.value.isNotEmpty) 'date': selectedDate.value,
      if (_start != null) 'start_ms': _start!.millisecondsSinceEpoch,
      if (_end != null) 'end_ms': _end!.millisecondsSinceEpoch,
      'levels': levels.toList(),
      if (keyword.value.trim().isNotEmpty) 'query': keyword.value.trim(),
      'order': descending.value ? 'desc' : 'asc',
    };
  }

  Future<List<DeviceLogEvent>> exportAll() async {
    final generation = _generation;
    final data = await _service.exportEvents(
      nodeId: _effectiveNodeId(),
      params: filterParams(),
    );
    if (generation != _generation) {
      throw StateError('节点或筛选已变化，请重新导出');
    }
    final list = (data['events'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => DeviceLogEvent.fromJson(e.cast<String, dynamic>()))
        .toList();
    return list;
  }

  String _effectiveNodeId() =>
      _nodeSettings.resolveNodeSelection(selectedNodeId.value);

  Future<void> switchNode(String nodeId) async {
    selectedNodeId.value = _nodeSettings.resolveNodeSelection(nodeId);
    _clearResultsForNodeChange();
    await loadInitial();
  }

  void _clearResultsForNodeChange() {
    _generation++;
    _cursor = null;
    hasMore.value = false;
    errorText.value = '';
    devices.clear();
    events.clear();
    levelCounts.clear();
    totalCount.value = 0;
    selectedDeviceId.value = '';
    selectedDate.value = '';
  }

  void setLevel(String level, bool selected) {
    if (selected) {
      levels.add(level);
    } else if (levels.length > 1) {
      // 节点把空级别数组视为全部；UI 必须保留至少一个级别，避免筛选语义反转。
      levels.remove(level);
    }
  }

  void setQuickRange(Duration? range) {
    _quickRange = range;
    if (range == null) {
      _start = null;
      _end = null;
    } else {
      _end = DateTime.now();
      _start = _end!.subtract(range);
    }
  }

  void toggleAutoRefresh(bool value) {
    autoRefresh.value = value;
    _syncRefreshTimer();
  }

  /// 页面不可见或应用进入后台时销毁轮询，回到可见时按需恢复并立即补一次刷新。
  void setPageActive(bool active) {
    if (_pageActive == active) return;
    _pageActive = active;
    _syncRefreshTimer();
    if (active && autoRefresh.value) refreshEvents();
  }

  void _syncRefreshTimer() {
    if (autoRefresh.value && _pageActive) {
      _timer ??= Timer.periodic(refreshInterval, (_) => refreshEvents());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  String exportText([List<DeviceLogEvent>? source]) {
    return (source ?? events)
        .map(
          (e) =>
              '${DateTime.fromMillisecondsSinceEpoch(e.timestampMs).toIso8601String()} '
              '${e.level.toUpperCase()} [${e.deviceName}] [${e.category}] '
              '${e.message}${e.detail.isEmpty ? '' : '\n${e.detail}'}',
        )
        .join('\n');
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('debug log access disabled') || text.contains('未开启')) {
      return '节点日志访问尚未开启';
    }
    if (text.contains('401') || text.contains('Unauthorized')) {
      return '节点授权失败，请检查授权码';
    }
    if (text.contains('SocketException') || text.contains('timeout')) {
      return '节点连接失败，请检查节点在线状态';
    }
    return text.replaceFirst('Exception: ', '');
  }

  @override
  void onClose() {
    _timer?.cancel();
    _nodeWorker?.dispose();
    super.onClose();
  }
}
