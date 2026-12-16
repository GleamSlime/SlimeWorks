import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:slime_rust/rust/api/compression.dart' as rust_compression;
import 'package:slime_rust/rust/frb_generated.dart';
import 'package:slime_rust/rust/rust_runtime.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_json.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '自适应压缩');

/// 压缩接口错误。[unsupported] 表示节点版本过旧/本机接口未就绪，
/// 调用方应提示升级或禁用入口，不能静默回退另一条转码链路。
class CompressionException implements Exception {
  const CompressionException(
    this.message, {
    this.unsupported = false,
    this.retryable = true,
    this.stale = false,
  });

  final String message;
  final bool unsupported;
  final bool retryable;

  /// 节点切换后返回的过期结果，调用方必须丢弃而不是写入当前状态。
  final bool stale;

  @override
  String toString() => message;

  factory CompressionException.from(Object error) {
    if (error is CompressionException) return error;
    final raw = error.toString();
    final message = raw.startsWith('Exception: ') ? raw.substring(11) : raw;
    final lower = message.toLowerCase();
    final unsupported =
        lower.contains('unsupported') ||
        lower.contains('unknown action') ||
        lower.contains('unknown_action') ||
        lower.contains('not implemented') ||
        message.contains('不支持') ||
        message.contains('尚未接入');
    return CompressionException(
      message,
      unsupported: unsupported,
      retryable: !unsupported,
    );
  }
}

/// 压缩业务入口抽象：本机 FFI 与远程节点只是同一服务的两种传输。
abstract interface class CompressionBackend {
  Future<Object?> call(String action, Map<String, dynamic> params);
}

/// 远程节点实现：所有数据读写都落在节点 `compression_*` action 上。
class NodeCompressionBackend implements CompressionBackend {
  NodeCompressionBackend(this.nodes);

  final NodeSettingsService nodes;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    final node = nodes.activeNode;
    if (node == null) {
      throw const CompressionException('未选择远程节点', retryable: false);
    }
    final nodeId = node.id;
    try {
      final body = await nodes.callNodeAction(
        nodeId: nodeId,
        action: action,
        params: params,
        // 状态轮询是高频只读调用：失败由上层按连接状态提示，不逐次记错误日志。
        silent: action == NodeActions.compressionGetStatus,
      );
      // 节点切换后旧节点的响应一律作废，避免 A 节点任务显示到 B 节点。
      if (nodes.activeNodeId.value != nodeId) {
        throw const CompressionException('节点已切换，已丢弃过期响应', stale: true);
      }
      return body.containsKey('data') ? body['data'] : body;
    } on CompressionException {
      rethrow;
    } catch (error) {
      throw CompressionException.from(error);
    }
  }
}

/// 桌面端本机 FFI 实现：只负责 action 到同步 FRB 函数的薄映射。
///
/// iOS/Android 不初始化本机转码服务；移动端只在远程节点模式可用。
class LocalCompressionBackend implements CompressionBackend {
  LocalCompressionBackend();

  Future<void>? _initFuture;

