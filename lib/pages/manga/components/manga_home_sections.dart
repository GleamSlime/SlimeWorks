library;

/// 漫画首页区块布局：真实内容与骨架共用同一套间距、行高和卡片槽位。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_card_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';

/// 区块标题：强调条、标题与刷新按钮在真实页和骨架下保持同样的行高。
class MangaSectionHeader extends StatelessWidget {
  const MangaSectionHeader({
    super.key,
    required this.title,
    this.onRefresh,
    this.skeleton = false,
  });

  final String title;
  final VoidCallback? onRefresh;
  final bool skeleton;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = appMetrics;
    final titleStyle = AppTextStyles.sectionTitle(context);
    final showTrailing = onRefresh != null;
    Widget? trailing;
    if (showTrailing) {
      final button = TextButton.icon(
        icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize16),
        label: const Text('换一批'),
        onPressed: onRefresh!,
      );
      // 占位直接复用真实按钮撑高，骨架块尺寸与按钮一致，避免标题行高度漂移。
      trailing = skeleton
          ? SkeletonMask(
              placeholder: button,
              widthFactor: 0.9,
              radius: m.radiusPill,
            )
          : button;
    }
    return Padding(
      padding: mangaSectionHeaderPadding(context),
      child: Row(
        children: [
          Container(
            width: m.kSpace4,
            height: m.kSpace20,
            decoration: BoxDecoration(
              color: skeleton ? s.surfaceSunken : s.accent,
              borderRadius: m.radius2,
            ),
          ),
          SizedBox(width: m.kSpace10),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: skeleton
                  ? SkeletonMask(
                      placeholder: Text(title, style: titleStyle),
                      widthFactor: 0.72,
                    )
                  : Text(title, style: titleStyle),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 单个推荐集合：标题行 + 横向卡片条，骨架与真实卡片共用同一布局盒。
class MangaCollectionSection extends StatelessWidget {
  const MangaCollectionSection({
    super.key,
    required this.title,
    this.comics = const <MangaComic>[],
    this.onTap,
    this.skeleton = false,
    this.skeletonItemCount = 4,
  });

  final String title;
  final List<MangaComic> comics;
  final ValueChanged<MangaComic>? onTap;
  final bool skeleton;
  final int skeletonItemCount;

  @override
  Widget build(BuildContext context) {
    final m = appMetrics;
    final titleStyle = AppTextStyles.cardTitle(context);
    final itemCount = skeleton ? skeletonItemCount : comics.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: mangaCollectionTitlePadding(context),
          child: skeleton
              ? SkeletonMask(
                  placeholder: Text(title, style: titleStyle),
                  widthFactor: 0.72,
                )
              : Text(title, style: titleStyle),
        ),
        SizedBox(
          height: mangaCollectionRowHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            physics: skeleton
                ? const NeverScrollableScrollPhysics()
                : null,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace16,
              vertical: m.kSpace4,
            ),
            itemCount: itemCount,
            separatorBuilder: (_, _) => SizedBox(width: m.kSpace10),
            itemBuilder: (context, index) {
              return SizedBox(
                width: mangaCollectionCardWidth(context),
                child: skeleton
                    ? MangaComicCardSkeleton(index: index)
                    : MangaComicCard(
                        comic: comics[index],
                        onTap: () => onTap?.call(comics[index]),
                      ),
              );
            },
          ),
        ),
      ],
    );
  }
}
