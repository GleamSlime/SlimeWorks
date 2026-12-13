library;

/// Manga 搜索 ViewModel

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/manga_error_text.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/pages/manga/components/manga_block_words_dialog.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';

const Loggers _logger = Loggers(name: '搜索历史');

/// 搜索历史存储 Key（SharedPreferences）
const String _kSearchHistoryKey = 'manga_search_history';

/// 搜索历史最大条数
const int _kSearchHistoryMaxCount = 20;

/// 搜索结果状态管理
class MangaSearchViewModel extends BaseViewModel {
  final MangaService _service = getIt<MangaService>();

  /// 搜索结果列表（含屏蔽词过滤）
  final RxList<MangaComic> results = <MangaComic>[].obs;

  /// 搜索历史记录（最近 20 条）
  final RxList<String> searchHistory = <String>[].obs;

  /// 分页信息
  final Rx<MangaPagination?> pagination = Rx<MangaPagination?>(null);

  /// 是否正在加载更多
  final RxBool isLoadingMore = false.obs;

  /// 首屏/刷新与分页失败分开保存，已有结果时只显示错误条。
  final RxnString refreshError = RxnString();
  final RxnString loadMoreError = RxnString();

  /// 已选分类过滤
  final RxList<String> selectedCategories = <String>[].obs;

  /// 当前排序方式（Rx 以驱动 UI 响应）
  final Rx<MangaSortOrder> sort = MangaSortOrder.dateDescending.obs;

  String _keyword = '';
  int _currentPage = 1;
  bool _isRefreshing = false;
  final RxBool hasSearched = false.obs;

  String get keyword => _keyword;

  MangaSearchViewModel() {
    _loadHistory();
  }

  bool _pageStateRestored = false;

  void restorePageState(Map<String, Object?> filters) {
    if (_pageStateRestored) return;
    _pageStateRestored = true;
    final categories = filters['categories'];
    if (categories is List) {
      selectedCategories.assignAll(
        categories.whereType<String>().where((e) => e.length <= 64),
      );
    }
    final order = filters['sort'];
    if (order is String) {
      sort.value = MangaSortOrder.values
          .where((value) => value.name == order || value.value == order)
          .firstOrNull ?? sort.value;
    }
  }

  Map<String, Object?> exportPageState() => {
    'sort': sort.value.name,
    'categories': selectedCategories.toList(growable: false),
  };

  // ==================== 历史记录 ====================

