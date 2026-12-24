part of 'novel_reader_viewmodel.dart';

/// 分批翻译章节标题的实现（放在 part 里控制 ViewModel 文件规模）。
Future<void> translateChapterTitlesImpl(NovelReaderViewModel vm) async {
  if (!vm.isAutoTranslateEnabled.value) return;
  final model = vm.translationModel.value;
  if (model == null || vm.chapters.isEmpty) return;

  cancelChapterTitleTranslation(vm);
  final generation = ++vm._chapterTitleTranslationGeneration;
  final cancelToken = CancelToken();
  vm._chapterTitleCancelToken = cancelToken;
  final languagePair = vm.translationLanguagePair.value;

  final storedOriginals = vm._originalChapterTitles;
  final List<String> originalTitles;
  if (storedOriginals != null && storedOriginals.length == vm.chapters.length) {
    originalTitles = storedOriginals;
  } else {
    originalTitles = vm.chapters.map((chapter) => chapter.title).toList();
    vm._originalChapterTitles = originalTitles;
  }

  final ollamaService = getIt.get<OllamaService>();
  var translatedCount = 0;
  var failedCount = 0;

  bool stopped() =>
      vm.isClosed ||
      generation != vm._chapterTitleTranslationGeneration ||
      cancelToken.isCancelled ||
      !vm.isAutoTranslateEnabled.value ||
      vm.chapters.length != originalTitles.length;

  for (
    var start = 0;
    start < originalTitles.length;
    start += NovelReaderViewModel.chapterTitleBatchSize
  ) {
    if (stopped()) break;
    final end =
        (start + NovelReaderViewModel.chapterTitleBatchSize) >
            originalTitles.length
        ? originalTitles.length
        : start + NovelReaderViewModel.chapterTitleBatchSize;
    final updated = List<NovelChapter>.of(vm.chapters);
    var batchChanged = false;
    for (var i = start; i < end; i++) {
      if (stopped()) break;
      final original = originalTitles[i].trim();
      if (original.isEmpty) continue;
      final cached = vm._chapterTitleCache[original];
      if (cached != null) {
        if (updated[i].title != cached) {
          updated[i] = chapterWithTitle(updated[i], cached);
          batchChanged = true;
        }
        continue;
      }
      try {
        final translated = await ollamaService
            .translate(
              model: model,
              text: original,
              languagePair: languagePair,
              cancelToken: cancelToken,
            )
            .timeout(
              Duration(seconds: vm.translationTimeout.value),
              onTimeout: () => throw TimeoutException(
                '章节标题翻译超时',
                Duration(seconds: vm.translationTimeout.value),
              ),
            );
        if (stopped()) break;
        final cleaned = vm._cleanTranslationResult(translated);
        if (cleaned.isEmpty) {
          failedCount++;
          continue;
        }
        vm._chapterTitleCache[original] = cleaned;
        translatedCount++;
        if (updated[i].title != cleaned) {
          updated[i] = chapterWithTitle(updated[i], cleaned);
          batchChanged = true;
        }
      } catch (_) {
        if (stopped()) break;
        failedCount++;
      }
    }
    if (batchChanged && !stopped()) {
      vm.chapters.assignAll(updated);
    }
    if (end < originalTitles.length) {
      await Future<void>.delayed(Duration.zero);
    }
  }
  if (translatedCount > 0 || failedCount > 0) {
    _logger.info('章节标题翻译结束：成功 $translatedCount，失败 $failedCount');
  }
  if (identical(vm._chapterTitleCancelToken, cancelToken)) {
    vm._chapterTitleCancelToken = null;
  }
}

/// 取消正在进行的章节标题翻译任务并作废旧代际。
void cancelChapterTitleTranslation(NovelReaderViewModel vm) {
  vm._chapterTitleTranslationGeneration++;
  final token = vm._chapterTitleCancelToken;
  if (token != null && !token.isCancelled) {
    token.cancel('取消章节标题翻译');
  }
  vm._chapterTitleCancelToken = null;
}

/// 关闭自动翻译时把章节标题恢复为原文。
void restoreOriginalChapterTitles(NovelReaderViewModel vm) {
  final originals = vm._originalChapterTitles;
  if (originals == null || originals.length != vm.chapters.length) return;
  final updated = List<NovelChapter>.of(vm.chapters);
  var changed = false;
  for (var i = 0; i < updated.length; i++) {
    if (updated[i].title != originals[i]) {
      updated[i] = chapterWithTitle(updated[i], originals[i]);
      changed = true;
    }
  }
  if (changed) vm.chapters.assignAll(updated);
}

NovelChapter chapterWithTitle(NovelChapter chapter, String title) {
  return NovelChapter(
    id: chapter.id,
    title: title,
    index: chapter.index,
    content: chapter.content,
  );
}

/// 切换自动翻译；开启时恢复章节标题分批翻译，关闭时取消并还原原文。
void toggleAutoTranslateImpl(NovelReaderViewModel vm) {
  vm.isAutoTranslateEnabled.value = !vm.isAutoTranslateEnabled.value;
  if (vm.isAutoTranslateEnabled.value) {
    _logger.info('开启自动翻译');
    if (vm.translationModel.value != null) {
      unawaited(vm.translateChapterTitles());
      vm.translateCurrentChapter();
    }
  } else {
    _logger.info('关闭自动翻译');
    // 取消正在进行的翻译
    vm._cancelTranslation();
    vm._cancelChapterTitleTranslation();
    vm._restoreOriginalChapterTitles();
    // 恢复原文
    if (vm._originalContent != null) {
      vm.currentContent.value = vm._originalContent!;
      vm._originalContent = null;
    }
    // 清除章节标题缓存
    vm._chapterTitleCache.clear();
  }
}

/// 取消正在进行的章节翻译。
void cancelNovelTranslation(NovelReaderViewModel vm) {
  if (vm._translationCancelToken != null &&
      !vm._translationCancelToken!.isCancelled) {
    _logger.info('取消正在进行的翻译请求');
    vm._translationCancelToken!.cancel('切换章节');
  }
  vm._translationCancelToken = null;
  // 控制器正在销毁时跳过 Rx 写回，避免 locked 阶段触发 Obx 重建。
  if (!vm.isClosed) vm.isTranslating.value = false;
}
