import 'dart:async';

import 'package:get/get.dart';

import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

/// 任务页的状态筛选分组；每个分组映射到具体文件状态，避免页面里再写一遍。
enum CompressionJobFilter {
  all('全部', <CompressionJobState>{}),
  active('进行中', <CompressionJobState>{
    CompressionJobState.discovered,
    CompressionJobState.probing,
    CompressionJobState.fingerprinting,
    CompressionJobState.queued,
    CompressionJobState.starting,
    CompressionJobState.running,
    CompressionJobState.verifying,
    CompressionJobState.finalizing,
    CompressionJobState.deletingSource,
    CompressionJobState.restoringName,
  }),
  completed('已完成', <CompressionJobState>{CompressionJobState.completed}),
  skipped('已跳过', <CompressionJobState>{CompressionJobState.skipped}),
  failed('失败', <CompressionJobState>{CompressionJobState.failed}),
  cancelled('已取消', <CompressionJobState>{CompressionJobState.cancelled}),
  pendingDelete('待确认删除', <CompressionJobState>{
    CompressionJobState.pendingDeleteConfirmation,
  }),
  needsAttention('需人工处理', <CompressionJobState>{
    CompressionJobState.needsAttention,
  });

  const CompressionJobFilter(this.label, this.states);

  final String label;
  final Set<CompressionJobState> states;
}

/// 自适应压缩任务页 ViewModel。
///
/// 状态汇总来自 [CompressionStatusController]（全局单源轮询），这里只负责文件列表
/// 分页、筛选与管理操作；所有写操作都带 request_id，失败不吞。
class CompressionTaskViewModel extends BaseViewModel {
  CompressionTaskViewModel({
    required this.service,
    required this.statusController,
  });

  final CompressionService service;
  final CompressionStatusController statusController;

  final RxList<CompressionJob> jobs = <CompressionJob>[].obs;
  final Rx<CompressionJobFilter> filter = CompressionJobFilter.all.obs;
  final RxBool loadingJobs = false.obs;
  final RxString jobsError = ''.obs;
  final RxString nextCursor = ''.obs;
  final RxBool actionBusy = false.obs;

  /// 最近一次管理操作/弹窗数据的错误，供页面与弹窗直接展示（响应式）。
  final RxString lastActionError = ''.obs;

  final RxList<CompressionDeleteCandidate> deleteCandidates =
      <CompressionDeleteCandidate>[].obs;
  final RxSet<String> selectedDeleteJobIds = <String>{}.obs;
  final RxString deleteBatchId = ''.obs;
  final RxString deleteDirectoryId = ''.obs;

  int _generation = 0;
  String _jobScope = '';

  bool get hasMoreJobs => nextCursor.value.isNotEmpty;

  CompressionStatus? get status => statusController.status.value;

  @override
  Future<void> onInitAsync() async {
    statusController.acquire();
    _jobScope = service.scopeKey;
    await refreshJobs();
  }

  @override
  void onClose() {
    statusController.release();
    _generation++;
    super.onClose();
  }

  /// 节点切换后重新拉取文件列表，丢弃旧节点数据。
  void ensureScope() {
    if (service.scopeKey == _jobScope) return;
    _jobScope = service.scopeKey;
    jobs.clear();
    nextCursor.value = '';
    unawaited(refreshJobs());
  }

  Future<void> refreshJobs() async {
    final generation = ++_generation;
    loadingJobs.value = true;
    jobsError.value = '';
    try {
      final page = await service.listJobs(
        states: filter.value.states.isEmpty ? null : filter.value.states,
        limit: 100,
      );
      if (generation != _generation || isClosed) return;
      jobs.assignAll(page.jobs);
      nextCursor.value = page.nextCursor;
    } on CompressionException catch (error) {
      if (generation != _generation || isClosed) return;
      if (error.stale) return;
      jobsError.value = error.message;
    } catch (error) {
      if (generation != _generation || isClosed) return;
      jobsError.value = CompressionException.from(error).message;
    } finally {
      if (generation == _generation) loadingJobs.value = false;
    }
  }

