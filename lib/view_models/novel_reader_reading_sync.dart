import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart'
    show parseRemoteNovelId;
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

const Loggers _logger = Loggers(name: '阅读进度');

/// 远程阅读进度节流窗口：翻页期间先攒本地状态，窗口结束再写节点。
const Duration remoteReadingProgressThrottle = Duration(seconds: 5);

final Map<String, double> _pendingRemoteProgress = <String, double>{};
final Map<String, Timer> _remoteSyncTimers = <String, Timer>{};
final Map<String, Future<void>> _remoteSyncInFlight = <String, Future<void>>{};

/// 把会触发 Obx 刷新的阅读状态写回延后到帧空闲或帧结束后执行。
///
/// 阅读器关闭时 onClose 可能发生在路由销毁的 locked 阶段，此时同步修改
/// 书库 VM 的 Rx 会让仍挂载的书库 Obx 执行 markNeedsBuild 并抛异常。
void runReadingStateUpdate(VoidCallback action) {
  final binding = WidgetsBinding.instance;
  if (binding.schedulerPhase == SchedulerPhase.idle) {
    action();
    return;
  }
  binding.addPostFrameCallback((_) => action());
}

/// 阅读进度写回书库 VM，返回首页时「最近阅读」立即按 last_read_at 重排。
void syncNovelReadingProgress(String novelId, double progress) {
  if (!Get.isRegistered<NovelLibraryViewModel>()) return;
  runReadingStateUpdate(() {
    if (!Get.isRegistered<NovelLibraryViewModel>()) return;
    Get.find<NovelLibraryViewModel>().applyReadingProgress(
      novelId: novelId,
      progress: progress,
    );
  });
}

/// 计算阅读器当前进度（章节索引 + 章内比例）；章节未加载时返回 0。
double novelReadingProgress(int chapterIndex, double chapterFraction, int chapterCount) {
  if (chapterCount <= 0) return 0;
  return ((chapterIndex + chapterFraction) / chapterCount).clamp(0.0, 1.0);
}

/// 保存本机阅读进度并同步书库 VM 与远程节点；本机写入失败不阻断远程同步。
void saveNovelReadingProgress(
  String novelId,
  double progress,
  void Function(double progress) saveLocal,
) {
  try {
    saveLocal(progress);
  } catch (e) {
    _logger.info('[Novel UI] Failed to save local progress: $e');
  }
  syncNovelReadingProgress(novelId, progress);
  syncRemoteNovelReadingProgress(novelId, progress);
}

/// 远程书籍（含离线缓存书）的阅读进度写回节点，保证最近阅读与进度以节点
/// 存储为准；普通本机书籍没有 `remote:` 前缀，直接忽略。
///
/// 翻页连续触发时走 5 秒节流；退出阅读器时用 [immediate] 立即冲刷。
void syncRemoteNovelReadingProgress(
  String novelId,
  double progress, {
  bool immediate = false,
}) {
  if (parseRemoteNovelId(novelId) == null) return;
  _pendingRemoteProgress[novelId] = progress.clamp(0.0, 1.0).toDouble();
  if (immediate) {
    _remoteSyncTimers.remove(novelId)?.cancel();
    unawaited(_startRemoteFlush(novelId));
    return;
  }
  if (_remoteSyncTimers.containsKey(novelId)) return;
  _remoteSyncTimers[novelId] = Timer(remoteReadingProgressThrottle, () {
    _remoteSyncTimers.remove(novelId);
    unawaited(_startRemoteFlush(novelId));
  });
}

/// 等待指定远程书籍的最新进度写入节点；本机书籍或没有待发进度时立即返回。
Future<void> flushRemoteNovelReadingProgress(String novelId) async {
  if (parseRemoteNovelId(novelId) == null) return;
  _remoteSyncTimers.remove(novelId)?.cancel();
  await _startRemoteFlush(novelId);
}

Future<void> _startRemoteFlush(String novelId) async {
  while (true) {
    final existing = _remoteSyncInFlight[novelId];
    if (existing != null) {
      await existing;
      continue;
    }
    if (!_pendingRemoteProgress.containsKey(novelId)) return;
    final future = _flushRemoteProgressOnce(novelId);
    _remoteSyncInFlight[novelId] = future;
    try {
      await future;
    } finally {
      if (identical(_remoteSyncInFlight[novelId], future)) {
        _remoteSyncInFlight.remove(novelId);
      }
    }
  }
}

Future<void> _flushRemoteProgressOnce(String novelId) async {
  final pending = _pendingRemoteProgress.remove(novelId);
  if (pending == null) return;
  final remote = parseRemoteNovelId(novelId);
  if (remote == null) return;
  if (!GetIt.instance.isRegistered<NodeSettingsService>()) return;
  try {
    final service = GetIt.instance<NodeSettingsService>();
    // 节点已熔断时直接放弃本次写入，避免触发后台探测拖住页面关闭。
    if (service.isNodeCircuitBreaked(remote.nodeId)) {
      _logger.info('节点已熔断，跳过远程阅读进度同步（$novelId）');
      return;
    }
    await service.updateNodeNovelProgress(
      nodeId: remote.nodeId,
      novelId: remote.rawId,
      progress: pending,
    );
  } catch (e) {
    // 弱网/离线时保留本地缓存进度，不打断阅读；下次翻页或退出会再次尝试。
    _logger.info('同步远程阅读进度失败（$novelId）: $e');
  }
}
