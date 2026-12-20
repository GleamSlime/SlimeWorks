library;

/// 漫画首页、搜索、收藏与历史的首屏骨架。
///
/// 卡片部分复用 [MangaComicCardLayout]，列数、封面比例与间距复用
/// `mangaGrid*` 度量，保证数据回来时列表不会跳动。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_card_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';
import 'package:slime_works/pages/manga/components/manga_home_sections.dart';

export 'package:slime_works/pages/manga/components/manga_card_skeleton.dart';

/// 漫画封面网格骨架：列数、间距与真实网格共用 [mangaGridDelegate]。
class MangaComicGridSkeleton extends StatelessWidget {
  const MangaComicGridSkeleton({
    super.key,
    this.itemCount,
    this.padding,
    this.animate = true,
  });

  /// 占位数量；为空时按视口高度铺满首屏可见行。
  final int? itemCount;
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
        final viewportHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 0.0;
        final count =
            itemCount ??
            mangaFirstScreenSlotCount(context, contentWidth, viewportHeight);
        return GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          padding: resolvedPadding,
          gridDelegate: mangaGridDelegate(context, contentWidth),
          itemCount: count,
          itemBuilder: (context, index) => MangaComicCardSkeleton(index: index),
        );
      },
    );
    return animate ? AppSkeleton(child: grid) : grid;
  }
}

/// 漫画首页骨架：精选推荐 + 随机推荐网格，区块顺序与真实首页一致。
///
/// 只保留一个推荐集占位（与首页首屏实际集合数一致），随机网格按视口
/// 槽位铺满可见行，避免数据回来后少一行或多一行造成位移。
class MangaHomeSkeleton extends StatelessWidget {
  const MangaHomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    return AppSkeleton(
      child: CustomScrollView(
        key: const ValueKey('manga-home-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MangaSectionHeader(title: '精选推荐', skeleton: true),
                const MangaCollectionSection(title: '推荐集', skeleton: true),
                MangaSectionHeader(
                  title: '随机推荐',
                  skeleton: true,
                  onRefresh: () {},
                ),
              ],
            ),
          ),
          SliverPadding(
            padding: mangaComicGridPadding(context),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => MangaComicCardSkeleton(index: index),
                  childCount: mangaFirstScreenSlotCount(
                    context,
                    constraints.crossAxisExtent,
                    constraints.remainingPaintExtent,
                  ),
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
}

/// 收藏页骨架：保留顶部排序胶囊与计数行，再显示同结构网格。
class MangaFavouritesSkeleton extends StatelessWidget {
  const MangaFavouritesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    return AppSkeleton(
      child: Column(
        key: const ValueKey('manga-favourites-skeleton'),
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
                      SkeletonMask(
                        placeholder: ChoiceChip(
                          label: const Text('新到旧'),
                          selected: false,
                          onSelected: (_) {},
                        ),
                        widthFactor: 0.86,
                        radius: m.radiusPill,
                      ),
                      SkeletonMask(
                        placeholder: ChoiceChip(
                          label: const Text('热门'),
                          selected: false,
                          onSelected: (_) {},
                        ),
                        widthFactor: 0.86,
                        radius: m.radiusPill,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: m.kSpace8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: m.kSpace56),
                  child: SkeletonMask(
                    placeholder: Text(
                      '00 部',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption(context),
                    ),
                    widthFactor: 0.72,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: MangaComicGridSkeleton(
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
    final s = AppSemantic.of(context);
    final m = appMetrics;
    return AppSkeleton(
      child: ListView.builder(
        key: const ValueKey('manga-history-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(vertical: m.kSpace8),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          final row = Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace16,
              vertical: m.kSpace8,
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: m.radius6,
                  child: SizedBox(
                    width: scaleW(52),
                    height: scaleW(72),
                    child: const SkeletonLine(
                      width: double.infinity,
                      height: double.infinity,
                      radius: BorderRadius.zero,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonMask(
                        placeholder: Text(
                          '示例漫画标题',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.rowTitle(context),
                        ),
                        widthFactor: index.isEven ? 0.8 : 0.62,
                      ),
                      SizedBox(height: m.kSpace4),
                      SkeletonMask(
                        placeholder: Text(
                          '第 1 话',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.accentText,
                          ),
                        ),
                        widthFactor: 0.56,
                      ),
                      SizedBox(height: m.kSpace4),
                      SkeletonMask(
                        placeholder: Text(
                          '刚刚',
                          style: AppTextStyles.caption(context),
                        ),
                        widthFactor: 0.5,
                      ),
                    ],
                  ),
                ),
                SkeletonSlot(
                  placeholder: IconButton(
                    icon: DrawIcon(
                      StrokeIcons.close,
                      size: m.iconSize16,
                    ),
                    onPressed: () {},
                  ),
                  child: Center(child: SkeletonCircle(size: m.iconSize16)),
                ),
              ],
            ),
          );
          return row;
        },
      ),
    );
  }
}
