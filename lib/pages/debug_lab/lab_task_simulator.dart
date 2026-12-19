import 'dart:async';
import 'dart:math' as math;

import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';

/// 自测实验室的假任务模拟器：持有独立 TaskCenter，不接触真实队列与通知。
class LabTaskSimulator {
  LabTaskSimulator({Duration tickInterval = const Duration(milliseconds: 500)})
      : _tickInterval = tickInterval;

  final Duration _tickInterval;

  /// 独立反馈中心，避免假任务失败记录进入全局通知历史。
  final FeedbackCenter feedback = FeedbackCenter();

  /// 独立任务中心，不注册到 GetIt，也不读取真实任务持久化。
  late final TaskCenter center = TaskCenter(
    feedback: feedback,
    successRetention: const Duration(hours: 1),
  );

  final List<String> _order = <String>[];
  final Map<String, AppTask> _tasks = <String, AppTask>{};
  Timer? _ticker;
  int _seq = 0;
  bool _disposed = false;

  bool get isTicking => _ticker?.isActive ?? false;

  List<AppTask> get tasks => center.visibleTasks;

  AppTask _build({
    required String id,
    required String title,
    required AppTaskStatus status,
    double? progress,
    String? detail,
    bool indeterminate = false,
    List<AppTaskItem> items = const <AppTaskItem>[],
    int doneItems = 0,
    int totalItems = 0,
    bool canRetry = false,
  }) {
    final finished =
        status == AppTaskStatus.done ||
        status == AppTaskStatus.failed ||
        status == AppTaskStatus.cancelled;
    return AppTask(
      id: id,
      title: title,
      kind: AppTaskKind.processing,
      status: status,
      detail: detail,
      progress: progress,
      indeterminate: indeterminate,
      doneItems: doneItems,
      totalItems: totalItems,
      items: items,
      canCancel: !finished,
      canRetry: canRetry,
      autoRemove: false,
      onTogglePause: finished ? null : () => togglePause(id),
      onRetry: canRetry && status == AppTaskStatus.failed ? () => retry(id) : null,
    );
  }

  void _emit(AppTask task) {
    if (_disposed) return;
    if (!_order.contains(task.id)) {
      _order.add(task.id);
    }
    _tasks[task.id] = task;
    center.upsert(task);
    _syncTicker();
  }

