import 'dart:async';

import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';

/// 已缓存书籍页面：独立路由页，内容由 [LibraryCachedBooksView] 提供。
class LibraryCachedBooksScreen extends StatelessWidget {
  const LibraryCachedBooksScreen({super.key});

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/collection/library');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ScreenChrome(
      data: ScreenChromeData(
        title: '已缓存书籍',
        mobileBodyHandlesInsets: true,
        leading: IconButton(
          key: const ValueKey('cached-books-back'),
          tooltip: '返回',
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => _goBack(context),
        ),
      ),
      child: const LibraryCachedBooksView(),
    );
  }
}

/// 已缓存书籍内容：展示每本大小与总大小，支持左滑单删和多选批量删除。
///
/// 同时用于独立路由页与书库根页签的「缓存」页签，不能自带 [ScreenChrome]。
class LibraryCachedBooksView extends StatefulWidget {
  const LibraryCachedBooksView({super.key});

  @override
  State<LibraryCachedBooksView> createState() => _LibraryCachedBooksViewState();
}

class _LibraryCachedBooksViewState extends State<LibraryCachedBooksView> {
  final Set<String> _selected = <String>{};
  bool _selecting = false;

  BookCacheService get _service => bookCacheService;

  @override
  void initState() {
    super.initState();
    unawaited(_service.ensureLoaded());
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      if (!_selecting) _selected.clear();
    });
  }

  void _toggleItem(String novelId) {
    setState(() {
      if (!_selected.remove(novelId)) {
        _selected.add(novelId);
      }
    });
  }

  void _toggleSelectAll(List<CachedBook> books) {
    setState(() {
      final allSelected =
          books.isNotEmpty &&
          books.every((book) => _selected.contains(book.novelId));
      if (allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(books.map((book) => book.novelId));
      }
    });
  }

  Future<void> _deleteSingle(String novelId) async {
    try {
      await _service.remove(novelId);
      if (!mounted) return;
      setState(() => _selected.remove(novelId));
      AppFeedback.success('已删除缓存');
    } catch (e) {
      if (!mounted) return;
      // 删除失败时刷新列表，让已被滑出的 Dismissible 重新挂回树中。
      setState(() {});
      AppFeedback.error('删除缓存失败：$e');
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _selected
        .where((id) => _service.cachedBooks.containsKey(id))
        .toList(growable: false);
    if (ids.isEmpty) return;
    try {
      await _service.removeMany(ids);
      if (!mounted) return;
      setState(() {
        _selected.clear();
        if (_service.cachedBooks.isEmpty) _selecting = false;
      });
      AppFeedback.success('已释放 ${ids.length} 本书籍缓存');
    } catch (e) {
      if (!mounted) return;
      AppFeedback.error('批量删除失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Builder(
      builder: (bodyContext) {
        return Padding(
          padding: EdgeInsets.only(top: mobileTopInset(bodyContext)),
          child: ColoredBox(
            color: s.canvas,
            child: Obx(() {
              final books = _service.cachedList;
              final validSelected = _selected
                  .where((id) => _service.cachedBooks.containsKey(id))
                  .toSet();
              if (books.isEmpty) {
                return _buildEmpty(context);
              }
              return Column(
                children: [
                  _buildSummary(context, books),
                  Expanded(child: _buildList(context, books)),
                  if (_selecting)
                    _buildSelectionBar(context, books, validSelected),
                ],
              );
            }),
          ),
        );
      },
    );
  }

  Widget _buildSummary(BuildContext context, List<CachedBook> books) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('cached-books-summary'),
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace12,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: s.border.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          DrawIcon(StrokeIcons.storage, size: m.kSpace18, color: s.accent),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已缓存 ${books.length} 本',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  '总大小 ${formatFileSize(BigInt.from(_service.totalBytes))}',
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('cached-books-select-toggle'),
            onPressed: _toggleSelecting,
            child: Text(_selecting ? '完成' : '多选'),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, List<CachedBook> books) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        0,
        m.kSpace8,
        0,
        m.kSpace8 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: books.length,
      separatorBuilder: (_, _) => Divider(
        height: m.strokeHairline,
        indent: m.kSpace16,
        endIndent: m.kSpace16,
        color: s.border.withValues(alpha: 0.5),
      ),
      itemBuilder: (context, index) {
        final book = books[index];
        final selected = _selected.contains(book.novelId);
        final tile = LibraryBookListTile(
          key: ValueKey('cached-book-tile-${book.novelId}'),
          metadata: book.novel,
          backgroundColor: selected
              ? s.accentContainer.withValues(alpha: 0.6)
              : s.canvas,
          border: selected
              ? Border.all(color: s.accent.withValues(alpha: 0.5))
              : null,
          borderRadius: BorderRadius.circular(m.kSpace12),
          onTap: () {
            if (_selecting) {
              _toggleItem(book.novelId);
            } else {
              openLibraryBookDetail(context, _service.localMetadataFor(book));
            }
          },
          showArrow: !_selecting,
          actions: [
            if (_selecting)
              Checkbox(
                key: ValueKey('cached-book-check-${book.novelId}'),
                value: selected,
                onChanged: (_) => _toggleItem(book.novelId),
              ),
          ],
        );
        if (_selecting) return tile;
        return Dismissible(
          key: ValueKey('cached-book-${book.novelId}'),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: EdgeInsets.only(right: m.kSpace24),
            color: s.danger.color,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(
                  StrokeIcons.deleteOutline,
                  color: s.accentOn,
                  size: m.kSpace20,
                ),
                SizedBox(width: m.kSpace6),
                Text(
                  '删除',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    weight: FontWeight.w600,
                    color: s.accentOn,
                  ),
                ),
              ],
            ),
          ),
          onDismissed: (_) => unawaited(_deleteSingle(book.novelId)),
          child: tile,
        );
      },
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(m.kSpace32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: m.iconSize64,
              height: m.iconSize64,
              decoration: BoxDecoration(
                color: s.accentContainer,
                borderRadius: m.radius16,
              ),
              child: DrawIcon(
                StrokeIcons.storage,
                size: m.iconSize32,
                color: s.accent,
              ),
            ),
            SizedBox(height: m.kSpace20),
            Text(
              '还没有缓存书籍',
              style: AppTextStyles.sectionTitle(context),
            ),
            SizedBox(height: m.kSpace8),
            Text(
              '在书籍详情页点击「下载」即可缓存到本地',
              textAlign: TextAlign.center,
              style: AppTextStyles.caption(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionBar(
    BuildContext context,
    List<CachedBook> books,
    Set<String> selected,
  ) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final allSelected =
        books.isNotEmpty && books.every((book) => selected.contains(book.novelId));
    return Container(
      key: const ValueKey('cached-books-selection-bar'),
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace10,
        m.kSpace16,
        m.kSpace10 + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: s.surface,
        border: Border(top: BorderSide(color: s.border)),
      ),
      child: Row(
        children: [
          TextButton(
            key: const ValueKey('cached-books-select-all'),
            onPressed: () => _toggleSelectAll(books),
            child: Text(allSelected ? '取消全选' : '全选'),
          ),
          SizedBox(width: m.kSpace4),
          Expanded(
            child: Text(
              '已选 ${selected.length} 本',
              style: AppTextStyles.caption(context),
            ),
          ),
          AnimatedButton(
            key: const ValueKey('cached-books-delete-selected'),
            onTap: selected.isEmpty ? null : _deleteSelected,
            icon: StrokeIcons.deleteOutline,
            iconSize: m.kSpace16,
            label: '删除选中 (${selected.length})',
          ),
        ],
      ),
    );
  }
}
