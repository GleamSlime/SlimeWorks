part of 'novel_library_viewmodel.dart';

/// 冷启动只恢复当前文件夹和标签，不恢复搜索词、多选或内容定位结果。
extension NovelLibraryPageState on NovelLibraryViewModel {
  void restoreBrowsePageState(Map<String, Object?> filters) {
    final folder = filters['folder_id'];
    if (folder is String && folder.length <= 128) {
      currentFolderId.value = folder.isEmpty ? null : folder;
    }
    final tags = filters['filter_tag'];
    if (tags is String && tags.length <= 64 && tags.isNotEmpty) {
      selectedFilterTags.assignAll([tags]);
    }
    resetPagination();
  }

  Map<String, Object?> exportBrowsePageState() => {
    'folder_id': currentFolderId.value ?? '',
    'filter_tag': selectedFilterTags.isEmpty
        ? ''
        : selectedFilterTags.join(','),
  };
}

/// 本地书籍/文件夹读取错误；远程错误仍由 [NovelLibraryViewModel.remoteErrorMessage] 表达。
mixin _NovelLibraryLoadErrors {
  final isLoadingRemoteNovels = false.obs;
  final novelsLoadError = Rxn<Object>();
  final foldersLoadError = Rxn<Object>();

  Object? get libraryLoadError =>
      novelsLoadError.value ?? foldersLoadError.value;

  void _recordLibraryLoadError(
    Rxn<Object> target,
    String message,
    Object error,
  ) {
    target.value = error;
    _logger.log('$message: $error', name: '书库');
  }
}

extension NovelLibraryLoadOps on NovelLibraryViewModel {
  Future<void> loadData() async {
    await Future.wait([loadNovels(), loadFolders()]);
  }

  Future<void> loadNovels() async {
    // 远程模式只展示当前节点的书，本机书库不读
    if (nodeSettingsService.isRemoteMode) {
      novels.clear();
      novelsLoadError.value = null;
      return;
    }
    final t = TimeConsumptionTest()..start(log: false);
    try {
      novels.value = getAllNovels();
      novelsLoadError.value = null;
      _logger.log(
        '加载书籍 ${novels.length} 本(+${t.end(log: false)}ms)',
        name: '书库',
      );
    } catch (e) {
      _recordLibraryLoadError(novelsLoadError, '加载书籍列表失败', e);
    }
  }

  Future<void> loadFolders() async {
    if (nodeSettingsService.isRemoteMode) {
      folders.clear();
      foldersLoadError.value = null;
      return;
    }
    try {
      folders.value = getAllFolders();
      foldersLoadError.value = null;
    } catch (e) {
      _recordLibraryLoadError(foldersLoadError, '加载文件夹失败', e);
    }
  }
}

extension NovelLibraryBrowseState on NovelLibraryViewModel {
  bool get hasLibraryData =>
      novels.isNotEmpty || remoteNovels.isNotEmpty || folders.isNotEmpty;

  /// 下拉刷新、首屏失败重试与网络恢复的统一读取入口。
  Future<void> refreshLibrary() => Future.wait([
    loadData().then((_) => refreshRemoteNovels()),
    refreshRemoteRecentReading(),
  ]);
}

extension NovelLibraryPagination on NovelLibraryViewModel {
  void _increaseDisplayedCount(int allCount) {
    final newCount = (displayedItemCount.value + itemsPerPage).clamp(
      0,
      allCount,
    );
    displayedItemCount.value = newCount;
    _logger.info('加载更多：当前显示 $newCount / $allCount');
  }

  List<NovelMetadata> get displayedNovels {
    final allNovels = filteredNovels;
    if (allNovels.length <= displayedItemCount.value) return allNovels;
    return allNovels.sublist(0, displayedItemCount.value);
  }

  bool get canLoadMoreNovels =>
      filteredNovels.length > displayedItemCount.value;

  void loadMoreNovels() {
    if (canLoadMoreNovels) _increaseDisplayedCount(filteredNovels.length);
  }
}

/// 文件夹唯一书籍查询，供单本文件夹点击直达详情。
extension NovelLibraryFolderLookup on NovelLibraryViewModel {
  /// 文件夹子树恰好只有一本书时返回该书，其余情况返回 null。
  ///
  /// 与 [getFolderNovelCount] 同口径（含子孙夹与当前标签筛选）；
  /// 空文件夹和多本文件夹返回 null。
  NovelMetadata? getSingleFolderBook(String folderId) {
    _ensureFolderBooksCache();
    // 远程文件夹的书籍按需懒加载，已加载列表只有一本不代表子树只有一本；
    // 必须由节点汇总书量确认子树确实是 1 本，否则点文件夹应进入列表。
    if (isRemoteFolderId(folderId) &&
        _parseRemoteFolderNovelCount(folderId) != 1) {
      return null;
    }
    final filterTags = _activeFilterTags;
    if (filterTags.isNotEmpty) {
      final books = _filteredFolderBooks(folderId, filterTags);
      return books.length == 1 ? books.single : null;
    }
    NovelMetadata? single;
    var count = 0;
    for (final id in _folderScopeIds(folderId)) {
      for (final book in _folderBooksCache[id] ?? const <NovelMetadata>[]) {
        if (++count > 1) return null;
        single = book;
      }
    }
    return count == 1 ? single : null;
  }
}