  /// 从本地加载搜索历史
  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_kSearchHistoryKey) ?? [];
      searchHistory.assignAll(list);
    } catch (e) {
      _logger.error('加载搜索历史失败: $e');
    }
  }

  /// 保存关键词到搜索历史（去重 + 置顶 + 最多 20 条）
  Future<void> _addToHistory(String keyword) async {
    if (keyword.isEmpty) return;
    try {
      final list = List<String>.from(searchHistory);
      list.remove(keyword); // 去重
      list.insert(0, keyword); // 置顶
      if (list.length > _kSearchHistoryMaxCount) {
        list.removeRange(_kSearchHistoryMaxCount, list.length);
      }
      searchHistory.assignAll(list);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kSearchHistoryKey, list);
    } catch (e) {
      _logger.error('保存搜索历史失败: $e');
    }
  }

  /// 删除单条历史记录
  Future<void> removeHistory(String keyword) async {
    try {
      searchHistory.remove(keyword);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _kSearchHistoryKey,
        List<String>.from(searchHistory),
      );
    } catch (e) {
      _logger.error('删除搜索历史失败: $e');
    }
  }

  /// 清空所有搜索历史
  Future<void> clearHistory() async {
    try {
      searchHistory.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kSearchHistoryKey);
    } catch (e) {
      _logger.error('清空搜索历史失败: $e');
    }
  }

  // ==================== 搜索 ====================

  /// 每次新搜索自增；旧请求回来时对不上就丢弃。
  int _searchGeneration = 0;

  /// 执行搜索或下拉刷新（重置到第一页）。
  /// 新查询清空旧结果；同一查询刷新失败时保留已有结果。
  Future<void> search({
    required String keyword,
    List<String>? categories,
    MangaSortOrder? newSort,
  }) async {
    final generation = ++_searchGeneration;
    final isNewQuery =
        keyword != _keyword ||
        categories != null ||
        (newSort != null && newSort != sort.value) ||
        !hasSearched.value;
    _keyword = keyword;
    hasSearched.value = true;
    if (categories != null) selectedCategories.assignAll(categories);
    if (newSort != null) sort.value = newSort;
    if (isNewQuery) _currentPage = 1;
    _isRefreshing = true;
    isLoadingMore.value = false;
    refreshError.value = null;
    loadMoreError.value = null;
    if (isNewQuery) {
      results.clear();
      pagination.value = null;
    }
    clearError();
    setLoading(true);
    try {
      if (keyword.isNotEmpty) {
        await _addToHistory(keyword);
        if (generation != _searchGeneration) return;
      }
      final list = await _service.searchComics(
        keyword: keyword,
        categories: List<String>.from(selectedCategories),
        page: 1,
        sort: sort.value,
      );
      if (generation != _searchGeneration) return;

      /// 加载屏蔽词配置并过滤结果
      final blockConfig = await MangaBlockWordsService.load();
      if (generation != _searchGeneration) return;
      final filtered = _filterBlocked(list.comics, blockConfig);
      results.assignAll(filtered);
      pagination.value = list.pagination;
      _currentPage = 1;
      clearError();
    } catch (e) {
      if (generation == _searchGeneration) {
        final message = MangaErrorText.describe(e);
        refreshError.value = message;
        setError(message);
      }
    } finally {
      if (generation == _searchGeneration) {
        _isRefreshing = false;
        setLoading(false);
      }
    }
  }

  /// 清空搜索框时同时作废在飞请求和旧查询状态，避免结果回填到历史页。
  void clearSearch() {
    _searchGeneration++;
    _keyword = '';
    hasSearched.value = false;
    _currentPage = 1;
    _isRefreshing = false;
    results.clear();
    pagination.value = null;
    refreshError.value = null;
    loadMoreError.value = null;
    isLoadingMore.value = false;
    clearError();
    setLoading(false);
  }

  List<MangaComic> _filterBlocked(
    List<MangaComic> comics,
    MangaBlockWordsConfig blockConfig,
  ) {
    return comics
        .where(
          (c) => !MangaBlockWordsService.shouldBlock(
            title: c.title,
            categories: c.categories,
            tags: c.tags,
            config: blockConfig,
          ),
        )
        .toList();
  }

  /// 加载下一页搜索结果；失败页码不前进，底部可单独重试。
  Future<void> loadMore() async {
    final p = pagination.value;
    if (p == null || _currentPage >= p.pages) return;
    // 滚动监听在一帧里会连着打好几次：没有在飞保护就会并发 _currentPage++
    // 连发多页请求，返回顺序不定时结果集重复且乱序。
    if (isLoadingMore.value || _isRefreshing) return;
    final generation = _searchGeneration;
    final pageToLoad = _currentPage + 1;
    isLoadingMore.value = true;
    loadMoreError.value = null;
    try {
      final list = await _service.searchComics(
        keyword: _keyword,
        categories: List<String>.from(selectedCategories),
        page: pageToLoad,
        sort: sort.value,
      );
      // 翻页期间用户又发起了新搜索：这一页属于旧查询，丢弃。
      if (generation != _searchGeneration) return;

      /// 增量追加时同样应用屏蔽词过滤
      final blockConfig = await MangaBlockWordsService.load();
      if (generation != _searchGeneration) return;
      results.addAll(_filterBlocked(list.comics, blockConfig));
      pagination.value = list.pagination;
      _currentPage = pageToLoad;
    } catch (e) {
      if (generation == _searchGeneration) {
        loadMoreError.value = MangaErrorText.describe(e);
      }
    } finally {
      if (generation == _searchGeneration) isLoadingMore.value = false;
    }
  }

  /// 是否还有更多结果
  bool get hasMore {
    final p = pagination.value;
    return p != null && _currentPage < p.pages;
  }
}
