import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'package:get/get.dart';
import 'package:dio/dio.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart';
import 'package:slime_works/view_models/novel_reader_reading_sync.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:slime_works/core/services/ollama/ollama_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/core/services/reader_search_history.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';

part 'novel_reader_title_translation.dart';

const Loggers _logger = Loggers(name: '书籍');

/// 书籍阅读器 ViewModel
class NovelReaderViewModel extends GetxController {
  final NovelMetadata novel;
  final int? initialChapterIndex;
  final String? initialSearchKeyword;
  final int? initialSearchPosition;

  final chapters = <NovelChapter>[].obs;
  final currentChapterIndex = 0.obs;
  final currentContent = ''.obs;
  final isLoading = false.obs;
  final errorMessage = ''.obs;
  final showChapterList = true.obs;
  final chapterListWidth = 280.0.obs; // 章节列表侧边栏宽度
  final fontSize = ReaderPreferences.defaultFontSize.obs;
  final lineHeight = 1.4.obs;
  // 搜索结果状态
  final searchMatches = <SearchMatch>[].obs;
  final selectedSearchIndex = (-1).obs;
  final searchScrollTrigger = 0.obs; // 用于触发滚动到搜索结果
  final lastSearchQuery = ''.obs; // 记录最近一次搜索的原始关键词，供 UI 高亮使用
  final searchHistory = <String>[].obs;
  int _searchGeneration = 0;

  // 翻译相关状态
  final isAutoTranslateEnabled = false.obs; // 是否开启自动翻译
  final isTranslating = false.obs; // 正在翻译中
  final translationProgress = 0.obs; // 当前翻译进度 (已完成段落数)
  final translationTotal = 0.obs; // 总段落数
  final RxnString translationModel = RxnString(null); // 翻译模型
  final Rx<TranslationLanguagePair> translationLanguagePair =
      TranslationLanguagePair.presets[0].obs; // 翻译语言对
  final useStreamingTranslation = false.obs; // 是否使用流式输出
  final translationTimeout = 60.obs; // 翻译超时时间（秒）
  String? _originalContent; // 原文内容（用于切换译文/原文）
  CancelToken? _translationCancelToken; // 翻译请求取消令牌

  // 章节标题分批翻译：每批完成后统一刷新一次目录，批间让出事件循环
  static const int chapterTitleBatchSize = 8;
  CancelToken? _chapterTitleCancelToken;
  int _chapterTitleTranslationGeneration = 0;
  List<String>? _originalChapterTitles;

  // HTML内容缓存，避免重复转换（key: chapterIndex）
  final Map<int, String> _processedHtmlCache = {};

  // 章节标题翻译缓存（key: original title, value: translated title）
  final Map<String, String> _chapterTitleCache = {};

  // 翻译失败的段落原文列表
  final failedTranslations = <String>[].obs;

  /// 由 Page build 时注入，用于弹窗（MaterialApp.router 不支持 Get.dialog）
  BuildContext? _pageContext;
  void setContext(BuildContext ctx) => _pageContext = ctx;

  NovelReaderViewModel(
    this.novel, {
    this.initialChapterIndex,
    this.initialSearchKeyword,
    this.initialSearchPosition,
  });

  @override
  void onInit() {
    super.onInit();
    unawaited(_restoreReaderState());
    loadNovelContent();
  }

  Future<void> _restoreReaderState() async {
    final preferences = await ReaderPreferences.load();
    final history = await ReaderSearchHistory.load();
    if (isClosed) return;
    fontSize.value = preferences.fontSize;
    lineHeight.value = preferences.lineHeight;
    searchHistory.value = history;
  }

