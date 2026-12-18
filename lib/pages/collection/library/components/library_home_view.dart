import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/pages/collection/library/components/library_home_book_strip.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';
import 'package:slime_works/pages/collection/library/components/library_home_recommend_section.dart';
import 'package:slime_works/pages/collection/library/components/library_recent_reading_skeleton.dart';
import 'package:slime_works/pages/collection/library/components/library_root_tab_switcher.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_recommendation_controller.dart';

export 'package:slime_works/pages/collection/library/components/library_home_common.dart'
    show LibraryHomeCover;

/// 书库根页签：首页 / 全部书籍。
///
/// 选中态是一枚独立滑块，切换时用 [AnimatedPositioned] 在页签之间平滑移动，
/// 文字/图标同步做颜色与字重过渡保持原有视觉。
class LibraryRootTabs extends StatelessWidget {
  const LibraryRootTabs({
    super.key,
    required this.index,
    required this.onChanged,
  });

  final int index;
  final ValueChanged<int> onChanged;

  /// 页签整体高度（含外层留白），供滚动内容一次性预留顶部避让。
  static double preferredHeight(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final style = AppTextStyles.role(
      context,
      fontSize: m.fontSize14,
      weight: FontWeight.w600,
      color: s.textPrimary,
    );
    final painter = TextPainter(
      text: TextSpan(text: '首页', style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
    )..layout();
    final rowHeight = painter.height > m.kSpace16 ? painter.height : m.kSpace16;
    // 容器上下各 1px 描边也参与布局尺寸，需一并计入。
    return m.kSpace12 +
        m.kSpace4 +
        m.kSpace4 * 2 +
        m.kSpace8 * 2 +
        rowHeight +
        2.0;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final textStyle = AppTextStyles.role(
      context,
      fontSize: m.fontSize14,
      weight: FontWeight.w600,
      color: s.textPrimary,
    );
    final widths = <double>[
      _segmentWidth(context, '首页', textStyle, m),
      _segmentWidth(context, '全部书籍', textStyle, m),
    ];
    final indicatorLeft = index <= 0 ? 0.0 : widths.first;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace12,
        m.kSpace16,
        m.kSpace4,
      ),
      child: Container(
        key: const ValueKey('library-root-tabs-capsule'),
        padding: EdgeInsets.all(m.kSpace4),
        decoration: BoxDecoration(
          color: s.surfaceRaised.withValues(alpha: 0.72),
          borderRadius: m.radiusPill,
          border: Border.all(color: s.border.withValues(alpha: 0.6)),
        ),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: AppMotion.base,
              curve: AppMotion.decelerate,
              left: indicatorLeft,
              top: 0,
              bottom: 0,
              width: widths[index.clamp(0, 1)],
              child: DecoratedBox(
                key: const ValueKey('library-root-tab-indicator'),
                decoration: BoxDecoration(
                  color: s.accentSolid,
                  borderRadius: m.radiusPill,
                  boxShadow: [
                    BoxShadow(
                      color: s.accent.withValues(alpha: 0.26),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LibraryTabButton(
                  label: '首页',
                  icon: StrokeIcons.home,
                  selected: index == 0,
                  width: widths[0],
                  onTap: () => onChanged(0),
                ),
                _LibraryTabButton(
                  label: '全部书籍',
                  icon: StrokeIcons.libraryBooks,
                  selected: index == 1,
                  width: widths[1],
                  onTap: () => onChanged(1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  double _segmentWidth(
    BuildContext context,
    String label,
    TextStyle style,
    ThemeMetrics m,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling,
    )..layout();
    return painter.width +
        m.kSpace16 * 2 +
        m.kSpace16 +
        m.kSpace6;
  }
}

class _LibraryTabButton extends StatelessWidget {
  const _LibraryTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.width,
    required this.onTap,
  });

  final String label;
  final StrokeIcon icon;
  final bool selected;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: m.radiusPill,
          onTap: selected ? null : onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(
                  icon,
                  size: m.kSpace16,
                  color: selected ? s.accentOn : s.textSecondary,
                ),
                SizedBox(width: m.kSpace6),
                AnimatedDefaultTextStyle(
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? s.accentOn : s.textSecondary,
                  ),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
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

  @override
  void initState() {
    super.initState();
    unawaited(bookCacheService.ensureLoaded());
    _recommendController = NovelRecommendationController(
      viewModel: widget.viewModel,
    )..start();
  }

  @override
  void didUpdateWidget(covariant LibraryHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      _recommendController.dispose();
      _recommendController = NovelRecommendationController(
        viewModel: widget.viewModel,
      )..start();
    }
  }

  @override
  void dispose() {
    _recommendController.dispose();
    super.dispose();
  }

  /// 打开对应区块的完整列表页。
  void _openCollection(BuildContext context, LibraryHomeCollectionKind kind) {
    CollectionLibraryHomeCollectionRoute(
      kind: kind.routeValue,
    ).push<void>(context);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;
    if (metrics.maxScrollExtent > 0 &&
        metrics.pixels >= metrics.maxScrollExtent - 160) {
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
      final allBooks = <NovelMetadata>[
        ...viewModel.novels,
        ...viewModel.remoteNovels,
      ];
      final favorites = viewModel.favoriteNovels
          .take(8)
          .toList(growable: false);
      final recent = viewModel.readingHistory.take(8).toList(growable: false);
      final recentLoading = viewModel.recentReadingLoading.value;
      int secondsFor(String id) => stats?.secondsOf(id) ?? 0;
      final mostRead = libraryMostReadBooks(allBooks, secondsFor);
      final topRead = mostRead.take(8).toList(growable: false);
      final readCount = allBooks
          .where((book) => book.progress > 0)
          .length;
      var totalSeconds = 0;
      for (final book in allBooks) {
        totalSeconds += secondsFor(book.id);
      }
      final m = AppTheme.metrics;
      return NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: AppPullRefresh(
          onRefresh: () async {
            await widget.onRefresh();
            if (mounted) await _recommendController.reload();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            // 与网格视图共用安全区口径：避开顶栏、悬浮底栏与底部安全区。
            padding: mobileContentPadding(
              context,
              EdgeInsets.fromLTRB(
                m.kSpace16,
                m.kSpace8 + LibraryContentTopInset.of(context),
                m.kSpace16,
                m.kSpace32,
              ),
            ),
            children: [
              _HomeOverviewCard(
                totalBooks: allBooks.length,
                readBooks: readCount,
                totalDuration: formatReadingDuration(totalSeconds),
                cachedCount: cache.cachedBooks.length,
                cachedSize: formatFileSize(BigInt.from(cache.totalBytes)),
                onBrowseAll: onBrowseAll,
                onOpenCached: () =>
                    CollectionLibraryCachedRoute().push<void>(context),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '我的收藏',
                subtitle: favorites.isEmpty ? null : '标记喜欢的书都在这里',
                icon: StrokeIcons.favorite,
                onMore: () => _openCollection(
                  context,
                  LibraryHomeCollectionKind.favorites,
                ),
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
                              onTap: () => openLibraryBookDetail(
                                context,
                                novel,
                              ),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '最近阅读',
                subtitle: recent.isEmpty ? null : '继续上次停下的章节',
                icon: StrokeIcons.history,
                onMore: () => _openCollection(
                  context,
                  LibraryHomeCollectionKind.recent,
                ),
                child: recent.isEmpty && recentLoading
                    ? const LibraryRecentReadingSkeleton()
                    : recent.isEmpty
                    ? LibraryHomeEmptyHint(
                        icon: StrokeIcons.autoStories,
                        text: allBooks.isEmpty
                            ? '书库还是空的，先去导入几本书吧'
                            : '还没有阅读记录，打开一本书开始阅读吧',
                        actionLabel: allBooks.isEmpty ? '前往全部书籍' : null,
                        onAction: allBooks.isEmpty ? onBrowseAll : null,
                      )
                    : LibraryHomeBookStrip(
                        children: [
                          for (var i = 0; i < recent.length; i++)
                            LibraryHomeBookCard(
                              novel: recent[i],
                              rank: null,
                              onTap: () => openLibraryBookDetail(
                                context,
                                recent[i],
                              ),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeSection(
                title: '阅读时间最长',
                subtitle: topRead.isEmpty ? null : '陪伴你最多的故事',
                icon: StrokeIcons.schedule,
                onMore: () => _openCollection(
                  context,
                  LibraryHomeCollectionKind.mostRead,
                ),
                child: topRead.isEmpty
                    ? LibraryHomeEmptyHint(
                        icon: StrokeIcons.timer,
                        text: allBooks.isEmpty
                            ? '导入书籍后这里会记录你的阅读时长'
                            : '开始阅读后，这里会按累计阅读时长为你排名',
                      )
                    : LibraryHomeBookStrip(
                        children: [
                          for (var i = 0; i < topRead.length; i++)
                            LibraryHomeBookCard(
                              novel: topRead[i],
                              rank: i + 1,
                              readingSeconds: secondsFor(topRead[i].id),
                              onTap: () => openLibraryBookDetail(
                                context,
                                topRead[i],
                              ),
                            ),
                        ],
                      ),
              ),
              SizedBox(height: m.kSpace24),
              LibraryHomeRecommendSection(
                controller: _recommendController,
                hasAnyBooks: allBooks.isNotEmpty,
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
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.42),
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace8,
                      ),
                    ),
                    icon: DrawIcon(
                      StrokeIcons.libraryBooks,
                      size: m.kSpace16,
                      color: Colors.white,
                    ),
                    label: const Text('全部书籍'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('library-home-cached-books'),
                    onPressed: onOpenCached,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.42),
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace8,
                      ),
                    ),
                    icon: DrawIcon(
                      StrokeIcons.storage,
                      size: m.kSpace16,
                      color: Colors.white,
                    ),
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
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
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
