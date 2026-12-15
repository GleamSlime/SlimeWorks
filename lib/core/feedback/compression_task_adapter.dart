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
      _center.upsert(_task(directory, id));
    }
    for (final id in _groupIds.difference(nextIds)) {
      _center.forgetDismissed(id);
      _center.remove(id);
    }
    _groupIds
      ..clear()
      ..addAll(nextIds);
  }

  AppTask _task(CompressionDirectorySummary directory, String id) {
    final failed = directory.failed + directory.needsAttention;
    final active = directory.cancellable > 0 || directory.isScanning;
    final pendingDelete = directory.pendingDelete > 0;
    final AppTaskStatus status;
    if (failed > 0 || directory.scanFailed) {
      status = AppTaskStatus.failed;
    } else if (pendingDelete && !active) {
      status = AppTaskStatus.paused;
    } else if (active) {
      status = AppTaskStatus.running;
    } else if (directory.cancelled > 0 &&
        directory.completed + directory.skipped + failed == 0) {
      status = AppTaskStatus.cancelled;
    } else {
      status = AppTaskStatus.done;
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
        ? '运行 ${directory.running} · 排队 ${directory.queued}'
        : directory.outputHint;

    return AppTask(
      id: id,
      title: '压缩 · ${directory.displayName}',
      kind: AppTaskKind.processing,
      status: status,
      detail: detail,
      progress: directory.progress,
      indeterminate: directory.isScanning && directory.totalJobs == 0,
      doneItems: directory.completed + directory.skipped + failed,
      totalItems: directory.totalJobs,
      canCancel: directory.cancellable > 0,
      canRetry: failed > 0 || directory.cancelled > 0,
      route: route,
      autoRemove: false,
    );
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
