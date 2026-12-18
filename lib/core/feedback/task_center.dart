import 'dart:async';

import 'package:flutter/foundation.dart';

import 'feedback_center.dart';
import 'system_notification_service.dart';

enum AppTaskKind { speech, scan, upload, download, processing, update }

enum AppTaskStatus { queued, running, paused, done, failed, cancelled }

/// 任务组内的单个执行项（例如压缩目录下正在处理的文件）。
@immutable
class AppTaskItem {
  const AppTaskItem({
    required this.id,
    required this.title,
    this.detail,
    this.progress,
    this.canCancel = false,
    this.onCancel,
  });

  final String id;
  final String title;
  final String? detail;

  /// 0~1；为 null 时不显示单项进度条。
  final double? progress;
  final bool canCancel;
  final void Function()? onCancel;
}

/// 一个任务组的不可变快照。[doneItems]/[totalItems] 只用于组内明细，
/// 任务坞的 N/N 始终按“已结束任务组 / 总任务组”计算。
@immutable
class AppTask {
  const AppTask({
    required this.id,
    required this.title,
    required this.kind,
    required this.status,
    this.detail,
    this.progress,
    this.indeterminate = false,
    this.doneItems = 0,
    this.totalItems = 0,
    this.items = const <AppTaskItem>[],
    this.canCancel = false,
    this.canRetry = false,
    this.outputPath,
    this.route,
    this.autoRemove = true,
    this.onTogglePause,
    this.onRetry,
  });

  final String id;
  final String title;
  final AppTaskKind kind;
  final AppTaskStatus status;
  final String? detail;

  /// 0~1；为 null 时使用 doneItems/totalItems 推导。
  final double? progress;
  final bool indeterminate;
  final int doneItems;
  final int totalItems;

  /// 组内正在执行的明细项；为空时保持原有单行展示。
  final List<AppTaskItem> items;
  final bool canCancel;
  final bool canRetry;
  final String? outputPath;

  /// 点击任务详情时跳转的业务页；为空时不可点击。
  final String? route;

  /// 一次性任务完成后可自动清理；目录型长期任务组应设为 false。
  final bool autoRemove;

  /// 暂停 / 继续动作；为 null 时任务行不显示该按钮。回调只能捕获业务服务，
  /// 禁止捕获 BuildContext 或页面 State（与 FeedbackAction 约定一致）。
  final void Function()? onTogglePause;

  /// 重试动作；只对可重试任务显示，回调同样只捕获业务服务与任务标识。
  final void Function()? onRetry;

  bool get finished =>
      status == AppTaskStatus.done ||
      status == AppTaskStatus.failed ||
      status == AppTaskStatus.cancelled;

  bool get failed => status == AppTaskStatus.failed;

  double? get ratio {
    if (status == AppTaskStatus.done) return 1;
    final explicit = progress;
    if (explicit != null) return explicit.clamp(0, 1);
    if (totalItems <= 0) return null;
    return (doneItems / totalItems).clamp(0, 1);
  }

  AppTask copyWith({
    String? title,
    AppTaskStatus? status,
    String? detail,
    double? progress,
    bool? indeterminate,
    int? doneItems,
    int? totalItems,
    List<AppTaskItem>? items,
    bool? canCancel,
    bool? canRetry,
    String? outputPath,
    String? route,
    bool? autoRemove,
    void Function()? onTogglePause,
    void Function()? onRetry,
  }) {
    return AppTask(
      id: id,
      title: title ?? this.title,
      kind: kind,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      progress: progress ?? this.progress,
      indeterminate: indeterminate ?? this.indeterminate,
      doneItems: doneItems ?? this.doneItems,
      totalItems: totalItems ?? this.totalItems,
      items: items ?? this.items,
      canCancel: canCancel ?? this.canCancel,
      canRetry: canRetry ?? this.canRetry,
      outputPath: outputPath ?? this.outputPath,
      route: route ?? this.route,
      autoRemove: autoRemove ?? this.autoRemove,
      onTogglePause: onTogglePause ?? this.onTogglePause,
      onRetry: onRetry ?? this.onRetry,
    );
  }
}

/// 全局任务组状态。业务队列只负责生产快照，不把 BuildContext 带入服务。
///
/// 成功/取消摘要到期自动清理；失败组与用户手动移除的组分别记录，
/// 避免队列后续的旧事件又把已移除任务重新显示。历史通知独立保留 30 条。
class TaskCenter extends ChangeNotifier {
  TaskCenter({
    required FeedbackCenter feedback,
    this.systemNotifications,
    this.successRetention = const Duration(seconds: 8),
    this.maxActiveGroups = 30,
  }) : _feedback = feedback;

  static const int maxRetainedGroups = 20;

