import 'package:get/get.dart';

import 'package:slime_works/core/services/ncm_decrypt_service.dart';

import 'task_center.dart';

/// 将 NCM 解密后台任务映射为任务中心里的单个任务组。
///
/// 进度轮询与取消仍由 [NcmDecryptService] 负责，适配器只转换快照；
/// 远程节点模式不展示本机解密任务。
class NcmDecryptTaskAdapter {
  NcmDecryptTaskAdapter({
    required NcmDecryptService service,
    required TaskCenter center,
    RxString? activeNodeId,
  }) : _service = service,
       _center = center,
       _activeNodeId = activeNodeId {
    _workers.addAll([
      ever<NcmDecryptProgressInfo>(_service.progress, (_) => _sync()),
      ever<bool>(_service.isDecrypting, (_) => _sync()),
      if (_activeNodeId != null) ever<String>(_activeNodeId, (_) => _sync()),
    ]);
    _sync();
  }

  static const String groupId = 'ncm-decrypt';
  static const String route = '/ncm-decrypt';

  final NcmDecryptService _service;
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
    if (status == NcmDecryptStatus.idle) {
      if (!_service.isDecrypting.value) _removeGroup();
      return;
    }

    final appStatus = _toAppStatus(status);
    final active = appStatus == AppTaskStatus.running || appStatus == AppTaskStatus.queued;
    if (active) {
      _center.forgetDismissed(groupId);
    }
    final total = progress.totalFiles;
    final current = progress.currentFileIndex;
    final detail = switch (appStatus) {
      AppTaskStatus.running =>
        status == NcmDecryptStatus.scanning
            ? '正在扫描 NCM 文件'
            : total > 0
            ? '已处理 $current/$total 个文件'
            : '正在解密',
      AppTaskStatus.done => total > 0 ? '已解密 $total 个文件' : '解密已完成',
      AppTaskStatus.failed => '解密失败，可在工具中查看结果',
      AppTaskStatus.cancelled => '已取消，源文件未被删除',
      AppTaskStatus.queued || AppTaskStatus.paused => '等待解密',
    };
    final ratio = status == NcmDecryptStatus.completed
        ? 1.0
        : progress.totalProgress.clamp(0.0, 1.0).toDouble();

    _hasGroup = true;
    _center.upsert(
      AppTask(
        id: groupId,
        title: 'NCM 解密',
        kind: AppTaskKind.processing,
        status: appStatus,
        detail: detail,
        progress: ratio,
        indeterminate:
            status == NcmDecryptStatus.scanning ||
            (status == NcmDecryptStatus.decrypting && total == 0),
        doneItems: current,
        totalItems: total,
        canCancel: _service.isDecrypting.value && active,
        route: route,
        autoRemove: true,
      ),
    );
  }

  AppTaskStatus _toAppStatus(NcmDecryptStatus status) {
    switch (status) {
      case NcmDecryptStatus.idle:
        return AppTaskStatus.queued;
      case NcmDecryptStatus.scanning:
      case NcmDecryptStatus.decrypting:
        return AppTaskStatus.running;
      case NcmDecryptStatus.completed:
        return AppTaskStatus.done;
      case NcmDecryptStatus.failed:
        return AppTaskStatus.failed;
      case NcmDecryptStatus.cancelled:
        return AppTaskStatus.cancelled;
    }
  }

  /// 任务行取消动作：转交原 NCM 解密服务执行底层取消。
  Future<void> cancel(String id) async {
    if (_disposed || id != groupId) return;
    _service.cancelDecrypt();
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
