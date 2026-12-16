import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

/// 目录/书签共用的全高底部面板；只保留阅读跳转，不提供删除能力。
Future<void> showReaderCatalogPanel(
  BuildContext context, {
  required NovelAnnotationController annotationController,
  required String Function(int chapterIndex) chapterTitle,
  required Future<void> Function(NovelAnnotation annotation) onAnnotationJump,
  NovelReaderViewModel? localController,
  List<String> Function()? chapterTitles,
  int Function()? currentChapterIndex,
  int Function()? currentPage,
  int Function()? pageCount,
  ValueChanged<int>? onChapterTap,
  Color paperColor = AppReaderPaper.snow,
  VoidCallback? onClose,
  Future<List<ReaderSearchResult>> Function(String keyword)? onSearch,
  ValueChanged<ReaderSearchResult>? onSearchSelected,
}) {
  Widget panel;
  if (localController != null) {
    panel = ReaderCatalogPanel.local(
      controller: localController,
      annotationController: annotationController,
      chapterTitle: chapterTitle,
      onAnnotationJump: onAnnotationJump,
      currentPage: currentPage,
      pageCount: pageCount,
      paperColor: paperColor,
      onClose: onClose,
      onSearch: onSearch,
      onSearchSelected: onSearchSelected,
    );
  } else {
    panel = ReaderCatalogPanel(
      chapterTitles: chapterTitles!,
      currentChapterIndex: currentChapterIndex!,
      currentPage: currentPage,
      pageCount: pageCount,
      onChapterTap: onChapterTap!,
      annotationController: annotationController,
      chapterTitle: chapterTitle,
      onAnnotationJump: onAnnotationJump,
      paperColor: paperColor,
      onClose: onClose,
      onSearch: onSearch,
      onSearchSelected: onSearchSelected,
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierLabel: '关闭目录与书签',
    builder: (_) => ReaderPaperTheme(paperColor: paperColor, child: panel),
  );
}

/// 严格复用 RK 的搜索栏、双 Tab、目录行与分组书签卡布局。
class ReaderCatalogPanel extends StatefulWidget {
  final NovelReaderViewModel? localController;
  final List<String> Function()? chapterTitles;
  final int Function()? currentChapterIndex;
  final int Function()? currentPage;
  final int Function()? pageCount;
  final ValueChanged<int>? onChapterTap;
  final NovelAnnotationController annotationController;
  final String Function(int chapterIndex) chapterTitle;
  final Future<void> Function(NovelAnnotation annotation) onAnnotationJump;
  final Color paperColor;
  final VoidCallback? onClose;
  final Future<List<ReaderSearchResult>> Function(String keyword)? onSearch;
  final ValueChanged<ReaderSearchResult>? onSearchSelected;

  const ReaderCatalogPanel({
    super.key,
    required this.chapterTitles,
    required this.currentChapterIndex,
    this.currentPage,
    this.pageCount,
    required this.onChapterTap,
    required this.annotationController,
    required this.chapterTitle,
    required this.onAnnotationJump,
    this.paperColor = AppReaderPaper.snow,
    this.onClose,
    this.onSearch,
    this.onSearchSelected,
  }) : localController = null;

  const ReaderCatalogPanel.local({
    super.key,
    required NovelReaderViewModel controller,
    required this.annotationController,
    required this.chapterTitle,
    required this.onAnnotationJump,
    this.currentPage,
    this.pageCount,
    this.paperColor = AppReaderPaper.snow,
    this.onClose,
    this.onSearch,
    this.onSearchSelected,
  }) : localController = controller,
       chapterTitles = null,
       currentChapterIndex = null,
       onChapterTap = null;

  @override
  State<ReaderCatalogPanel> createState() => _ReaderCatalogPanelState();
}

class _ReaderCatalogPanelState extends State<ReaderCatalogPanel>
    with SingleTickerProviderStateMixin {
  // RK 局部尺寸集中定义，避免阅读器其他区域跟随其排版比例。
  static const _cardPurple = Color(0xFFBBA8F6);
  static const _searchRadius = 22.0;

  AppSemantic get _semantic => AppSemantic.of(context);
  Color get _accent => _semantic.accent;
  Color get _textPrimary => _semantic.textPrimary;
  Color get _textSecondary => _semantic.textSecondary;

  late final TabController _tabs;
  final TextEditingController _search = TextEditingController();
  final ScrollController _catalogScroll = ScrollController();
  final Map<int, GlobalKey> _chapterKeys = <int, GlobalKey>{};
  Timer? _debounce;
  String _keyword = '';
  bool _atBottom = false;
  bool _searchLoading = false;
  String? _searchError;
  List<ReaderSearchResult> _searchResults = const [];
  int _searchRequest = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)
      ..addListener(() {
        if (_tabs.index == 1) {
          _debounce?.cancel();
          _searchRequest++;
          _searchLoading = false;
        }
      });
    _catalogScroll.addListener(_onCatalogScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.dispose();
    _search.dispose();
    _catalogScroll
      ..removeListener(_onCatalogScroll)
      ..dispose();
    super.dispose();
  }

  void _onCatalogScroll() {
    if (!_catalogScroll.hasClients) return;
    final atBottom =
        _catalogScroll.position.pixels >=
        _catalogScroll.position.maxScrollExtent - 50;
    if (atBottom != _atBottom) setState(() => _atBottom = atBottom);
  }

  void _onSearchChanged(String value) {
    setState(() {}); // 仅刷新清空按钮，列表仍等待防抖结束。
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty || _tabs.index == 1 || widget.onSearch == null) {
      _searchRequest++;
      setState(() {
        _keyword = query.toLowerCase();
        _searchResults = const [];
        _searchError = null;
        _searchLoading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 500), () async {
      final request = ++_searchRequest;
      setState(() {
        _keyword = query.toLowerCase();
        _searchLoading = true;
        _searchError = null;
      });
      try {
        final results = await widget.onSearch!(query);
        if (!mounted || request != _searchRequest) return;
        setState(() {
          _searchResults = results;
          _searchLoading = false;
        });
      } catch (error) {
        if (!mounted || request != _searchRequest) return;
        setState(() {
          _searchError = error.toString();
          _searchLoading = false;
        });
      }
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() => _keyword = '');
  }

  void _scrollToEdge() {
    if (!_catalogScroll.hasClients) return;
    final target = _atBottom ? 0.0 : _catalogScroll.position.maxScrollExtent;
    _catalogScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  void _scrollToCurrent() {
    if (!mounted || !_catalogScroll.hasClients) return;
    final index =
        (widget.localController?.currentChapterIndex.value ??
        widget.currentChapterIndex?.call() ??
        -1);
    if (index < 0 || _keyword.isNotEmpty) return;
    _revealCurrentChapter(index, 0);
  }

  void _revealCurrentChapter(int index, int attempt) {
    if (!mounted || !_catalogScroll.hasClients || _keyword.isNotEmpty) return;
    _catalogScroll.jumpTo(
      (index * 76.0).clamp(0.0, _catalogScroll.position.maxScrollExtent),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_catalogScroll.hasClients || _keyword.isNotEmpty) return;
      final render = _chapterKeys[index]?.currentContext?.findRenderObject();
      if (render == null) {
        if (attempt < 3) _revealCurrentChapter(index, attempt + 1);
        return;
      }
      final viewport = RenderAbstractViewport.of(render);
      final offset = viewport
          .getOffsetToReveal(render, 0.2)
          .offset
          .clamp(0.0, _catalogScroll.position.maxScrollExtent);
      _catalogScroll.animateTo(
        offset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  List<String> _titles() =>
      widget.localController?.chapters
          .map((chapter) => chapter.title)
          .toList() ??
      widget.chapterTitles!();

  int _currentIndex() =>
      widget.localController?.currentChapterIndex.value ??
      widget.currentChapterIndex!();

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _selectChapter(int index) {
    if (widget.localController != null) {
      if (index != _currentIndex()) widget.localController!.goToChapter(index);
    } else {
      if (index != _currentIndex()) widget.onChapterTap!(index);
    }
    _close();
  }

  Future<void> _openBookmark(NovelAnnotation annotation) async {
    _close();
    await widget.onAnnotationJump(annotation);
  }

  @override
  Widget build(BuildContext context) {
    final semantic = _semantic;
    return ClipRRect(
      borderRadius: BorderRadius.zero,
      child: ColoredBox(
        color: widget.paperColor,
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              children: [
                _buildSearch(semantic),
                const SizedBox(height: 10),
                _buildTabs(),
                const SizedBox(height: 4),
                Expanded(
                  child: ColoredBox(
                    color: widget.paperColor,
                    child: TabBarView(
                      controller: _tabs,
                      children: [
                        _buildCatalog(semantic),
                        _buildBookmarks(semantic),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearch(AppSemantic s) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        height: 44,
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: BorderRadius.circular(_searchRadius),
        ),
        child: Row(
          children: [
            DrawIcon(StrokeIcons.search, size: 18, color: s.textTertiary),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: _onSearchChanged,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: '搜索正文、目录或书签',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            if (_search.text.isNotEmpty)
              IconButton(
                tooltip: '清空搜索',
                onPressed: _clearSearch,
                icon: const Icon(Icons.close, size: 18),
              )
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  Widget _buildTabs() {
    return TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.center,
      labelColor: _textPrimary,
      unselectedLabelColor: _textSecondary,
      labelStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(fontSize: 16),
      indicator: _RoundedAccentIndicator(_accent),
      indicatorSize: TabBarIndicatorSize.label,
      padding: EdgeInsets.zero,
      dividerColor: Colors.transparent,
      overlayColor: WidgetStateProperty.all(Colors.transparent),
      tabs: const [
        Tab(height: 32, child: Text('目录', style: TextStyle(fontSize: 16))),
        Tab(height: 32, child: Text('书签', style: TextStyle(fontSize: 16))),
      ],
    );
  }

  Widget _buildCatalog(AppSemantic s) {
    if (_keyword.isNotEmpty && widget.onSearch != null) {
      return _buildBodySearchResults(s);
    }
    final titles = _titles();
    final indices = List.generate(
      titles.length,
      (index) => index,
    ).where((index) => titles[index].toLowerCase().contains(_keyword)).toList();
    return Column(
      children: [
        if (widget.currentPage != null && widget.pageCount != null)
          Padding(
            key: const ValueKey<String>('reader-catalog-position'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              '正在阅读 · ${widget.currentPage!()}/${widget.pageCount!()} 页',
              style: TextStyle(fontSize: 12, color: _textSecondary),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 16, top: 12),
            child: InkWell(
              onTap: _scrollToEdge,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _atBottom ? '去顶部' : '去底部',
                    style: TextStyle(fontSize: 12, color: _textSecondary),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _atBottom ? Icons.arrow_upward : Icons.arrow_downward,
                    size: 16,
                    color: _textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: indices.isEmpty
              ? Center(
                  child: Text(
                    _keyword.isEmpty ? '暂无章节' : '无匹配目录',
                    style: TextStyle(fontSize: 16, color: _textSecondary),
                  ),
                )
              : ListView.builder(
                  controller: _catalogScroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: indices.length,
                  itemBuilder: (context, position) {
                    final index = indices[position];
                    final current = index == _currentIndex();
                    return KeyedSubtree(
                      key: ValueKey<String>('reader-catalog-chapter-$index'),
                      child: InkWell(
                        key: _chapterKeys.putIfAbsent(index, GlobalKey.new),
                        onTap: () => _selectChapter(index),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 20, bottom: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _plainTitle(titles[index]),
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: current
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: current ? _accent : s.textPrimary,
                                  ),
                                ),
                              ),
                              if (index < _currentIndex())
                                Container(
                                  key: ValueKey<String>(
                                    'reader-catalog-read-$index',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _accent.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '已读',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: _accent,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildBodySearchResults(AppSemantic s) {
    if (_searchLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchError != null) {
      return Center(child: Text('搜索失败：$_searchError'));
    }
    if (_searchResults.isEmpty) {
      return Center(
        child: Text(
          '无匹配正文',
          style: TextStyle(fontSize: 14, color: _textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _searchResults.length,
      itemBuilder: (context, index) {
        final result = _searchResults[index];
        return Card(
          key: ValueKey<String>('reader-catalog-result-$index'),
          color: s.surface,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: ListTile(
            title: Text(
              result.chapterTitle.replaceAll(RegExp(r'<[^>]+>'), ''),
              style: TextStyle(fontSize: 13, color: _accent),
            ),
            subtitle: Text(
              result.snippet,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              _close();
              widget.onSearchSelected?.call(result);
            },
          ),
        );
      },
    );
  }

  Widget _buildBookmarks(AppSemantic s) {
    return Obx(() {
      final bookmarks = widget.annotationController.annotations
          .where(
            (annotation) => annotation.kind == NovelAnnotationKind.bookmark,
          )
          .where(
            (annotation) => annotation.quote.toLowerCase().contains(_keyword),
          )
          .toList();
      if (bookmarks.isEmpty) {
        return Center(
          child: Text(
            _keyword.isEmpty ? '暂无书签' : '无匹配书签',
            style: TextStyle(fontSize: 14, color: _textSecondary),
          ),
        );
      }
      final groups = <int, List<NovelAnnotation>>{};
      for (final bookmark in bookmarks) {
        groups.putIfAbsent(bookmark.chapterIndex, () => []).add(bookmark);
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final entry in groups.entries) ...[
            Text(
              widget.chapterTitle(entry.key),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            for (final bookmark in entry.value)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: s.surface,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    key: ValueKey<String>(
                      'reader-catalog-bookmark-${bookmark.id}',
                    ),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => unawaited(_openBookmark(bookmark)),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2, right: 8),
                            child: Icon(
                              Icons.bookmark,
                              size: 20,
                              color: _cardPurple,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              bookmark.quote,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.5,
                                color: _textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 14),
          ],
        ],
      );
    });
  }

  String _plainTitle(String title) =>
      title.replaceAll(RegExp(r'<[^>]+>'), '').trim();
}

/// RK 的 24×3 圆角指示器，颜色跟随当前纸张强调色。
class _RoundedAccentIndicator extends Decoration {
  const _RoundedAccentIndicator(this.color);

  final Color color;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _RoundedAccentPainter(color);
}

class _RoundedAccentPainter extends BoxPainter {
  _RoundedAccentPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          offset.dx + (size.width - 24) / 2,
          offset.dy + size.height - 3,
          24,
          3,
        ),
        const Radius.circular(1.5),
      ),
      Paint()..color = color,
    );
  }
}