  void _showSnack(String title, String message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppFeedback.legacyTitle(title, message, duration: AppMotion.dwell);
    });
  }

  double currentChapterFraction = 0;
  int _chapterRequestId = 0;

  double _computeProgress() {
    if (chapters.isEmpty) return 0;
    return ((currentChapterIndex.value + currentChapterFraction) /
            chapters.length)
        .clamp(0.0, 1.0);
  }

  void _saveProgress() {
    if (chapters.isEmpty) return;
    final progress = _computeProgress();
    try {
      updateReadingProgress(novelId: novel.id, progress: progress);
    } catch (e) {
      // 离线缓存远程书本机书库查不到记录，不能因此跳过后续节点进度同步。
      _logger.info('[Novel UI] Failed to save local progress: $e');
    }
    syncNovelReadingProgress(novel.id, progress);
    syncRemoteNovelReadingProgress(novel.id, progress);
  }

  /// 退出前主动落一次当前进度，并立即冲刷远程节点进度。
  void flushProgress() {
    if (chapters.isEmpty) return;
    _saveProgress();
    syncRemoteNovelReadingProgress(
      novel.id,
      _computeProgress(),
      immediate: true,
    );
  }

  void updateChapterFraction(double fraction) {
    final next = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.0;
    if ((next - currentChapterFraction).abs() < 0.001) return;
    currentChapterFraction = next;
    _saveProgress();
  }

  @override
  void onClose() {
    // 关闭页面时，立即取消所有翻译任务
    _logger.info('[Novel UI] onClose: 开始清理资源');
    _cancelTranslation();
    _cancelChapterTitleTranslation();

    // 清除翻译相关状态；控制器销毁阶段不要写 Rx，避免路由树 locked 时触发 Obx 重建
    if (!isClosed) {
      isTranslating.value = false;
      isAutoTranslateEnabled.value = false;
      failedTranslations.clear();
    }
    _chapterTitleCache.clear();
    _originalChapterTitles = null;
    _originalContent = null;

    // 清空HTML缓存
    _processedHtmlCache.clear();

    // 先清除 Rust 内容解析缓存，确保下次打开重新解压图片
    try {
      clearNovelCache(filePath: novel.filePath);
      _logger.info('Cleared Rust content cache for: ${novel.filePath}');
    } catch (e) {
      _logger.info('[Novel UI] Failed to clear Rust content cache: $e');
    }

    // 尝试删除基于 novel.id 的临时目录（如果存在）
    try {
      final base = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}slimeworks${Platform.pathSeparator}epub_images${Platform.pathSeparator}${novel.id}',
      );
      if (base.existsSync()) {
        base.deleteSync(recursive: true);
        _logger.info('[Novel UI] Cleared epub image cache: ${base.path}');
      }
    } catch (e) {
      _logger.info('[Novel UI] Failed to clear epub image cache: $e');
    }

    // 退出阅读器时保存当前阅读位置，并回写已缓存书籍的本地进度元数据
    try {
      if (chapters.isNotEmpty) {
        final progress = _computeProgress();
        _saveProgress();
        // 缓存书也走远程节点：退出时立即写回节点，避免最近阅读只更新在本机。
        syncRemoteNovelReadingProgress(novel.id, progress, immediate: true);
        runReadingStateUpdate(() {
          unawaited(bookCacheService.updateCachedProgress(novel.id, progress));
        });
        _logger.info('[Novel UI] Saved reading position on close');
      }
    } catch (e) {
      _logger.info('[Novel UI] Failed to save progress on close: $e');
    }

    super.onClose();
  }

  /// 获取已处理的HTML内容（带缓存）
  String? getCachedHtml(int chapterIndex) {
    return _processedHtmlCache[chapterIndex];
  }

  /// 缓存已处理的HTML内容
  void cacheHtml(int chapterIndex, String html) {
    _processedHtmlCache[chapterIndex] = html;
    // 限制缓存大小，只保留最近3个章节
    if (_processedHtmlCache.length > 3) {
      final keysToRemove = _processedHtmlCache.keys.toList()
        ..sort()
        ..removeRange(
          _processedHtmlCache.length - 3,
          _processedHtmlCache.length,
        );
      for (final key in keysToRemove) {
        _processedHtmlCache.remove(key);
      }
    }
  }

  /// 加载书籍内容
  Future<void> loadNovelContent() async {
    final startTime = DateTime.now();
    final startMs = startTime.millisecondsSinceEpoch;
    try {
      isLoading.value = true;
      errorMessage.value = '';

      _logger.info('[Novel UI] ========== Loading novel ==========');
      _logger.info('[Novel UI] Title: ${novel.title}');
      _logger.info('[Novel UI] File: ${novel.filePath}');
      final fileSize = File(novel.filePath).existsSync()
          ? File(novel.filePath).lengthSync()
          : 0;
      final fileSizeMB = (fileSize / 1024 / 1024).toStringAsFixed(2);
      _logger.info('[Novel UI] File size: ${fileSizeMB}MB');
      _logger.info('[Novel UI] Start time: $startTime');

      _logger.info('[Novel UI] Calling Rust getNovelContent...');
      final callStart = DateTime.now();
      final beforeRust = DateTime.now();
      final content = await getNovelContent(filePath: novel.filePath);
      final afterRust = DateTime.now();
      final rustDuration = afterRust.difference(beforeRust);
      _logger.info(
        '[Novel UI] Rust getNovelContent completed in ${rustDuration.inMilliseconds}ms',
      );

      // 记录从调用到 Dart 层收到结果的总时长（包含 FFI + 序列化开销）
      final afterReceive = DateTime.now();
      final totalCallMs = afterReceive.difference(callStart).inMilliseconds;
      _logger.info(
        '[Novel UI] getNovelContent total await elapsed: ${totalCallMs}ms (includes FFI/serialization)',
      );

      // 赋值并记录耗时
      _cancelChapterTitleTranslation();
      final assignStart = DateTime.now();
      chapters.value = content.chapters;
      _originalChapterTitles = content.chapters
          .map((chapter) => chapter.title)
          .toList();
      final assignDuration = DateTime.now()
          .difference(assignStart)
          .inMilliseconds;
      final chaptersLen = chapters.length;
      _logger.info(
        '[Novel UI] Loaded $chaptersLen chapters (assign took ${assignDuration}ms)',
      );

      if (chapters.isNotEmpty) {
        // 根据上次阅读进度恢复到对应章节；从全文搜索概览点入则直达命中章节
        final len = chapters.length;
        int startIndex = 0;
        if (initialChapterIndex != null) {
          startIndex = initialChapterIndex!.clamp(0, len - 1);
          currentChapterFraction = 0;
        } else {
          try {
            final p = novel.progress;
            if (p > 0) {
              startIndex = (p * len).floor();
              if (startIndex < 0) startIndex = 0;
              if (startIndex >= len) startIndex = len - 1;
              currentChapterFraction = (p * len - startIndex).clamp(0.0, 1.0);
            }
          } catch (_) {
            startIndex = 0;
          }
        }
        _logger.info(
          '[Novel UI] Restoring chapter index $startIndex (progress=${(novel.progress * 100).toStringAsFixed(1)}%)',
        );
        final keyword = initialSearchKeyword?.trim() ?? '';
        if (keyword.isNotEmpty) lastSearchQuery.value = keyword;
        // 先设置索引以更新 UI 选中状态，再加载章节内容
        currentChapterIndex.value = startIndex;
        _logger.info(
          '[Novel UI] Set currentChapterIndex to $startIndex before loading content',
        );

        final beforeChapter = DateTime.now();
        await loadChapterContent(
          startIndex,
          initialFraction: currentChapterFraction,
        );
        final chapterLoadMs = DateTime.now()
            .difference(beforeChapter)
            .inMilliseconds;
        _logger.info('[Novel UI] Initial chapter load took ${chapterLoadMs}ms');
        if (keyword.isNotEmpty) await _applyInitialSearchJump(startIndex);
      }

      final now = DateTime.now();
      final totalDuration = now.millisecondsSinceEpoch - startMs;
      _logger.info(
        '[Novel UI] ========== Content load total: ${totalDuration}ms (不含 HTML 处理、分页和首屏；见 ReaderLoad) ==========',
      );
    } catch (e, stackTrace) {
      final now = DateTime.now();
      final duration = now.millisecondsSinceEpoch - startMs;
      _logger.info('[Novel UI] *** ERROR after ${duration}ms: $e ***');
      _logger.info('[Novel UI] Stack trace: $stackTrace');
      errorMessage.value = '加载失败: $e';
    } finally {
      isLoading.value = false;
      // 在章节显示后异步执行翻译（不阻塞显示）；标题分批后台翻译
      if (isAutoTranslateEnabled.value && translationModel.value != null) {
        unawaited(translateChapterTitles());
        translateCurrentChapter();
      }
    }
  }

  /// 从全文搜索概览打开时，为命中章节植入单条搜索匹配并滚动到该位置。
  Future<void> _applyInitialSearchJump(int chapterIndex) async {
    if (isClosed || chapterIndex < 0 || chapterIndex >= chapters.length) return;
    final keyword = initialSearchKeyword?.trim() ?? '';
    if (keyword.isEmpty) return;
    final position = initialSearchPosition ?? 0;
    final title = chapters[chapterIndex].title;
    searchMatches.value = [
      SearchMatch(
        chapterIndex: BigInt.from(chapterIndex),
        chapterTitle: title,
        position: BigInt.from(position),
        snippet: '',
      ),
    ];
    selectedSearchIndex.value = 0;
    if (position <= 0) return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!isClosed && currentChapterIndex.value == chapterIndex) {
      searchScrollTrigger.value++;
    }
  }

  /// 加载章节内容
  Future<void> loadChapterContent(
    int index, {
    double initialFraction = 0,
  }) async {
    if (index < 0 || index >= chapters.length) return;
    currentChapterFraction = initialFraction.clamp(0.0, 1.0);
    final requestId = ++_chapterRequestId;

    // 切换章节时取消正在进行的翻译
    _cancelTranslation();

    final startTime = DateTime.now();
    final startMs = startTime.millisecondsSinceEpoch;
    try {
      isLoading.value = true;
      errorMessage.value = '';

      _logger.info('[Novel UI] --- Loading chapter $index ---');
      final chTitle = chapters[index].title;
      _logger.info('[Novel UI] Chapter title: $chTitle');

      final beforeRust = DateTime.now();
      final content = await getChapterContent(
        filePath: novel.filePath,
        chapterIndex: BigInt.from(index),
      );
      if (requestId != _chapterRequestId) return;
      final rustDuration = DateTime.now().difference(beforeRust);
      final contentLenKB = (content.length / 1024).toStringAsFixed(1);

      _logger.info(
        '[Novel UI] Chapter loaded in ${rustDuration.inMilliseconds}ms, length: ${content.length} chars (${contentLenKB}KB)',
      );

      // currentChapterIndex 已由 goToChapter 设置，此处不再重复设置
      currentContent.value = content;
      _logger.info('[Novel UI] Updated currentContent.value');

      // 更新阅读进度
      _saveProgress();

      final now = DateTime.now();
      final totalDuration = now.millisecondsSinceEpoch - startMs;
      _logger.info(
        '[Novel UI] --- Chapter display ready in ${totalDuration}ms ---',
      );
    } catch (e, stackTrace) {
      if (requestId != _chapterRequestId) return;
      final now = DateTime.now();
      final duration = now.millisecondsSinceEpoch - startMs;
      _logger.info(
        '[Novel UI] *** ERROR loading chapter after ${duration}ms: $e ***',
      );
      _logger.info('[Novel UI] Stack trace: $stackTrace');
      errorMessage.value = '加载章节失败: $e';
    } finally {
      if (requestId == _chapterRequestId) {
        isLoading.value = false;

        // 在章节显示后异步执行翻译（不阻塞显示）
        if (isAutoTranslateEnabled.value && translationModel.value != null) {
          translateCurrentChapter();
        }
      }
    }
  }

  /// 跳转到指定章节
  void goToChapter(int index) {
    // 立即更新索引，让UI能及时响应（章节列表选中状态等）
    if (index >= 0 && index < chapters.length) {
      currentChapterIndex.value = index;
    }
    loadChapterContent(index);
  }

  /// 上一章
  void previousChapter({double initialFraction = 0}) {
    if (hasPreviousChapter()) {
      final newIndex = currentChapterIndex.value - 1;
      currentChapterIndex.value = newIndex;
      loadChapterContent(newIndex, initialFraction: initialFraction);
    }
  }

  /// 下一章
  void nextChapter({double initialFraction = 0}) {
    if (hasNextChapter()) {
      final newIndex = currentChapterIndex.value + 1;
      currentChapterIndex.value = newIndex;
      loadChapterContent(newIndex, initialFraction: initialFraction);
    }
  }

  /// 是否有上一章
  bool hasPreviousChapter() {
    return currentChapterIndex.value > 0;
  }

  /// 是否有下一章
  bool hasNextChapter() {
    return currentChapterIndex.value < chapters.length - 1;
  }

  /// 切换章节列表显示
  void toggleChapterList() {
    showChapterList.value = !showChapterList.value;
  }

  /// 增大字体
  void increaseFontSize() {
    if (fontSize.value < ReaderPreferences.maxFontSize) {
      setFontSize(fontSize.value + 2);
    }
  }

  /// 减小字体
  void decreaseFontSize() {
    if (fontSize.value > ReaderPreferences.minFontSize) {
      setFontSize(fontSize.value - 2);
    }
  }

  void setFontSize(double value) {
    final next = ReaderPreferences.clampFontSize(value);
    if (next == fontSize.value) return;
    fontSize.value = next;
    unawaited(ReaderPreferences.saveFontSize(next));
  }

  void setLineHeight(double value) {
    final next = value.clamp(0.7, 3.75);
    if (next == lineHeight.value) return;
    lineHeight.value = next;
    unawaited(ReaderPreferences.saveLineHeight(next));
  }

  Future<List<ReaderSearchResult>> searchReader(String keyword) async {
    final generation = ++_searchGeneration;
    final matches = await searchInNovel(
      filePath: novel.filePath,
      keyword: keyword,
    );
    if (isClosed || generation != _searchGeneration) return const [];
    searchMatches.value = matches;
    return matches
        .asMap()
        .entries
        .map(
          (entry) => ReaderSearchResult(
            chapterIndex: entry.value.chapterIndex.toInt(),
            chapterTitle: entry.value.chapterTitle,
            snippet: entry.value.snippet,
            position: entry.value.position.toInt(),
            resultIndex: entry.key,
          ),
        )
        .toList();
  }

  Future<void> selectReaderSearchResult(ReaderSearchResult selected) async {
    final index =
        selected.resultIndex >= 0 && selected.resultIndex < searchMatches.length
        ? selected.resultIndex
        : searchMatches.indexWhere(
            (match) =>
                match.chapterIndex.toInt() == selected.chapterIndex &&
                match.position.toInt() == selected.position &&
                match.snippet == selected.snippet,
          );
    if (index < 0) return;
    selectedSearchIndex.value = index;
    final chapterIndex = searchMatches[index].chapterIndex.toInt();
    if (chapterIndex == currentChapterIndex.value) {
      searchScrollTrigger.value++;
    } else {
      goToChapter(chapterIndex);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!isClosed) searchScrollTrigger.value++;
    }
  }

  Future<void> completeReaderSearch(String keyword) async {
    if (isClosed) return;
    lastSearchQuery.value = keyword;
    searchHistory.value = await ReaderSearchHistory.saveAndReturn([
      keyword,
      ...searchHistory,
    ]);
  }

  /// 搜索关键词
  Future<void> searchKeyword(String keyword) async {
    final query = keyword.trim();
    if (query.isEmpty) return;
    // 记录原始搜索关键词，供 ReaderContent 优先使用以确定高亮范围
    lastSearchQuery.value = query;
    searchHistory.value = await ReaderSearchHistory.saveAndReturn([
      query,
      ...searchHistory,
    ]);
    try {
      final generation = _searchGeneration;
      final results = await searchReader(query);
      if (generation != _searchGeneration) return;
      if (results.isEmpty) {
        selectedSearchIndex.value = -1;
        _showSnack('搜索', '未找到匹配内容');
        return;
      }
      selectedSearchIndex.value = 0;
      final matches = searchMatches;
      _logger.info(
        '[Novel VM] searchKeyword: matches=${matches.length} selectedIndex=${selectedSearchIndex.value}',
      );

      // 如果第一个结果在当前章节，触发滚动
      if (matches[0].chapterIndex.toInt() == currentChapterIndex.value) {
        // 通知 UI 滚动到搜索结果
        searchScrollTrigger.value++;
      }
    } catch (e) {
      _showSnack('错误', '搜索失败: $e');
    }
  }

  void _showSearchResultsDialog(List<SearchMatch> matches) {
    final ctx = _pageContext;
    if (ctx == null || !ctx.mounted) return;

    final scrollCtrl = ScrollController();

    showDialog(
      context: ctx,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (_, setModalState) {
          // 列表打开后滚动到上次点击的结果
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!scrollCtrl.hasClients) return;
            final idx = selectedSearchIndex.value;
            if (idx < 0) return;
            const itemH = 72.0;
            final target =
                (idx * itemH -
                        scrollCtrl.position.viewportDimension / 2 +
                        itemH / 2)
                    .clamp(0.0, scrollCtrl.position.maxScrollExtent);
            scrollCtrl.jumpTo(target);
          });

          return AlertDialog(
            title: Text('找到 ${matches.length} 个结果'),
            content: SizedBox(
              width: scaleW(500),
              height: scaleH(400),
              child: ListView.builder(
                controller: scrollCtrl,
                itemCount: matches.length,
                itemBuilder: (_, index) {
                  final match = matches[index];
                  final isSelected = selectedSearchIndex.value == index;
                  final semantics = AppSemantic.of(dlgCtx);
                  return Material(
                    color: isSelected
                        ? semantics.accentContainer
                        : Colors.transparent,
                    child: ListTile(
                      selected: isSelected,
                      selectedColor: semantics.accentText,
                      title: Text(
                        match.chapterTitle
                            .replaceAll(RegExp(r'<[^>]+>'), '')
                            .trim(),
                      ),
                      subtitle: Text(
                        match.snippet,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        selectedSearchIndex.value = index;
                        setModalState(() {});
                        final chapterIndex = match.chapterIndex.toInt();
                        Navigator.of(dlgCtx).pop();
                        if (chapterIndex == currentChapterIndex.value) {
                          searchScrollTrigger.value++;
                        } else {
                          goToChapter(chapterIndex);
                          Future.delayed(const Duration(milliseconds: 500), () {
                            searchScrollTrigger.value++;
                          });
                        }
                      },
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dlgCtx).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() => scrollCtrl.dispose());
  }

  /// 切换到下一个搜索结果
  void nextSearchResult() {
    if (searchMatches.isEmpty) return;
    selectedSearchIndex.value =
        (selectedSearchIndex.value + 1) % searchMatches.length;
    final idx = selectedSearchIndex.value;
    final chapterIndex = searchMatches[idx].chapterIndex.toInt();
    // 如果目标在当前章节，直接触发滚动；否则切换章节后延迟触发滚动以等待加载
    if (chapterIndex == currentChapterIndex.value) {
      searchScrollTrigger.value++;
    } else {
      goToChapter(chapterIndex);
      Future.delayed(const Duration(milliseconds: 500), () {
        searchScrollTrigger.value++;
      });
    }
  }

  /// 切换到上一个搜索结果
  void previousSearchResult() {
    if (searchMatches.isEmpty) return;
    selectedSearchIndex.value =
        (selectedSearchIndex.value - 1 + searchMatches.length) %
        searchMatches.length;
    final idx = selectedSearchIndex.value;
    final chapterIndex = searchMatches[idx].chapterIndex.toInt();
    if (chapterIndex == currentChapterIndex.value) {
      searchScrollTrigger.value++;
    } else {
      goToChapter(chapterIndex);
      Future.delayed(const Duration(milliseconds: 500), () {
        searchScrollTrigger.value++;
      });
    }
  }

  /// 打开搜索结果列表（再次显示）
  void openSearchResultsList() {
    if (searchMatches.isEmpty) return;
    _showSearchResultsDialog(searchMatches);
  }

  /// 清除搜索结果
  void clearSearch() {
    _searchGeneration++;
    searchMatches.clear();
    selectedSearchIndex.value = -1;
  }

  /// 显示删除书本对话框
  Future<void> showDeleteDialog() async {
    final ctx = _pageContext;
    if (ctx == null || !ctx.mounted) return;
    // 取消/X/遮罩返回 null，不能与“仅删除记录”的 false 合并。
    final deleteWithFile = await AppDialog.confirmDestructiveChoice(
      ctx,
      title: '删除书本',
      message: '确定要删除《${novel.title}》吗？',
      secondaryLabel: '仅删除记录',
      destructiveLabel: '删除记录和文件',
    );
    if (!ctx.mounted || deleteWithFile == null) return;
    await _deleteNovel(deleteWithFile);
  }

  /// 在系统文件管理器中显示当前书籍文件并选中（若支持）
  Future<void> revealFileInFolder() async {
    try {
      final path = novel.filePath;
      if (path.isEmpty) {
        _showSnack('错误', '未找到文件路径');
        return;
      }

      if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', path]);
      } else if (Platform.isMacOS) {
        await Process.run('open', ['-R', path]);
      } else {
        // Linux / other: 打开父目录
        final dir = File(path).parent.path;
        await Process.run('xdg-open', [dir]);
      }
    } catch (e) {
      _logger.info('[Novel VM] revealFileInFolder failed: $e');
      _showSnack('错误', '无法打开所在文件夹: $e');
    }
  }

  /// 删除书籍
  Future<void> _deleteNovel(bool deleteFile) async {
    try {
      if (deleteFile) {
        removeNovelWithFile(novelId: novel.id);
        _showSnack('成功', '已删除书籍及文件');
      } else {
        removeNovel(novelId: novel.id);
        _showSnack('成功', '已删除书籍记录');
      }

      // 返回书籍列表
      final context = _pageContext ?? navigatorKey.currentContext;
      if (context != null && context.mounted) {
        Navigator.of(context).maybePop();
      }
    } catch (e) {
      _showSnack('错误', '删除失败: $e');
    }
  }

  /// 显示翻译配置面板
  void showTranslationPanel() {
    // 由 toolbar 处理
  }

  /// 翻译当前章节
  Future<void> translateCurrentChapter() async {
    final model = translationModel.value;
    if (model == null) {
      _showSnack('错误', '请先配置翻译模型');
      return;
    }

    if (currentContent.value.isEmpty) {
      _showSnack('提示', '当前章节没有内容');
      return;
    }

    try {
      isTranslating.value = true;
      _originalContent = currentContent.value; // 保存原文

      // 创建新的取消令牌
      _translationCancelToken = CancelToken();

      _logger.info(
        '开始翻译章节, model=$model, lang=${translationLanguagePair.value.displayName}',
      );

      // 解析 HTML，创建可修改的 document
      final document = html_parser.parse(_originalContent);
      final textNodes = _extractTextNodesFromDocument(document);
      _logger.info('提取到 ${textNodes.length} 个文本节点');

      if (textNodes.isEmpty) {
        _showSnack('提示', '当前章节没有可翻译的内容');
        return;
      }

      // 逐段翻译并实时更新UI
      final ollamaService = getIt.get<OllamaService>();

      // 清空失败列表
      failedTranslations.clear();

      // 初始化翻译进度
      translationProgress.value = 0;
      translationTotal.value = textNodes.length;

      // 优化：批量更新减少UI刷新频率（每5个段落或每2秒更新一次）
      int lastUpdateIndex = -1;
      DateTime lastUpdateTime = DateTime.now();
      const updateInterval = Duration(seconds: 2);
      DateTime? lastStreamUpdate; // 流式输出节流控制

      for (int i = 0; i < textNodes.length; i++) {
        // 检查是否已取消翻译
        if (_translationCancelToken?.isCancelled ?? false) {
          _logger.info('翻译已取消，退出循环 (${i + 1}/${textNodes.length})');
          break;
        }

        final textNode = textNodes[i];
        final originalText = textNode.text.trim();
        if (originalText.isEmpty) {
          // 跳过空内容但也更新进度
          translationProgress.value = i + 1;
          continue;
        }

        try {
          _logger.info('正在翻译节点 ${i + 1}/${textNodes.length}');

          // 翻译单个段落（带超时控制）
          final translated = await ollamaService
              .translate(
                model: model,
                text: originalText,
                languagePair: translationLanguagePair.value,
                onChunk: useStreamingTranslation.value
                    ? (chunk) {
                        // 流式更新：每500ms更新一次UI，避免过于频繁
                        final now = DateTime.now();
                        if (lastStreamUpdate == null ||
                            now.difference(lastStreamUpdate!) >
                                const Duration(milliseconds: 500)) {
                          textNode.text = _cleanTranslationResult(
                            textNode.text + chunk,
                          );
                          currentContent.value = document.outerHtml;
                          lastStreamUpdate = now;
                        } else {
                          // 仅更新文本，不触发UI
                          textNode.text = _cleanTranslationResult(
                            textNode.text + chunk,
                          );
                        }
                      }
                    : null,
                cancelToken: _translationCancelToken,
              )
              .timeout(
                Duration(seconds: translationTimeout.value),
                onTimeout: () {
                  _logger.error(
                    '翻译节点 ${i + 1} 超时 (${translationTimeout.value}秒)',
                  );
                  throw TimeoutException(
                    '翻译超时',
                    Duration(seconds: translationTimeout.value),
                  );
                },
              );

          // 清理翻译结果中的标签
          final cleanedTranslation = _cleanTranslationResult(translated);
          _logger.info(
            '节点 ${i + 1} 翻译完成, 原文=${originalText.substring(0, originalText.length > 20 ? 20 : originalText.length)}... => 译文=${cleanedTranslation.substring(0, cleanedTranslation.length > 20 ? 20 : cleanedTranslation.length)}...',
          );

          // 更新文本内容
          textNode.text = cleanedTranslation;

          // 在父元素上标记原文（用于重试）
          final parent = textNode.parent;
          if (parent != null) {
            // HTML转义原文
            final escapedOriginal = originalText
                .replaceAll('&', '&amp;')
                .replaceAll('<', '&lt;')
                .replaceAll('>', '&gt;')
                .replaceAll('"', '&quot;')
                .replaceAll("'", '&#39;');
            parent.attributes['data-original-text'] = escapedOriginal;
            parent.attributes['data-translated'] = 'true';
          }

          // 更新翻译进度
          translationProgress.value = i + 1;

          // 优化UI刷新：每5个段落或每2秒更新一次UI，减少document.outerHtml调用
          final now = DateTime.now();
          final shouldUpdate =
              (i - lastUpdateIndex >= 5) ||
              (now.difference(lastUpdateTime) >= updateInterval) ||
              (i == textNodes.length - 1); // 最后一个必须更新

          if (shouldUpdate) {
            currentContent.value = document.outerHtml;
            lastUpdateIndex = i;
            lastUpdateTime = now;
            _logger.info('更新UI: 已翻译 ${i + 1}/${textNodes.length} 个节点');
          }
        } catch (e) {
          _logger.error('翻译节点 ${i + 1} 失败', error: e);
          // 失败时保留原文，并记录失败段落
          if (!failedTranslations.contains(originalText)) {
            failedTranslations.add(originalText);
          }
        }
      }

      // 翻译完成，确保最终UI更新
      currentContent.value = document.outerHtml;
      _logger.info('章节翻译完成，最终UI已更新');
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        _logger.info('翻译已取消');
        // 取消时不显示错误
      } else {
        _logger.error('翻译失败', error: e);
        _showSnack('错误', '翻译失败: $e');
        // 恢复原文
        if (_originalContent != null) {
          currentContent.value = _originalContent!;
        }
      }
    } catch (e, st) {
      _logger.error('翻译失败', error: e, stackTrace: st);
      _showSnack('错误', '翻译失败: $e');
      // 恢复原文
      if (_originalContent != null) {
        currentContent.value = _originalContent!;
      }
    } finally {
      isTranslating.value = false;
      _translationCancelToken = null;
    }
  }

  /// 提取单个元素中的文本节点
  List<dynamic> _extractTextNodesFromElement(dynamic element) {
    final textNodes = <dynamic>[];

    // 如果元素直接包含文本
    if (element.nodes.any((node) => node.nodeType == 3)) {
      return [element];
    }

    // 递归查找文本节点
    for (final child in element.children) {
      final childTextNodes = _extractTextNodesFromElement(child);
      textNodes.addAll(childTextNodes);
    }

    return textNodes;
  }

  /// 提取 HTML 中所有包含文本的节点（不仅限于 <p> 标签）
  List<dynamic> _extractTextNodesFromDocument(dynamic document) {
    try {
      final textNodes = <dynamic>[];
      final Set<dynamic> visited = {};

      // 递归提取所有有意义的文本节点
      void extractFromNode(dynamic node) {
        // 避免重复处理
        if (visited.contains(node)) return;
        visited.add(node);

        final nodeName = node.localName?.toLowerCase() ?? '';

        // 特别处理 title 标签
        if (nodeName == 'title') {
          final text = node.text?.trim() ?? '';
          if (text.isNotEmpty) {
            textNodes.add(node);
          }
          return;
        }

        // 排除 script、style 等标签，但不排除 head（因为title在head里）
        if (['script', 'style', 'meta', 'link'].contains(nodeName)) {
          return;
        }

        // 改进的逻辑：检查节点是否包含直接文本节点（nodeType == 3）
        // 如果包含直接文本节点，说明这是一个需要翻译的节点（可能包含混合内容）
        final hasDirectText = node.nodes.any(
          (n) => n.nodeType == 3 && (n.text?.trim().isNotEmpty ?? false),
        );

        if (hasDirectText) {
          // 这个节点包含直接文本，将其作为翻译单元
          textNodes.add(node);
          return;
        }

        // 如果节点有子元素节点但没有直接文本，递归处理子节点
        final hasElementChildren = node.children.any(
          (child) => child.nodeType == 1,
        );
        if (hasElementChildren) {
          for (final child in node.children) {
            extractFromNode(child);
          }
          return;
        }

        // 叶子节点，如果有文本就提取
        final text = node.text?.trim() ?? '';
        if (text.isNotEmpty) {
          textNodes.add(node);
        }
      }

      extractFromNode(document.body ?? document);
      _logger.info('成功提取 ${textNodes.length} 个有效文本节点');
      return textNodes;
    } catch (e) {
      _logger.error('提取文本节点失败', error: e);
      return [];
    }
  }

  /// 清理翻译结果中的 XML/HTML 标签
  String _cleanTranslationResult(String translated) {
    String cleaned = translated.trim();

    // 移除常见的 XML 标签包装
    final tagPatterns = [
      RegExp(r'^<target>\s*(.+?)\s*</target>\s*$', dotAll: true),
      RegExp(r'^<translation>\s*(.+?)\s*</translation>\s*$', dotAll: true),
      RegExp(r'^<result>\s*(.+?)\s*</result>\s*$', dotAll: true),
    ];

    for (final pattern in tagPatterns) {
      final match = pattern.firstMatch(cleaned);
      if (match != null && match.groupCount >= 1) {
        cleaned = match.group(1)!.trim();
        break;
      }
    }

    return cleaned;
  }

  /// 分批翻译章节标题；每批完成后统一刷新一次目录，批间让出事件循环。
  Future<void> translateChapterTitles() => translateChapterTitlesImpl(this);

  /// 取消正在进行的章节标题翻译任务并作废旧代际。
  void _cancelChapterTitleTranslation() => cancelChapterTitleTranslation(this);

  /// 关闭自动翻译时把章节标题恢复为原文。
  void _restoreOriginalChapterTitles() => restoreOriginalChapterTitles(this);

  /// 取消正在进行的翻译
  void _cancelTranslation() => cancelNovelTranslation(this);

  /// 切换自动翻译
  void toggleAutoTranslate() => toggleAutoTranslateImpl(this);

  /// Debug: 复制当前章节原始HTML到剪贴板
  Future<void> copyOriginalHtmlToClipboard() async {
    try {
      final content = _originalContent ?? currentContent.value;
      if (content.isEmpty) {
        _showSnack('提示', '当前没有内容');
        return;
      }

      // 使用 Flutter 的剪贴板API
      await Clipboard.setData(ClipboardData(text: content));
      _showSnack('成功', '已复制原始HTML (${content.length}字符) 到剪贴板');
      _logger.info('已复制HTML到剪贴板, length=${content.length}');
    } catch (e) {
      _logger.error('复制HTML失败', error: e);
      _showSnack('错误', '复制失败: $e');
    }
  }

  /// 从HTML中提取原文并重新翻译
  Future<void> handleRetryFromHtml(String escapedOriginalText) async {
    // HTML反转义
    final originalText = escapedOriginalText
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    await retryTranslateParagraph(originalText);
  }

  /// 重新翻译指定段落（用于重试）
  Future<void> retryTranslateParagraph(String originalText) async {
    final model = translationModel.value;
    if (model == null) {
      _showSnack('错误', '请先配置翻译模型');
      return;
    }

    if (_originalContent == null) {
      _showSnack('错误', '没有可用的原文内容');
      return;
    }

    try {
      _logger.info('重试翻译段落: $originalText');

      final ollamaService = getIt.get<OllamaService>();
      final cancelToken = CancelToken();

      // 翻译段落
      final translated = await ollamaService
          .translate(
            model: model,
            text: originalText,
            languagePair: translationLanguagePair.value,
            cancelToken: cancelToken,
          )
          .timeout(
            Duration(seconds: translationTimeout.value),
            onTimeout: () {
              throw TimeoutException(
                '翻译超时',
                Duration(seconds: translationTimeout.value),
              );
            },
          );

      final cleanedTranslation = _cleanTranslationResult(translated);

      // 更新当前内容中的该段落
      final document = html_parser.parse(currentContent.value);

      // 查找包含原文标记的元素
      final allElements = document.querySelectorAll('[data-original-text]');
      for (final element in allElements) {
        final dataText = element.attributes['data-original-text'];
        if (dataText == null) continue;

        // HTML反转义比对
        final unescapedData = dataText
            .replaceAll('&amp;', '&')
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&#39;', "'");

        if (unescapedData == originalText) {
          // 找到对应元素，提取其文本节点并更新
          final textNodes = _extractTextNodesFromElement(element);
          if (textNodes.isNotEmpty) {
            textNodes.first.text = cleanedTranslation;
            currentContent.value = document.outerHtml;
            _logger.info('成功重试翻译段落');
            _showSnack('成功', '已重新翻译该段落');

            // 从失败列表中移除（如果存在）
            failedTranslations.remove(originalText);
            return;
          }
        }
      }

      _showSnack('错误', '找不到指定段落');
    } catch (e) {
      _logger.error('重试翻译失败', error: e);
      _showSnack('错误', '重试翻译失败: $e');
    }
  }

  /// 重试所有翻译失败的段落
  Future<void> retryAllFailedTranslations() async {
    if (failedTranslations.isEmpty) {
      _showSnack('提示', '没有翻译失败的段落');
      return;
    }

    final failedList = List<String>.from(failedTranslations);
    _logger.info('开始重试 ${failedList.length} 个失败段落');

    for (final text in failedList) {
      await retryTranslateParagraph(text);
      // 如果成功，从失败列表中移除
      failedTranslations.remove(text);
    }

    if (failedTranslations.isEmpty) {
      _showSnack('成功', '所有段落已重新翻译');
    } else {
      _showSnack('部分成功', '仍有 ${failedTranslations.length} 个段落翻译失败');
    }
  }
}
