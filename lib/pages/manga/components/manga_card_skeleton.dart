library;

/// 漫画卡片骨架，与 [MangaComicCard] 共用 [MangaComicCardLayout] 的几何。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';

/// 单张漫画卡片骨架：封面、完结角标、分类条和底部三行文字槽位固定。
class MangaComicCardSkeleton extends StatelessWidget {
  const MangaComicCardSkeleton({super.key, this.index = 0});

  final int index;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = appMetrics;
    final titleBarHeight =
        (mangaCardTitleStyle(context).fontSize ?? 13) * 0.64;
    final authorBarHeight =
        (mangaCardAuthorStyle(context).fontSize ?? 11) * 0.62;
    final metaBarHeight =
        (mangaCardMetaStyle(context).fontSize ?? 10) * 0.62;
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
