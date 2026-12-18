library;

/// 漫画首页、搜索、收藏与历史的首屏骨架。
///
/// 卡片部分复用 [MangaComicCardLayout]，列数、封面比例与间距复用
/// `mangaGrid*` 度量，保证数据回来时列表不会跳动。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';

/// 单张漫画卡片骨架，与 [MangaComicCard] 共用同一条卡片布局。
class MangaComicCardSkeleton extends StatelessWidget {
  const MangaComicCardSkeleton({super.key, this.index = 0});

  final int index;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = appMetrics;
    final titleBarHeight = (mangaCardTitleStyle(context).fontSize ?? 13) * 0.64;
    final authorBarHeight =
        (mangaCardAuthorStyle(context).fontSize ?? 11) * 0.62;
    final metaBarHeight = (mangaCardMetaStyle(context).fontSize ?? 10) * 0.62;
    return MangaComicCardLayout(
      cover: const SkeletonLine(
        width: double.infinity,
        height: double.infinity,
        radius: BorderRadius.zero,
      ),
      finishedBadge: SizedBox(
        width: scaleW(28),
        height: scaleW(14),
        child: SkeletonLine(
          width: double.infinity,
          height: double.infinity,
          radius: m.radiusPill,
        ),
      ),
      categoryOverlay: Container(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace6,
          vertical: m.kSpace3,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, s.scrim],
          ),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SkeletonLine(width: scaleW(42), height: scaleW(7)),
        ),
      ),
      title: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLine(width: double.infinity, height: titleBarHeight),
          FractionallySizedBox(
            widthFactor: index.isEven ? 0.82 : 0.62,
            child: SkeletonLine(height: titleBarHeight),
          ),
        ],
      ),
      author: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: index % 3 == 0 ? 0.46 : 0.6,
          child: SkeletonLine(height: authorBarHeight),
        ),
      ),
      meta: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: index % 2 == 0 ? 0.52 : 0.42,
          child: SkeletonLine(height: metaBarHeight),
        ),
      ),
    );
  }
}

/// 漫画封面网格骨架：列数、间距与真实网格共用 [mangaGridDelegate]。
class MangaComicGridSkeleton extends StatelessWidget {
  const MangaComicGridSkeleton({
    super.key,
    this.itemCount = 12,
    this.padding,
    this.animate = true,
  });

  final int itemCount;
  final EdgeInsets? padding;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    final resolvedPadding = padding ?? EdgeInsets.all(m.kSpace16);
    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = mangaGridContentWidth(
          constraints.maxWidth,
          resolvedPadding,
        );
        return GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          padding: resolvedPadding,
          gridDelegate: mangaGridDelegate(context, contentWidth),
          itemCount: itemCount,
          itemBuilder: (context, index) => MangaComicCardSkeleton(index: index),
        );
      },
    );
    return animate ? AppSkeleton(child: grid) : grid;
  }
}

