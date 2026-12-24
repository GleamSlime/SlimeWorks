import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 书库首页区块的完整列表页：分页加载收藏、阅读时间最长或最近阅读。
class LibraryHomeCollectionScreen extends StatefulWidget {
  const LibraryHomeCollectionScreen({super.key, required this.kind});

  final LibraryHomeCollectionKind kind;

  @override
  State<LibraryHomeCollectionScreen> createState() =>
      _LibraryHomeCollectionScreenState();
}

class _LibraryHomeCollectionScreenState
    extends State<LibraryHomeCollectionScreen> {
  /// 每页加载数量，配合上拉加载更多。
  static const int _pageSize = 50;

  int _visibleCount = _pageSize;

  late final NovelLibraryViewModel _viewModel =
      Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel(), permanent: true);

  NovelReadingStatsService? get _statsService =>
      GetIt.I.isRegistered<NovelReadingStatsService>()
      ? GetIt.I<NovelReadingStatsService>()
      : null;

  @override
  void didUpdateWidget(covariant LibraryHomeCollectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _visibleCount = _pageSize;
    }
  }

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/collection/library');
    }
  }

  /// 按当前类型解析完整书籍列表与排序规则。
  List<NovelMetadata> _resolveBooks() {
    switch (widget.kind) {
      case LibraryHomeCollectionKind.favorites:
        return _viewModel.favoriteNovels;
      case LibraryHomeCollectionKind.mostRead:
        final allBooks = <NovelMetadata>[
          ..._viewModel.novels,
          ..._viewModel.remoteNovels,
        ];
        final stats = _statsService;
        int secondsFor(String id) => stats?.secondsOf(id) ?? 0;
        return libraryMostReadBooks(allBooks, secondsFor);
      case LibraryHomeCollectionKind.recent:
        return _viewModel.allReadingHistory;
    }
  }

  StrokeIcon _iconForKind() {
    switch (widget.kind) {
      case LibraryHomeCollectionKind.favorites:
        return StrokeIcons.favorite;
      case LibraryHomeCollectionKind.mostRead:
        return StrokeIcons.schedule;
      case LibraryHomeCollectionKind.recent:
        return StrokeIcons.history;
    }
  }

  void _loadMore(int total) {
    if (!mounted) return;
    setState(() {
      _visibleCount = (_visibleCount + _pageSize).clamp(0, total);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ScreenChrome(
      data: ScreenChromeData(
        title: widget.kind.title,
        mobileBodyHandlesInsets: true,
        leading: IconButton(
          key: const ValueKey('home-collection-back'),
          tooltip: '返回',
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => _goBack(context),
        ),
      ),
      child: Builder(
        builder: (bodyContext) {
          return Padding(
            padding: EdgeInsets.only(top: mobileTopInset(bodyContext)),
            child: ColoredBox(
              color: s.canvas,
              child: Obx(() {
                final books = _resolveBooks();
                if (books.isEmpty) return _buildEmpty(context);
                final items = books.length <= _visibleCount
                    ? books
                    : books.sublist(0, _visibleCount);
                return Column(
                  children: [
                    _buildSummary(context, books.length),
                    Expanded(
                      child: AppLoadMore(
                        enabled: items.length < books.length,
                        onLoadMore: () async => _loadMore(books.length),
                        child: _buildList(context, items, books.length),
                      ),
                    ),
                  ],
                );
              }),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSummary(BuildContext context, int total) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('home-collection-summary'),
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
          DrawIcon(_iconForKind(), size: m.kSpace18, color: s.accent),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '共 $total 本',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  widget.kind.subtitle,
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    List<NovelMetadata> items,
    int total,
  ) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final stats = _statsService;
    return ListView.separated(
      key: const ValueKey('home-collection-list'),
      padding: EdgeInsets.fromLTRB(
        0,
        m.kSpace8,
        0,
        m.kSpace8 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: items.length + 1,
      separatorBuilder: (_, _) => Divider(
        height: m.strokeHairline,
        indent: m.kSpace16,
        endIndent: m.kSpace16,
        color: s.border.withValues(alpha: 0.5),
      ),
      itemBuilder: (context, index) {
        if (index >= items.length) {
          return _buildFooter(context, items.length < total);
        }
        final book = items[index];
        final seconds = widget.kind == LibraryHomeCollectionKind.mostRead
            ? stats?.secondsOf(book.id) ?? 0
            : null;
        return LibraryBookListTile(
          key: ValueKey('home-collection-item-${book.id}'),
          metadata: book,
          infoSuffix: seconds == null
              ? null
              : '累计阅读 ${formatReadingDuration(seconds)}',
          onTap: () => openLibraryBookDetail(context, book),
          backgroundColor: s.canvas,
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace16,
            vertical: m.kSpace10,
          ),
        );
      },
    );
  }

  Widget _buildFooter(BuildContext context, bool hasMore) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      key: ValueKey(
        hasMore
            ? 'home-collection-load-more-hint'
            : 'home-collection-no-more',
      ),
      padding: EdgeInsets.symmetric(vertical: m.kSpace16),
      child: Center(
        child: Text(
          hasMore ? '上拉加载更多' : '没有更多了',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textTertiary,
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final text = switch (widget.kind) {
      LibraryHomeCollectionKind.favorites => '还没有收藏的书籍',
      LibraryHomeCollectionKind.mostRead => '还没有阅读时长记录',
      LibraryHomeCollectionKind.recent => '还没有阅读记录',
    };
    final hint = switch (widget.kind) {
      LibraryHomeCollectionKind.favorites => '在书籍上点击收藏后，会出现在这里',
      LibraryHomeCollectionKind.mostRead => '开始阅读后，这里会按累计阅读时长为你排名',
      LibraryHomeCollectionKind.recent => '打开一本书开始阅读吧',
    };
    return Center(
      key: const ValueKey('home-collection-empty'),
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
                _iconForKind(),
                size: m.iconSize32,
                color: s.accent,
              ),
            ),
            SizedBox(height: m.kSpace20),
            Text(text, style: AppTextStyles.sectionTitle(context)),
            SizedBox(height: m.kSpace8),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: AppTextStyles.caption(context),
            ),
          ],
        ),
      ),
    );
  }
}
