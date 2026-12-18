import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/page_container.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as novel_seam;
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_cover_decode_width.dart';
import 'package:slime_works/pages/collection/library/components/library_search_book_matches.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 书库独立搜索页。
///
/// 交互参照常见阅读类 App：顶部搜索框 + 范围切换，下方展示搜索历史或
/// **纯书籍文字列表**。旧版本把文字列表和封面网格同时塞在书库页里，
/// 信息重复且挤占首屏，这里只保留文字列表。
class LibrarySearchScreen extends StatefulWidget {
  const LibrarySearchScreen({super.key});

  @override
  State<LibrarySearchScreen> createState() => _LibrarySearchScreenState();
}

class _LibrarySearchScreenState extends State<LibrarySearchScreen> {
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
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
    }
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
    if (!_contentSearch.value) return;
    _resetExpansion();
    _contentScanned.value = true;
    await _viewModel.searchInContent(keyword);
  }

  void _switchScope(bool content) {
    if (_contentSearch.value == content) return;
    setState(() {
      _contentSearch.value = content;
      _contentScanned.value = false;
      _resetExpansion();
    });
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
                padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16),
                child: Row(
                  children: [
                    _ScopeChip(
                      label: '书名',
                      selected: !_contentSearch.value,
                      onTap: () => _switchScope(false),
                    ),
                    SizedBox(width: metrics.kSpace8),
                    _ScopeChip(
                      label: '全文',
                      selected: _contentSearch.value,
                      onTap: () => _switchScope(true),
                    ),
                    const Spacer(),
                    Obx(() {
                      final results = _results;
                      final count = results.length;
                      if (_query.value.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      final showExpand = _contentSearch.value &&
                          _contentScanned.value &&
                          !_viewModel.isSearching.value &&
                          results.isNotEmpty;
                      final allExpanded = showExpand &&
                          results.every((m) => _expandedBooks.contains(m.id));
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '找到 $count 本书籍',
                            style: AppTextStyles.caption(context),
                          ),
                          if (showExpand)
                            TextButton(
                              key: const ValueKey('library-search-expand-all'),
                              onPressed: () => _toggleAllExpanded(results),
                              child: Text(allExpanded ? '全部收起' : '全部展开'),
                            ),
                        ],
                      );
                    }),
                  ],
                ),
              ),
              SizedBox(height: metrics.kSpace8),
              Divider(height: 1, color: semantic.border),
              Expanded(child: _buildBody(semantic, metrics)),
            ],
          ),
        ),
      ),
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
          child: Text('没有找到匹配的书籍', style: AppTextStyles.body(context)),
        );
      }
      return ListView.separated(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace8),
        itemCount: results.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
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
                  onPressed: _viewModel.librarySearchHistory.clear,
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

  List<NovelMetadata> get _results {
    if (_contentSearch.value) {
      return _viewModel.contentSearchResults;
    }
    return _viewModel.searchNovelsByTitle(_query.value);
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        padding: EdgeInsets.symmetric(
          horizontal: metrics.kSpace12,
          vertical: metrics.kSpace4,
        ),
        decoration: BoxDecoration(
          color: selected ? semantic.accent : semantic.surface,
          borderRadius: metrics.radiusPill,
          border: Border.all(
            color: selected ? semantic.accent : semantic.border,
          ),
        ),
        child: Text(
          label,
          style: AppTextStyles.caption(context).copyWith(
            color: selected ? semantic.accentOn : semantic.textSecondary,
          ),
        ),
      ),
    );
  }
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
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: metrics.kSpace16,
          vertical: metrics.kSpace10,
        ),
        child: Row(
          children: [
            _SearchCover(metadata: metadata),
            SizedBox(width: metrics.kSpace12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PrivateText(
                    metadata.title,
                    maxLines: 2,
                    style: AppTextStyles.body(context),
                  ),
                  SizedBox(height: metrics.kSpace4),
                  PrivateText(
                    [
                      if ((metadata.author ?? '').trim().isNotEmpty)
                        metadata.author!.trim(),
                      metadata.format.name.toUpperCase(),
                      formatFileSize(metadata.fileSize),
                    ].join(' · '),
                    maxLines: 1,
                    style: AppTextStyles.caption(context),
                  ),
                  if (metadata.tags.isNotEmpty) ...[
                    SizedBox(height: metrics.kSpace4),
                    PrivateText(
                      metadata.tags.take(3).join(' · '),
                      maxLines: 1,
                      style: AppTextStyles.caption(
                        context,
                      ).copyWith(color: semantic.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            if (metadata.isFavorite)
              _SearchFavoriteStatus(accent: semantic.accent),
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
            SizedBox(width: metrics.kSpace12),
            DrawIcon(
              StrokeIcons.arrowForward,
              size: metrics.kSpace16,
              color: semantic.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchFavoriteStatus extends StatelessWidget {
  const _SearchFavoriteStatus({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt<MediaPrefsService>()
        : null;
    if (prefs == null) return _buildContent(context);
    return Obx(() {
      if (prefs.privacyMode.value) return const SizedBox.shrink();
      return _buildContent(context);
    });
  }

  Widget _buildContent(BuildContext context) {
    final metrics = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: metrics.kSpace8),
        DrawIcon(
          StrokeIcons.favorite,
          key: const ValueKey('library-search-favorite'),
          size: metrics.kSpace16,
          color: accent,
        ),
        SizedBox(width: metrics.kSpace4),
        Text(
          '已收藏',
          style: AppTextStyles.caption(context).copyWith(color: accent),
        ),
      ],
    );
  }
}

class _SearchCover extends StatelessWidget {
  const _SearchCover({required this.metadata});

  final NovelMetadata metadata;

  @override
  Widget build(BuildContext context) {
    final metrics = AppTheme.metrics;
    final radius = BorderRadius.circular(metrics.kSpace6);

    Widget fallback([bool privacy = false]) => NovelTextCover(
      title: privacy ? '' : metadata.title,
      fontSize: metrics.kSpace20,
      borderRadius: radius,
    );

    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt<MediaPrefsService>()
        : null;
    if (prefs == null) return _buildCoverImage(context, fallback);
    return Obx(() {
      // 隐私态不创建 ImageProvider，避免封面在列表里重新发起请求。
      if (prefs.privacyMode.value) return fallback(true);
      return _buildCoverImage(context, fallback);
    });
  }

  Widget _buildCoverImage(BuildContext context, Widget Function() fallback) {
    final width = scaleW(42);
    final height = scaleW(58);
    final cacheWidth = libraryCoverDecodeWidth(
      logicalWidth: width,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      previewWidth: null,
    );
    final radius = BorderRadius.circular(AppTheme.metrics.kSpace6);

    Widget? cover;
    final path = metadata.coverPath?.trim();
    if (path != null && path.isNotEmpty) {
      Widget errorBuilder() => fallback();
      if (path.startsWith('http://') || path.startsWith('https://')) {
        cover = Image.network(
          path,
          width: width,
          height: height,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          errorBuilder: (_, _, _) => errorBuilder(),
        );
      } else if (path.startsWith('data:image')) {
        final comma = path.indexOf(',');
        if (comma > 0) {
          try {
            final bytes = base64Decode(path.substring(comma + 1));
            cover = Image.memory(
              bytes,
              width: width,
              height: height,
              fit: BoxFit.cover,
              cacheWidth: cacheWidth,
              errorBuilder: (_, _, _) => errorBuilder(),
            );
          } catch (_) {
            cover = null;
          }
        }
      } else {
        cover = Image.file(
          File(path),
          width: width,
          height: height,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          errorBuilder: (_, _, _) => errorBuilder(),
        );
      }
    }

    return ClipRRect(
      key: const ValueKey('library-search-cover'),
      borderRadius: radius,
      child: SizedBox(width: width, height: height, child: cover ?? fallback()),
    );
  }
}
