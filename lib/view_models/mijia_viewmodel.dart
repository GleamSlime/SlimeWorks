import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/mijia_service.dart';

/// 米家设备列表卡片：设备 + 最新一次采样。
class MijiaDeviceCard {
  final String did;
  final String name;
  final String model;
  final bool supported;
  final int position;
  final MijiaLatest? latest;

  const MijiaDeviceCard({
    required this.did,
    required this.name,
    required this.model,
    required this.supported,
    required this.position,
    this.latest,
  });

  factory MijiaDeviceCard.fromMap(Map<String, dynamic> m) {
    final device = _asStringKeyedMap(m['device']) ?? const <String, dynamic>{};
    final latest = _asStringKeyedMap(m['latest']);
    return MijiaDeviceCard(
      // 节点 JSON 经过不同版本/代理后，did 可能是数字；强转 String 会让
      // 整个卡片列表在 Obx 里抛类型异常，页面直接变 release 灰屏。
      did: _asString(device['did']),
      name: _asString(device['name'], fallback: '未命名设备'),
      model: _asString(device['model']),
      supported: _asBool(device['supported']),
      position: _asInt(device['position'], fallback: 9999),
      latest: latest == null ? null : MijiaLatest.fromMap(latest),
    );
  }
}

/// 容错读取节点 JSON：Map 可能是 `Map<dynamic, dynamic>`（jsonDecode 永远是
/// String 键，但测试桩/某些平台通道会给 dynamic 键），不能直接 cast。
Map<String, dynamic>? _asStringKeyedMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  return null;
}

String _asString(Object? value, {String fallback = ''}) {
  if (value == null) return fallback;
  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

double _asDouble(Object? value, {double fallback = -1}) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? fallback;
  return fallback;
}

bool _asBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }
  return false;
}

/// 最新采样。Rust 侧 -1 表示设备没有该属性，UI 按「—」渲染。
class MijiaLatest {
  final int timestamp;
  final double powerW;
  final double cumulativeKwh;
  final double todayKwh;
  final double voltage;
  final double currentA;
  final double temperature;
  final bool switchOn;

  const MijiaLatest({
    required this.timestamp,
    required this.powerW,
    required this.cumulativeKwh,
    required this.todayKwh,
    required this.voltage,
    required this.currentA,
    required this.temperature,
    required this.switchOn,
  });

  factory MijiaLatest.fromMap(Map<String, dynamic> m) => MijiaLatest(
    timestamp: _asInt(m['timestamp']),
    powerW: _asDouble(m['power_w']),
    cumulativeKwh: _asDouble(m['cumulative_kwh']),
    todayKwh: _asDouble(m['today_kwh']),
    voltage: _asDouble(m['voltage']),
    currentA: _asDouble(m['current_a']),
    temperature: _asDouble(m['temperature']),
    switchOn: _asBool(m['switch_on']),
  );

  DateTime get time =>
      DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);

  /// 与 Rust/Swift Widget 的 CURRENT_POWER_MAX_AGE_SECS 保持一致。
  static const Duration currentPowerMaxAge = Duration(minutes: 30);

  bool get hasValidPower => powerW >= 0;

  bool isPowerFresh({DateTime? now}) {
    if (!hasValidPower || timestamp <= 0) return false;
    final sampleAt = time;
    final age = (now ?? DateTime.now()).difference(sampleAt);
    return age >= Duration.zero && age <= currentPowerMaxAge;
  }

  String powerDisplay({DateTime? now}) {
    if (!hasValidPower) return '—';
    if (!isPowerFresh(now: now)) return '采样已过期';
    return '${powerW.toStringAsFixed(1)} W';
  }
}

/// 米家页面共用的状态层：绑定服务、30 秒自动刷新、错误可见。
///
/// 列表、详情与统计页通过 acquireForPage/releaseFromPage 引用计数共享，
/// 免得三层页面各起一个轮询定时器打同一批节点动作。
class MijiaViewModel extends GetxController {
  final MijiaService _service = GetIt.instance.get<MijiaService>();

