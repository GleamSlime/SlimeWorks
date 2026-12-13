part of 'novel_library_viewmodel.dart';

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

extension NovelLibraryBrowseState on NovelLibraryViewModel {
  bool get hasLibraryData =>
      novels.isNotEmpty || remoteNovels.isNotEmpty || folders.isNotEmpty;

  /// 下拉刷新、首屏失败重试与网络恢复的统一读取入口。
  Future<void> refreshLibrary() =>
      loadData().then((_) => refreshRemoteNovels());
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