  final FeedbackCenter _feedback;
  final SystemNotificationService? systemNotifications;
  final Duration successRetention;
  final int maxActiveGroups;
  final Map<String, AppTask> _tasks = {};
  final Map<String, Timer> _cleanupTimers = {};
  final Set<String> _dismissedIds = {};
  final Set<String> _notifiedFailures = {};
  final List<String> _order = [];

  List<AppTask> get visibleTasks => _order
      .where((id) => _tasks.containsKey(id))
      .map((id) => _tasks[id]!)
      .toList(growable: false);

  List<AppTask> get activeTasks =>
      visibleTasks.where((task) => !task.finished).toList(growable: false);

  int get totalGroups => _order.length;

  int get finishedGroups => _order.where((id) {
    final task = _tasks[id];
    return task?.finished ?? false;
  }).length;

  int get failedGroups => visibleTasks.where((task) => task.failed).length;

  bool get hasFailures => failedGroups > 0;

  double get overallProgress {
    final tasks = visibleTasks;
    if (tasks.isEmpty) return 0;
    final ratios = tasks.map((task) => task.ratio ?? 0).toList();
    return ratios.reduce((a, b) => a + b) / ratios.length;
  }

  void upsert(AppTask task) {
    if (_dismissedIds.contains(task.id)) return;
    final existed = _tasks.containsKey(task.id);
    if (!existed) {
      if (!task.finished &&
          _tasks.values.where((item) => !item.finished).length >=
              maxActiveGroups) {
        return;
      }
      _order.add(task.id);
    }

    final previous = _tasks[task.id];
    _tasks[task.id] = task;
    _scheduleCleanup(task);

    if ((task.status == AppTaskStatus.done || task.failed) &&
        previous?.finished != true) {
      unawaited(
        systemNotifications?.notifyTaskFinished(
          taskId: task.id,
          title: task.failed ? '${task.title} 需要处理' : '${task.title} 已完成',
          body: task.failed ? '失败记录已保留，可回到任务中心查看。' : '后台任务已结束。',
          failed: task.failed,
          route: '/notifications',
        ),
      );
    }

    if (task.status == AppTaskStatus.done &&
        previous?.status != AppTaskStatus.done) {
      _feedback.recordHistory(
        id: 'task-success-${task.id}',
        title: '${task.title} 已完成',
        body: task.detail,
        tone: FeedbackTone.success,
      );
    }

    if (task.failed && previous?.status != AppTaskStatus.failed) {
      if (_notifiedFailures.add(task.id)) {
        _feedback.showToast(
          FeedbackToast(
            title: '${task.title} 需要处理',
            body: task.detail,
            tone: FeedbackTone.error,
            key: 'task-failure-${task.id}',
          ),
        );
      }
    }
    _trimRetained();
    notifyListeners();
  }

  /// 允许长期任务组在同一业务 ID 的新一轮任务中重新出现。
  /// 调用方必须确认该 ID 已从当前业务快照消失，不能用于绕过用户手动移除
  /// 仍在展示的结束记录。
  void forgetDismissed(String id) {
    _dismissedIds.remove(id);
  }

  /// 用户移除结束记录；只影响任务坞展示，不取消底层任务。
  void remove(String id) {
    final task = _tasks[id];
    if (task == null) return;
    if (task.finished) _dismissedIds.add(id);
    _cleanupTimers.remove(id)?.cancel();
    _tasks.remove(id);
    _order.remove(id);
    notifyListeners();
  }

  void clearFinished() {
    for (final id in _order.toList()) {
      final task = _tasks[id];
      if (task != null && task.finished) remove(id);
    }
  }

  void _scheduleCleanup(AppTask task) {
    _cleanupTimers.remove(task.id)?.cancel();
    if (task.autoRemove &&
        (task.status == AppTaskStatus.done ||
            task.status == AppTaskStatus.cancelled)) {
      _cleanupTimers[task.id] = Timer(successRetention, () {
        if (_tasks[task.id]?.status == task.status) remove(task.id);
      });
    }
  }

  void _trimRetained() {
    final finishedIds = _order
        .where((id) => _tasks[id]?.finished ?? false)
        .toList();
    while (finishedIds.length > maxRetainedGroups) {
      final oldest = finishedIds.removeAt(0);
      _cleanupTimers.remove(oldest)?.cancel();
      _tasks.remove(oldest);
      _order.remove(oldest);
    }
    if (_dismissedIds.length > maxActiveGroups * 4) {
      _dismissedIds.removeWhere((id) => !_order.contains(id));
    }
    if (_notifiedFailures.length > maxActiveGroups * 4) {
      _notifiedFailures.removeWhere((id) => !_tasks.containsKey(id));
    }
  }

  @override
  void dispose() {
    for (final timer in _cleanupTimers.values) {
      timer.cancel();
    }
    _cleanupTimers.clear();
    super.dispose();
  }
}