  // 配置
  final RxString username = ''.obs;
  final RxBool enabled = false.obs;
  final RxInt intervalSecs = 300.obs;
  final RxString currentNodeId = ''.obs;

  // 运行时状态
  final RxBool loggedIn = false.obs;
  final RxBool sessionExpired = false.obs;
  final RxBool isPolling = false.obs;
  final RxString lastFetch = ''.obs;
  final RxString lastResult = ''.obs;
  final RxInt deviceCount = 0.obs;
  final RxInt supportedCount = 0.obs;

  // 数据
  final RxList<MijiaDeviceCard> cards = <MijiaDeviceCard>[].obs;
  final RxList<Map<String, dynamic>> logs = <Map<String, dynamic>>[].obs;
  final RxString errorMessage = ''.obs;
  final RxBool isLoaded = false.obs;
  final RxBool isFetching = false.obs;

  /// 演示模式/未选节点都按本机处理
  bool get isLocal => _service.isLocal;

  bool get hasSessionExpired =>
      sessionExpired.value ||
      isMijiaSessionExpiredMessage(lastResult.value, httpStatus: false);

  /// 状态字段、最近结果或本次异常任一明确表明过期，都必须保留登录入口。
  bool get needsRelogin => !loggedIn.value || hasSessionExpired;

  String get displayNodeId => _service.isLocal ? '' : currentNodeId.value;

  StreamSubscription? _enabledSub;
  StreamSubscription? _intervalSub;
  StreamSubscription? _selectedNodeSub;
  StreamSubscription? _loggedInSub;
  StreamSubscription? _sessionExpiredSub;
  StreamSubscription? _isPollingSub;
  StreamSubscription? _lastFetchSub;
  StreamSubscription? _lastResultSub;
  StreamSubscription? _deviceCountSub;
  StreamSubscription? _supportedCountSub;
  StreamSubscription? _overviewsSub;
  StreamSubscription? _logsSub;

  Timer? _autoRefreshTimer;

  /// 列表、详情、统计可能同时位于路由栈中，按页面持有数共享同一个实例。
  int _pageReferences = 0;

  /// 当前可见（TickerMode 开启）的页面持有数；为 0 时销毁 30 秒轮询。
  int _visiblePageReferences = 0;
  bool _serviceBound = false;
  bool _closed = false;

  /// 页面进入时获取共享实例；深链直达且尚未注册时才自行创建。
  static MijiaViewModel acquireForPage() {
    final viewModel = Get.isRegistered<MijiaViewModel>()
        ? Get.find<MijiaViewModel>()
        : Get.put(MijiaViewModel());
    viewModel._pageReferences++;
    return viewModel;
  }

  /// 页面退出时释放引用；最后一个页面退出且注册表仍是本实例时才销毁。
  void releaseFromPage() {
    if (_pageReferences > 0) _pageReferences--;
    if (_pageReferences > 0) return;
    if (!Get.isRegistered<MijiaViewModel>()) return;
    if (!identical(Get.find<MijiaViewModel>(), this)) return;
    Get.delete<MijiaViewModel>(force: true);
  }

  @override
  void onInit() {
    super.onInit();
    _service.ensureInitialized().then((_) {
      // 深链页面可能在异步初始化完成前就退出；已销毁实例不能再订阅或起定时器。
      if (_closed) return;
      _onServiceInitialized();
      refreshAll();
    });
  }

  void _onServiceInitialized() {
    if (_serviceBound || isLoaded.value) return;
    _serviceBound = true;
    _bindService();
    _loadFromService();
    currentNodeId.value = _service.selectedNodeId.value;
    // 唯一的 30 秒调度源：状态 + 设备概览；没有可见页面时销毁。
    _syncAutoRefresh();
  }

  /// 页面可见性变化时由页面调用；多个页面共享实例，可见页面为 0 时停止轮询。
  void pageVisibilityChanged(bool visible) {
    final next = (_visiblePageReferences + (visible ? 1 : -1)).clamp(0, 999);
    if (next == _visiblePageReferences) return;
    _visiblePageReferences = next;
    _syncAutoRefresh();
    if (visible && _visiblePageReferences > 0 && isLoaded.value && !isFetching.value) {
      refreshStatus();
      refreshOverviews();
    }
  }

