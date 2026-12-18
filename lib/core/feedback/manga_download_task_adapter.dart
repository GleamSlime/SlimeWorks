import 'dart:async';

import 'package:get/get.dart';

import 'package:slime_works/core/services/manga_download_service.dart';
import 'package:slime_works/pages/manga/models/manga_download_model.dart';

import 'task_center.dart';

/// 将漫画章节下载队列映射为任务中心里的独立任务组。
///
/// 监听现有 [MangaDownloadService.entries] 快照，不改变下载调度与落盘逻辑；
/// 启动时历史已完成/失败记录已在下载管理页展示，不再重复灌入任务坞。
class MangaDownloadTaskAdapter {
  MangaDownloadTaskAdapter({required MangaDownloadService service, required TaskCenter center})
    : _service = service,
      _center = center {
    _sync(initial: true);
    _worker = ever<Map<String, MangaDownloadEntry>>(_service.entries, (_) {
      _sync(initial: false);
    });
  }

  static const String prefix = 'manga-';
  static const String route = '/manga/downloads';

  final MangaDownloadService _service;
  final TaskCenter _center;
  final Set<String> _trackedIds = {};
  final Set<String> _visibleIds = {};
  Worker? _worker;
  bool _disposed = false;

  static String groupId(String comicId, int epsOrder) => '$prefix$comicId-$epsOrder';

  void _sync({required bool initial}) {
    if (_disposed) return;
    final desired = <String, AppTask>{};
    final activeOrSeen = <String>{};
    final currentIds = <String>{};

    for (final entry in _service.entries.values) {
      for (final info in entry.episodes.values) {
        final id = groupId(entry.comicId, info.epsOrder);
        currentIds.add(id);
        final status = _statusOf(info.status);
        final active = status != AppTaskStatus.done && status != AppTaskStatus.failed;
        if (active) {
          _trackedIds.add(id);
        } else if (initial || !_trackedIds.contains(id)) {
          // 启动时的历史记录或未在本会话观察过的终态不进入任务坞。
          continue;
        }
        activeOrSeen.add(id);
        if (active) {
          // 同一章节重新下载时必须允许用户手动移除后的记录再次出现。
          _center.forgetDismissed(id);
        }
        desired[id] = _taskOf(entry, info, id, status);
      }
    }

    for (final id in _visibleIds.difference(desired.keys.toSet())) {
      _center.remove(id);
      _center.forgetDismissed(id);
    }
    _trackedIds.removeWhere((id) => !currentIds.contains(id));
    _visibleIds
      ..clear()
      ..addAll(activeOrSeen);

    for (final task in desired.values) {
      _center.upsert(task);
    }
  }

  AppTaskStatus _statusOf(MangaDownloadStatus status) {
    switch (status) {
      case MangaDownloadStatus.waiting:
        return AppTaskStatus.queued;
      case MangaDownloadStatus.downloading:
        return AppTaskStatus.running;
      case MangaDownloadStatus.paused:
        return AppTaskStatus.paused;
      case MangaDownloadStatus.completed:
        return AppTaskStatus.done;
      case MangaDownloadStatus.error:
        return AppTaskStatus.failed;
    }
  }

  AppTask _taskOf(
    MangaDownloadEntry entry,
    MangaDownloadEpsInfo info,
    String id,
    AppTaskStatus status,
  ) {
    final comicTitle = entry.comicTitle.trim().isEmpty ? '未命名漫画' : entry.comicTitle.trim();
    final epsTitle = info.epsTitle.trim().isEmpty ? '第${info.epsOrder}话' : info.epsTitle.trim();
    final total = info.totalPages;
    final downloaded = info.downloadedPages;
    final detail = switch (status) {
      AppTaskStatus.queued => '等待下载',
      AppTaskStatus.running => total > 0 ? '已下载 $downloaded/$total 页' : '正在获取章节页面',
      AppTaskStatus.paused => '已暂停',
      AppTaskStatus.done => '章节已下载完成',
      AppTaskStatus.failed => '下载失败，可在下载管理中重试',
      AppTaskStatus.cancelled => '已取消',
    };
    final progress = status == AppTaskStatus.done
        ? 1.0
        : total > 0
        ? (downloaded / total).clamp(0.0, 1.0)
        : null;
    final failed = status == AppTaskStatus.failed;

    return AppTask(
      id: id,
      title: '$comicTitle · $epsTitle',
      kind: AppTaskKind.download,
      status: status,
      detail: detail,
      progress: progress,
      indeterminate: status == AppTaskStatus.running && total == 0,
      doneItems: downloaded,
      totalItems: total,
      canRetry: failed,
      route: route,
      autoRemove: true,
      onRetry: failed ? () => unawaited(_service.retryEps(entry.comicId, info.epsOrder)) : null,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _worker?.dispose();
    for (final id in _visibleIds) {
      _center.remove(id);
    }
    _visibleIds.clear();
    _trackedIds.clear();
  }
}
