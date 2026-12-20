import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 最近阅读加载骨架：保持与真实横向书卡一致的尺寸，避免加载完成时跳动。
class LibraryRecentReadingSkeleton extends StatelessWidget {
  const LibraryRecentReadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final cardWidth = scaleW(132);
    final textScaler = MediaQuery.textScalerOf(context);
    // 与真实卡片同一行高：标题 13/1.25，副标题 11/1.2。
    final titleHeight = textScaler.scale(m.fontSize13) * 1.25;
    final subtitleHeight = textScaler.scale(m.fontSize11) * 1.2;
    return AppSkeleton(
      child: SizedBox(
        key: const ValueKey('library-home-recent-skeleton'),
        height: scaleH(250),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 3,
          separatorBuilder: (_, _) => SizedBox(width: m.kSpace12),
          itemBuilder: (context, index) => SizedBox(
            width: cardWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: m.radius12,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: SkeletonLine(
                      width: double.infinity,
                      height: double.infinity,
                      radius: m.radius12,
                    ),
                  ),
                ),
                SizedBox(height: m.kSpace8),
                SkeletonLine(width: cardWidth * 0.86, height: titleHeight),
                SizedBox(height: m.kSpace2),
                SkeletonLine(width: cardWidth * 0.56, height: subtitleHeight),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
