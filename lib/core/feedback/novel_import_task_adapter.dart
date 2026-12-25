import 'dart:async';

import 'package:get/get.dart';

import 'package:slime_works/core/services/novel_detection_service.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'task_center.dart';

/// 将书库导入 / AI 解析进度映射为任务中心的一个任务组。
///
/// 数据仍全部来自 [NovelLibraryViewModel]，适配器只负责快照转换以及暂停/继续
/// 转发；书库页面不再维护独立的进度横幅，统一由右下角任务坞呈现，且该组任务
/// 仅在书库页面展示，避免在媒体库等其他页面误显示书库 AI 解析进度。
class NovelImportTaskAdapter {
  NovelImportTaskAdapter({required TaskCenter center, RxBool? privacyMode})
    : _center = center,
      _privacyMode = privacyMode;

  static const String groupId = 'novel-import';
  static const String prefix = 'novel-import';

  final TaskCenter _center;
  final RxBool? _privacyMode;
  final List<Worker> _workers = [];
  NovelLibraryViewModel? _viewModel;
  bool _hasGroup = false;
  bool _disposed = false;

  /// 绑定当前书库 ViewModel；重复绑定同一实例是幂等 no-op。
  void attach(NovelLibraryViewModel viewModel) {
    if (_disposed) return;
    if (identical(_viewModel, viewModel)) {
      _sync();
      return;
    }
    _detachInternal();
    _viewModel = viewModel;
    final privacyMode = _privacyMode;
    _workers.addAll([
      ever<bool>(viewModel.isDetecting, (_) => _sync()),
      ever<bool>(viewModel.isAiTaskPaused, (_) => _sync()),
      ever<bool>(viewModel.isScanning, (_) => _sync()),
      ever<String>(viewModel.scanStatusText, (_) => _sync()),
      ever<String>(viewModel.scanProgressText, (_) => _sync()),
      ever<int>(viewModel.detectionCompleted, (_) => _sync()),
      ever<int>(viewModel.detectionTotal, (_) => _sync()),
      ever<int>(viewModel.detectionSampleCompleted, (_) => _sync()),
      ever<int>(viewModel.detectionSampleTotal, (_) => _sync()),
      ever<NovelAiTaskSnapshot?>(viewModel.activeNovelAiTask, (_) => _sync()),
      if (privacyMode != null) ever<bool>(privacyMode, (_) => _sync()),
    ]);
    _sync();
  }

  /// 解绑指定 ViewModel；只有当前绑定的实例才会清理任务与监听。
  void detach(NovelLibraryViewModel viewModel) {
    if (!identical(_viewModel, viewModel)) return;
    _detachInternal();
  }

  void _detachInternal() {
    for (final worker in _workers) {
      worker.dispose();
    }
    _workers.clear();
    _viewModel = null;
    if (_hasGroup) {
      _center.remove(groupId);
      _hasGroup = false;
    }
  }

  /// 对应任务行「暂停 / 继续」按钮：暂停中调用恢复，运行中调用暂停。
  Future<void> togglePause([String? id]) async {
    if (id != null && id != groupId) return;
    final viewModel = _viewModel;
    if (viewModel == null) return;
    if (viewModel.isAiTaskPaused.value) {
      await viewModel.resumeActiveNovelAiTask();
    } else {
      await viewModel.pauseActiveNovelAiTask();
    }
  }

  void _sync() {
    if (_disposed) return;
    final viewModel = _viewModel;
    if (viewModel == null) return;
    final detecting = viewModel.isDetecting.value;
    final paused = viewModel.isAiTaskPaused.value;
    final scanning = viewModel.isScanning.value;
    if (!detecting && !paused && !scanning) {
      if (_hasGroup) {
        _center.remove(groupId);
        _hasGroup = false;
      }
      return;
    }

    final task = viewModel.activeNovelAiTask.value;
    final rawStatus = viewModel.scanStatusText.value;
    final status = _privacyMode?.value == true && !rawStatus.contains('失败')
        ? kPrivacyHiddenText
        : rawStatus;
    final title = status.isEmpty
        ? (detecting ? 'AI 正在解析' : paused ? 'AI 解析已暂停' : '正在导入')
        : status;
    final completed = viewModel.detectionCompleted.value;
    final total = viewModel.detectionTotal.value;
    final sampleCompleted = viewModel.detectionSampleCompleted.value;
    final sampleTotal = viewModel.detectionSampleTotal.value;
    final detail = detecting || paused
        ? task == null
              ? '$completed/$total 本'
              : '${task.completedBooks}/${task.totalBooks} 本'
                    '${sampleTotal > 0 ? ' · 样本 $sampleCompleted/$sampleTotal' : ' · 正在准备样本'}'
                    '${task.modelLabel.isNotEmpty ? ' · ${task.modelLabel}' : ''}'
        : viewModel.scanProgressText.value;
    final progress = detecting || paused
        ? task?.progress ??
              (total > 0
                  ? sampleTotal > 0
                        ? (completed + sampleCompleted / sampleTotal) / total
                        : completed / total
                  : null)
        : null;
    final showPauseAction = !scanning && task != null && (detecting || paused);
    final ratio = progress?.clamp(0.0, 1.0).toDouble();

    _hasGroup = true;
    _center.upsert(
      AppTask(
        id: groupId,
        title: title,
        kind: AppTaskKind.scan,
        status: paused ? AppTaskStatus.paused : AppTaskStatus.running,
        detail: detail.isEmpty ? null : detail,
        progress: ratio,
        indeterminate: ratio == null,
        doneItems: total > 0 ? completed : 0,
        totalItems: total > 0 ? total : 0,
        canCancel: false,
        route: null,
        autoRemove: false,
        libraryOnly: true,
        onTogglePause: showPauseAction
            ? () => unawaited(togglePause())
            : null,
      ),
    );
  }

  void dispose() {
    if (_disposed) return;
    _detachInternal();
    _disposed = true;
  }
}