  void _syncTicker() {
    final hasRunning = _tasks.values.any(
      (task) => task.status == AppTaskStatus.running,
    );
    if (hasRunning && _ticker == null && !_disposed) {
      _ticker = Timer.periodic(_tickInterval, (_) => _tick());
    } else if (!hasRunning) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  void _tick() {
    final running = _tasks.values
        .where((task) => task.status == AppTaskStatus.running)
        .toList();
    if (running.isEmpty) {
      _syncTicker();
      return;
    }
    for (final task in running) {
      final next = math.min(0.95, (task.progress ?? 0) + 0.04);
      _updateProgress(task, next);
    }
  }

  void _updateProgress(AppTask task, double next) {
    final items = task.items.isEmpty
        ? task.items
        : <AppTaskItem>[
            for (final item in task.items)
              AppTaskItem(
                id: item.id,
                title: item.title,
                detail: item.detail,
                progress: item.progress == null
                    ? null
                    : math.min(0.98, item.progress! + 0.05),
                canCancel: item.canCancel,
                onCancel: item.onCancel,
              ),
          ];
    final doneItems = task.totalItems > 0 && items.isNotEmpty
        ? items.where((item) => (item.progress ?? 0) >= 0.7).length
        : task.doneItems;
    final updated = _build(
      id: task.id,
      title: task.title,
      status: task.status,
      progress: next,
      detail: '模拟处理中 ${(next * 100).round()}%',
      indeterminate: task.indeterminate,
      items: items,
      doneItems: doneItems,
      totalItems: task.totalItems,
    );
    _tasks[task.id] = updated;
    center.upsert(updated);
  }

  String? _latestActiveId() {
    for (final id in _order.reversed) {
      final task = _tasks[id];
      if (task != null && !task.finished) return id;
    }
    return null;
  }

  String _startAndGetId({String? title}) {
    final id = 'debug-lab-task-${++_seq}';
    final task = _build(
      id: id,
      title: title ?? '模拟任务 #$_seq',
      status: AppTaskStatus.running,
      progress: 0,
      detail: '模拟处理中 0%',
    );
    _emit(task);
    return id;
  }

  /// 开始一个持续递增进度的假任务。
  void startTask({String? title}) {
    _startAndGetId(title: title);
  }

  /// 推进所有运行中任务的进度；没有运行中任务时先创建一个。
  void advanceProgress() {
    if (!_tasks.values.any((task) => task.status == AppTaskStatus.running)) {
      startTask();
    }
    final running = _tasks.values
        .where((task) => task.status == AppTaskStatus.running)
        .toList();
    for (final task in running) {
      final next = math.min(0.95, (task.progress ?? 0) + 0.15);
      _updateProgress(task, next);
    }
  }

  /// 将最新的未结束任务标记为成功。
  void completeLatest() {
    final id = _latestActiveId() ?? _startAndGetId();
    final task = _tasks[id]!;
    _emit(
      _build(
        id: id,
        title: task.title,
        status: AppTaskStatus.done,
        progress: 1,
        detail: '已完成（模拟）',
        items: task.items,
        doneItems: task.totalItems,
        totalItems: task.totalItems,
      ),
    );
  }

  /// 将最新的未结束任务标记为失败，可随后重试。
  void failLatest() {
    final id = _latestActiveId() ?? _startAndGetId();
    final task = _tasks[id]!;
    _emit(
      _build(
        id: id,
        title: task.title,
        status: AppTaskStatus.failed,
        progress: task.progress,
        detail: '失败（模拟，可重试）',
        items: task.items,
        doneItems: task.doneItems,
        totalItems: task.totalItems,
        canRetry: true,
      ),
    );
  }

  /// 重试指定失败任务。
  bool retry(String id) {
    final task = _tasks[id];
    if (task == null || task.status != AppTaskStatus.failed) return false;
    _emit(
      _build(
        id: id,
        title: task.title,
        status: AppTaskStatus.running,
        progress: 0,
        detail: '重试中（模拟）0%',
        items: task.items,
        doneItems: task.doneItems,
        totalItems: task.totalItems,
      ),
    );
    return true;
  }

  /// 重试最新失败任务，没有失败任务时返回 false。
  bool retryLatest() {
    for (final id in _order.reversed) {
      final task = _tasks[id];
      if (task != null && task.status == AppTaskStatus.failed) {
        return retry(id);
      }
    }
    return false;
  }

  /// 取消指定未结束任务。
  void cancel(String id) {
    final task = _tasks[id];
    if (task == null || task.finished) return;
    _emit(
      _build(
        id: id,
        title: task.title,
        status: AppTaskStatus.cancelled,
        progress: task.progress,
        detail: '已取消（模拟）',
        items: task.items,
        doneItems: task.doneItems,
        totalItems: task.totalItems,
      ),
    );
  }

  /// 取消最新的未结束任务。
  void cancelLatest() {
    final id = _latestActiveId() ?? _startAndGetId();
    cancel(id);
  }

  /// 切换指定未结束任务的暂停/恢复状态。
  void togglePause(String id) {
    final task = _tasks[id];
    if (task == null || task.finished) return;
    final paused = task.status == AppTaskStatus.paused;
    final nextStatus = paused ? AppTaskStatus.running : AppTaskStatus.paused;
    _emit(
      _build(
        id: id,
        title: task.title,
        status: nextStatus,
        progress: task.progress,
        detail: paused
            ? '模拟处理中 ${((task.progress ?? 0) * 100).round()}%'
            : '已暂停（模拟）',
        items: task.items,
        doneItems: task.doneItems,
        totalItems: task.totalItems,
      ),
    );
  }

  /// 暂停/恢复最新的未结束任务；没有任务时先创建一个再暂停。
  void togglePauseLatest() {
    final id = _latestActiveId();
    if (id == null) {
      final created = _startAndGetId();
      togglePause(created);
      return;
    }
    togglePause(id);
  }

  /// 创建带单个文件明细项的假任务。
  void startItemTask() {
    final taskId = 'debug-lab-items-${++_seq}';
    final items = <AppTaskItem>[
      AppTaskItem(
        id: '$taskId-item-a',
        title: '文件 A.bin',
        detail: '模拟分片 1/3',
        progress: 0.1,
        canCancel: true,
        onCancel: () => cancelItem(taskId, '$taskId-item-a'),
      ),
      AppTaskItem(
        id: '$taskId-item-b',
        title: '文件 B.bin',
        detail: '模拟分片 2/3',
        progress: 0.05,
        canCancel: true,
        onCancel: () => cancelItem(taskId, '$taskId-item-b'),
      ),
      AppTaskItem(
        id: '$taskId-item-c',
        title: '文件 C.bin',
        detail: '模拟分片 3/3',
        progress: 0,
        canCancel: true,
        onCancel: () => cancelItem(taskId, '$taskId-item-c'),
      ),
    ];
    _emit(
      _build(
        id: taskId,
        title: '单文件明细任务',
        status: AppTaskStatus.running,
        progress: 0.1,
        detail: '模拟处理中 10%',
        items: items,
        doneItems: 0,
        totalItems: items.length,
      ),
    );
  }

  /// 取消单个文件明细项，仅更新该明细状态。
  void cancelItem(String taskId, String itemId) {
    final task = _tasks[taskId];
    if (task == null) return;
    final items = <AppTaskItem>[
      for (final item in task.items)
        if (item.id == itemId)
          AppTaskItem(
            id: item.id,
            title: item.title,
            detail: '已取消（模拟）',
            progress: null,
          )
        else
          item,
    ];
    _emit(
      _build(
        id: task.id,
        title: task.title,
        status: task.status,
        progress: task.progress,
        detail: task.detail,
        items: items,
        doneItems: task.doneItems,
        totalItems: task.totalItems,
        canRetry: task.status == AppTaskStatus.failed,
      ),
    );
  }

  /// 一次叠加创建三个假任务，验证多个任务并存。
  void startStacked() {
    for (var i = 0; i < 3; i++) {
      startTask(title: '叠加任务 ${String.fromCharCode(65 + i)}');
    }
  }

  /// 清理假任务与进度定时器，保留模拟器供再次使用。
  void reset() {
    _ticker?.cancel();
    _ticker = null;
    if (_disposed) return;
    for (final id in _order.toList(growable: false)) {
      center.remove(id);
    }
    _order.clear();
    _tasks.clear();
    _seq = 0;
  }

  /// 释放独立任务中心和反馈中心。
  void dispose() {
    if (_disposed) return;
    reset();
    _disposed = true;
    center.dispose();
    feedback.dispose();
  }
}
