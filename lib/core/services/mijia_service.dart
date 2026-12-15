import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/secure_store.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/mock/seams/mijia_api_seam.dart' as rust_api;

const Loggers _logger = Loggers(name: '米家');

/// 与 Rust `session::is_expired_error` 对齐：只认明确的认证失效，
/// 不把普通 403、500、超时或“未登录”混为令牌过期。
bool isMijiaSessionExpiredMessage(String message, {bool httpStatus = true}) {
  final upper = message.toUpperCase();
  const markers = <String>[
    'SESSION_EXPIRED',
    'SERVICETOKEN_EXPIRED',
    'SERVICE_TOKEN_EXPIRED',
    '"CODE":3',
    'CODE=3',
    '会话过期',
    '登录已过期',
    '登录状态已过期',
    '未登录小米云',
  ];
  if (markers.any(upper.contains)) return true;
  if (!httpStatus) return false;
  return const <String>[
    'HTTP 401',
    'HTTP 426',
    'STATUS CODE: 401',
    'STATUS CODE: 426',
    'CLIENT ERROR (401',
    'CLIENT ERROR (426',
  ].any(upper.contains);
}

/// 米家服务：桌面/移动本机 FFI 直连小米云，或切到远程节点由节点代抓代存。
///
/// 两条路共用同一套动作名（节点 action 与 FFI 一一对应），页面只面对本服务。
/// 小米口令只进系统安全存储（本机）或节点内存（远程），绝不写 SharedPreferences、
/// 绝不进日志。
class MijiaService extends GetxService {
  static const String _keyUsername = 'mijia_username';
  static const String _keyEnabled = 'mijia_enabled';
  static const String _keyInterval = 'mijia_interval_secs';
  static const String _keySelectedNodeId = 'mijia_selected_node_id';
  static const String _secureKeyPassword = 'mijia_password';

  final RxString username = ''.obs;
  final RxBool enabled = false.obs;
  final RxInt intervalSecs = 300.obs;
  final RxString selectedNodeId = ''.obs;

  // 运行时状态
  final RxBool loggedIn = false.obs;

  /// 明确的令牌失效必须独立锁存：旧节点可能仍回 logged_in=true，
  /// 状态回读也可能失败，不能因此把重新登录入口藏起来。
  final RxBool sessionExpired = false.obs;
  final RxBool isPolling = false.obs;
  final RxString lastFetch = ''.obs;
  final RxString lastResult = ''.obs;
  final RxInt deviceCount = 0.obs;
  final RxInt supportedCount = 0.obs;

  /// 设备概览：device{did,name,model,supported,position} + latest{采样}
  final RxList<Map<String, dynamic>> overviews = <Map<String, dynamic>>[].obs;
  final RxList<Map<String, dynamic>> logs = <Map<String, dynamic>>[].obs;

  final FlutterSecureStorage _secure = kSecureStorage;
  SharedPreferences? _prefs;
  bool _isInitialized = false;
  Completer<void>? _initCompleter;

  /// 节点请求专用 Dio：必须走 NodeSettingsService 那条路才带 `X-SW-Auth`
  late final Dio _dio = GetIt.instance.get<NodeSettingsService>().createNodeDio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      // 小米云抓取一轮要几秒，给足余量
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  bool get isInitialized => _isInitialized;

  /// 演示模式下一律按本机解析（同电力统计）
  bool get isLocal => MockMode.enabled || selectedNodeId.value.isEmpty;

  String? get currentNodeBaseUrl {
    if (isLocal) return null;
    final nodeService = GetIt.instance.get<NodeSettingsService>();
    final base = nodeService.getNodeEffectiveBaseUrl(selectedNodeId.value);
    return base.isEmpty ? null : base;
  }

  NodeSettingsService? get _nodeSettingsService =>
      GetIt.instance.isRegistered<NodeSettingsService>()
          ? GetIt.instance<NodeSettingsService>()
          : null;

