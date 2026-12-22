import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/pages/collection/library/components/library_home_book_strip.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';
import 'package:slime_works/pages/collection/library/components/library_home_widgets_area.dart';
import 'package:slime_works/pages/collection/library/components/library_home_recommend_section.dart';
import 'package:slime_works/pages/collection/library/components/library_recent_reading_skeleton.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_recommendation_controller.dart';

export 'package:slime_works/pages/collection/library/components/library_home_common.dart'
    show LibraryHomeCover;

/// 书库根页签：首页 / 全部书籍。
///
/// 复用公共胶囊页签的跟手指示层；无 PageView 时点击按 [AppMotion.base] 平滑移动。
class LibraryRootTabs extends StatelessWidget {
  const LibraryRootTabs({super.key, required this.index, required this.onChanged});

  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('library-root-tabs-capsule'),
      padding: EdgeInsets.all(m.kSpace4),
      decoration: BoxDecoration(
        color: s.surfaceRaised.withValues(alpha: 0.42),
        borderRadius: m.radiusPill,
        border: Border.all(color: s.border.withValues(alpha: 0.1)),
      ),
      child: AppPillTabBar(
        framed: false,
        indicatorKey: const ValueKey('library-root-tab-indicator'),
        selectedIndex: index,
        onSelected: onChanged,
        items: const <AppTabItem>[
          AppTabItem(label: '首页', icon: StrokeIcons.home),
          AppTabItem(label: '全部书籍', icon: StrokeIcons.libraryBooks),
        ],
      ),
    );
  }
}

/// 书库首页：展示最近阅读、阅读时间最长与为你推荐的书籍。
class LibraryHomeView extends StatefulWidget {
  const LibraryHomeView({
    super.key,
    required this.viewModel,
    required this.onBrowseAll,
    required this.onRefresh,
  });

  final NovelLibraryViewModel viewModel;
  final VoidCallback onBrowseAll;
  final Future<void> Function() onRefresh;

  @override
  State<LibraryHomeView> createState() => _LibraryHomeViewState();
}

class _LibraryHomeViewState extends State<LibraryHomeView> {
  late NovelRecommendationController _recommendController;
  int _cachedLibraryRevision = -1;
  int _cachedStatsRevision = -1;
  int _totalBooks = 0;
  int _readCount = 0;
  int _totalSeconds = 0;
  Map<String, NovelMetadata> _booksById = const <String, NovelMetadata>{};
  List<NovelMetadata> _favorites = const <NovelMetadata>[];
  List<NovelMetadata> _recent = const <NovelMetadata>[];
  List<NovelMetadata> _topRead = const <NovelMetadata>[];

  void _refreshDerived(NovelLibraryViewModel viewModel, NovelReadingStatsService? stats) {
    final libraryRevision = viewModel.libraryHomeRevision.value;
    final statsRevision = stats?.revision.value ?? 0;
    if (libraryRevision == _cachedLibraryRevision && statsRevision == _cachedStatsRevision) {
      return;
    }
    if (libraryRevision != _cachedLibraryRevision) {
      final allBooks = <NovelMetadata>[...viewModel.novels, ...viewModel.remoteNovels];
      _totalBooks = allBooks.length;
      var readCount = 0;
      final byId = <String, NovelMetadata>{};
      for (final book in allBooks) {
        byId[book.id] = book;
        if (book.progress > 0) readCount++;
      }
      _booksById = byId;
      _readCount = readCount;
      _favorites = viewModel.favoriteNovels.take(8).toList(growable: false);
      _recent = viewModel.readingHistory.take(8).toList(growable: false);
      _cachedLibraryRevision = libraryRevision;
    }
    final plainSeconds = stats?.plainSeconds;
    if (plainSeconds == null || plainSeconds.isEmpty) {
      _topRead = const <NovelMetadata>[];
      _totalSeconds = 0;
    } else {
      final entries =
          plainSeconds.entries
              .where((entry) => entry.value > 0 && _booksById.containsKey(entry.key))
              .toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      _topRead = <NovelMetadata>[for (final entry in entries.take(8)) _booksById[entry.key]!];
      var totalSeconds = 0;
      for (final entry in plainSeconds.entries) {
        if (entry.value > 0 && _booksById.containsKey(entry.key)) {
          totalSeconds += entry.value;
        }
      }
      _totalSeconds = totalSeconds;
    }
    _cachedStatsRevision = statsRevision;
  }

