import 'package:get/get.dart';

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
    final unsupported = lower.contains('unsupported') ||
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
///
/// Rust 的 FRB 接口（`rust/src/api/compression.rs`）尚未生成，本机实现先留占位，
/// 接入时只需替换 [CompressionService] 的本机 backend，不改 UI / DTO / Node 契约。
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

/// 本机 FFI 占位实现。
///
/// PRD §4.8 要求本机 FFI 与 Node action 共享同一批 DTO 和错误码。Rust
/// `compression_module` / `rust/src/api/compression.rs` 就绪后，在这里把 action
/// 映射到生成的 FRB 接口即可，其余层不需要改动。
class LocalCompressionBackend implements CompressionBackend {
  const LocalCompressionBackend();

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    throw const CompressionException(
      '本机压缩服务接口尚未接入（Rust FFI 待接入），当前请使用远程节点',
      unsupported: true,
      retryable: false,
    );
  }
}

/// 自适应压缩客户端服务（GetIt 单例）。
///
/// 只做契约对接、DTO 容错与请求编排；扫描、调度、FFmpeg、持久化都在 Rust/节点。
class CompressionService {
  CompressionService({CompressionBackend? localBackend})
    : _localBackend = localBackend ?? const LocalCompressionBackend();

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

  /// 本机 FFI 是否可用；占位实现为 false，接入后改为 true。
  bool get localBackendReady => _localBackend is! LocalCompressionBackend;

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
    final payload = <String, dynamic>{
      ...params,
      if (requestId != null) 'request_id': requestId,
    };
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
    return CompressionCapabilities.fromJson(NodeJson.asMap(data));
  }

  Future<CompressionStatus> fetchStatus() async {
    final data = await _call(
      NodeActions.compressionGetStatus,
      const <String, dynamic>{},
    );
    return CompressionStatus.fromJson(NodeJson.asMap(data));
  }

  Future<CompressionDirectorySummary> addDirectory(
    CompressionDirectoryConfig config, {
    String? requestId,
  }) async {
    final data = await _call(
      NodeActions.compressionAddDirectory,
      <String, dynamic>{'directory': config.toJson()},
      requestId: requestId ?? newRequestId('add'),
    );
    final map = NodeJson.asMap(NodeJson.asMap(data)['directory'] ?? data);
    return CompressionDirectorySummary.fromJson(map);
  }

  Future<CompressionDirectorySummary> updateDirectory(
    String directoryId,
    CompressionDirectoryConfig config, {
    String? requestId,
  }) async {
    final data = await _call(
      NodeActions.compressionUpdateDirectory,
      <String, dynamic>{
        'directory_id': directoryId,
        'directory': config.toJson(),
      },
      requestId: requestId ?? newRequestId('update'),
    );
    final map = NodeJson.asMap(NodeJson.asMap(data)['directory'] ?? data);
    return CompressionDirectorySummary.fromJson(map);
  }

  Future<void> setConcurrency(int concurrency, {String? requestId}) async {
    await _call(
      NodeActions.compressionSetConcurrency,
      <String, dynamic>{'concurrency': concurrency.clamp(1, 4)},
      requestId: requestId ?? newRequestId('concurrency'),
    );
  }

  Future<CompressionJobPage> listJobs({
    String? directoryId,
    Set<CompressionJobState>? states,
    String? cursor,
    int limit = 100,
  }) async {
    final data = await _call(NodeActions.compressionListJobs, <String, dynamic>{
      if (directoryId != null && directoryId.isNotEmpty) 'directory_id': directoryId,
      if (states != null && states.isNotEmpty)
        'states': states.map((state) => state.wire).toList(growable: false),
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      'limit': limit,
    });
    return CompressionJobPage.fromJson(NodeJson.asMap(data));
  }

  Future<void> cancelJob(String jobId, {String? requestId}) async {
    await _call(
      NodeActions.compressionCancelJob,
      <String, dynamic>{'job_id': jobId},
      requestId: requestId ?? newRequestId('cancel-job'),
    );
  }

  Future<void> cancelDirectory(String directoryId, {String? requestId}) async {
    await _call(
      NodeActions.compressionCancelDirectory,
      <String, dynamic>{'directory_id': directoryId},
      requestId: requestId ?? newRequestId('cancel-dir'),
    );
  }

  Future<CompressionDeleteBatch> listDeleteCandidates({String? batchId}) async {
    final data = await _call(
      NodeActions.compressionListDeleteCandidates,
      <String, dynamic>{
        if (batchId != null && batchId.isNotEmpty) 'batch_id': batchId,
      },
    );
    return CompressionDeleteBatch.fromJson(NodeJson.asMap(data));
  }

  Future<void> confirmDelete({
    required String batchId,
    required List<String> jobIds,
    String? requestId,
  }) async {
    await _call(
      NodeActions.compressionConfirmDelete,
      <String, dynamic>{'batch_id': batchId, 'job_ids': jobIds},
      requestId: requestId ?? newRequestId('confirm-delete'),
    );
  }

  Future<void> retryJob(String jobId, {String? requestId}) async {
    await _call(
      NodeActions.compressionRetryJob,
      <String, dynamic>{'job_id': jobId},
      requestId: requestId ?? newRequestId('retry-job'),
    );
  }

  Future<void> retryDirectory(String directoryId, {String? requestId}) async {
    await _call(
      NodeActions.compressionRetryDirectory,
      <String, dynamic>{'directory_id': directoryId},
      requestId: requestId ?? newRequestId('retry-dir'),
    );
  }

  Future<void> clearFinished({String? requestId}) async {
    await _call(
      NodeActions.compressionClearFinished,
      const <String, dynamic>{},
      requestId: requestId ?? newRequestId('clear-finished'),
    );
  }

  Future<void> removeDirectory(String directoryId, {String? requestId}) async {
    await _call(
      NodeActions.compressionRemoveDirectory,
      <String, dynamic>{'directory_id': directoryId},
      requestId: requestId ?? newRequestId('remove-dir'),
    );
  }
}