/// 漫画首页骨架：精选集合横排 + 随机推荐网格，区块顺序与真实首页一致。
class MangaHomeSkeleton extends StatelessWidget {
  const MangaHomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    final collectionWidth = mangaCollectionCardWidth(context);
    final rowHeight = mangaCollectionRowHeight(context);
    return AppSkeleton(
      child: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          _homeSectionHeader(context, showTrailing: false),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var section = 0; section < 2; section++) ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      m.kSpace16,
                      m.kSpace8,
                      m.kSpace16,
                      m.kSpace6,
                    ),
                    child: SkeletonLine(
                      width: scaleW(88),
                      height: m.fontSize13,
                    ),
                  ),
                  SizedBox(
                    height: rowHeight,
                    child: ListView.separated(
                      physics: const NeverScrollableScrollPhysics(),
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace16,
                        vertical: m.kSpace4,
                      ),
                      itemCount: 4,
                      separatorBuilder: (_, _) => SizedBox(width: m.kSpace10),
                      itemBuilder: (context, index) => SizedBox(
                        width: collectionWidth,
                        child: MangaComicCardSkeleton(
                          index: section * 4 + index,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          _homeSectionHeader(context, showTrailing: true),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace4,
              m.kSpace16,
              m.kSpace8,
            ),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, index) =>
                      MangaComicCardSkeleton(index: index + 8),
                  childCount: 12,
                ),
                gridDelegate: mangaGridDelegate(
                  context,
                  constraints.crossAxisExtent,
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(child: SizedBox(height: m.kSpace24)),
        ],
      ),
    );
  }

  Widget _homeSectionHeader(
    BuildContext context, {
    required bool showTrailing,
  }) {
    final m = appMetrics;
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          m.kSpace16,
          m.kSpace20,
          m.kSpace16,
          m.kSpace4,
        ),
        child: Row(
          children: [
            SkeletonLine(
              width: m.kSpace4,
              height: m.kSpace20,
              radius: m.radiusPill,
            ),
            SizedBox(width: m.kSpace10),
            SkeletonLine(width: scaleW(72), height: m.fontSize15 * 0.72),
            if (showTrailing) ...[
              const Spacer(),
              SkeletonLine(
                width: scaleW(64),
                height: m.kSpace32,
                radius: m.radiusPill,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 收藏页骨架：保留顶部排序胶囊与计数行，再显示同结构网格。
class MangaFavouritesSkeleton extends StatelessWidget {
  const MangaFavouritesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    return AppSkeleton(
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace12,
              m.kSpace16,
              m.kSpace4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: m.kSpace8,
                    runSpacing: m.kSpace8,
                    children: [
                      SkeletonLine(
                        width: scaleW(68),
                        height: m.kSpace32,
                        radius: m.radiusPill,
                      ),
                      SkeletonLine(
                        width: scaleW(52),
                        height: m.kSpace32,
                        radius: m.radiusPill,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: m.kSpace8),
                SkeletonLine(width: m.kSpace56, height: m.fontSize11),
              ],
            ),
          ),
          Expanded(
            child: MangaComicGridSkeleton(
              itemCount: 15,
              padding: EdgeInsets.fromLTRB(
                m.kSpace16,
                0,
                m.kSpace16,
                m.kSpace24,
              ),
              animate: false,
            ),
          ),
        ],
      ),
    );
  }
}

/// 观看记录骨架：与真实记录行保持相同封面、文字行和尾部按钮位置。
class MangaHistorySkeleton extends StatelessWidget {
  const MangaHistorySkeleton({super.key, this.itemCount = 8});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    final titleBarHeight = (AppTextStyles.rowTitle(context).fontSize ?? 13) * 0.64;
    final epsBarHeight = m.fontSize12 * 0.62;
    final timeBarHeight = m.fontSize11 * 0.6;
    return AppSkeleton(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(vertical: m.kSpace8),
        itemCount: itemCount,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace16,
            vertical: m.kSpace8,
          ),
          child: Row(
            children: [
              SkeletonLine(
                width: scaleW(52),
                height: scaleW(72),
                radius: m.radius6,
              ),
              SizedBox(width: m.kSpace12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonLine(
                      width: double.infinity,
                      height: titleBarHeight,
                    ),
                    if (index % 2 == 0) ...[
                      SizedBox(height: m.kSpace3),
                      FractionallySizedBox(
                        widthFactor: 0.6,
                        child: SkeletonLine(height: titleBarHeight),
                      ),
                    ],
                    SizedBox(height: m.kSpace5),
                    SkeletonLine(
                      width: scaleW(88),
                      height: epsBarHeight,
                    ),
                    SizedBox(height: m.kSpace5),
                    SkeletonLine(
                      width: scaleW(48),
                      height: timeBarHeight,
                    ),
                  ],
                ),
              ),
              SizedBox(width: m.kSpace8),
              SkeletonCircle(size: m.iconSize16),
            ],
          ),
        ),
      ),
    );
  }
}