  bool get supported =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  Future<void> ensureInitialized() {
    if (!supported) {
      throw const CompressionException(
        '移动端不支持本机压缩，请连接远程节点',
        unsupported: true,
        retryable: false,
      );
    }
    return _initFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      if (!RustRuntime.isInitialized) await RustLib.init();
      if (rust_compression.compressionIsReady()) return;
      final support = await getApplicationSupportDirectory();
      final dataDir = Directory('${support.path}/compression');
      await dataDir.create(recursive: true);
      rust_compression.compressionInit(dataDir: dataDir.path);
    } catch (error) {
      // 初始化失败允许下次重试，不能让一次路径/启动错误永久缓存。
      _initFuture = null;
      throw CompressionException.from(error);
    }
  }

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    await ensureInitialized();
    final paramsJson = jsonEncode(params);
    final result = switch (action) {
      NodeActions.compressionGetCapabilities =>
        rust_compression.compressionGetCapabilities(),
      NodeActions.compressionAddDirectory =>
        rust_compression.compressionAddDirectory(paramsJson: paramsJson),
      NodeActions.compressionUpdateDirectory =>
        rust_compression.compressionUpdateDirectory(paramsJson: paramsJson),
      NodeActions.compressionRemoveDirectory =>
        rust_compression.compressionRemoveDirectory(
          directoryId: readStringParam(params, 'directoryId'),
        ),
      NodeActions.compressionSetConcurrency =>
        rust_compression.compressionSetConcurrency(
          concurrency: _intParam(params, 'concurrency'),
        ),
      NodeActions.compressionGetStatus => rust_compression.compressionGetStatus(
        paramsJson: paramsJson,
      ),
      NodeActions.compressionListJobs => rust_compression.compressionListJobs(
        paramsJson: paramsJson,
      ),
      NodeActions.compressionCancelJob => rust_compression.compressionCancelJob(
        jobId: readStringParam(params, 'jobId'),
      ),
      NodeActions.compressionCancelDirectory =>
        rust_compression.compressionCancelDirectory(
          directoryId: readStringParam(params, 'directoryId'),
        ),
      NodeActions.compressionListDeleteCandidates =>
        rust_compression.compressionListDeleteCandidates(
          directoryId: readStringParam(params, 'directoryId'),
        ),
      NodeActions.compressionConfirmDelete =>
        rust_compression.compressionConfirmDelete(paramsJson: paramsJson),
      NodeActions.compressionRetryJob => rust_compression.compressionRetryJob(
        jobId: readStringParam(params, 'jobId'),
      ),
      NodeActions.compressionRetryDirectory =>
        rust_compression.compressionRetryDirectory(
          directoryId: readStringParam(params, 'directoryId'),
        ),
      NodeActions.compressionClearFinished =>
        rust_compression.compressionClearFinished(
          directoryId: readStringParam(params, 'directoryId'),
        ),
      _ => throw CompressionException(
        '本机压缩不支持 action: $action',
        unsupported: true,
        retryable: false,
      ),
    };
    return jsonDecode(result);
  }

  @visibleForTesting
  static String readStringParam(Map<String, dynamic> params, String key) {
    // 兼容服务层统一发送的 snake_case；不能把转换后的字段名当成值返回。
    final value = params[key] ?? params[_snakeCase(key)];
    return value?.toString() ?? '';
  }

  static int _intParam(Map<String, dynamic> params, String key) {
    final value = params[key] ?? params[_snakeCase(key)];
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  /// 主动退出时等待可能正在进行的初始化，再停止本模块调度器与子进程。
  Future<void> shutdown() async {
    if (!supported) return;
    final pending = _initFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {
        // 初始化失败时没有可安全等待的调度器，下面仍尝试关闭已打开的存储。
      }
    }
    if (!RustRuntime.isInitialized || !rust_compression.compressionIsReady()) {
      return;
    }
    rust_compression.compressionShutdown();
    _initFuture = null;
  }

  static String _snakeCase(String value) => value.replaceAllMapped(
    RegExp('[A-Z]'),
    (match) => '_${match.group(0)!.toLowerCase()}',
  );
}

/// 自适应压缩客户端服务（GetIt 单例）。
///
/// 只做契约对接、DTO 容错与请求编排；扫描、调度、FFmpeg、持久化都在 Rust/节点。
class CompressionService {
  CompressionService({CompressionBackend? localBackend})
    : _localBackend = localBackend ?? LocalCompressionBackend();

  final CompressionBackend _localBackend;

  int _requestSeq = 0;

  bool get isRemoteMode {
    try {
      return getIt<NodeSettingsService>().isRemoteMode;
    } catch (_) {
      return false;
    }
  }

