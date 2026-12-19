import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart' hide FormData, MultipartFile;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_protocol.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'debug_log_collector.dart';
import 'debug_log_models.dart';
import 'debug_log_queue.dart';
import 'debug_log_settings.dart';

/// 客户端调试日志门面：设置、设备信息、目标节点与查询 API。
class DebugLogService {
  DebugLogService({required this.nodeSettings, DebugLogSettings? settings})
    : settings = settings ?? DebugLogSettings() {
    queue = DebugLogQueue(sender: _sendBatch);
    collector = DebugLogCollector(settings: this.settings, queue: queue);
    this.settings.addListener(_onSettingsChanged);
    Loggers.debugSink = (level, message, error, stackTrace) {
      if (!this.settings.enabled) return;
      final upper = message.toUpperCase();
      final logLevel = level == 'error'
          ? DebugLogLevel.error
          : upper.startsWith('[WARN')
          ? DebugLogLevel.warn
          : upper.startsWith('[INFO')
          ? DebugLogLevel.info
          : DebugLogLevel.debug;
      collector.emit(
        category: 'app_log',
        level: logLevel,
        message: message,
        error: error,
        stackTrace: stackTrace,
      );
    };
  }

  final NodeSettingsService nodeSettings;
  late final DebugLogSettings settings;
  late final DebugLogQueue queue;
  late final DebugLogCollector collector;

  final RxString targetName = ''.obs;
  final RxString deviceLabel = ''.obs;
  final RxString lastStatus = '未开启'.obs;
  final RxBool sending = false.obs;
  final RxInt pending = 0.obs;

  Dio? _dio;
  String _platform = '';
  String _model = '';
  String _appVersion = '';
  bool _initialized = false;
  bool _routeAttached = false;
  String _lastRoute = '';
  Timer? _statusTimer;

  bool get enabled => settings.enabled;
  String get deviceId => settings.deviceId;
  String get sessionId => settings.sessionId;
  String get appVersion => _appVersion;
  String get platform => _platform;
  bool get canQueryRemote => !Platform.isAndroid && !Platform.isIOS;

