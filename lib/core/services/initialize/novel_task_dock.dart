import 'package:get/get.dart';

import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

const Loggers _logger = Loggers(name: '书库任务坞');

/// 启动后恢复书库 AI 任务到任务坞；只读取活跃/暂停任务，不触发书库刷新。
Future<void> restoreNovelAiTaskDock() async {
  try {
    final vm = Get.isRegistered<NovelLibraryViewModel>()
        ? Get.find<NovelLibraryViewModel>()
        : Get.put(NovelLibraryViewModel(), permanent: true);
    await vm.refreshNovelAiTasks(restoreOnly: true);
  } catch (error) {
    _logger.log('[任务坞] 恢复书库 AI 任务失败: $error');
  }
}
