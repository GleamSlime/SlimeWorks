import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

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
