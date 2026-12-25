part of 'novel_library_viewmodel.dart';

final RegExp _kTitleSearchAlnum = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// 书名搜索归一化：小写并只保留字母/数字（含 CJK），与 Rust
/// `normalize_title_for_search` 保持同口径，忽略空白与标点。
String normalizeTitleForSearch(String input) {
  final buffer = StringBuffer();
  for (final rune in input.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    if (_kTitleSearchAlnum.hasMatch(ch)) {
      buffer.write(ch);
    }
  }
  return buffer.toString();
}

/// 书名模糊匹配等级：0 完全相等、1 前缀、2 连续包含、3 按序子序列；不匹配返回 null。
int? fuzzyTitleRank(String title, String query) {
  final queryNorm = normalizeTitleForSearch(query);
  if (queryNorm.isEmpty) return null;
  final titleNorm = normalizeTitleForSearch(title);
  if (titleNorm.isEmpty) return null;
  if (titleNorm == queryNorm) return 0;
  if (titleNorm.startsWith(queryNorm)) return 1;
  if (titleNorm.contains(queryNorm)) return 2;
  final queryRunes = queryNorm.runes.toList(growable: false);
  // 单字只接受连续命中，避免过宽召回
  if (queryRunes.length < 2) return null;
  var matched = 0;
  for (final rune in titleNorm.runes) {
    if (rune == queryRunes[matched]) {
      matched++;
      if (matched == queryRunes.length) return 3;
    }
  }
  return null;
}

/// 搜索结果页筛选：格式、分类（文件夹/类型）与标签，与关键词组合生效。
extension NovelLibrarySearchFilters on NovelLibraryViewModel {
  /// 按书名模糊搜索已加载的书（本机 + 已缓存的远程书；不写入任何 Rx 搜索状态）。
  ///
  /// 独立搜索页用它实时出结果，避免把 [searchQuery] 写进主列表的过滤条件——
  /// 搜索页盖在列表上时，下层网格不应跟着每次键入重建。远程书的完整结果由
  /// [searchRemoteNovelsByTitle] 向节点补齐。
  List<NovelMetadata> searchNovelsByTitle(String value) {
    final query = value.trim();
    if (normalizeTitleForSearch(query).isEmpty) {
      return const <NovelMetadata>[];
    }
    final scopeFolderId = effectiveSearchFolderId;
    final isRemoteScope =
        scopeFolderId != null && isRemoteFolderId(scopeFolderId);
    final source = <NovelMetadata>[
      if (!nodeSettingsService.isRemoteMode && !isRemoteScope) ...novels,
      ...remoteNovels,
    ];
    final merged = scopeNovelsToCurrentFolder(source);
    final ranked = <({NovelMetadata novel, int rank})>[];
    for (final novel in merged) {
      final rank = fuzzyTitleRank(novel.title, query);
      if (rank != null) ranked.add((novel: novel, rank: rank));
    }
    ranked.sort((a, b) {
      final byRank = a.rank.compareTo(b.rank);
      if (byRank != 0) return byRank;
      final at = normalizeTitleForSearch(a.novel.title);
      final bt = normalizeTitleForSearch(b.novel.title);
      final byTitle = at.compareTo(bt);
      return byTitle != 0 ? byTitle : a.novel.id.compareTo(b.novel.id);
    });
    return [for (final item in ranked) item.novel];
  }

  /// 向节点查询完整书库的书名模糊命中，补齐客户端懒加载未缓存的书籍。
  Future<List<NovelMetadata>> searchRemoteNovelsByTitle(String value) async {
    final query = value.trim();
    if (normalizeTitleForSearch(query).isEmpty) {
      return const <NovelMetadata>[];
    }
    final scopeFolderId = effectiveSearchFolderId;
    final isRemoteScope =
        scopeFolderId != null && isRemoteFolderId(scopeFolderId);
    final nodeScope = _resolveSearchNodeScope(scopeFolderId);
    final nodes = scopeFolderId == null
        ? nodeSettingsService.dataRemoteNodes
        : isRemoteScope
        ? nodeSettingsService.dataRemoteNodes
              .where((node) => nodeScope.nodeIds.contains(node.id))
              .toList()
        : const <NodeEndpoint>[];
    if (nodes.isEmpty) return const <NovelMetadata>[];
    final folderScope = nodeScope.remoteFolderScope;
    final merged = <String, NovelMetadata>{};
    await Future.wait(
      nodes.map((node) async {
        try {
          final payloads = await nodeSettingsService.searchNodeNovelsByTitle(
            node,
            query,
            folderId: nodeScope.rawFolderId,
          );
          for (final payload in payloads) {
            if (folderScope != null) {
              final rawFolder = payload['folder_id']?.toString();
              if (rawFolder == null || !folderScope.contains(rawFolder)) {
                continue;
              }
            }
            final rawId = (payload['id'] ?? '').toString();
            if (rawId.isEmpty) continue;
            final syntheticId = 'remote:${node.id}:$rawId';
            if (merged.containsKey(syntheticId)) continue;
            // 先用原始标题按同一模糊口径预过滤，避免旧节点回退整库时对每本
            // 未命中的书都构造封面路径和模型，拖慢输入响应。
            final rawTitle = (payload['title'] ?? '未命名书籍').toString();
            if (fuzzyTitleRank(rawTitle, query) == null) continue;
            final novel = _buildRemoteNovelModel(payload, syntheticId, node);
            if (fuzzyTitleRank(novel.title, query) == null) continue;
            merged[syntheticId] = novel;
            remoteNovelNodeId[syntheticId] = node.id;
            remoteNovelNodeName[syntheticId] = node.name;
            remoteNovelRawId[syntheticId] = rawId;
          }
        } catch (e) {
          _logger.log('节点书名搜索失败: ${node.name} -> $e', name: '书库');
        }
      }),
    );
    return merged.values.toList();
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
