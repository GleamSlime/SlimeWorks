import 'dart:async';

import 'package:get/get.dart';
import 'package:slime_works/core/feedback/compression_task_adapter.dart';
import 'package:slime_works/core/feedback/extract_task_adapter.dart';
import 'package:slime_works/core/feedback/manga_download_task_adapter.dart';
import 'package:slime_works/core/feedback/ncm_decrypt_task_adapter.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/transcription_task_adapter.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

const Loggers _logger = Loggers(name: '任务坞启动');

/// UI 启动前恢复任务坞记忆并初始化全部任务适配器。
Future<void> bootstrapTaskDockBeforeUi() async {
  await getIt<TaskCenter>().restore();
  // 桌面端与移动端都需要语音适配器监听队列，不能依赖取消回调懒加载。
  getIt<TranscriptionTaskAdapter>();
  // 节点选择恢复后再启动压缩轮询，避免首帧前用错本机/远程作用域。
  getIt<CompressionTaskAdapter>();
  // 其余长任务队列适配器只监听业务队列快照，不改变原执行逻辑。
  getIt<MangaDownloadTaskAdapter>();
  getIt<ExtractTaskAdapter>();
  getIt<NcmDecryptTaskAdapter>();
}

/// 语音识别设置就绪后恢复未结束的识别/翻译任务并重新排队。
Future<void> restoreTranscriptionQueue() async {
  await getIt<TranscriptionTaskQueue>().restore();
}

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

/// 任务中心只传组 ID，由各业务适配器识别自己的前缀并执行原有取消逻辑。
Future<void> cancelGlobalTask(String id) async {
  if (id.startsWith('transcription-')) {
    getIt<TranscriptionTaskAdapter>().cancel(id);
    return;
  }
  if (id.startsWith('compression-')) {
    await getIt<CompressionTaskAdapter>().cancel(id);
    return;
  }
  if (id == ExtractTaskAdapter.groupId) {
    await getIt<ExtractTaskAdapter>().cancel(id);
    return;
  }
  if (id == NcmDecryptTaskAdapter.groupId) {
    await getIt<NcmDecryptTaskAdapter>().cancel(id);
    return;
  }
}
