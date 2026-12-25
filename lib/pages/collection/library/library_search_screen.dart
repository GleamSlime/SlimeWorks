import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/page_container.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as novel_seam;
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/components/library_search_book_matches.dart';
import 'package:slime_works/pages/collection/library/components/library_search_filter_bar.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 打开独立搜索页时附带的预填请求（如书目弹窗点击标签搜索）。
class LibrarySearchRequest {
  const LibrarySearchRequest({
    required this.keyword,
    this.contentSearch = false,
  });

  final String keyword;
  final bool contentSearch;
}

/// 书库独立搜索页。
///
/// 交互参照常见阅读类 App：顶部搜索框 + 范围切换，下方展示搜索历史或
/// **纯书籍文字列表**。旧版本把文字列表和封面网格同时塞在书库页里，
/// 信息重复且挤占首屏，这里只保留文字列表。
class LibrarySearchScreen extends StatefulWidget {
  const LibrarySearchScreen({super.key, this.request});

  /// 为 null 时进入普通搜索历史页；非 null 时自动填入并执行搜索。
  final LibrarySearchRequest? request;

  @override
  State<LibrarySearchScreen> createState() => _LibrarySearchScreenState();
}

class _LibrarySearchScreenState extends State<LibrarySearchScreen> {
  static const List<AppTabItem> _scopeTabs = <AppTabItem>[
    AppTabItem(label: '书名', icon: StrokeIcons.book, sfSymbol: 'book'),
    AppTabItem(label: '全文', icon: StrokeIcons.search, sfSymbol: 'doc.text'),
  ];