  /// 本机采集的最近结构化日志，离线查看本设备日志时直接读取。
  List<DebugLogEvent> get localEvents => queue.localHistory;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await settings.init();
    await _loadDeviceInfo();
    _platform = _detectPlatform();
    targetName.value = _describeTarget();
    nodeSettings.activeNodeId.listen((_) => _refreshTarget());
    nodeSettings.remoteNodes.listen((_) => _refreshTarget());
    _onSettingsChanged();
  }

  /// 日志状态轮询只在采集开启时存在，关闭/后台直接销毁。
  void _ensureStatusTimer() {
    if (!settings.enabled) {
      _statusTimer?.cancel();
      _statusTimer = null;
      pending.value = queue.pendingCount;
      lastStatus.value = '未开启';
      return;
    }
    _statusTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      pending.value = queue.pendingCount;
      if (sending.value) {
        lastStatus.value = '正在发送…';
      } else if (queue.lastError.isNotEmpty) {
        lastStatus.value = '节点暂不可达，待重试（${queue.consecutiveFailures}）';
      } else if (queue.pendingCount > 0) {
        lastStatus.value = '${queue.pendingCount} 条待发送';
      } else if (queue.lastSuccessAt != null) {
        lastStatus.value = '已发送至 ${targetName.value}';
      } else {
        lastStatus.value = '采集中，等待批次';
      }
    });
  }

  Future<void> setEnabled(bool value) => settings.setEnabled(value);

  void _onSettingsChanged() {
    if (settings.enabled) {
      queue.start();
      collector.start();
      _attachRouteObserver();
      lastStatus.value = '采集中，等待批次';
    } else {
      collector.stop();
      unawaited(queue.flush(force: true));
      lastStatus.value = '未开启';
    }
    _ensureStatusTimer();
    _refreshTarget();
  }

  void _attachRouteObserver() {
    if (_routeAttached) return;
    try {
      final delegate = AppRoutes.router?.routerDelegate;
      if (delegate == null) return;
      delegate.addListener(_onRouteChanged);
      _routeAttached = true;
      _onRouteChanged();
    } catch (_) {
      // 路由尚未创建时，下一次导航事件无法补挂；初始化在 runApp 前调用，
      // 因此首帧后由 [attachRouteAfterStartup] 再试一次。
    }
  }

  void attachRouteAfterStartup() {
    if (settings.enabled) _attachRouteObserver();
  }

  void _onRouteChanged() {
    final route = AppRoutes.router?.state.uri.path ?? '';
    if (route.isEmpty || route == _lastRoute) return;
    collector.setRoute(route, previous: _lastRoute);
    _lastRoute = route;
  }

  void recordNodeAction({
    required String action,
    required Map<String, dynamic> params,
    required int durationMs,
    required bool success,
    int attempts = 1,
    Object? error,
    StackTrace? stackTrace,
    bool silent = false,
  }) {
    if (!settings.enabled || action == 'report_debug_logs') return;
    // 大参数只保留结构摘要；真正的请求正文可能含文件内容或导入清单。
    final summary = <String, Object?>{};
    for (final entry in params.entries.take(20)) {
      final value = entry.value;
      if (action == NodeActions.markdownBackupSetSecret &&
          entry.key == 'value') {
        // 该 action 的 value 是秘密本体，而 kind/vault_id 是排障所需元数据。
        summary[entry.key] = DebugLogRedactor.mask;
      } else if (value is String) {
        summary[entry.key] = DebugLogRedactor.text(
          value,
          key: entry.key,
          maxLength: 300,
        );
      } else if (value is num || value is bool || value == null) {
        summary[entry.key] = value;
      } else if (value is List) {
        summary[entry.key] = 'list(${value.length})';
      } else if (value is Map) {
        summary[entry.key] = 'map(${value.length})';
      } else {
        summary[entry.key] = value.runtimeType.toString();
      }
    }
    var safeError = error;
    if (action == NodeActions.markdownBackupSetSecret &&
        error != null &&
        params['value'] is String) {
      final secret = params['value'] as String;
      if (secret.isNotEmpty) {
        safeError = error.toString().replaceAll(
          secret,
          DebugLogRedactor.mask,
        );
      }
    }
    final expectedUnsupported =
        !success && error != null && NodeActions.isExpectedUnsupported(action, error);
    collector.emit(
      category: 'node_action',
      message: '$action ${success ? '成功' : '失败'} (${durationMs}ms)',
      level: success || expectedUnsupported
          ? DebugLogLevel.info
          : DebugLogLevel.error,
      module: 'NodeSettings',
      durationMs: durationMs,
      error: safeError,
      stackTrace: success || expectedUnsupported ? null : stackTrace,
      extra: <String, Object?>{
        'action': action,
        'attempts': attempts,
        'silent': silent,
        'params': summary,
      },
    );
  }

  Future<bool> _sendBatch(List<DebugLogEvent> batch) async {
    final target = _resolveTarget();
    if (target == null) {
      throw StateError(
        MockMode.enabled ? '演示模式不支持上报日志' : '当前没有可用的上报目标，请启动本机节点或选择远程节点',
      );
    }
    sending.value = true;
    try {
      // _postAction 已校验外层 success；这里返回的是业务 data，
      // report_debug_logs 的 data 为 {accepted, received_at_ms}，没有 success 字段。
      await _postAction(
        target,
        action: 'report_debug_logs',
        params: <String, dynamic>{
          'device': <String, dynamic>{
            'id': deviceId,
            'name': deviceLabel.value,
            'platform': _platform,
            'app_version': _appVersion,
          },
          'session': sessionId,
          'events': batch.map((e) => e.toJson()).toList(),
        },
        timeout: const Duration(seconds: 12),
      );
      return true;
    } finally {
      sending.value = false;
      pending.value = queue.pendingCount;
    }
  }

  Future<Map<String, dynamic>> query({
    String? nodeId,
    required String action,
    Map<String, dynamic> params = const <String, dynamic>{},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (MockMode.enabled) throw StateError('演示模式不支持读取节点设备日志');
    final target = _resolveQueryTarget(nodeId);
    if (target == null) throw StateError('没有可用的节点');
    return _postAction(
      target,
      action: action,
      params: params,
      timeout: timeout,
    );
  }

  Future<Map<String, dynamic>> getSettings({String? nodeId}) =>
      query(nodeId: nodeId, action: 'get_debug_log_settings');

  Future<Map<String, dynamic>> setAccess({
    String? nodeId,
    required bool enabled,
  }) => query(
    nodeId: nodeId,
    action: 'set_debug_log_access',
    params: <String, dynamic>{'enabled': enabled},
  );

  /// 申请 30 分钟有效的只读网页链接 token。节点重启后旧 token 自动失效。
  Future<Map<String, dynamic>> createReadToken({String? nodeId}) =>
      query(nodeId: nodeId, action: 'create_debug_log_read_token');

  String webLogBaseUrl({String? nodeId}) {
    final active = nodeSettings.activeNode;
    final base = active == null
        ? 'http://127.0.0.1:${nodeSettings.localNodeEffectivePort}'
        : nodeSettings.getNodeEffectiveBaseUrl(active.id);
    if (base.isEmpty) return 'http://节点地址:端口/logs';
    final uri = Uri.parse(base);
    final prefix = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    return uri
        .replace(path: '$prefix/logs', query: null, fragment: null)
        .toString();
  }

  /// 生成当前节点的临时只读网页地址。token 放在 fragment，避免进入 HTTP 日志。
  Future<Uri> createWebLogUri({String? nodeId}) async {
    final effectiveNodeId = nodeId ?? nodeSettings.activeNodeId.value;
    final data = await createReadToken(nodeId: effectiveNodeId);
    final token = data['token']?.toString() ?? '';
    if (token.isEmpty) throw StateError('节点未返回临时访问 token');
    return Uri.parse(
      webLogBaseUrl(nodeId: effectiveNodeId),
    ).replace(fragment: 'token=${Uri.encodeComponent(token)}');
  }

  Future<Map<String, dynamic>> listDevices({String? nodeId}) =>
      query(nodeId: nodeId, action: 'list_debug_log_devices');

  Future<Map<String, dynamic>> queryEvents({
    String? nodeId,
    required Map<String, dynamic> params,
  }) => query(nodeId: nodeId, action: 'query_debug_log_events', params: params);

  Future<Map<String, dynamic>> exportEvents({
    String? nodeId,
    required Map<String, dynamic> params,
  }) => query(
    nodeId: nodeId,
    action: 'export_debug_log_events',
    params: params,
    timeout: const Duration(seconds: 120),
  );

  _DebugTarget? _resolveTarget() {
    if (MockMode.enabled) return null;
    final node = nodeSettings.activeNode;
    if (node != null) {
      final base = nodeSettings.getNodeEffectiveBaseUrl(node.id);
      if (base.isEmpty) return null;
      return _DebugTarget(base, node.authCode, node.name);
    }
    if (!nodeSettings.isLocalServerRunning) return null;
    return _DebugTarget(
      'http://127.0.0.1:${nodeSettings.localNodeEffectivePort}',
      nodeSettings.localNodeAuthCode.value,
      '本机节点',
    );
  }

  _DebugTarget? _resolveQueryTarget(String? nodeId) {
    final active = nodeSettings.activeNode;
    if (active != null) {
      return _resolveTarget();
    }
    if (nodeId != null && nodeId.isNotEmpty) {
      final node = nodeSettings.getNodeById(nodeId);
      if (node == null) return null;
      final base = nodeSettings.getNodeEffectiveBaseUrl(node.id);
      return _DebugTarget(base, node.authCode, node.name);
    }
    return _resolveTarget();
  }

  Future<Map<String, dynamic>> _postAction(
    _DebugTarget target, {
    required String action,
    required Map<String, dynamic> params,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final dio = _dio ??=
        Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: timeout,
              sendTimeout: timeout,
              headers: <String, String>{'Content-Type': 'application/json'},
            ),
          )
          ..httpClientAdapter = IOHttpClientAdapter(
            createHttpClient: () {
              final client = HttpClient()..findProxy = (_) => 'DIRECT';
              return client;
            },
          );
    final code = target.authCode.trim();
    final response = await dio.post<Map<String, dynamic>>(
      NodeUrls.call(target.baseUrl),
      data: <String, dynamic>{'action': action, 'params': params},
      options: Options(
        receiveTimeout: timeout,
        sendTimeout: timeout,
        headers: code.isEmpty
            ? null
            : <String, String>{
                'X-SW-Auth': NodeSettingsService.authCodeDigest(code),
              },
      ),
    );
    final body = response.data ?? <String, dynamic>{};
    if (body['success'] != true) {
      throw StateError((body['error'] ?? '节点返回失败').toString());
    }
    final data = body['data'];
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.cast<String, dynamic>();
    return <String, dynamic>{'data': data};
  }

  void _refreshTarget() {
    try {
      targetName.value = _describeTarget();
    } catch (_) {
      // Rust 尚未初始化或本机状态查询失败时，不能让日志开关通知冒泡到 UI。
      targetName.value = '暂无可用目标（仅保留本地日志）';
    }
  }

  String _describeTarget() {
    final node = nodeSettings.activeNode;
    if (node != null) return node.name;
    if (nodeSettings.isLocalServerRunning) return '本机节点';
    return '无可用目标（仅保留本地日志）';
  }

  Future<void> _loadDeviceInfo() async {
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isIOS) {
        final data = await info.iosInfo;
        _model = data.utsname.machine;
      } else if (Platform.isAndroid) {
        final data = await info.androidInfo;
        _model = '${data.manufacturer} ${data.model}';
      } else if (Platform.isMacOS) {
        final data = await info.macOsInfo;
        _model = data.model;
      } else if (Platform.isWindows) {
        final data = await info.windowsInfo;
        _model = data.computerName;
      } else if (Platform.isLinux) {
        final data = await info.linuxInfo;
        _model = data.prettyName;
      }
    } catch (_) {}
    try {
      final package = await PackageInfo.fromPlatform();
      _appVersion = '${package.version}+${package.buildNumber}';
    } catch (_) {
      _appVersion = 'unknown';
    }
    deviceLabel.value = _model.isEmpty ? _platform : _model;
  }

  String _detectPlatform() {
    if (kIsWeb) return 'web';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }

  Future<void> dispose() async {
    _statusTimer?.cancel();
    settings.removeListener(_onSettingsChanged);
    if (_routeAttached) {
      AppRoutes.router?.routerDelegate.removeListener(_onRouteChanged);
    }
    collector.stop();
    Loggers.debugSink = null;
    await queue.dispose();
    _dio?.close(force: true);
  }
}

class _DebugTarget {
  const _DebugTarget(this.baseUrl, this.authCode, this.name);
  final String baseUrl;
  final String authCode;
  final String name;
}
