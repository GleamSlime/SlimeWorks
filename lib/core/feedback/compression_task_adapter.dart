import 'dart:async';

import 'package:get/get.dart';

import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

import 'task_center.dart';

/// 将每个压缩目录映射为任务中心的一组任务。
///
/// 状态轮询仍由 [CompressionStatusController] 统一负责；适配器只做快照转换，
/// 不创建第二个定时器。节点切换时先移除旧节点任务，避免旧进度留在任务坞。
class CompressionTaskAdapter {
  CompressionTaskAdapter({
    required CompressionService service,
    required TaskCenter center,
  }) : _service = service,
       _center = center {
    _controller = CompressionStatusController.ensure(service);
    _statusWorker = ever<CompressionStatus?>(
      _controller.status,
      (status) => _sync(status),
    );
    _scopeWorker = ever<String>(_controller.scopeName, (_) {
      // 旧 status 仍属于上一个节点，不能在清空后立刻回填；等新响应到达。
      _removeAll();
    });
    _controller.acquire();
    _sync(_controller.status.value);
  }

  static const String route = '/adaptive-compression';

  final CompressionService _service;
  final TaskCenter _center;
  final Set<String> _groupIds = {};
  late final CompressionStatusController _controller;
  Worker? _statusWorker;
  Worker? _scopeWorker;
  bool _disposed = false;

  static String groupId(String directoryId) => 'compression-$directoryId';

  void _sync(CompressionStatus? status) {
    if (_disposed) return;
    final directories = status?.directories ?? const [];
    final nextIds = <String>{};
    for (final directory in directories) {
      if (directory.id.isEmpty) continue;
      final id = groupId(directory.id);
      nextIds.add(id);
      if (directory.cancellable > 0 || directory.isScanning) {
        _center.forgetDismissed(id);
      }
      _center.upsert(_task(directory, id, status));
    }
    for (final id in _groupIds.difference(nextIds)) {
      _center.forgetDismissed(id);
      _center.remove(id);
    }
    _groupIds
      ..clear()
      ..addAll(nextIds);
  }

  AppTask _task(
    CompressionDirectorySummary directory,
    String id,
    CompressionStatus? status,
  ) {
    final failed = directory.failed + directory.needsAttention;
    final active = directory.cancellable > 0 || directory.isScanning;
    final pendingDelete = directory.pendingDelete > 0;
    final AppTaskStatus taskStatus;
    if (failed > 0 || directory.scanFailed) {
      taskStatus = AppTaskStatus.failed;
    } else if (pendingDelete && !active) {
      taskStatus = AppTaskStatus.paused;
    } else if (active) {
      taskStatus = AppTaskStatus.running;
    } else if (directory.cancelled > 0 &&
        directory.completed + directory.skipped + failed == 0) {
      taskStatus = AppTaskStatus.cancelled;
    } else {
      taskStatus = AppTaskStatus.done;
    }

    final detail = directory.scanFailed
        ? (directory.error.isEmpty ? '目录扫描失败' : directory.error)
        : failed > 0
        ? '$failed 个文件需要处理，源文件未被自动删除'
        : pendingDelete
        ? '${directory.pendingDelete} 个成品等待二次确认后删除源文件'
        : directory.isScanning
        ? '正在扫描媒体文件'
        : directory.running > 0 || directory.queued > 0
        ? _activeDetail(directory, status)
        : directory.outputHint;

    final items = <AppTaskItem>[
      for (final job in status?.activeJobs ?? const <CompressionJob>[])
        if (job.directoryId == directory.id) _item(job),
    ];

    return AppTask(
      id: id,
      title: '压缩 · ${directory.displayName}',
      kind: AppTaskKind.processing,
      status: taskStatus,
      detail: detail,
      progress: directory.progress,
      indeterminate: directory.isScanning && directory.totalJobs == 0,
      doneItems: directory.completed + directory.skipped + failed,
      totalItems: directory.totalJobs,
      items: items,
      canCancel: directory.cancellable > 0,
      canRetry: failed > 0 || directory.cancelled > 0,
      route: route,
      autoRemove: false,
    );
  }

  /// 目录组摘要：运行/排队数量加全局预计剩余时间。
  String _activeDetail(
    CompressionDirectorySummary directory,
    CompressionStatus? status,
  ) {
    final base = '运行 ${directory.running} · 排队 ${directory.queued}';
    final eta = status?.etaSeconds;
    if (eta == null) return base;
    return '$base · 预计剩余 ${_formatDuration(eta)}';
  }

  /// 单文件明细项：进度、累计耗时、ETA 与编码速度。
  AppTaskItem _item(CompressionJob job) {
    final percent = (job.progress.clamp(0.0, 1.0) * 100).round();
    final rate = job.speed;
    final segments = <String>[
      '$percent%',
      '已用 ${_formatDuration(job.elapsedSeconds)}',
      job.etaSeconds == null
          ? 'ETA 估算中'
          : '预计剩余 ${_formatDuration(job.etaSeconds!)}',
      if (rate != null && rate > 0) '${rate.toStringAsFixed(2)}x',
    ];
    return AppTaskItem(
      id: job.id,
      title: job.displayName,
      detail: segments.join(' · '),
      progress: job.progress.clamp(0.0, 1.0),
      canCancel: true,
      onCancel: () => _cancelJob(job.id),
    );
  }

  Future<void> _cancelJob(String jobId) async {
    if (jobId.isEmpty) return;
    try {
      await _service.cancelJob(jobId);
    } catch (_) {
      unawaited(_controller.refresh(showLoading: false));
    }
  }

  static String _formatDuration(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final minutes = safe ~/ 60;
    final remainder = safe % 60;
    return '${minutes.toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
  }

  Future<void> cancel(String id) async {
    const prefix = 'compression-';
    if (!id.startsWith(prefix)) return;
    final directoryId = id.substring(prefix.length);
    if (directoryId.isEmpty) return;
    try {
      await _service.cancelDirectory(directoryId);
    } catch (_) {
      // 控制器会在下一次轮询展示具体节点错误；这里不制造额外 Toast。
      unawaited(_controller.refresh(showLoading: false));
    }
  }

  void _removeAll() {
    for (final id in _groupIds) {
      _center.remove(id);
    }
    _groupIds.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _statusWorker?.dispose();
    _scopeWorker?.dispose();
    _controller.release();
    _removeAll();
  }
}
