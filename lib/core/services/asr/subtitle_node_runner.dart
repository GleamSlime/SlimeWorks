import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/asr/subtitle_node_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '识别队列');

/// 远程节点字幕任务执行器。
///
/// 负责把当前设置里的识别/翻译服务列表带到节点 action，轮询节点任务状态，
/// 并把进度、引擎名与产出路径同步回任务卡片模型。
class SubtitleNodeRunner {
  SubtitleNodeRunner({
    required this.task,
    required this.service,
    required this.nodeSettings,
    required this.settings,
  });

  final TranscriptionTask task;
  final SubtitleNodeService service;
  final NodeSettingsService nodeSettings;
  final AsrSettingsService settings;

  String get _nodeId => task.nodeId!;

  List<Map<String, dynamic>> _asrServerParams() {
    return settings.servers
        .where((server) => server.enabled && server.url.trim().isNotEmpty)
        .map(
          (server) => <String, dynamic>{
            'name': server.name,
            'url': server.url,
            'apiKey': server.apiKey ?? '',
            'model': server.model,
            'enabled': true,
          },
        )
        .toList();
  }

  List<Map<String, dynamic>> _translateServerParams() {
    return settings.translateServers
        .where((server) => server.enabled && server.url.trim().isNotEmpty)
        .map(
          (server) => <String, dynamic>{
            'name': server.name,
            'url': server.url,
            'apiKey': server.apiKey ?? '',
            'enabled': true,
          },
        )
        .toList();
  }

  String _nodeTaskLabel(String engine) {
    final nodeName = nodeSettings.getNodeById(_nodeId)?.name ?? '远程节点';
    return engine.isEmpty ? nodeName : '$nodeName · $engine';
  }

  Future<NodeSubtitleTaskStatus> _poll(String taskId) async {
    var failures = 0;
    while (true) {
      if (task.state.value == TranscriptionTaskState.cancelled) {
        throw Exception('任务已取消');
      }
      NodeSubtitleTaskStatus status;
      try {
        status = await service.fetchStatus(nodeId: _nodeId, taskId: taskId);
        failures = 0;
      } catch (error) {
        if (task.state.value == TranscriptionTaskState.cancelled) {
          throw Exception('任务已取消');
        }
        failures++;
        _logger.info('[识别队列] 远程节点字幕状态获取失败($failures): $error');
        if (failures >= 5) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * failures));
        continue;
      }
      if (task.state.value == TranscriptionTaskState.cancelled) {
        throw Exception('任务已取消');
      }
      if (status.engine.isNotEmpty) {
        task.engineLabel.value = _nodeTaskLabel(status.engine);
      }
      task.indeterminate.value = status.indeterminate;
      if (status.isCompleted) {
        task.progress.value = 1.0;
        return status;
      }
      if (status.isFailed) {
        throw Exception(
          status.error?.isNotEmpty == true ? status.error! : '节点字幕任务失败',
        );
      }
      if (status.isCancelled) {
        task.state.value = TranscriptionTaskState.cancelled;
        throw Exception('节点字幕任务已取消');
      }
      task.progress.value = status.progress.clamp(0.0, 0.99);
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }

  Future<void> runSubtitle() async {
    task.indeterminate.value = true;
    task.engineLabel.value = _nodeTaskLabel('等待节点接收任务');
    final taskId = await service.startRecognize(
      nodeId: _nodeId,
      mediaPath: task.audioFilePath,
      language: task.language ?? settings.defaultLanguage.value,
      preferRemote: settings.preferRemote.value,
      asrServers: _asrServerParams(),
    );
    task.remoteTaskId = taskId;
    if (task.state.value == TranscriptionTaskState.cancelled) {
      task.remoteTaskId = null;
      await service.cancel(nodeId: _nodeId, taskId: taskId);
      throw Exception('任务已取消');
    }
    try {
      final status = await _poll(taskId);
      final outputPath = status.outputPath;
      if (outputPath == null || outputPath.isEmpty) {
        throw Exception('节点识别完成但未返回字幕文件路径');
      }
      task.outputPath = outputPath;
      _logger.info(
        '[识别队列] 节点字幕完成: ${task.displayName}, 节点=$_nodeId → $outputPath',
      );
    } finally {
      task.remoteTaskId = null;
    }
  }

  Future<void> runTranslate() async {
    final servers = _translateServerParams();
    if (servers.isEmpty) {
      throw Exception('未配置可用的内网字幕翻译服务，请在资源库设置中添加 NMT 服务地址');
    }
    final sourceSrt = task.subtitlePath ?? siblingSrtPath(task.audioFilePath);
    task.indeterminate.value = true;
    task.engineLabel.value = _nodeTaskLabel('等待节点接收任务');
    final taskId = await service.startTranslate(
      nodeId: _nodeId,
      mediaPath: task.audioFilePath,
      subtitlePath: sourceSrt,
      language: task.language ?? settings.defaultLanguage.value,
      bilingual: settings.bilingualSubtitle.value,
      translateServers: servers,
    );
    task.remoteTaskId = taskId;
    if (task.state.value == TranscriptionTaskState.cancelled) {
      task.remoteTaskId = null;
      await service.cancel(nodeId: _nodeId, taskId: taskId);
      throw Exception('任务已取消');
    }
    try {
      final status = await _poll(taskId);
      final outputPath = status.outputPath;
      if (outputPath == null || outputPath.isEmpty) {
        throw Exception('节点翻译完成但未返回字幕文件路径');
      }
      task.outputPath = outputPath;
      _logger.info(
        '[识别队列] 节点字幕翻译完成: ${task.displayName}, 节点=$_nodeId → $outputPath',
      );
    } finally {
      task.remoteTaskId = null;
    }
  }
}