  /// 当前数据源名称；本机模式为“本机”。
  String get activeScopeName {
    try {
      final node = getIt<NodeSettingsService>().activeNode;
      return node == null ? '本机' : node.name;
    } catch (_) {
      return '本机';
    }
  }

  /// 本机 FFI 是否可用；测试注入的 backend 视为可用，真实实现仅桌面端。
  bool get localBackendReady => switch (_localBackend) {
    LocalCompressionBackend(:final supported) => supported,
    _ => true,
  };

  /// 是否有任意可用后端：iOS 本机模式没有任何后端，必须隐藏入口。
  bool get hasAvailableBackend => isRemoteMode || localBackendReady;

  /// 数据源标识：节点切换时据此丢弃旧响应/重新拉取状态。
  String get scopeKey {
    if (!isRemoteMode) return 'local';
    try {
      final node = getIt<NodeSettingsService>().activeNode;
      return node == null ? 'local' : 'node:${node.id}';
    } catch (_) {
      return 'local';
    }
  }

  /// 全局节点选择的可观察引用；未注册节点服务时返回 null。
  RxString? get activeNodeIdObservable {
    try {
      return getIt<NodeSettingsService>().activeNodeId;
    } catch (_) {
      return null;
    }
  }

  /// 仅用于应用主动退出：远程模式不能关闭节点上的共享压缩服务。
  Future<void> shutdownLocal() async {
    final backend = _localBackend;
    if (backend is LocalCompressionBackend) await backend.shutdown();
  }

  CompressionBackend get _backend {
    if (isRemoteMode) {
      return NodeCompressionBackend(getIt<NodeSettingsService>());
    }
    return _localBackend;
  }

