import 'package:get/get.dart';

import 'package:slime_works/core/services/extract_service.dart';

import 'task_center.dart';

/// 将解压工具的后台任务映射为任务中心里的单个任务组。
///
/// 进度与取消仍由 [ExtractService] 统一轮询和执行，适配器只做快照转换与
/// 取消转发；远程节点模式不展示本机解压任务。
class ExtractTaskAdapter {
  ExtractTaskAdapter({
    required ExtractService service,
    required TaskCenter center,
    RxString? activeNodeId,
  }) : _service = service,
       _center = center,
       _activeNodeId = activeNodeId {
    _workers.addAll([
      ever<ExtractProgressInfo>(_service.progress, (_) => _sync()),
      ever<bool>(_service.isExtracting, (_) => _sync()),
      if (_activeNodeId != null) ever<String>(_activeNodeId, (_) => _sync()),
    ]);
    _sync();
  }

  static const String groupId = 'extract';
  static const String route = '/tools';

  final ExtractService _service;
  final TaskCenter _center;
  final RxString? _activeNodeId;
  final List<Worker> _workers = [];
  bool _hasGroup = false;
  bool _disposed = false;

  bool get _remoteMode => _activeNodeId?.value.isNotEmpty ?? false;

  void _sync() {
    if (_disposed) return;
    if (_remoteMode) {
      _removeGroup();
      return;
    }
    final progress = _service.progress.value;
    final status = progress.status;
    if (status == ExtractStatus.idle) {
      if (!_service.isExtracting.value) _removeGroup();
      return;
    }

    final appStatus = _toAppStatus(status);
    final active = appStatus == AppTaskStatus.running || appStatus == AppTaskStatus.queued;
    if (active) {
      // 新一轮解压或手动移除后的再次运行都需要重新出现在任务坞。
      _center.forgetDismissed(groupId);
    }
    final total = progress.totalArchives;
    final current = progress.currentArchiveIndex;
    final detail = switch (appStatus) {
      AppTaskStatus.running =>
        status == ExtractStatus.scanning
            ? '正在扫描压缩包'
            : total > 0
            ? '已处理 $current/$total 个压缩包'
            : '正在解压',
      AppTaskStatus.done => total > 0 ? '已解压 $total 个压缩包' : '解压已完成',
      AppTaskStatus.failed => '解压失败，可在工具中查看结果',
      AppTaskStatus.cancelled => '已取消，已解压的文件保留',
      AppTaskStatus.queued || AppTaskStatus.paused => '等待解压',
    };
    final ratio = status == ExtractStatus.completed
        ? 1.0
        : progress.totalProgress.clamp(0.0, 1.0).toDouble();

    _hasGroup = true;
    _center.upsert(
      AppTask(
        id: groupId,
        title: '解压归档',
        kind: AppTaskKind.processing,
        status: appStatus,
        detail: detail,
        progress: ratio,
        indeterminate:
            status == ExtractStatus.scanning || (status == ExtractStatus.extracting && total == 0),
        doneItems: current,
        totalItems: total,
        canCancel: _service.isExtracting.value && active,
        route: route,
        autoRemove: true,
      ),
    );
  }

  AppTaskStatus _toAppStatus(ExtractStatus status) {
    switch (status) {
      case ExtractStatus.idle:
        return AppTaskStatus.queued;
      case ExtractStatus.scanning:
      case ExtractStatus.extracting:
        return AppTaskStatus.running;
      case ExtractStatus.completed:
        return AppTaskStatus.done;
      case ExtractStatus.failed:
        return AppTaskStatus.failed;
      case ExtractStatus.cancelled:
        return AppTaskStatus.cancelled;
    }
  }

  /// 任务行取消动作：转交原解压服务执行底层取消。
  Future<void> cancel(String id) async {
    if (_disposed || id != groupId) return;
    _service.cancelExtract();
  }

  void _removeGroup() {
    if (!_hasGroup) return;
    _center.remove(groupId);
    _hasGroup = false;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final worker in _workers) {
      worker.dispose();
    }
    _workers.clear();
    _removeGroup();
  }
}
