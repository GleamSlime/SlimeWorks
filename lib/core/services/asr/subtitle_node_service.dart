import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

/// 远程节点字幕任务的单次状态快照。
class NodeSubtitleTaskStatus {
  const NodeSubtitleTaskStatus({
    required this.status,
    required this.progress,
    required this.indeterminate,
    required this.engine,
    this.error,
    this.outputPath,
  });

  /// queued / running / completed / failed / cancelled
  final String status;
  final double progress;
  final bool indeterminate;
  final String engine;
  final String? error;
  final String? outputPath;

  bool get isCompleted => status == 'completed';
  bool get isFailed => status == 'failed';
  bool get isCancelled => status == 'cancelled';

  factory NodeSubtitleTaskStatus.fromJson(Map<String, dynamic> json) {
    final rawProgress = json['progress'];
    final progress = rawProgress is num
        ? rawProgress.toDouble().clamp(0.0, 1.0)
        : 0.0;
    return NodeSubtitleTaskStatus(
      status: json['status'] as String? ?? 'running',
      progress: progress,
      indeterminate: json['indeterminate'] as bool? ?? false,
      engine: json['engine'] as String? ?? '',
      error: json['error'] as String?,
      outputPath: json['output_path'] as String?,
    );
  }
}

/// 远程节点字幕任务调用封装。
///
/// 节点 action 只接受节点本地媒体路径与调用时传入的服务列表，
/// 识别/翻译全部在节点执行，客户端只拿 task_id 轮询状态。
class SubtitleNodeService {
  SubtitleNodeService(this._nodeSettings);

  final NodeSettingsService _nodeSettings;

  static String friendlyError(Object error, String action) {
    final text = error.toString();
    if (text.contains('不支持的动作') || text.contains('未知字幕任务动作')) {
      return '远程节点版本过旧，暂不支持远程字幕任务，请升级节点后再试';
    }
    final cleaned = text.startsWith('Exception: ') ? text.substring(11) : text;
    return cleaned;
  }

  Map<String, dynamic> _unwrap(Map<String, dynamic> body) {
    final data = body['data'];
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return body;
  }

  Future<String> startRecognize({
    required String nodeId,
    required String mediaPath,
    required String language,
    required bool preferRemote,
    required List<Map<String, dynamic>> asrServers,
  }) async {
    try {
      final body = await _nodeSettings.callNodeAction(
        nodeId: nodeId,
        action: NodeActions.subtitleTaskStart,
        params: <String, dynamic>{
          'kind': 'recognize',
          'media_path': mediaPath,
          'language': language,
          'prefer_remote': preferRemote,
          'asr_servers': asrServers,
        },
      );
      final data = _unwrap(body);
      final taskId = data['task_id'] as String? ?? '';
      if (taskId.isEmpty) {
        throw Exception('节点未返回字幕任务编号');
      }
      return taskId;
    } catch (error) {
      throw Exception(friendlyError(error, NodeActions.subtitleTaskStart));
    }
  }

  Future<String> startTranslate({
    required String nodeId,
    required String mediaPath,
    required String subtitlePath,
    required String language,
    required bool bilingual,
    required List<Map<String, dynamic>> translateServers,
  }) async {
    try {
      final body = await _nodeSettings.callNodeAction(
        nodeId: nodeId,
        action: NodeActions.subtitleTaskStart,
        params: <String, dynamic>{
          'kind': 'translate',
          'media_path': mediaPath,
          'subtitle_path': subtitlePath,
          'language': language,
          'bilingual': bilingual,
          'translate_servers': translateServers,
        },
      );
      final data = _unwrap(body);
      final taskId = data['task_id'] as String? ?? '';
      if (taskId.isEmpty) {
        throw Exception('节点未返回字幕任务编号');
      }
      return taskId;
    } catch (error) {
      throw Exception(friendlyError(error, NodeActions.subtitleTaskStart));
    }
  }

  Future<NodeSubtitleTaskStatus> fetchStatus({
    required String nodeId,
    required String taskId,
  }) async {
    try {
      final body = await _nodeSettings.callNodeAction(
        nodeId: nodeId,
        action: NodeActions.subtitleTaskStatus,
        params: <String, dynamic>{'task_id': taskId},
        silent: true,
      );
      return NodeSubtitleTaskStatus.fromJson(_unwrap(body));
    } catch (error) {
      throw Exception(friendlyError(error, NodeActions.subtitleTaskStatus));
    }
  }

  Future<void> cancel({required String nodeId, required String taskId}) async {
    try {
      await _nodeSettings.callNodeAction(
        nodeId: nodeId,
        action: NodeActions.subtitleTaskCancel,
        params: <String, dynamic>{'task_id': taskId},
        silent: true,
      );
    } catch (_) {
      // 取消失败由轮询失败/超时兜底，不打断本地队列状态切换。
    }
  }
}