  /// 本机数据库存放路径：桌面沿用 ~/.slime_works，移动端进应用文档目录——
  /// 移动端同样要持久化，手机不挂节点也能积累自己的统计
  Future<String> _computeDbPath() async {
    if (Platform.isMacOS || Platform.isLinux) {
      final home = Platform.environment['HOME'] ?? '.';
      return '$home/.slime_works/mijia.db';
    }
    if (Platform.isWindows) {
      final appdata = Platform.environment['APPDATA'] ?? '.';
      return '$appdata\\slime_works\\mijia.db';
    }
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}/mijia.db';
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
      _isInitialized = true;
      completer.complete();
    } catch (e) {
      // 初始化失败必须回传并清空 completer，否则后来者 await 挂死
      _isInitialized = false;
      _initCompleter = null;
      if (!completer.isCompleted) completer.completeError(e);
      rethrow;
    }
  }

  Future<void> _loadPrefs() async {
    _prefs = await SharedPreferences.getInstance();
    username.value = _prefs?.getString(_keyUsername) ?? '';
    enabled.value = _prefs?.getBool(_keyEnabled) ?? false;
    intervalSecs.value = _prefs?.getInt(_keyInterval) ?? 300;
    selectedNodeId.value = _prefs?.getString(_keySelectedNodeId) ?? '';
    _bindGlobalNodeSelection();
  }

  /// 全局远程节点模式：数据节点跟随全局选择；切回本机时恢复本页记忆值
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

  Future<void> _savePrefs() async {
    await _prefs?.setString(_keyUsername, username.value);
    await _prefs?.setBool(_keyEnabled, enabled.value);
    await _prefs?.setInt(_keyInterval, intervalSecs.value);
    // 远程模式下 selectedNodeId 是全局投影，不覆盖本页记忆值
    if (_nodeSettingsService?.isRemoteMode != true) {
      await _prefs?.setString(_keySelectedNodeId, selectedNodeId.value);
    }
  }

  Future<String> _buildConfigJson() async {
    return jsonEncode({
      'username': username.value,
      'enabled': enabled.value,
      'interval_secs': intervalSecs.value,
      'persist': true,
      'db_path': isLocal ? await _computeDbPath() : '',
    });
  }

  Future<void> _initRustModule() async {
    try {
      rust_api.mijiaInit(configJson: await _buildConfigJson());
      _logger.info('米家模块初始化完成');
    } catch (e) {
      _logger.error('米家模块初始化失败: $e');
    }
  }

  /// 应用启动预热：本机恢复轮询；远程只读取节点实际状态。
  ///
  /// 远程采集的生命周期属于节点：节点冷启动时按自己的持久化配置恢复，
  /// 客户端不能因为打开 App 就替节点启动轮询，也不能用本机偏好覆盖节点配置。
  Future<void> warmUpAfterLaunch() async {
    await ensureInitialized();
    await Future.wait([refreshStatus(), refreshOverviews()]);
    if (!isLocal) return;
    if (!enabled.value) {
      _logger.info('米家采集开关已关闭，跳过启动轮询');
      return;
    }
    await startPolling();
  }

  /// 登录小米账号：口令写系统安全存储（仅本机模式需要），远程模式口令
  /// 只随请求发到节点、留在节点内存
  Future<void> login(String user, String password) async {
    username.value = user.trim();
    await _savePrefs();
    if (isLocal) {
      await _secure.write(key: _secureKeyPassword, value: password);
      try {
        await rust_api.mijiaLogin(username: username.value, password: password);
      } finally {
        // 内存引用尽早脱手（Dart 无法真正清零字符串，至少不留字段）
      }
      await updateConfig();
    } else {
      await _remoteCall('mijia_login', {
        'username': username.value,
        'password': password,
      });
    }
    loggedIn.value = true;
    sessionExpired.value = false;
    lastResult.value = '登录成功';
    await refreshStatus();
    await refreshDevices();
    if (isLocal && enabled.value) await startPolling();
    _logger.info('小米云登录成功');
  }

  /// 已存过口令时静默重登（会话过期后 UI 给个按钮即可，不用重输）
  Future<bool> reloginWithSavedPassword() async {
    if (!isLocal) return false;
    final saved = await _secure.read(key: _secureKeyPassword);
    if (saved == null || saved.isEmpty || username.value.isEmpty) return false;
    try {
      await rust_api.mijiaLogin(username: username.value, password: saved);
      loggedIn.value = true;
      sessionExpired.value = false;
      lastResult.value = '登录成功';
      await refreshStatus();
      return true;
    } catch (e) {
      _logger.error('使用已存口令重登失败: $e');
      return false;
    }
  }

  Future<void> logout() async {
    if (isLocal) {
      try {
        rust_api.mijiaLogout();
      } catch (e) {
        _logger.error('退出小米云失败: $e');
      }
      await _secure.delete(key: _secureKeyPassword);
    } else {
      await _remoteCall('mijia_logout', {}).catchError((Object _) => <String, dynamic>{});
    }
    // 在途扫码一并作废，避免退出后二维码还能把会话写回来
    await _qrResetLocal();
    loggedIn.value = false;
    sessionExpired.value = false;
    overviews.clear();
    await refreshStatus();
  }

  // ── 扫码登录 ──────────────────────────────────────────────────────────────

  /// 扫码状态：none / pending / scanned / success / expired / error。
  /// 确认轮询跑在 Rust 模块（或节点）后台任务里，UI 只需定时调 [qrPollStatus]
  final RxString qrStatus = 'none'.obs;
  final RxString qrMessage = ''.obs;

  /// 二维码内容（loginUrl），由页面本地渲染成码，不走第三方出图服务
  final RxString qrLoginUrl = ''.obs;

  /// 发起扫码登录：拿二维码内容与有效期
  Future<void> qrStart() async {
    qrStatus.value = 'pending';
    qrMessage.value = '请用米家 App 扫码';
    qrLoginUrl.value = '';
    try {
      final Map<String, dynamic> data;
      if (isLocal) {
        data = jsonDecode(await rust_api.mijiaQrStart()) as Map<String, dynamic>;
      } else {
        data = await _remoteCall('mijia_qr_start', {});
      }
      qrLoginUrl.value = data['login_url']?.toString() ?? '';
      if (qrLoginUrl.value.isEmpty) {
        qrStatus.value = 'error';
        qrMessage.value = '未能获取二维码，请稍后重试';
      }
    } catch (e) {
      qrStatus.value = 'error';
      qrMessage.value = '发起扫码登录失败: $e';
      _logger.error('发起米家扫码登录失败: $e');
    }
  }

  /// 查询一次扫码进展；确认成功后按账密登录同款流程收尾
  Future<void> qrPollStatus() async {
    Map<String, dynamic> data;
    try {
      if (isLocal) {
        data = jsonDecode(rust_api.mijiaQrStatus()) as Map<String, dynamic>;
      } else {
        data = await _remoteCall('mijia_qr_status', {});
      }
    } catch (e) {
      _logger.error('查询米家扫码状态失败: $e');
      return;
    }
    final status = data['status']?.toString() ?? 'none';
    // 已经成功就别让迟到的一致性查询把状态打回去
    if (status != 'none' || qrStatus.value != 'success') {
      qrStatus.value = status;
      qrMessage.value = data['message']?.toString() ?? '';
    }
    if (status == 'success') {
      loggedIn.value = true;
      sessionExpired.value = false;
      lastResult.value = '登录成功';
      try {
        // updateConfig 不再回推空账号名：Rust 侧已把 userId 记进配置
        await refreshStatus();
        await refreshDevices();
        if (isLocal && enabled.value) await startPolling();
        _logger.info('小米云扫码登录成功');
      } catch (e) {
        // 登录本身已成功，后续刷新失败只记日志，不打回扫码状态
        _logger.error('扫码登录后的状态/设备刷新失败: $e');
      }
    }
  }

  /// 取消在途扫码（换登录方式、离开页面时调用）
  Future<void> qrCancel() async {
    try {
      if (isLocal) {
        rust_api.mijiaQrCancel();
      } else {
        await _remoteCall('mijia_qr_cancel', {});
      }
    } catch (e) {
      _logger.error('取消米家扫码登录失败: $e');
    }
    await _qrResetLocal();
  }

  Future<void> _qrResetLocal() async {
    qrStatus.value = 'none';
    qrMessage.value = '';
    qrLoginUrl.value = '';
  }

  Future<void> setEnabled(bool value) async {
    final previous = enabled.value;
    enabled.value = value;
    try {
      if (isLocal) {
        rust_api.mijiaSetEnabled(enabled: value);
        if (value) {
          await startPolling();
        } else {
          await stopPolling();
        }
      } else {
        final data = await _remoteCall('mijia_set_enabled', {'enabled': value});
        if (data['polling'] is bool) isPolling.value = data['polling'] == true;
      }
      await _savePrefs();
    } catch (e) {
      enabled.value = previous;
      _logger.error('同步米家开关失败: $e');
      rethrow;
    }
  }

  Future<void> setIntervalSecs(int value) async {
    intervalSecs.value = value;
    await _savePrefs();
    if (isLocal) {
      await updateConfig();
      if (isPolling.value) await startPolling();
    } else {
      // 节点保留账号/开关/数据库路径，并在轮询中自动应用新间隔。
      final data = await _remoteCall('mijia_update_config', {
        'config_json': jsonEncode({'interval_secs': value}),
      });
      if (data['polling'] is bool) isPolling.value = data['polling'] == true;
    }
  }

  Future<void> setSelectedNodeId(String nodeId) async {
    if (MockMode.enabled) return;
    if (selectedNodeId.value != nodeId) {
      // 登录态和 last_result 都属于上一个节点，不能在新节点状态回来前继续展示。
      loggedIn.value = false;
      sessionExpired.value = false;
      isPolling.value = false;
      lastResult.value = '';
      lastFetch.value = '';
      overviews.clear();
      logs.clear();
    }
    selectedNodeId.value = nodeId;
    await _savePrefs();
  }

  Future<void> updateConfig() async {
    try {
      if (isLocal) {
        rust_api.mijiaUpdateConfig(configJson: await _buildConfigJson());
      } else {
        await _remoteCall('mijia_update_config', {
          'config_json': jsonEncode({
            'username': username.value,
            'enabled': enabled.value,
            'interval_secs': intervalSecs.value,
            'persist': true,
            'db_path': '',
          }),
        });
      }
    } catch (e) {
      _logger.error('米家配置更新失败: $e');
    }
  }

  /// 从云端刷新设备列表（家庭顺序 = 米家 App 排序）
  Future<void> refreshDevices() async {
    try {
      final list = isLocal
          ? jsonDecode(await rust_api.mijiaRefreshDevices()) as List<dynamic>
          : (await _remoteCall('mijia_refresh_devices', {}))['data'] as List<dynamic>? ?? [];
      deviceCount.value = list.length;
      await _applyDeviceCounts(list);
      await refreshOverviews();
    } catch (e) {
      _logger.error('刷新米家设备列表失败: $e');
      // 这里的 HTTP 401/426 也可能是节点鉴权或版本错误，不能误判为小米令牌过期。
      _markSessionExpiredIfNeeded(e, httpStatus: false);
      rethrow;
    }
  }

  Future<void> _applyDeviceCounts(List<dynamic> list) async {
    supportedCount.value =
        list.where((d) => d['supported'] == true).toList().length;
  }

  /// 设备概览（列表卡片数据源：设备 + 最新采样）
  Future<void> refreshOverviews({bool throwOnError = false}) async {
    try {
      final List<dynamic> list;
      if (isLocal) {
        list = jsonDecode(rust_api.mijiaGetOverviews()) as List<dynamic>;
      } else {
        list = (await _remoteCall('mijia_get_overviews', {}))['data'] as List<dynamic>? ?? [];
      }
      overviews.value = list.map((e) => e as Map<String, dynamic>).toList();
      supportedCount.value = overviews.where((d) => d['device']['supported'] == true).length;
      deviceCount.value = overviews.length;
    } catch (e) {
      _logger.error('获取米家设备概览失败: $e');
      if (throwOnError) rethrow;
    }
  }

  /// 手动抓取一轮全部支持设备
  Future<String> fetchOnce() async {
    try {
      if (isLocal) {
        final result = await rust_api.mijiaFetchOnce();
        await refreshStatus();
        await refreshOverviews();
        _logger.info('米家抓取完成: $result');
        return result;
      }
      final data = await _remoteCall('mijia_fetch_once', {});
      await refreshStatus();
      await refreshOverviews();
      return data['result']?.toString() ?? '远程抓取完成';
    } catch (e) {
      _logger.error('米家抓取失败: $e');
      lastResult.value = '抓取失败: $e';
      _markSessionExpiredIfNeeded(e);
      // Rust 已把识别出的会话过期写入共享状态；尽力读回，避免 UI 仍显示已登录/轮询中。
      await _refreshStatus(updateLastResult: false).catchError((Object _) {});
      rethrow;
    }
  }

  /// 本机模式的轮询跑在本进程；远程模式跑在节点进程
  Future<void> startPolling() async {
    try {
      if (isLocal) {
        await rust_api.mijiaStartPolling();
      } else {
        await _remoteCall('mijia_start_polling', {});
      }
      // 未登录时启动接口是“保留开关、暂不建任务”的成功返回，必须以实际状态为准。
      await refreshStatus();
    } catch (e) {
      _logger.error('启动米家轮询失败: $e');
    }
  }

  Future<void> stopPolling() async {
    try {
      if (isLocal) {
        await rust_api.mijiaStopPolling();
      } else {
        await _remoteCall('mijia_stop_polling', {});
      }
      isPolling.value = false;
    } catch (e) {
      _logger.error('停止米家轮询失败: $e');
    }
  }

  Future<void> setSwitch(String did, bool on) async {
    if (isLocal) {
      await rust_api.mijiaSetSwitch(did: did, on: on);
    } else {
      await _remoteCall('mijia_set_switch', {'did': did, 'on': on});
    }
    await refreshOverviews();
  }

  Future<void> refreshStatus({bool throwOnError = false}) {
    return _refreshStatus(throwOnError: throwOnError);
  }

  void _markSessionExpiredIfNeeded(Object error, {bool httpStatus = true}) {
    if (!isMijiaSessionExpiredMessage(error.toString(), httpStatus: httpStatus)) return;
    sessionExpired.value = true;
    loggedIn.value = false;
    isPolling.value = false;
  }

  Future<void> _refreshStatus({bool throwOnError = false, bool updateLastResult = true}) async {
    try {
      final Map<String, dynamic> status;
      if (isLocal) {
        status = jsonDecode(rust_api.mijiaGetStatus()) as Map<String, dynamic>;
      } else {
        status = await _remoteCall('mijia_get_status', {});
      }
      loggedIn.value = status['logged_in'] as bool? ?? false;
      isPolling.value = status['polling'] as bool? ?? false;
      lastFetch.value = status['last_fetch'] as String? ?? '';
      if (updateLastResult) {
        lastResult.value = status['last_result'] as String? ?? '';
      }
      if (isMijiaSessionExpiredMessage(lastResult.value)) {
        _markSessionExpiredIfNeeded(lastResult.value);
      }
      deviceCount.value = (status['device_count'] as num?)?.toInt() ?? deviceCount.value;
      supportedCount.value = (status['supported_count'] as num?)?.toInt() ?? supportedCount.value;
      final remoteInterval = (status['interval_secs'] as num?)?.toInt();
      if (!isLocal && remoteInterval != null && remoteInterval > 0) {
        intervalSecs.value = remoteInterval;
      }
      // 扫码登录拿不到账号名：用状态里的 userId 回填，也避免后续 updateConfig 把空名推回去
      final name = status['username'] as String? ?? '';
      if (name.isNotEmpty && username.value.isEmpty) {
        username.value = name;
        await _savePrefs();
      }
    } catch (e) {
      _logger.error('获取米家状态失败: $e');
      if (throwOnError) rethrow;
    }
  }

  /// 统计卡片（今日/昨日/近7天/近30天/近365天）
  Future<Map<String, dynamic>> summary(String did) async {
    if (isLocal) {
      return jsonDecode(rust_api.mijiaGetSummary(did: did)) as Map<String, dynamic>;
    }
    return await _remoteCall('mijia_get_summary', {'did': did});
  }

  /// 功率趋势图（range: hour/1day/7days/30days/1year）
  Future<List<Map<String, dynamic>>> trend(String did, String range) async {
    final List<dynamic> list;
    if (isLocal) {
      list = jsonDecode(rust_api.mijiaGetTrend(did: did, range: range)) as List<dynamic>;
    } else {
      final data = await _remoteCall('mijia_get_trend', {'did': did, 'range': range});
      list = data['data'] as List<dynamic>? ?? [];
    }
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  /// 用电量统计（preset: day/week/month/year，anchor 可空串）
  Future<Map<String, dynamic>> energyStats(String did, String preset, String anchor) async {
    if (isLocal) {
      return jsonDecode(
        rust_api.mijiaGetEnergyStats(did: did, preset: preset, anchor: anchor),
      ) as Map<String, dynamic>;
    }
    return await _remoteCall('mijia_get_energy_stats', {
      'did': did,
      'preset': preset,
      'anchor': anchor,
    });
  }

  Future<void> refreshLogs({bool throwOnError = false}) async {
    try {
      final List<dynamic> list;
      if (isLocal) {
        list = jsonDecode(rust_api.mijiaGetLogs()) as List<dynamic>;
      } else {
        list = (await _remoteCall('mijia_get_logs', {}))['data'] as List<dynamic>? ?? [];
      }
      logs.value = list.map((e) => e as Map<String, dynamic>).toList();
    } catch (e) {
      _logger.error('获取米家抓取日志失败: $e');
      if (throwOnError) rethrow;
    }
  }

  Future<void> clearLogs() async {
    try {
      if (isLocal) {
        rust_api.mijiaClearLogs();
      } else {
        await _remoteCall('mijia_clear_logs', {});
      }
      logs.clear();
    } catch (e) {
      _logger.error('清空米家抓取日志失败: $e');
    }
  }

  /// 节点是否支持米家模块（探测口径同电力统计：给足超时，慢不等于不支持）
  Future<bool> checkNodeMijiaAvailable(String baseUrl) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/node/call',
        data: {'action': 'mijia_get_status', 'params': {}},
        options: Options(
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

  // ── 远程节点 API ──────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _remoteCall(String action, Map<String, dynamic> params) async {
    final baseUrl = currentNodeBaseUrl;
    if (baseUrl == null) throw StateError('未选择远程节点');
    final response = await _dio.post<Map<String, dynamic>>(
      '$baseUrl/node/call',
      data: {'action': action, 'params': params},
    );
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] == true && body['data'] is Map) {
      return Map<String, dynamic>.from(body['data'] as Map);
    }
    if (body['success'] == true && body['data'] is List) {
      return {'data': body['data']};
    }
    throw Exception(body['error']?.toString() ?? '远程调用失败');
  }

  @override
  void onClose() {
    if (isLocal) {
      unawaited(stopPolling());
    }
    super.onClose();
  }
}
