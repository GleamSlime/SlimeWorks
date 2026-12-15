import 'package:get/get.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';

import 'task_center.dart';

/// 将语音队列的每个任务映射为任务组；不修改队列本身的执行、取消和统计逻辑。
class TranscriptionTaskAdapter {
  TranscriptionTaskAdapter({
    required TranscriptionTaskQueue queue,
    required TaskCenter center,
  }) : _queue = queue,
       _center = center {
    for (final task in queue.tasks) {
      _bind(task);
      _sync(task);
    }
    _tasksWorker = ever<List<TranscriptionTask>>(queue.tasks, (tasks) {
      for (final task in tasks) {
        _bind(task);
        _sync(task);
      }
    });
  }

  final TranscriptionTaskQueue _queue;
  final TaskCenter _center;
  final Map<String, Worker> _workers = {};
  Worker? _tasksWorker;
  bool _disposed = false;

  static String groupId(String taskId) => 'transcription-$taskId';

  void _bind(TranscriptionTask task) {
    if (_workers.containsKey(task.id)) return;
    _workers[task.id] = ever<TranscriptionTaskState>(
      task.state,
      (_) => _sync(task),
    );
    _workers['${task.id}:progress'] = ever<double>(
      task.progress,
      (_) => _sync(task),
    );
    _workers['${task.id}:indeterminate'] = ever<bool>(
      task.indeterminate,
      (_) => _sync(task),
    );
    _workers['${task.id}:error'] = ever<String?>(
      task.error,
      (_) => _sync(task),
    );
  }

  void _sync(TranscriptionTask task) {
    if (_disposed) return;
    final status = switch (task.state.value) {
      TranscriptionTaskState.queued => AppTaskStatus.queued,
      TranscriptionTaskState.running => AppTaskStatus.running,
      TranscriptionTaskState.completed => AppTaskStatus.done,
      TranscriptionTaskState.failed => AppTaskStatus.failed,
      TranscriptionTaskState.cancelled => AppTaskStatus.cancelled,
    };
    final isTranslate = task.isTranslate;
    final kindLabel = isTranslate
        ? '字幕翻译'
        : (task.isSubtitle ? '字幕识别' : '语音识别');
    final output = task.outputPath;
    final detail = switch (status) {
      AppTaskStatus.queued => '等待执行 · $kindLabel',
      AppTaskStatus.running =>
        task.indeterminate.value
            ? '正在等待识别服务响应'
            : (task.engineLabel.value ?? '正在处理'),
      AppTaskStatus.done => output == null ? '$kindLabel已完成' : '已生成字幕文件',
      AppTaskStatus.failed => '$kindLabel失败，可查看日志后重试',
      AppTaskStatus.cancelled => '已取消，原始文件未被修改',
      AppTaskStatus.paused => null,
    };

    _center.upsert(
      AppTask(
        id: groupId(task.id),
        title: task.displayName,
        kind: AppTaskKind.speech,
        status: status,
        detail: detail,
        progress: task.progress.value,
        indeterminate:
            task.indeterminate.value && status == AppTaskStatus.running,
        doneItems: status == AppTaskStatus.done ? 1 : 0,
        totalItems: 1,
        canCancel:
            status == AppTaskStatus.queued || status == AppTaskStatus.running,
        outputPath: output,
      ),
    );
  }

  void cancel(String groupId) {
    final prefix = 'transcription-';
    if (!groupId.startsWith(prefix)) return;
    _queue.cancel(groupId.substring(prefix.length));
  }

  void dispose() {
    _disposed = true;
    _tasksWorker?.dispose();
    for (final worker in _workers.values) {
      worker.dispose();
    }
    _workers.clear();
  }
}