  Future<void> loadMoreJobs() async {
    if (loadingJobs.value || nextCursor.value.isEmpty) return;
    final generation = _generation;
    loadingJobs.value = true;
    try {
      final page = await service.listJobs(
        states: filter.value.states.isEmpty ? null : filter.value.states,
        cursor: nextCursor.value,
        limit: 100,
      );
      if (generation != _generation || isClosed) return;
      jobs.addAll(page.jobs);
      nextCursor.value = page.nextCursor;
    } on CompressionException catch (error) {
      if (generation != _generation || isClosed || error.stale) return;
      jobsError.value = error.message;
    } finally {
      if (generation == _generation) loadingJobs.value = false;
    }
  }

  Future<void> setFilter(CompressionJobFilter next) async {
    if (filter.value == next) return;
    filter.value = next;
    await refreshJobs();
  }

  Future<void> setConcurrency(int value) async {
    await _run(() => service.setConcurrency(value));
  }

  Future<void> cancelJob(String jobId) async {
    await _run(() => service.cancelJob(jobId));
  }

  Future<void> cancelDirectory(String directoryId) async {
    await _run(() => service.cancelDirectory(directoryId));
  }

  Future<void> retryJob(String jobId) async {
    await _run(() => service.retryJob(jobId));
  }

  Future<void> retryDirectory(String directoryId) async {
    await _run(() => service.retryDirectory(directoryId));
  }

  Future<void> clearFinished() async {
    await _run(() => service.clearFinished());
  }

  Future<void> removeDirectory(String directoryId) async {
    await _run(() => service.removeDirectory(directoryId));
  }

  /// 拉取全量二次确认批次的可删除候选；默认全选可删除项。
  Future<void> loadDeleteCandidates(String directoryId) async {
    actionBusy.value = true;
    try {
      final batch = await service.listDeleteCandidates(
        directoryId: directoryId,
      );
      if (isClosed) return;
      deleteDirectoryId.value = directoryId;
      deleteBatchId.value = batch.batchId;
      deleteCandidates.assignAll(batch.items);
      selectedDeleteJobIds.assignAll(batch.items.map((item) => item.jobId));
      lastActionError.value = '';
    } on CompressionException catch (error) {
      if (!isClosed) {
        lastActionError.value = error.message;
        setError(error.message);
      }
    } finally {
      actionBusy.value = false;
    }
  }

  void toggleDeleteCandidate(String jobId) {
    if (selectedDeleteJobIds.contains(jobId)) {
      selectedDeleteJobIds.remove(jobId);
    } else {
      selectedDeleteJobIds.add(jobId);
    }
  }

  /// 只删除勾选且验证通过的候选；服务端逐项返回结果，部分失败不伪装成全成功。
  Future<void> confirmSelectedDeletes() async {
    final jobIds = selectedDeleteJobIds.toList(growable: false);
    if (jobIds.isEmpty) {
      lastActionError.value = '请至少勾选一个待删除源文件';
      setError(lastActionError.value);
      return;
    }
    await _run(
      () => service.confirmDelete(
        directoryId: deleteDirectoryId.value,
        jobIds: jobIds,
      ),
    );
    if (!isClosed && lastActionError.value.isEmpty) {
      deleteCandidates.clear();
      selectedDeleteJobIds.clear();
      deleteBatchId.value = '';
      deleteDirectoryId.value = '';
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (actionBusy.value) return;
    actionBusy.value = true;
    try {
      await action();
      if (isClosed) return;
      lastActionError.value = '';
      await statusController.refresh(showLoading: false);
      await refreshJobs();
    } on CompressionException catch (error) {
      if (!isClosed) {
        lastActionError.value = error.message;
        setError(error.message);
      }
    } catch (error) {
      if (!isClosed) {
        final mapped = CompressionException.from(error);
        lastActionError.value = mapped.message;
        setError(mapped.message);
      }
    } finally {
      if (!isClosed) actionBusy.value = false;
    }
  }
}
