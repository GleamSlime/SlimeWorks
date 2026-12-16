part of 'novel_library_viewmodel.dart';

/// 首次打开/翻页时单次最多补算多少本缺失章节数，避免一次性解析整库正文。
const int _kChapterCountBatchBudget = 16;

/// 章节数回写 RxMap 的批大小：避免逐本触发整屏卡片 Obx 重建。
const int _kChapterCountFlushSize = 8;

/// 章节数缓存读写、本机/远程按预算补齐
extension NovelLibraryChapterCountsOps on NovelLibraryViewModel {
  /// 加载更多项目，并按批次补齐新进入可见区域的章节数。
  void loadMoreItems() {
    if (!canLoadMore) return;
    _increaseDisplayedCount(filteredItems.length);
    unawaited(ensureChapterCounts());
  }

  String get _chapterCountFilePath {
    final appData =
        Platform.environment['APPDATA'] ?? Platform.environment['HOME'];
    final base = appData != null
        ? '$appData${Platform.pathSeparator}slimeworks'
        : Directory.systemTemp.path;
    return '$base${Platform.pathSeparator}chapter_counts.json';
  }

  Future<void> loadChapterCounts() async {
    try {
      final file = File(_chapterCountFilePath);
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final loaded = <String, int>{};
      decoded.forEach((key, value) {
        if (value is int) {
          loaded[key] = value;
        } else if (value is num) {
          loaded[key] = value.toInt();
        }
      });
      chapterCountMap.assignAll(loaded);
    } catch (e) {
      if (kDebugMode) {
        _logger.error('[章节数] 加载失败: $e');
      }
    }
  }

  Future<void> saveChapterCounts() async {
    try {
      final file = File(_chapterCountFilePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(chapterCountMap),
        encoding: const Utf8Codec(),
      );
    } catch (e) {
      if (kDebugMode) {
        _logger.error('[章节数] 保存失败: $e');
      }
    }
  }

  Future<void> _computeChapterCountsForPaths(List<String> filePaths) async {
    if (filePaths.isEmpty) return;

    // 先按规范化路径建一次索引，避免每本书都线性扫描整个书库（大库 O(N²)）。
    final byPath = <String, NovelMetadata>{};
    for (final novel in novels) {
      byPath[_normalizePath(novel.filePath)] = novel;
    }

    final pending = <String, int>{};
    var changed = false;

    void flushPending() {
      if (pending.isEmpty) return;
      chapterCountMap.addAll(pending);
      pending.clear();
      changed = true;
    }

    for (final path in filePaths) {
      final novel =
          byPath[_normalizePath(path)] ??
          novels.firstWhereOrNull(
            (n) =>
                n.filePath == path ||
                n.filePath.replaceAll('\\', '/') == path.replaceAll('\\', '/'),
          );
      if (novel == null) continue;
      if (chapterCountMap.containsKey(novel.id) ||
          pending.containsKey(novel.id)) {
        continue;
      }

      try {
        // 只统计章节数，不再把整本正文序列化回 Dart（首次打开的 FFI 大对象来源）。
        final count = await rust_api.countNovelChapters(
          filePath: novel.filePath,
        );
        pending[novel.id] = count;
        if (pending.length >= _kChapterCountFlushSize) {
          flushPending();
        }
      } catch (e) {
        _logger.log('[ChapterCount] compute failed for ${novel.id}: $e');
      }
    }

    flushPending();
    if (changed) {
      await saveChapterCounts();
    }
  }

  Future<void> ensureChapterCounts({
    int maxBooks = _kChapterCountBatchBudget,
  }) async {
    if (nodeSettingsService.isRemoteMode) {
      await _ensureRemoteChapterCounts(maxBooks: maxBooks);
      return;
    }
    if (_localChapterCountsInFlight || maxBooks <= 0) return;
    _localChapterCountsInFlight = true;
    try {
      final paths = <String>[];
      final seenIds = <String>{};
      void addMissing(NovelMetadata novel) {
        if (paths.length >= maxBooks) return;
        if (chapterCountMap.containsKey(novel.id)) return;
        if (!seenIds.add(novel.id)) return;
        paths.add(novel.filePath);
      }

      // 优先补当前展示顺序里缺失的书，翻页后再补下一批。
      for (final item in displayedItems) {
        if (paths.length >= maxBooks) break;
        if (item is LibraryBookItem) addMissing(item.metadata);
      }
      if (paths.length < maxBooks) {
        for (final novel in novels) {
          if (paths.length >= maxBooks) break;
          addMissing(novel);
        }
      }
      await _computeChapterCountsForPaths(paths);
    } finally {
      _localChapterCountsInFlight = false;
    }
  }

  /// 远程模式：按预算分批补齐缺失章节数，边回填边刷新卡片。
  ///
  /// 节点逐本统计章节数比列表慢得多，单次最多补 [maxBooks] 本；
  /// 首屏只补小批量，继续翻页/刷新时再补下一批，避免首次打开解析整库。
  /// 之前远程书籍的章节数只能来自节点落盘的 chapter_counts.json，
  /// 而节点没有任何地方写这份缓存 —— 导入后卡片永远显示「章节 --」。
  Future<void> _ensureRemoteChapterCounts({
    int maxBooks = _kChapterCountBatchBudget,
  }) async {
    if (_remoteChapterCountsInFlight || maxBooks <= 0) return;
    _remoteChapterCountsInFlight = true;
    try {
      const batchSize = 8;
      // 兜底轮次：解析失败的书会一直算「剩余」，不能无限空转；
      // 单次调用还有 maxBooks 预算，避免首次打开把整库都解析一遍。
      const maxRounds = 500;
      var budget = maxBooks;
      for (var round = 0; round < maxRounds && budget > 0; round++) {
        if (isClosed || !nodeSettingsService.isRemoteMode) return;
        var computedAny = false;
        for (final node in nodeSettingsService.dataRemoteNodes) {
          if (budget <= 0) break;
          final prefix = 'remote:${node.id}:';
          final missing = remoteNovels
              .where((n) => n.id.startsWith(prefix))
              .where((n) => !chapterCountMap.containsKey(n.id))
              .length;
          if (missing == 0) continue;
          try {
            final requestLimit = budget < batchSize ? budget : batchSize;
            final response = await nodeSettingsService.computeNodeChapterCounts(
              nodeId: node.id,
              limit: requestLimit,
            );
            if (isClosed) return;
            final data = response['data'];
            final counts = data is Map ? data['counts'] : null;
            if (counts is! Map || counts.isEmpty) continue;
            final updates = <String, int>{};
            counts.forEach((key, value) {
              final rawId = key?.toString() ?? '';
              final parsed = value is num
                  ? value.toInt()
                  : int.tryParse(value?.toString() ?? '');
              if (rawId.isEmpty || parsed == null) return;
              updates['$prefix$rawId'] = parsed;
            });
            if (updates.isEmpty) continue;
            // 一次批次只通知一轮 UI，不再一个 key 触发一次整屏重建。
            chapterCountMap.addAll(updates);
            budget -= updates.length;
            computedAny = true;
          } catch (e) {
            // 单节点失败不影响其它节点；失败的书下次刷新再补
            _logger.log('[ChapterCount] 节点章节数补齐失败 ${node.id}: $e');
          }
        }
        if (!computedAny) return;
      }
    } finally {
      _remoteChapterCountsInFlight = false;
    }
  }
}
