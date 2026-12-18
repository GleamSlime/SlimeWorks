import 'package:get/get.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 阅读进度写回书库 VM，返回首页时「最近阅读」立即按 last_read_at 重排。
void syncNovelReadingProgress(String novelId, double progress) {
  if (!Get.isRegistered<NovelLibraryViewModel>()) return;
  Get.find<NovelLibraryViewModel>().applyReadingProgress(
    novelId: novelId,
    progress: progress,
  );
}
