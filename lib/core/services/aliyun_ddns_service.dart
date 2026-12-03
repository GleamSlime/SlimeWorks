import 'dart:convert';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/secure_store.dart';

import 'package:slime_works/src/rust/api/aliyun_ddns.dart' as rust_api;

const Loggers _logger = Loggers(name: '阿里云DDNS');

class WatchDomain {
  final String domainName;
  final String rr;
  final String recordType;

  WatchDomain({required this.domainName, required this.rr, this.recordType = 'A'});

  Map<String, dynamic> toMap() => {'domain_name': domainName, 'rr': rr, 'record_type': recordType};

  factory WatchDomain.fromMap(Map<String, dynamic> m) => WatchDomain(
    domainName: m['domain_name'] as String? ?? '',
    rr: m['rr'] as String? ?? '@',
    recordType: m['record_type'] as String? ?? 'A',
  );

  String get fullDomain => rr == '@' ? domainName : '$rr.$domainName';
}

class AliyunDdnsService extends GetxService {
  /// AccessKeySecret 进钥匙串：它和 AK-ID 一起才等于一台云账号的控制权，
  /// 留在 SharedPreferences 明文里会随备份离开这台机器。AK-ID 本身是标识符，照旧。
  static const SecureStore _secure = SecureStore();
  static const String _keyAccessKeyId = 'aliyun_access_key_id';
  static const String _keyAccessKeySecret = 'aliyun_access_key_secret';
  static const String _keyWatchDomains = 'aliyun_watch_domains';
  static const String _keyIntervalSecs = 'aliyun_interval_secs';
  static const String _keyEnabled = 'aliyun_ddns_enabled';
  static const String _keySelectedNodeId = 'aliyun_selected_node_id';

  final RxString accessKeyId = ''.obs;
  final RxString accessKeySecret = ''.obs;
  final RxList<WatchDomain> watchDomains = <WatchDomain>[].obs;
  final RxInt intervalSecs = 300.obs;
  final RxBool enabled = false.obs;

  final RxString currentIp = ''.obs;
  final RxString lastUpdate = ''.obs;
  final RxString lastResult = ''.obs;
  final RxList<Map<String, dynamic>> domainStatuses = <Map<String, dynamic>>[].obs;

  final RxList<Map<String, dynamic>> logs = <Map<String, dynamic>>[].obs;

  final RxString selectedNodeId = ''.obs;

  SharedPreferences? _prefs;
  Timer? _checkTimer;
  bool _isInitialized = false;
  Completer<void>? _initCompleter;

