import 'dart:async';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/aliyun_ddns_service.dart';

class AliyunDdnsViewModel extends GetxController {
  final AliyunDdnsService _service = GetIt.instance.get<AliyunDdnsService>();

  final RxBool isEnabled = false.obs;
  final RxString currentIp = ''.obs;
  final RxString lastUpdate = ''.obs;
  final RxString lastResult = ''.obs;
  final RxList<Map<String, dynamic>> domainStatuses = <Map<String, dynamic>>[].obs;

  final RxString accessKeyId = ''.obs;
  final RxString accessKeySecret = ''.obs;
  final RxList<WatchDomain> watchDomains = <WatchDomain>[].obs;
  final RxInt intervalSecs = 300.obs;

  final RxList<Map<String, dynamic>> logs = <Map<String, dynamic>>[].obs;

  final RxBool isChecking = false.obs;
  final RxBool isConfigLoaded = false.obs;

  final RxString currentNodeId = ''.obs;

  /// 最近一次读取失败的原因；空串表示没有错误。
  ///
  /// 此前三处远程读取全是 `catch (_) {}`，错误只被丢掉：节点连不上、
  /// 授权码错、模块未初始化……在用户眼里一律变成「空列表 + 全 0」，
  /// 被误导成「功能还没接好」。页面据此显示原因。
  final RxString errorMessage = ''.obs;

  bool get isLocal => currentNodeId.value.isEmpty;

  StreamSubscription? _enabledSub;
  StreamSubscription? _currentIpSub;
  StreamSubscription? _lastUpdateSub;
  StreamSubscription? _lastResultSub;
  StreamSubscription? _logsSub;
  StreamSubscription? _accessKeyIdSub;
  StreamSubscription? _accessKeySecretSub;
  StreamSubscription? _watchDomainsSub;
  StreamSubscription? _intervalSecsSub;
  StreamSubscription? _domainStatusesSub;
  StreamSubscription? _selectedNodeIdSub;

  @override
  void onInit() {
    super.onInit();
    _service.ensureInitialized().then((_) {
      _bindService();
      _loadFromService();
      currentNodeId.value = _service.selectedNodeId.value;
    });
  }

  void _bindService() {
    _enabledSub = _service.enabled.listen((v) => isEnabled.value = v);
    _currentIpSub = _service.currentIp.listen((v) => currentIp.value = v);
    _lastUpdateSub = _service.lastUpdate.listen((v) => lastUpdate.value = v);
    _lastResultSub = _service.lastResult.listen((v) => lastResult.value = v);
    _logsSub = _service.logs.listen((v) => logs.value = v);
    _accessKeyIdSub = _service.accessKeyId.listen((v) => accessKeyId.value = v);
    _accessKeySecretSub = _service.accessKeySecret.listen((v) => accessKeySecret.value = v);
    _watchDomainsSub = _service.watchDomains.listen((v) => watchDomains.value = v);
    _intervalSecsSub = _service.intervalSecs.listen((v) => intervalSecs.value = v);
    _domainStatusesSub = _service.domainStatuses.listen((v) => domainStatuses.value = v);
    _selectedNodeIdSub = _service.selectedNodeId.listen((v) => currentNodeId.value = v);
  }

  void _loadFromService() {
    isEnabled.value = _service.enabled.value;
    currentIp.value = _service.currentIp.value;
    lastUpdate.value = _service.lastUpdate.value;
    lastResult.value = _service.lastResult.value;
    accessKeyId.value = _service.accessKeyId.value;
    accessKeySecret.value = _service.accessKeySecret.value;
    watchDomains.value = _service.watchDomains.toList();
    intervalSecs.value = _service.intervalSecs.value;
    domainStatuses.value = _service.domainStatuses.toList();
    isConfigLoaded.value = true;
  }

  Future<void> switchNode(String nodeId) async {
    currentNodeId.value = nodeId;
    await _service.setSelectedNodeId(nodeId);
    currentIp.value = '';
    lastUpdate.value = '';
    lastResult.value = '';
    domainStatuses.clear();
    watchDomains.clear();
    logs.clear();
    await refreshAll();
  }

  Future<void> refreshAll() async {
    await Future.wait([refreshStatus(), refreshLogs(), refreshWatchDomains()]);
  }

  Future<void> toggleEnabled(bool value) async {
    if (!isLocal) return;
    await _service.setEnabled(value);
    if (value) {
      await _service.initRustModule();
      _service.startCheckTimer();
    } else {
      _service.stopCheckTimer();
    }
  }