  void _syncAutoRefresh() {
    if (_visiblePageReferences > 0) {
      _autoRefreshTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
        if (!isFetching.value) {
          refreshStatus();
          refreshOverviews();
        }
      });
    } else {
      _autoRefreshTimer?.cancel();
      _autoRefreshTimer = null;
    }
  }

  void _bindService() {
    _enabledSub = _service.enabled.listen((v) => enabled.value = v);
    _intervalSub = _service.intervalSecs.listen((v) => intervalSecs.value = v);
    _selectedNodeSub =
        _service.selectedNodeId.listen((v) => currentNodeId.value = v);
    _loggedInSub = _service.loggedIn.listen((v) => loggedIn.value = v);
    _sessionExpiredSub = _service.sessionExpired.listen((v) => sessionExpired.value = v);
    _isPollingSub = _service.isPolling.listen((v) => isPolling.value = v);
    _lastFetchSub = _service.lastFetch.listen((v) => lastFetch.value = v);
    _lastResultSub = _service.lastResult.listen((v) => lastResult.value = v);
    _deviceCountSub = _service.deviceCount.listen((v) => deviceCount.value = v);
    _supportedCountSub =
        _service.supportedCount.listen((v) => supportedCount.value = v);
    _overviewsSub = _service.overviews.listen((_) => _rebuildCards());
    _logsSub = _service.logs.listen((v) => logs.value = List.of(v));
  }

  void _loadFromService() {
    username.value = _service.username.value;
    enabled.value = _service.enabled.value;
    intervalSecs.value = _service.intervalSecs.value;
    loggedIn.value = _service.loggedIn.value;
    sessionExpired.value = _service.sessionExpired.value;
    isPolling.value = _service.isPolling.value;
    lastFetch.value = _service.lastFetch.value;
    lastResult.value = _service.lastResult.value;
    deviceCount.value = _service.deviceCount.value;
    supportedCount.value = _service.supportedCount.value;
    logs.value = List.of(_service.logs);
    _rebuildCards();
    isLoaded.value = true;
  }

  /// 设备列表按米家 App 的排序（position）呈现
  void _rebuildCards() {
    final list = _service.overviews
        .map((e) => MijiaDeviceCard.fromMap(e))
        .toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    cards.value = list;
  }

  Future<void> refreshAll({bool throwOnError = false}) async {
    await _service.ensureInitialized();
    if (!_closed) _onServiceInitialized();
    if (!throwOnError) {
      await Future.wait([refreshStatus(), refreshOverviews(), refreshLogs()]);
      isLoaded.value = true;
      return;
    }

    Object? firstError;
    await Future.wait([
      for (final future in <Future<void>>[
        refreshStatus(throwOnError: true),
        refreshOverviews(throwOnError: true),
      ])
        future.catchError((Object error) {
          firstError ??= error;
        }),
      refreshLogs(),
    ]);
    isLoaded.value = true;
    if (firstError != null) {
      errorMessage.value = '刷新米家设备失败: $firstError';
      throw firstError!;
    }
    errorMessage.value = '';
  }

  Future<void> refreshStatus({bool throwOnError = false}) async {
    try {
      await _service.refreshStatus(throwOnError: throwOnError);
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取米家状态失败: $e';
      if (throwOnError) rethrow;
    }
  }

  Future<void> refreshOverviews({bool throwOnError = false}) async {
    try {
      await _service.refreshOverviews(throwOnError: throwOnError);
      _rebuildCards();
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '读取米家设备失败: $e';
      if (throwOnError) rethrow;
    }
  }

  Future<void> refreshLogs() async {
    try {
      await _service.refreshLogs();
      logs.value = List.of(_service.logs);
    } catch (e) {
      // 日志读失败不值得打断主流程，静默即可
    }
  }

  Future<void> login(String user, String password) async {
    try {
      await _service.login(user, password);
      loggedIn.value = true;
      sessionExpired.value = false;
      errorMessage.value = '';
      await refreshAll();
    } catch (e) {
      errorMessage.value = '登录失败: $e';
      rethrow;
    }
  }

  Future<bool> reloginWithSavedPassword() async {
    final ok = await _service.reloginWithSavedPassword();
    if (ok) await refreshAll();
    return ok;
  }

  // ── 扫码登录通道：状态就是服务里的同一批 Rx，页面直接 Obx ──────────────────

  RxString get qrStatus => _service.qrStatus;
  RxString get qrMessage => _service.qrMessage;
  RxString get qrLoginUrl => _service.qrLoginUrl;

  Future<void> qrStart() => _service.qrStart();

  Future<void> qrPollStatus() => _service.qrPollStatus();

  Future<void> qrCancel() => _service.qrCancel();

  Future<void> logout() async {
    await _service.logout();
    loggedIn.value = false;
    sessionExpired.value = false;
    cards.clear();
  }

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

  Future<void> toggleEnabled(bool value) async {
    await _service.setEnabled(value);
  }

  Future<void> saveIntervalSecs(int value) async {
    await _service.setIntervalSecs(value);
  }

  Future<void> setSwitch(String did, bool on) async {
    try {
      await _service.setSwitch(did, on);
      // 云端生效有延迟，立刻回读一次概览而不是乐观翻转开关
      await refreshOverviews();
    } catch (e) {
      errorMessage.value = '开关操作失败: $e';
      rethrow;
    }
  }

  Future<void> startPolling() => _service.startPolling();

  Future<void> stopPolling() => _service.stopPolling();

  Future<void> clearLogs() async {
    await _service.clearLogs();
    logs.clear();
  }

  Future<void> refreshDevices() async {
    try {
      await _service.refreshDevices();
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '刷新设备列表失败: $e';
      rethrow;
    }
  }

  // ── 统计页数据通道（直连服务的双路实现）────────────────────────────────

  Future<Map<String, dynamic>> summary(String did) => _service.summary(did);

  Future<List<Map<String, dynamic>>> trend(String did, String range) =>
      _service.trend(did, range);

  Future<Map<String, dynamic>> energyStats(
    String did,
    String preset,
    String anchor,
  ) => _service.energyStats(did, preset, anchor);

  Future<void> switchNode(String nodeId) async {
    currentNodeId.value = nodeId;
    await _service.setSelectedNodeId(nodeId);
    cards.clear();
    logs.clear();
    await refreshAll();
  }

  Future<bool> checkNodeMijiaAvailable(String baseUrl) =>
      _service.checkNodeMijiaAvailable(baseUrl);

  @override
  void onClose() {
    _closed = true;
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _enabledSub?.cancel();
    _intervalSub?.cancel();
    _selectedNodeSub?.cancel();
    _loggedInSub?.cancel();
    _sessionExpiredSub?.cancel();
    _isPollingSub?.cancel();
    _lastFetchSub?.cancel();
    _lastResultSub?.cancel();
    _deviceCountSub?.cancel();
    _supportedCountSub?.cancel();
    _overviewsSub?.cancel();
    _logsSub?.cancel();
    super.onClose();
  }
}

/// 米家页面共享的可见性跟踪：TickerMode 变化时通知 [MijiaViewModel]。
mixin MijiaPageVisibilityMixin<T extends StatefulWidget> on State<T> {
  /// 页面持有的共享 ViewModel。
  MijiaViewModel get viewModel;

  bool? _pageVisible;

  /// 当前页面是否可见。
  bool get pageVisible => _pageVisible == true;

  /// 可见性变化后供页面追加处理。
  void onPageVisibilityChanged(bool visible) {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    viewModel.pageVisibilityChanged(visible);
    onPageVisibilityChanged(visible);
  }

  @override
  void dispose() {
    if (_pageVisible == true) {
      _pageVisible = false;
      viewModel.pageVisibilityChanged(false);
      onPageVisibilityChanged(false);
    }
    super.dispose();
  }
}