  /// 节点请求专用 Dio：向 [NodeSettingsService] 要，那条路上才带 `X-SW-Auth`
  /// 摘要并绕开系统代理直连。裸 `Dio(...)` 少了授权头，节点一设授权码，
  /// 远程状态/日志连同"该节点支持不支持"的探测会全部吃 401。
  /// late：构造本服务时 NodeSettingsService 未必已注册，第一次发请求才组装。
  late final Dio _dio = GetIt.instance.get<NodeSettingsService>().createNodeDio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 12),
    ),
  );

  bool get isInitialized => _isInitialized;
  bool get isLocal => selectedNodeId.value.isEmpty;

  String? get currentNodeBaseUrl {
    if (isLocal) return null;
    final nodeService = GetIt.instance.get<NodeSettingsService>();
    // 走服务层的"最近应答地址"：直接读 effectiveApiBaseUrl 会永远压在失效的内网那一路
    final base = nodeService.getNodeEffectiveBaseUrl(selectedNodeId.value);
    return base.isEmpty ? null : base;
  }

  Future<void> ensureInitialized() async {
    if (_isInitialized) return;
    if (_initCompleter != null) {
      await _initCompleter!.future;
      return;
    }
    final completer = Completer<void>();
    _initCompleter = completer;
    try {
      await _loadPrefs();
      await _initRustModule();
      if (enabled.value && accessKeyId.value.isNotEmpty) {
        startCheckTimer();
      }
      _isInitialized = true;
      completer.complete();
    } catch (e) {
      // 初始化失败必须回传错误并清空 completer：
      // 否则后续每个 ensureInitialized 都会 await 这个永远不 complete 的 future 挂死
      _isInitialized = false;
      _initCompleter = null;
      if (!completer.isCompleted) completer.completeError(e);
      rethrow;
    }
  }

  Future<void> _loadPrefs() async {
    _prefs = await SharedPreferences.getInstance();
    accessKeyId.value = _prefs?.getString(_keyAccessKeyId) ?? '';
    accessKeySecret.value =
        await _secure.migrateFromPrefs(
          key: _keyAccessKeySecret,
          prefs: _prefs,
        ) ??
        '';
    intervalSecs.value = _prefs?.getInt(_keyIntervalSecs) ?? 300;
    enabled.value = _prefs?.getBool(_keyEnabled) ?? false;
    selectedNodeId.value = _prefs?.getString(_keySelectedNodeId) ?? '';
    _bindGlobalNodeSelection();

    final domainsJson = _prefs?.getString(_keyWatchDomains) ?? '[]';
    try {
      final list = jsonDecode(domainsJson) as List<dynamic>;
      watchDomains.value = list.map((e) => WatchDomain.fromMap(e as Map<String, dynamic>)).toList();
    } catch (_) {
      watchDomains.value = [];
    }
  }

  Future<void> _savePrefs() async {
    await _prefs?.setString(_keyAccessKeyId, accessKeyId.value);
    await _secure.write(key: _keyAccessKeySecret, value: accessKeySecret.value);
    await _prefs?.setInt(_keyIntervalSecs, intervalSecs.value);
    await _prefs?.setBool(_keyEnabled, enabled.value);
    // 远程模式下 selectedNodeId 是全局节点的投影，不覆盖本页自己的记忆值
    if (_nodeSettingsService?.isRemoteMode != true) {
      await _prefs?.setString(_keySelectedNodeId, selectedNodeId.value);
    }
    final domainsJson = jsonEncode(watchDomains.map((e) => e.toMap()).toList());
    await _prefs?.setString(_keyWatchDomains, domainsJson);
  }

  /// 全局远程节点模式下，本页数据节点跟随全局选择；切回本机时恢复自己记住的节点。
  void _bindGlobalNodeSelection() {
    final nodeService = _nodeSettingsService;
    if (nodeService == null) return;
    void apply() {
      selectedNodeId.value = nodeService.resolveNodeSelection(
        _prefs?.getString(_keySelectedNodeId) ?? '',
      );
    }

    apply();
    ever<String>(nodeService.activeNodeId, (_) => apply());
  }

  /// 单元测试里不会注册节点服务，按需取、取不到就跳过全局联动。
  NodeSettingsService? get _nodeSettingsService =>
      GetIt.instance.isRegistered<NodeSettingsService>()
          ? GetIt.instance<NodeSettingsService>()
          : null;

  Future<void> setAccessKeyId(String value) async {
    accessKeyId.value = value;
    await _prefs?.setString(_keyAccessKeyId, value);
  }

  Future<void> setAccessKeySecret(String value) async {
    accessKeySecret.value = value;
    await _secure.write(key: _keyAccessKeySecret, value: value);
  }

  Future<void> setIntervalSecs(int value) async {
    intervalSecs.value = value;
    await _prefs?.setInt(_keyIntervalSecs, value);
    if (enabled.value) _restartTimer();
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    await _prefs?.setBool(_keyEnabled, value);
    try {
      rust_api.aliyunDdnsSetEnabled(enabled: value);
    } catch (e) {
      _logger.error('同步DDNS开关状态失败: $e');
    }
    if (value) {
      startCheckTimer();
    } else {
      stopCheckTimer();
    }
  }

  Future<void> setSelectedNodeId(String nodeId) async {
    selectedNodeId.value = nodeId;
    // 远程模式下 selectedNodeId 是全局节点的投影，**不能**覆盖本页自己的记忆值。
    //
    // 少这个保护会出现：顶栏提示「设置均作用于该节点」，用户却在设置页把
    // 阿里云切回「本机」，于是这一块静默脱离全局节点、读写的还是本机数据——
    // 与电力统计 / 流水账 / Sentry 三家（都已有同样判断）行为不一致。
    if (_nodeSettingsService?.isRemoteMode != true) {
      await _prefs?.setString(_keySelectedNodeId, nodeId);
    }
  }

  Future<void> addWatchDomain(WatchDomain domain) async {
    watchDomains.add(domain);
    await _savePrefs();
    await updateConfig();
  }

  Future<void> removeWatchDomain(int index) async {
    watchDomains.removeAt(index);
    await _savePrefs();
    await updateConfig();
  }

  String _buildConfigJson() {
    return jsonEncode({
      'access_key_id': accessKeyId.value,
      'access_key_secret': accessKeySecret.value,
      'watch_domains': watchDomains.map((e) => e.toMap()).toList(),
      'interval_secs': intervalSecs.value,
      'enabled': enabled.value,
    });
  }

  Future<void> initRustModule() async {
    try {
      rust_api.aliyunDdnsInit(configJson: _buildConfigJson());
      _logger.info('阿里云DDNS模块初始化完成');
    } catch (e) {
      _logger.error('阿里云DDNS模块初始化失败: $e');
    }
  }

  Future<void> _initRustModule() async {
    await initRustModule();
  }

  Future<void> updateConfig() async {
    try {
      rust_api.aliyunDdnsUpdateConfig(configJson: _buildConfigJson());
      // Rust 写成功后再落 SharedPreferences；失败时不写，保留可重试状态。
      await _savePrefs();
      _logger.info('阿里云DDNS配置已更新');
    } catch (e) {
      _logger.error('阿里云DDNS配置更新失败: $e');
      // 不再吞掉：调用方需要知道保存失败并提示用户。
      rethrow;
    }
  }

  Future<String> checkAndUpdate() async {
    try {
      final result = await rust_api.aliyunDdnsCheckAndUpdate();
      await refreshStatus();
      await refreshLogs();
      _logger.info('DDNS检查完成: $result');
      return result;
    } catch (e) {
      _logger.error('DDNS检查失败: $e');
      lastResult.value = '检查失败: $e';
      return '检查失败: $e';
    }
  }

  Future<void> refreshStatus() async {
    try {
      final statusJson = rust_api.aliyunDdnsGetStatus();
      final status = jsonDecode(statusJson) as Map<String, dynamic>;
      currentIp.value = status['current_ip'] as String? ?? '';
      lastUpdate.value = status['last_update'] as String? ?? '';
      lastResult.value = status['last_result'] as String? ?? '';
      final ds = status['domain_statuses'] as List<dynamic>? ?? [];
      domainStatuses.value = ds.map((e) => e as Map<String, dynamic>).toList();
    } catch (e) {
      _logger.error('获取DDNS状态失败: $e');
    }
  }

  Future<void> refreshLogs() async {
    try {
      final logsJson = rust_api.aliyunDdnsGetLogs();
      final list = jsonDecode(logsJson) as List<dynamic>;
      logs.value = list.map((e) => e as Map<String, dynamic>).toList();
    } catch (e) {
      _logger.error('获取DDNS日志失败: $e');
    }
  }

  Future<void> clearLogs() async {
    try {
      rust_api.aliyunDdnsClearLogs();
      logs.clear();
    } catch (e) {
      _logger.error('清除DDNS日志失败: $e');
    }
  }

  void startCheckTimer() {
    stopCheckTimer();
    if (!enabled.value) return;

    _checkTimer = Timer.periodic(Duration(seconds: intervalSecs.value), (_) async {
      await checkAndUpdate();
    });

    checkAndUpdate();
    _logger.info('DDNS定时检查已启动，间隔${intervalSecs.value}秒');
  }

  void stopCheckTimer() {
    _checkTimer?.cancel();
    _checkTimer = null;
  }

  void _restartTimer() {
    if (enabled.value) startCheckTimer();
  }

  // ── 远程节点 API ──────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> fetchRemoteStatus() async {
    final baseUrl = currentNodeBaseUrl;
    if (baseUrl == null) throw StateError('未选择远程节点');

    final response = await _dio.get<Map<String, dynamic>>('$baseUrl/aliyun/status');
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] == true && body['data'] is Map) {
      return Map<String, dynamic>.from(body['data'] as Map);
    }
    throw Exception(body['error']?.toString() ?? '获取远程状态失败');
  }

  Future<List<Map<String, dynamic>>> fetchRemoteLogs() async {
    final baseUrl = currentNodeBaseUrl;
    if (baseUrl == null) throw StateError('未选择远程节点');

    final response = await _dio.get<Map<String, dynamic>>('$baseUrl/aliyun/logs');
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] == true && body['data'] is List) {
      return (body['data'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    throw Exception(body['error']?.toString() ?? '获取远程日志失败');
  }

  Future<List<WatchDomain>> fetchRemoteWatchDomains() async {
    final baseUrl = currentNodeBaseUrl;
    if (baseUrl == null) throw StateError('未选择远程节点');

    final response = await _dio.get<Map<String, dynamic>>('$baseUrl/aliyun/watch_domains');
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] == true && body['data'] is List) {
      return (body['data'] as List)
          .whereType<Map>()
          .map((e) => WatchDomain.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    }
    throw Exception(body['error']?.toString() ?? '获取远程监控域名失败');
  }

  Future<String> remoteCheckAndUpdate() async {
    final baseUrl = currentNodeBaseUrl;
    if (baseUrl == null) throw StateError('未选择远程节点');

    final response = await _dio.post<Map<String, dynamic>>('$baseUrl/aliyun/check_and_update');
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] == true && body['data'] is Map) {
      return (body['data'] as Map)['result']?.toString() ?? '检查完成';
    }
    throw Exception(body['error']?.toString() ?? '远程检查更新失败');
  }

  Future<bool> checkNodeAliyunAvailable(String baseUrl) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '$baseUrl/aliyun/status',
        options: Options(
          // 同电力统计：面板只对"已探到在线"的节点发这颗探测，慢不等于不支持。
          // 原先照搬连通性快速档的 200ms，手机走外网时 DNS + 握手就能压线超时。
          connectTimeout: NodeSettingsService.probeConfirmTimeout,
          sendTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      return response.statusCode == 200 && response.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  void onClose() {
    stopCheckTimer();
    super.onClose();
  }
}
