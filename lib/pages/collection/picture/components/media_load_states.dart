import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';

/// 媒体浏览首屏网格骨架。
///
/// 与真实浏览网格同源：复用 [MediaCutoutGeometry] 的列数、格宽、比例与
/// 内容区高度，按镂空卡结构排布封面、左下类型标签、右上读数标签、
/// 标题、正文、页脚头像/名称/读数与卡片间距。
class MediaGridLoadingSkeleton extends StatelessWidget {
  const MediaGridLoadingSkeleton({super.key, this.itemCount = 12});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final (columns, cellWidth) = MediaCutoutGeometry.gridColumnsFor(
            constraints.maxWidth,
          );
          final textScale = MediaCutoutGeometry.textScaleOf(context);
          return GridView.builder(
            key: const ValueKey('media-browse-grid-skeleton'),
            physics: const NeverScrollableScrollPhysics(),
            padding: mobileContentPadding(context, EdgeInsets.all(m.kSpace12)),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: MediaCutoutGeometry.maxCellWidth,
              childAspectRatio: MediaCutoutGeometry.aspectFor(
                cellWidth,
                textScale: textScale,
              ),
              mainAxisSpacing: m.kSpace12,
              crossAxisSpacing: m.kSpace12,
            ),
            itemCount: columns > 0 ? itemCount : 0,
            itemBuilder: (context, index) => const _MediaCutoutCardSkeleton(
              withFoot: true,
              titleLines: 1,
            ),
          );
        },
      ),
    );
  }
}

/// 媒体集合详情首屏骨架：按真实定宽网格 / 瀑布流的列数、间距与卡片
/// 结构（无页脚、两行标题）排布。
class MediaCollectionLoadingSkeleton extends StatelessWidget {
  const MediaCollectionLoadingSkeleton({
    super.key,
    required this.columnCount,
    this.masonry = false,
    this.itemCount = 12,
  });

  final int columnCount;
  final bool masonry;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final count = columnCount.clamp(1, 12).toInt();
    final spacing = m.kSpace12;
    return AppSkeleton(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final usableWidth =
              constraints.maxWidth - 2 * spacing - spacing * (count - 1);
          final cellWidth = usableWidth <= 0
              ? 1.0
              : usableWidth / count;
          final textScale = MediaCutoutGeometry.textScaleOf(context);
          if (masonry) {
            // 瀑布流没有固定比例：沿用真实卡片的封面比例下限与文字区高度，
            // 用同列数、同间距、同 padding 排布。
            final tileHeight =
                (cellWidth / (3 / 5))
                    .clamp(60.0, cellWidth * 2.5)
                    .toDouble() +
                MediaCutoutGeometry.contentExtent(
                  withFoot: false,
                  titleLines: 2,
                  textScale: textScale,
                );
            return ClipRect(
              key: const ValueKey('media-collection-masonry-skeleton'),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                padding: mobileContentPadding(context, EdgeInsets.all(spacing)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < count; c++) ...[
                      if (c > 0) SizedBox(width: spacing),
                      Expanded(
                        child: Column(
                          children: [
                            for (var i = 0; i < 3; i++) ...[
                              if (i > 0) SizedBox(height: spacing),
                              SizedBox(
                                height: tileHeight,
                                child: const _MediaCutoutCardSkeleton(
                                  withFoot: false,
                                  titleLines: 2,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return GridView.builder(
            key: const ValueKey('media-collection-grid-skeleton'),
            physics: const NeverScrollableScrollPhysics(),
            padding: mobileContentPadding(context, EdgeInsets.all(spacing)),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: count,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              childAspectRatio: MediaCutoutGeometry.aspectFor(
                cellWidth,
                withFoot: false,
                titleLines: 2,
                textScale: textScale,
              ),
            ),
            itemCount: itemCount,
            itemBuilder: (context, index) => const _MediaCutoutCardSkeleton(
              withFoot: false,
              titleLines: 2,
            ),
          );
        },
      ),
    );
  }
}

/// 镂空卡骨架：封面 + 角标 + 定高文字区（标题 / 正文 / 可选页脚）。
class _MediaCutoutCardSkeleton extends StatelessWidget {
  const _MediaCutoutCardSkeleton({
    required this.withFoot,
    required this.titleLines,
  });

  final bool withFoot;
  final int titleLines;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final textScale = MediaCutoutGeometry.textScaleOf(context);
    final titleHeight =
        m.fontSize13 * MediaCutoutGeometry.titleLineHeight * textScale;
    final bodyHeight =
        m.fontSize11 * MediaCutoutGeometry.bodyLineHeight * textScale;
    final footHeight = math.max(
      MediaCutoutGeometry.avatarSize,
      m.fontSize13 * 1.4 * textScale,
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radiusCard,
        border: Border.all(color: s.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                const SkeletonLine(
                  width: double.infinity,
                  height: double.infinity,
                  radius: BorderRadius.zero,
                ),
                // 左下类型标签（只圆右上角，贴合封面边缘）
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: SkeletonLine(
                    width:
                        MediaCutoutGeometry.labelPadX * 2 +
                        MediaCutoutGeometry.labelFlare,
                    height:
                        MediaCutoutGeometry.labelPadY * 2 + m.fontSize11,
                    radius: BorderRadius.only(
                      topRight: Radius.circular(
                        MediaCutoutGeometry.labelRadius,
                      ),
                    ),
                  ),
                ),
                // 右上读数标签
                Positioned(
                  right: 0,
                  top: 0,
                  child: SkeletonLine(
                    width:
                        MediaCutoutGeometry.tagPadX * 2 +
                        MediaCutoutGeometry.tagFlare,
                    height:
                        MediaCutoutGeometry.tagPadY * 2 + m.fontSize10,
                    radius: BorderRadius.only(
                      bottomLeft: Radius.circular(
                        MediaCutoutGeometry.tagRadius,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: MediaCutoutGeometry.contentExtent(
              withFoot: withFoot,
              titleLines: titleLines,
              textScale: textScale,
            ),
            child: Padding(
              padding: EdgeInsets.all(MediaCutoutGeometry.pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < titleLines; i++)
                    SkeletonLine(
                      width: double.infinity,
                      height: titleHeight,
                    ),
                  SizedBox(height: MediaCutoutGeometry.titleGap),
                  for (var i = 0; i < (withFoot ? 2 : 1); i++)
                    SkeletonLine(
                      width: double.infinity,
                      height: bodyHeight,
                    ),
                  if (withFoot) ...[
                    SizedBox(height: MediaCutoutGeometry.blockGap),
                    SkeletonLine(
                      width: double.infinity,
                      height: m.kSpace1,
                    ),
                    SizedBox(height: MediaCutoutGeometry.blockGap),
                    SizedBox(
                      height: footHeight,
                      child: Row(
                        children: [
                          SkeletonCircle(
                            size: MediaCutoutGeometry.avatarSize,
                          ),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: SkeletonLine(
                              width: double.infinity,
                              height: m.kSpace10,
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          SkeletonLine(
                            width: scaleW(36),
                            height: m.kSpace10,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 浏览态已有内容上方的加载错误条。
class MediaBrowseInlineError extends StatelessWidget {
  const MediaBrowseInlineError({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AsyncInlineError(
      error: error,
      onRetry: onRetry,
      margin: EdgeInsets.fromLTRB(
        AppTheme.metrics.kSpace12,
        // 正文铺到顶栏背后时，错误条让开顶栏高度。
        MediaQuery.paddingOf(context).top,
        AppTheme.metrics.kSpace12,
        AppTheme.metrics.kSpace8,
      ),
    );
  }
}
