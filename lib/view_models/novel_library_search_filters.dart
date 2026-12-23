part of 'novel_library_viewmodel.dart';

/// 搜索结果页筛选：格式、分类（文件夹/类型）与标签，与关键词组合生效。
extension NovelLibrarySearchFilters on NovelLibraryViewModel {
  /// 按书名搜索（不写入任何 Rx 搜索状态）。
  ///
  /// 独立搜索页用它实时出结果，避免把 [searchQuery] 写进主列表的过滤条件——
  /// 搜索页盖在列表上时，下层网格不应跟着每次键入重建。
  List<NovelMetadata> searchNovelsByTitle(String value) {
    final query = value.trim().toLowerCase();
    if (query.isEmpty) return const <NovelMetadata>[];
    final merged = scopeNovelsToCurrentFolder([...novels, ...remoteNovels]);
    return merged.where((n) => n.title.toLowerCase().contains(query)).toList()
      ..sort((a, b) {
        final at = a.title.toLowerCase();
        final bt = b.title.toLowerCase();
        int rank(String title) {
          if (title == query) return 0;
          if (title.startsWith(query)) return 1;
          return 2;
        }

        final byRank = rank(at).compareTo(rank(bt));
        return byRank != 0 ? byRank : at.compareTo(bt);
      });
  }

  /// 是否存在生效的搜索筛选条件。
  bool get hasSearchResultFilters =>
      searchResultFormats.isNotEmpty ||
      searchResultCategories.isNotEmpty ||
      searchResultTags.isNotEmpty;

  /// 切换搜索结果格式筛选。
  void toggleSearchResultFormat(String formatName) {
    if (searchResultFormats.contains(formatName)) {
      searchResultFormats.remove(formatName);
    } else {
      searchResultFormats.add(formatName);
    }
  }

  /// 切换搜索结果分类筛选（文件夹或类型分类）。
  void toggleSearchResultCategory(String categoryKey) {
    if (searchResultCategories.contains(categoryKey)) {
      searchResultCategories.remove(categoryKey);
    } else {
      searchResultCategories.add(categoryKey);
    }
  }

  /// 切换搜索结果标签筛选。
  void toggleSearchResultTag(String tag) {
    if (searchResultTags.contains(tag)) {
      searchResultTags.remove(tag);
    } else {
      searchResultTags.add(tag);
    }
  }

  /// 清空搜索结果页全部筛选条件。
  void clearSearchResultFilters() {
    searchResultFormats.clear();
    searchResultCategories.clear();
    searchResultTags.clear();
  }

  /// 清掉旧书库页/书目标签搜索遗留在主列表上的隐藏搜索状态。
  ///
  /// 独立搜索页已改用页面内状态，不再写主列表的 [searchQuery]；但旧入口
  /// 仍可能留下关键词或全文扫描结果，主列表没有对应搜索框可清除，返回后
  /// 会被过滤成空网格。进入/返回书库主列表时统一复位。
  void resetLegacyLibrarySearch() {
    searchCancelled = true;
    isSearching.value = false;
    isCancelling.value = false;
    contentSearchResults.clear();
    if (searchQuery.value.isNotEmpty ||
        searchByContent.value ||
        isLibrarySearchActive.value ||
        selectedLibrarySearchId.value != null) {
      closeLibrarySearch();
    }
  }

  /// 汇总当前搜索结果可选标签（排序去重）。
  List<String> searchResultAvailableTags(Iterable<NovelMetadata> source) {
    final tags = <String>{};
    for (final novel in source) {
      tags.addAll(novel.tags.where((tag) => tag.trim().isNotEmpty));
    }
    return tags.toList()..sort();
  }

  /// 汇总当前搜索结果可选分类：文件夹（含未分类）与类型标签。
  List<({String key, String label})> searchResultCategoryOptions(
    Iterable<NovelMetadata> source,
  ) {
    final options = <String, String>{};
    for (final novel in source) {
      final folderId = _novelScopeFolderId(novel);
      final folderKey = folderId == null
          ? 'folder:__root__'
          : 'folder:$folderId';
      options.putIfAbsent(folderKey, () => _searchCategoryFolderLabel(folderId));
      for (final tag in novel.tags) {
        final genre = _searchTagGenreName(tag);
        if (genre == null) continue;
        options.putIfAbsent('genre:$genre', () => genre);
      }
    }
    final entries = options.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return entries.map((e) => (key: e.key, label: e.value)).toList();
  }

  /// 应用搜索筛选；无筛选时原样返回，避免大结果集重复复制。
  List<NovelMetadata> applySearchResultFilters(List<NovelMetadata> source) {
    if (!hasSearchResultFilters) return source;
    final formats = searchResultFormats.toSet();
    final categories = searchResultCategories.toList();
    final tags = searchResultTags.toSet();
    return source.where((novel) {
      if (formats.isNotEmpty && !formats.contains(novel.format.name)) {
        return false;
      }
      if (categories.isNotEmpty &&
          !categories.any((key) => _bookMatchesSearchCategory(novel, key))) {
        return false;
      }
      if (tags.isNotEmpty && !novel.tags.any(tags.contains)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// 文件夹分类展示名；未分类显示「未分类」。
  String _searchCategoryFolderLabel(String? folderId) {
    if (folderId == null) return '未分类';
    if (folderId.startsWith('remote-folder:')) {
      return remoteFolderDisplayNames[folderId] ?? '远程目录';
    }
    return folders.firstWhereOrNull((f) => f.id == folderId)?.name ?? '文件夹';
  }

  /// 从类型标签提取分类名（兼容旧 `类型:` 前缀与常见类型词）。
  String? _searchTagGenreName(String rawTag) {
    final tag = rawTag.trim();
    if (tag.isEmpty) return null;
    if (tag.startsWith('类型:')) {
      final value = tag.substring(3).trim();
      return value.isEmpty ? null : value;
    }
    return kNovelGenres.contains(tag) ? tag : null;
  }

  /// 判断书籍是否命中分类筛选（文件夹或类型分类）。
  bool _bookMatchesSearchCategory(NovelMetadata novel, String categoryKey) {
    if (categoryKey == 'folder:__root__') {
      return _novelScopeFolderId(novel) == null;
    }
    if (categoryKey.startsWith('folder:')) {
      final folderId = _novelScopeFolderId(novel);
      return folderId != null && categoryKey == 'folder:$folderId';
    }
    if (categoryKey.startsWith('genre:')) {
      final genre = categoryKey.substring(6);
      return novel.tags.any(
        (tag) => tag == genre || _searchTagGenreName(tag) == genre,
      );
    }
    return false;
  }
}