  /// 本地配置写入统一包装：失败要显示在页面上，不能只写日志。
  Future<void> _saveLocal(Future<void> Function() action) async {
    try {
      await action();
      errorMessage.value = '';
    } catch (e) {
      errorMessage.value = '保存 DDNS 配置失败: $e';
    }
  }

  Future<void> saveAccessKeyId(String value) async {
    if (!isLocal) return;
    await _saveLocal(() async {
      await _service.setAccessKeyId(value);
      await _service.updateConfig();
    });
  }

  Future<void> saveAccessKeySecret(String value) async {
    if (!isLocal) return;
    await _saveLocal(() async {
      await _service.setAccessKeySecret(value);
      await _service.updateConfig();
    });
  }

  Future<void> addWatchDomain(WatchDomain domain) async {
    if (!isLocal) return;
    await _saveLocal(() => _service.addWatchDomain(domain));
  }

  Future<void> removeWatchDomain(int index) async {
    if (!isLocal) return;
    await _saveLocal(() => _service.removeWatchDomain(index));
  }

  Future<void> saveIntervalSecs(int value) async {
    if (!isLocal) return;
    await _saveLocal(() async {
      await _service.setIntervalSecs(value);
      await _service.updateConfig();
    });
  }

  Future<void> checkNow() async {
    isChecking.value = true;
    try {
      if (isLocal) {
        await _service.checkAndUpdate();
      } else {
        final result = await _service.remoteCheckAndUpdate();
        lastResult.value = result;
        await refreshStatus();
        await refreshLogs();
      }
    } finally {
      isChecking.value = false;
    }
  }

  // 三类刷新各自记录错误，再汇总到 errorMessage。
  // 之前任何一路成功都会把另一路的错误清空，页面会误以为全部正常。
  String _statusError = '';
  String _logsError = '';
  String _domainsError = '';

  void _applyRefreshError() {
    errorMessage.value = _statusError.isNotEmpty
        ? _statusError
        : _logsError.isNotEmpty
        ? _logsError
        : _domainsError;
  }

  Future<void> refreshStatus() async {
    try {
      if (isLocal) {
        await _service.refreshStatus();
      } else {
        final status = await _service.fetchRemoteStatus();
        currentIp.value = status['current_ip'] as String? ?? '';
        lastUpdate.value = status['last_update'] as String? ?? '';
        lastResult.value = status['last_result'] as String? ?? '';
        final ds = status['domain_statuses'] as List<dynamic>? ?? [];
        domainStatuses.value = ds.map((e) => e as Map<String, dynamic>).toList();
        isEnabled.value = status['enabled'] as bool? ?? false;
      }
      _statusError = '';
    } catch (e) {
      _statusError = '读取 DDNS 状态失败: $e';
    }
    _applyRefreshError();
  }

  Future<void> refreshLogs() async {
    try {
      if (isLocal) {
        await _service.refreshLogs();
      } else {
        final remoteLogs = await _service.fetchRemoteLogs();
        logs.value = remoteLogs;
      }
      _logsError = '';
    } catch (e) {
      _logsError = '读取 DDNS 日志失败: $e';
    }
    _applyRefreshError();
  }

  Future<void> refreshWatchDomains() async {
    try {
      if (isLocal) {
        _domainsError = '';
        _applyRefreshError();
        return;
      }
      final remoteDomains = await _service.fetchRemoteWatchDomains();
      watchDomains.value = remoteDomains;
      _domainsError = '';
    } catch (e) {
      _domainsError = '读取监控域名失败: $e';
    }
    _applyRefreshError();
  }

  Future<void> clearLogs() async {
    if (!isLocal) return;
    await _service.clearLogs();
  }

  Future<bool> checkNodeAliyunAvailable(String baseUrl) async {
    return _service.checkNodeAliyunAvailable(baseUrl);
  }

  @override
  void onClose() {
    _enabledSub?.cancel();
    _currentIpSub?.cancel();
    _lastUpdateSub?.cancel();
    _lastResultSub?.cancel();
    _logsSub?.cancel();
    _accessKeyIdSub?.cancel();
    _accessKeySecretSub?.cancel();
    _watchDomainsSub?.cancel();
    _intervalSecsSub?.cancel();
    _domainStatusesSub?.cancel();
    _selectedNodeIdSub?.cancel();
    super.onClose();
  }
}