  /// 生成幂等 request_id：添加/取消/确认删除都靠它避免重试产生重复操作。
  String newRequestId(String prefix) {
    _requestSeq++;
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}-$_requestSeq';
  }

  Future<Object?> _call(
    String action,
    Map<String, dynamic> params, {
    String? requestId,
  }) async {
    final payload = <String, dynamic>{...params, 'request_id': ?requestId};
    final startedAt = DateTime.now();
    try {
      return await _backend.call(action, payload);
    } on CompressionException {
      rethrow;
    } catch (error) {
      throw CompressionException.from(error);
    } finally {
      // 只记录慢调用耗时，避免每次轮询都刷日志。
      final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
      if (elapsed > 1500) {
        _logger.info('$action 耗时 ${elapsed}ms（${isRemoteMode ? "节点" : "本机"}）');
      }
    }
  }

  Future<CompressionCapabilities> fetchCapabilities() async {
    final data = await _call(
      NodeActions.compressionGetCapabilities,
      const <String, dynamic>{},
    );
    return CompressionCapabilities.fromJson(
      NodeJson.asMap(data, camelToSnake: true),
    );
  }

  Future<CompressionStatus> fetchStatus() async {
    final data = await _call(
      NodeActions.compressionGetStatus,
      const <String, dynamic>{},
    );
    return CompressionStatus.fromJson(NodeJson.asMap(data, camelToSnake: true));
  }

  Future<CompressionAddDirectoryResult> addDirectory(
    CompressionDirectoryConfig config, {
    String? requestId,
  }) async {
    final data = await _call(
      NodeActions.compressionAddDirectory,
      config.toJson(),
      requestId: requestId ?? newRequestId('add'),
    );
    final normalized = NodeJson.asMap(data, camelToSnake: true);
    final map = NodeJson.asMap(
      normalized['directory'] ?? normalized,
      camelToSnake: true,
    );
    return CompressionAddDirectoryResult(
      directory: CompressionDirectorySummary.fromJson(map),
      created: NodeJson.boolValue(
        normalized['created'],
        fallback: NodeJson.boolValue(map['created'], fallback: true),
      ),
    );
  }

  Future<CompressionDirectorySummary> updateDirectory(
    String directoryId,
    CompressionDirectoryConfig config, {
    String? requestId,
  }) async {
    final data = await _call(
      NodeActions.compressionUpdateDirectory,
      <String, dynamic>{'directory_id': directoryId, ...config.toJson()},
      requestId: requestId ?? newRequestId('update'),
    );
    final normalized = NodeJson.asMap(data, camelToSnake: true);
    final map = NodeJson.asMap(
      normalized['directory'] ?? normalized,
      camelToSnake: true,
    );
    return CompressionDirectorySummary.fromJson(map);
  }

  Future<void> setConcurrency(int concurrency, {String? requestId}) async {
    await _call(NodeActions.compressionSetConcurrency, <String, dynamic>{
      'concurrency': concurrency.clamp(1, 4),
    }, requestId: requestId ?? newRequestId('concurrency'));
  }

  Future<CompressionJobPage> listJobs({
    String? directoryId,
    Set<CompressionJobState>? states,
    String? cursor,
    int limit = 100,
  }) async {
    final data = await _call(NodeActions.compressionListJobs, <String, dynamic>{
      if (directoryId != null && directoryId.isNotEmpty)
        'directory_id': directoryId,
      if (states != null && states.isNotEmpty)
        'states': states.map((state) => state.wire).toList(growable: false),
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      'limit': limit,
    });
    return CompressionJobPage.fromJson(
      NodeJson.asMap(data, camelToSnake: true),
    );
  }

  Future<void> cancelJob(String jobId, {String? requestId}) async {
    await _call(NodeActions.compressionCancelJob, <String, dynamic>{
      'job_id': jobId,
    }, requestId: requestId ?? newRequestId('cancel-job'));
  }

  Future<void> cancelDirectory(String directoryId, {String? requestId}) async {
    await _call(NodeActions.compressionCancelDirectory, <String, dynamic>{
      'directory_id': directoryId,
    }, requestId: requestId ?? newRequestId('cancel-dir'));
  }

  Future<CompressionDeleteBatch> listDeleteCandidates({
    required String directoryId,
  }) async {
    final data = await _call(
      NodeActions.compressionListDeleteCandidates,
      <String, dynamic>{'directory_id': directoryId},
    );
    final batch = CompressionDeleteBatch.fromJson(
      NodeJson.asMap(data, camelToSnake: true),
    );
    return CompressionDeleteBatch(batchId: directoryId, items: batch.items);
  }

  Future<void> confirmDelete({
    required String directoryId,
    required List<String> jobIds,
    String? requestId,
  }) async {
    await _call(NodeActions.compressionConfirmDelete, <String, dynamic>{
      'directory_id': directoryId,
      'job_ids': jobIds,
    }, requestId: requestId ?? newRequestId('confirm-delete'));
  }

  Future<void> retryJob(String jobId, {String? requestId}) async {
    await _call(NodeActions.compressionRetryJob, <String, dynamic>{
      'job_id': jobId,
    }, requestId: requestId ?? newRequestId('retry-job'));
  }

  Future<int> retryDirectory(String directoryId, {String? requestId}) async {
    final data = await _call(
      NodeActions.compressionRetryDirectory,
      <String, dynamic>{'directory_id': directoryId},
      requestId: requestId ?? newRequestId('retry-dir'),
    );
    final normalized = NodeJson.asMap(data, camelToSnake: true);
    return NodeJson.intValue(normalized['retried']);
  }

  Future<int> clearFinished({String? requestId}) async {
    final data = await _call(
      NodeActions.compressionClearFinished,
      const <String, dynamic>{},
      requestId: requestId ?? newRequestId('clear-finished'),
    );
    final normalized = NodeJson.asMap(data, camelToSnake: true);
    return NodeJson.intValue(normalized['removed']);
  }

  Future<void> removeDirectory(String directoryId, {String? requestId}) async {
    await _call(NodeActions.compressionRemoveDirectory, <String, dynamic>{
      'directory_id': directoryId,
    }, requestId: requestId ?? newRequestId('remove-dir'));
  }
}