  late final NovelLibraryViewModel _viewModel =
      Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel(), permanent: true);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final RxString _query = ''.obs;
  final RxBool _contentSearch = false.obs;
  final RxBool _contentScanned = false.obs;

  // 展开的书籍正文匹配概览；按关键词缓存，换词/重搜时清空。
  final Map<String, List<LibrarySearchBookMatch>> _bookMatches = {};
  final Map<String, String> _matchKeywords = {};
  final Set<String> _expandedBooks = {};
  final Set<String> _loadingBooks = {};
  final Map<String, String> _bookMatchErrors = {};

  // 书名模式：节点侧完整书库命中（补齐客户端懒加载未缓存的远程书）
  final RxList<NovelMetadata> _titleRemoteResults = <NovelMetadata>[].obs;
  String _titleRemoteKeyword = '';
  int _titleSearchGeneration = 0;
  Timer? _titleRemoteDebounce;

  @override
  void initState() {
    super.initState();
    // 搜索页每次进入都是新的搜索会话；清掉上次留下的格式/分类/标签筛选，
    // 避免用户返回后再次搜索时被旧筛选条件裁成空列表。
    _viewModel.clearSearchResultFilters();
    final request = widget.request;
    final keyword = request?.keyword.trim() ?? '';
    if (keyword.isNotEmpty) {
      _controller.text = keyword;
      _controller.selection = TextSelection.collapsed(offset: keyword.length);
      _query.value = keyword;
      _contentSearch.value = request!.contentSearch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit();
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _titleRemoteDebounce?.cancel();
    _titleSearchGeneration++;
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _query.value = value.trim();
    if (_contentSearch.value) {
      // 全文搜索需要显式提交，输入过程中只回到未搜索状态。
      _contentScanned.value = false;
      _resetExpansion();
    } else {
      _scheduleTitleRemoteSearch(_query.value);
    }
  }

  /// 书名模糊搜索：本机/已缓存远程书即时出结果，节点完整书库结果稍后补齐。
  void _scheduleTitleRemoteSearch(String keyword, {bool immediate = false}) {
    _titleRemoteDebounce?.cancel();
    _titleRemoteDebounce = null;
    final generation = ++_titleSearchGeneration;
    if (keyword != _titleRemoteKeyword) {
      _titleRemoteKeyword = keyword;
      _titleRemoteResults.clear();
    }
    if (keyword.isEmpty) return;
    if (immediate) {
      unawaited(_loadTitleRemoteResults(keyword, generation));
    } else {
      _titleRemoteDebounce = Timer(const Duration(milliseconds: 180), () {
        unawaited(_loadTitleRemoteResults(keyword, generation));
      });
    }
  }

  Future<void> _loadTitleRemoteResults(String keyword, int generation) async {
    final results = await _viewModel.searchRemoteNovelsByTitle(keyword);
    if (!mounted || generation != _titleSearchGeneration) return;
    if (_contentSearch.value || _query.value != keyword) return;
    _titleRemoteResults.assignAll(results);
  }

  void _resetExpansion() {
    _bookMatches.clear();
    _matchKeywords.clear();
    _expandedBooks.clear();
    _loadingBooks.clear();
    _bookMatchErrors.clear();
  }

  Future<void> _submit() async {
    final keyword = _query.value;
    if (keyword.isEmpty) return;
    _focusNode.unfocus();
    _viewModel.recordLibrarySearchHistory(keyword);
    if (!_contentSearch.value) {
      _scheduleTitleRemoteSearch(keyword, immediate: true);
      return;
    }
    _resetExpansion();
    _contentScanned.value = true;
    await _viewModel.searchInContent(keyword);
  }

  void _switchScope(bool content) {
    if (_contentSearch.value == content) return;
    _titleRemoteDebounce?.cancel();
    _titleRemoteDebounce = null;
    _titleSearchGeneration++;
    setState(() {
      _contentSearch.value = content;
      _contentScanned.value = false;
      _resetExpansion();
      if (content) {
        _titleRemoteKeyword = '';
        _titleRemoteResults.clear();
      }
    });
    // 点范围切换会让输入框失焦，切到全文后直接按现有关键词开搜，
    // 不再要求用户重新点回输入框再敲一次回车；切回书名则补齐节点侧结果。
    if (content && _query.value.isNotEmpty) {
      unawaited(_submit());
    } else if (!content && _query.value.isNotEmpty) {
      _scheduleTitleRemoteSearch(_query.value, immediate: true);
    } else if (_query.value.isEmpty) {
      _focusNode.requestFocus();
    }
  }

  Future<List<LibrarySearchBookMatch>> _fetchBookMatches(
    NovelMetadata metadata,
    String keyword,
  ) async {
    if (_viewModel.isRemoteNovel(metadata.id)) {
      final nodeId = _viewModel.getRemoteNodeId(metadata.id);
      if (nodeId == null) throw StateError('远程节点信息缺失');
      final raw = await getIt<NodeSettingsService>().searchInNodeNovel(
        nodeId: nodeId,
        filePath: metadata.filePath,
        keyword: keyword,
      );
      return raw.map(LibrarySearchBookMatch.fromNodePayload).toList();
    }
    final matches = await novel_seam.searchInNovel(
      filePath: metadata.filePath,
      keyword: keyword,
    );
    return matches
        .map(
          (m) => LibrarySearchBookMatch(
            chapterIndex: m.chapterIndex.toInt(),
            chapterTitle: m.chapterTitle,
            position: m.position.toInt(),
            snippet: m.snippet.trim(),
          ),
        )
        .toList();
  }

  Future<void> _loadBookMatches(NovelMetadata metadata) async {
    final keyword = _query.value;
    if (keyword.isEmpty || _matchKeywords[metadata.id] == keyword) return;
    if (_loadingBooks.contains(metadata.id)) return;
    setState(() {
      _loadingBooks.add(metadata.id);
      _bookMatchErrors.remove(metadata.id);
    });
    try {
      final matches = await _fetchBookMatches(metadata, keyword);
      if (!mounted || _query.value != keyword) return;
      setState(() {
        _bookMatches[metadata.id] = matches;
        _matchKeywords[metadata.id] = keyword;
      });
    } catch (e) {
      if (!mounted || _query.value != keyword) return;
      setState(() => _bookMatchErrors[metadata.id] = '$e');
    } finally {
      if (mounted && _query.value == keyword) {
        setState(() => _loadingBooks.remove(metadata.id));
      }
    }
  }

  void _toggleBookExpanded(NovelMetadata metadata) {
    final id = metadata.id;
    final willExpand = !_expandedBooks.contains(id);
    setState(() {
      if (willExpand) {
        _expandedBooks.add(id);
      } else {
        _expandedBooks.remove(id);
      }
    });
    if (willExpand) unawaited(_loadBookMatches(metadata));
  }

  void _toggleAllExpanded(List<NovelMetadata> results) {
    final allExpanded =
        results.isNotEmpty && results.every((m) => _expandedBooks.contains(m.id));
    setState(() {
      if (allExpanded) {
        _expandedBooks.clear();
      } else {
        _expandedBooks.addAll(results.map((m) => m.id));
      }
    });
    if (!allExpanded) {
      for (final metadata in results) {
        unawaited(_loadBookMatches(metadata));
      }
    }
  }

  Future<void> _openMatch(
    NovelMetadata metadata,
    LibrarySearchBookMatch match,
  ) async {
    _viewModel.recordLibrarySearchHistory(_query.value);
    await openLibraryNovel(
      context,
      _viewModel,
      metadata,
      useRootNavigator: true,
      initialChapterIndex: match.chapterIndex,
      searchKeyword: _query.value,
      searchPosition: match.position,
    );
  }

  void _useHistory(String keyword) {
    _controller.text = keyword;
    _controller.selection = TextSelection.collapsed(offset: keyword.length);
    _query.value = keyword;
    _submit();
  }

  Future<void> _openNovel(NovelMetadata metadata) async {
    _viewModel.recordLibrarySearchHistory(_query.value);
    await openLibraryNovel(
      context,
      _viewModel,
      metadata,
      useRootNavigator: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MobileContextualNav(
      items: _scopeTabs,
      selectedIndex: _contentSearch.value ? 1 : 0,
      onSelected: (int index) => _switchScope(index == 1),
      builder: (BuildContext context, bool usesContextualNav) {
        final semantic = AppSemantic.of(context);
        final metrics = AppTheme.metrics;
        return ScreenChrome(
          data: ScreenChromeData(
            leading: IconButton(
              tooltip: '返回',
              icon: DrawIcon(StrokeIcons.arrowBack),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            titleWidget: Padding(
              padding: EdgeInsets.only(right: metrics.kSpace16),
              child: _buildSearchField(semantic, metrics),
            ),
            actions: [
              const FeedbackBell(),
              SizedBox(width: metrics.kSpace8),
            ],
          ),
          child: SafeArea(
            top: false,
            child: ContentContainer(
              width: ContentWidth.regular,
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: metrics.kSpace16,
                    ),
                    child: Row(
                      children: [
                        if (!usesContextualNav)
                          AppPillTabBar(
                            dense: true,
                            selectedIndex: _contentSearch.value ? 1 : 0,
                            onSelected: (int index) =>
                                _switchScope(index == 1),
                            items: _scopeTabs,
                          ),
                        const Spacer(),
                        Obx(() {
                          final results = _results;
                          final count = results.length;
                          final searching = _viewModel.isSearching.value;
                          // 全文模式未搜索/搜索中不展示计数，避免把未开始搜索误显示成「找到 0 本」
                          if (_query.value.isEmpty ||
                              (_contentSearch.value &&
                                  (!_contentScanned.value || searching))) {
                            return const SizedBox.shrink();
                          }
                          final showExpand = _contentSearch.value &&
                              _contentScanned.value &&
                              !searching &&
                              results.isNotEmpty;
                          final allExpanded = showExpand &&
                              results.every(
                                (m) => _expandedBooks.contains(m.id),
                              );
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '找到 $count 本书籍',
                                style: AppTextStyles.caption(context),
                              ),
                              if (showExpand)
                                TextButton(
                                  key: const ValueKey(
                                    'library-search-expand-all',
                                  ),
                                  onPressed: () => _toggleAllExpanded(results),
                                  child: Text(
                                    allExpanded ? '全部收起' : '全部展开',
                                  ),
                                ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                  SizedBox(height: metrics.kSpace8),
                  Obx(() {
                    if (_query.value.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return LibrarySearchFilterBar(
                      viewModel: _viewModel,
                      results: _rawResults,
                    );
                  }),
                  Divider(
                    height: metrics.strokeHairline,
                    color: semantic.border,
                  ),
                  Expanded(child: _buildBody(semantic, metrics)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearchField(AppSemantic semantic, ThemeMetrics metrics) {
    return Obx(() {
      final privacyHidden = privacyModeEnabled();
      final folderName = _viewModel.currentFolderName;
      return AppTextField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: false,
        textInputAction: TextInputAction.search,
        onChanged: _onChanged,
        onSubmitted: (_) => _submit(),
        obscureText: privacyHidden,
        decoration: InputDecoration(
          hintText: folderName.isEmpty
              ? (_contentSearch.value ? '搜索正文，回车开始' : '搜索书名')
              : '搜索「$folderName」${_contentSearch.value ? '正文' : '书名'}',
          prefixIcon: Padding(
            padding: EdgeInsets.all(metrics.kSpace10),
            child: DrawIcon(StrokeIcons.search, size: metrics.kSpace18),
          ),
          suffixIcon: _query.value.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: '清空',
                  icon: DrawIcon(StrokeIcons.close, size: metrics.kSpace16),
                  onPressed: () {
                    _controller.clear();
                    _onChanged('');
                    _focusNode.requestFocus();
                  },
                ),
          filled: true,
          fillColor: semantic.surface,
          contentPadding: EdgeInsets.symmetric(
            horizontal: metrics.kSpace12,
            vertical: metrics.kSpace10,
          ),
          border: OutlineInputBorder(
            borderRadius: metrics.radiusField,
            borderSide: BorderSide(color: semantic.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: metrics.radiusField,
            borderSide: BorderSide(color: semantic.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: metrics.radiusField,
            borderSide: BorderSide(color: semantic.accent),
          ),
        ),
      );
    });
  }

  Widget _buildBody(AppSemantic semantic, ThemeMetrics metrics) {
    return Obx(() {
      final query = _query.value;
      if (query.isEmpty) {
        return _buildHistory(semantic, metrics);
      }
      if (_contentSearch.value && !_contentScanned.value) {
        return _buildContentHint(semantic, metrics);
      }
      final results = _results;
      if (_contentSearch.value && _viewModel.isSearching.value) {
        return _buildSearching(semantic, metrics);
      }
      if (results.isEmpty) {
        return Center(
          key: const ValueKey('library-search-empty'),
          child: Text('没有找到匹配的书籍', style: AppTextStyles.body(context)),
        );
      }
      return ListView.separated(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace8),
        itemCount: results.length,
        separatorBuilder: (_, _) => Divider(
          height: metrics.strokeHairline,
          indent: metrics.kSpace16,
          endIndent: metrics.kSpace16,
          color: semantic.border.withValues(alpha: 0.5),
        ),
        itemBuilder: (_, index) {
          final metadata = results[index];
          final contentMode = _contentSearch.value;
          final expanded =
              contentMode && _expandedBooks.contains(metadata.id);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LibrarySearchResultTile(
                metadata: metadata,
                onTap: () => _openNovel(metadata),
                expandable: contentMode,
                expanded: expanded,
                onToggleExpand: contentMode
                    ? () => _toggleBookExpanded(metadata)
                    : null,
              ),
              if (expanded)
                LibrarySearchExpandedPanel(
                  keyword: _query.value,
                  loading: _loadingBooks.contains(metadata.id),
                  matches: _bookMatches[metadata.id] ?? const [],
                  error: _bookMatchErrors[metadata.id],
                  onTapMatch: (match) => _openMatch(metadata, match),
                ),
            ],
          );
        },
      );
    });
  }

  Widget _buildHistory(AppSemantic semantic, ThemeMetrics metrics) {
    return Obx(() {
      final history = _viewModel.librarySearchHistory;
      return ListView(
        padding: EdgeInsets.all(metrics.kSpace16),
        children: [
          Row(
            children: [
              Text(
                '搜索历史',
                style: AppTextStyles.role(
                  context,
                  fontSize: metrics.fontSize16,
                  weight: FontWeight.w600,
                  color: semantic.textPrimary,
                ),
              ),
              const Spacer(),
              if (history.isNotEmpty)
                TextButton(
                  onPressed: _viewModel.clearLibrarySearchHistory,
                  child: const Text('清空'),
                ),
            ],
          ),
          SizedBox(height: metrics.kSpace12),
          if (history.isEmpty)
            Text('还没有搜索记录，试试输入书名或正文关键词', style: AppTextStyles.caption(context))
          else
            Wrap(
              spacing: metrics.kSpace8,
              runSpacing: metrics.kSpace8,
              children: [
                for (final keyword in history)
                  ActionChip(
                    label: PrivateText(keyword),
                    onPressed: () => _useHistory(keyword),
                  ),
              ],
            ),
        ],
      );
    });
  }

  Widget _buildContentHint(AppSemantic semantic, ThemeMetrics metrics) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(metrics.kSpace24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(
              StrokeIcons.search,
              size: metrics.kSpace32,
              color: semantic.textSecondary,
            ),
            SizedBox(height: metrics.kSpace12),
            Text('输入正文关键词后按回车开始搜索', style: AppTextStyles.body(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearching(AppSemantic semantic, ThemeMetrics metrics) {
    return Obx(() {
      final progress = _viewModel.searchProgress.value;
      return Center(
        child: Padding(
          padding: EdgeInsets.all(metrics.kSpace24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              SizedBox(height: metrics.kSpace16),
              Text(
                progress > 0
                    ? '正在搜索正文 ${(progress * 100).round()}%'
                    : '正在搜索正文…',
                style: AppTextStyles.body(context),
              ),
              SizedBox(height: metrics.kSpace12),
              TextButton(
                onPressed: _viewModel.cancelSearch,
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      );
    });
  }

  /// 关键词命中的未筛选结果，用于生成筛选候选项。
  List<NovelMetadata> get _rawResults {
    if (_contentSearch.value) {
      return _viewModel.contentSearchResults;
    }
    final query = _query.value;
    final merged = <String, NovelMetadata>{};
    for (final novel in _viewModel.searchNovelsByTitle(query)) {
      merged[novel.id] = novel;
    }
    for (final novel in _titleRemoteResults) {
      merged[novel.id] = novel;
    }
    final results = merged.values.toList();
    results.sort((a, b) {
      final ar = fuzzyTitleRank(a.title, query) ?? 99;
      final br = fuzzyTitleRank(b.title, query) ?? 99;
      if (ar != br) return ar.compareTo(br);
      final at = normalizeTitleForSearch(a.title);
      final bt = normalizeTitleForSearch(b.title);
      final byTitle = at.compareTo(bt);
      return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
    });
    return results;
  }

  /// 关键词结果叠加搜索结果页筛选条件后的展示列表。
  List<NovelMetadata> get _results =>
      _viewModel.applySearchResultFilters(_rawResults);
}

class LibrarySearchResultTile extends StatelessWidget {
  const LibrarySearchResultTile({
    super.key,
    required this.metadata,
    required this.onTap,
    this.expandable = false,
    this.expanded = false,
    this.onToggleExpand,
  });

  final NovelMetadata metadata;
  final VoidCallback onTap;
  final bool expandable;
  final bool expanded;
  final VoidCallback? onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return LibraryBookListTile(
      metadata: metadata,
      onTap: onTap,
      actions: [
        if (expandable) ...[
          SizedBox(width: metrics.kSpace4),
          IconButton(
            key: ValueKey('library-search-toggle-${metadata.id}'),
            tooltip: expanded ? '收起正文结果' : '展开正文结果',
            onPressed: onToggleExpand,
            icon: DrawIcon(
              expanded ? StrokeIcons.expandLess : StrokeIcons.expandMore,
              size: metrics.kSpace18,
              color: semantic.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