  @override
  void initState() {
    super.initState();
    unawaited(bookCacheService.ensureLoaded());
    _recommendController = NovelRecommendationController(viewModel: widget.viewModel)..start();
  }

  @override
  void didUpdateWidget(covariant LibraryHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      _recommendController.dispose();
      _recommendController = NovelRecommendationController(viewModel: widget.viewModel)..start();
    }
  }

  @override
  void dispose() {
    _recommendController.dispose();
    super.dispose();
  }

  /// 打开对应区块的完整列表页。
  void _openCollection(BuildContext context, LibraryHomeCollectionKind kind) {
    CollectionLibraryHomeCollectionRoute(kind: kind.routeValue).push<void>(context);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;
    if (metrics.maxScrollExtent > 0 && metrics.pixels >= metrics.maxScrollExtent - 160) {
      unawaited(_recommendController.loadMore());
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final onBrowseAll = widget.onBrowseAll;
    final stats = GetIt.I.isRegistered<NovelReadingStatsService>()
        ? GetIt.I<NovelReadingStatsService>()
        : null;
    final cache = bookCacheService;
    return Obx(() {
      final recentLoading = viewModel.recentReadingLoading.value;
      _refreshDerived(viewModel, stats);
      final favorites = _favorites;
      final recent = _recent;
      final topRead = _topRead;
      final readCount = _readCount;
      final totalSeconds = _totalSeconds;
      final hasAnyBooks = _totalBooks > 0;
      final m = AppTheme.metrics;
      return NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: AppPullRefresh(
          onRefresh: () async {
            await widget.onRefresh();
            await refreshLibraryWidgets();
            if (mounted) await _recommendController.reload();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            // 与网格视图共用安全区口径：避开顶栏、悬浮底栏与底部安全区；
            // 四周留出与总览卡投影扩散匹配的空间，避免视口/顶栏裁掉阴影边缘。
            padding: mobileContentPadding(
              context,
              EdgeInsets.fromLTRB(
                m.pageHorizontalPadding,
                m.kSpace24,
                m.pageHorizontalPadding,
                m.kSpace32,
              ),
            ),
            children: [
              _HomeOverviewCard(
                totalBooks: _totalBooks,
                readBooks: readCount,
                totalDuration: formatReadingDuration(totalSeconds),
                cachedCount: cache.cachedBooks.length,
                cachedSize: formatFileSize(BigInt.from(cache.totalBytes)),
                onBrowseAll: onBrowseAll,
                onOpenCached: () => CollectionLibraryCachedRoute().push<void>(context),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeWidgetsArea(onOpenLibrary: onBrowseAll),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '我的收藏',
                subtitle: favorites.isEmpty ? null : '标记喜欢的书都在这里',
                icon: StrokeIcons.favorite,
                onMore: () => _openCollection(context, LibraryHomeCollectionKind.favorites),
                child: favorites.isEmpty
                    ? LibraryHomeEmptyHint(
                        icon: StrokeIcons.favoriteBorder,
                        text: '还没有收藏的书籍，给喜欢的书点上收藏吧',
                      )
                    : LibraryHomeBookStrip(
                        children: [
                          for (final novel in favorites)
                            LibraryHomeBookCard(
                              novel: novel,
                              onTap: () => openLibraryBookDetail(context, novel),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '最近阅读',
                subtitle: recent.isEmpty ? null : '继续上次停下的章节',
                icon: StrokeIcons.history,
                onMore: () => _openCollection(context, LibraryHomeCollectionKind.recent),
                child: recent.isEmpty && recentLoading
                    ? const LibraryRecentReadingSkeleton()
                    : recent.isEmpty
                    ? LibraryHomeEmptyHint(
                        icon: StrokeIcons.autoStories,
                        text: !hasAnyBooks ? '书库还是空的，先去导入几本书吧' : '还没有阅读记录，打开一本书开始阅读吧',
                        actionLabel: !hasAnyBooks ? '前往全部书籍' : null,
                        onAction: !hasAnyBooks ? onBrowseAll : null,
                      )
                    : LibraryHomeBookStrip(
                        children: [
                          for (var i = 0; i < recent.length; i++)
                            LibraryHomeBookCard(
                              novel: recent[i],
                              rank: null,
                              onTap: () => openLibraryBookDetail(context, recent[i]),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '阅读时间最长',
                subtitle: topRead.isEmpty ? null : '陪伴你最多的故事',
                icon: StrokeIcons.schedule,
                onMore: () => _openCollection(context, LibraryHomeCollectionKind.mostRead),
                child: topRead.isEmpty
                    ? LibraryHomeEmptyHint(
                        icon: StrokeIcons.timer,
                        text: !hasAnyBooks ? '导入书籍后这里会记录你的阅读时长' : '开始阅读后，这里会按累计阅读时长为你排名',
                      )
                    : LibraryHomeBookStrip(
                        children: [
                          for (var i = 0; i < topRead.length; i++)
                            LibraryHomeBookCard(
                              novel: topRead[i],
                              rank: i + 1,
                              readingSeconds: stats?.secondsOfUntracked(topRead[i].id) ?? 0,
                              onTap: () => openLibraryBookDetail(context, topRead[i]),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeRecommendSection(
                controller: _recommendController,
                hasAnyBooks: hasAnyBooks,
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _HomeOverviewCard extends StatelessWidget {
  const _HomeOverviewCard({
    required this.totalBooks,
    required this.readBooks,
    required this.totalDuration,
    required this.cachedCount,
    required this.cachedSize,
    required this.onBrowseAll,
    required this.onOpenCached,
  });

  final int totalBooks;
  final int readBooks;
  final String totalDuration;
  final int cachedCount;
  final String cachedSize;
  final VoidCallback onBrowseAll;
  final VoidCallback onOpenCached;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace20),
      decoration: BoxDecoration(
        borderRadius: m.radius24,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            s.accent,
            Color.lerp(s.accent, const Color(0xFF7C5CFF), 0.62)!,
            Color.lerp(s.accent, const Color(0xFF2A1B4D), 0.72)!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: s.accent.withValues(alpha: 0.28),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -scaleW(26),
            top: -scaleH(34),
            child: Container(
              width: scaleW(150),
              height: scaleW(150),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            right: scaleW(42),
            bottom: -scaleH(58),
            child: Container(
              width: scaleW(110),
              height: scaleW(110),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '我的书库',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize22,
                            weight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: m.kSpace4),
                        Text(
                          '每一次翻页，都在积累属于你的阅读时光',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize13,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: m.kSpace16),
              Wrap(
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('library-home-browse-all'),
                    onPressed: onBrowseAll,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.42)),
                      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
                    ),
                    icon: DrawIcon(StrokeIcons.libraryBooks, size: m.kSpace16, color: Colors.white),
                    label: const Text('全部书籍'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('library-home-cached-books'),
                    onPressed: onOpenCached,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.42)),
                      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
                    ),
                    icon: DrawIcon(StrokeIcons.storage, size: m.kSpace16, color: Colors.white),
                    label: const Text('已缓存书籍'),
                  ),
                ],
              ),
              SizedBox(height: m.kSpace16),
              Wrap(
                spacing: m.kSpace12,
                runSpacing: m.kSpace8,
                children: [
                  _OverviewStat(label: '藏书', value: '$totalBooks 本'),
                  _OverviewStat(label: '已开始阅读', value: '$readBooks 本'),
                  _OverviewStat(label: '累计阅读', value: totalDuration),
                  _OverviewStat(
                    label: '已缓存',
                    value: cachedCount > 0 ? '$cachedCount 本 · $cachedSize' : '0 本',
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OverviewStat extends StatelessWidget {
  const _OverviewStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: m.radius12,
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
          SizedBox(width: m.kSpace8),
          Text(
            value,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize14,
              weight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
