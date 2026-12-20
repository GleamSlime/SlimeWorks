library;

/// 漫画卡片共享布局与网格度量。
///
/// 真实卡片与加载骨架都通过这里排布封面、标题、作者和更新信息，
/// 避免两套尺寸各自漂移后再次对不上。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 漫画封面统一宽高比（宽 / 高），竖版封面 3:4。
const double kMangaCardCoverAspectRatio = 3 / 4;

/// 漫画网格列数档位。
const int kMangaGridPhoneColumns = 3;
const int kMangaGridTabletColumns = 5;
const int kMangaGridMinDesktopColumns = 6;
const int kMangaGridMaxDesktopColumns = 10;

/// 桌面端每列目标宽度，避免窗口变宽后卡片被拉得过大。
const double kMangaGridDesktopTargetWidth = 190;

/// 横向推荐区的单张卡片宽度。
double mangaCollectionCardWidth(BuildContext context) => scaleW(130);

/// 按可用内容宽度计算漫画网格列数。
int mangaGridColumnsFor(double availableWidth) {
  if (isPhoneWidth(availableWidth)) return kMangaGridPhoneColumns;
  if (isTabletWidth(availableWidth)) return kMangaGridTabletColumns;
  return (availableWidth / kMangaGridDesktopTargetWidth)
      .floor()
      .clamp(kMangaGridMinDesktopColumns, kMangaGridMaxDesktopColumns);
}

TextStyle mangaCardTitleStyle(BuildContext context) =>
    AppTextStyles.cardTitle(context);

TextStyle mangaCardAuthorStyle(BuildContext context) =>
    AppTextStyles.caption(context);

TextStyle mangaCardMetaStyle(BuildContext context) => AppTextStyles.role(
  context,
  fontSize: AppTheme.metrics.fontSize10,
  color: AppSemantic.of(context).textTertiary,
  height: 1.4,
);

double _lineHeight(BuildContext context, TextStyle style, int lines) {
  final fontSize = style.fontSize ?? 13;
  final scaledFontSize = MediaQuery.textScalerOf(context).scale(fontSize);
  return scaledFontSize * (style.height ?? 1.2) * lines;
}

/// 卡片底部信息区的固定高度：两行标题 + 一行作者 + 一行更新信息。
double mangaComicCardInfoHeight(BuildContext context) {
  final m = appMetrics;
  return m.kSpace6 +
      _lineHeight(context, mangaCardTitleStyle(context), 2) +
      m.kSpace2 +
      _lineHeight(context, mangaCardAuthorStyle(context), 1) +
      m.kSpace3 +
      _lineHeight(context, mangaCardMetaStyle(context), 1) +
      m.kSpace8;
}

/// 指定卡片宽度下的完整高度：3:4 封面 + 固定信息区。
double mangaComicCardHeight(BuildContext context, double width) {
  final safeWidth = width < 0 ? 0.0 : width;
  return safeWidth / kMangaCardCoverAspectRatio +
      mangaComicCardInfoHeight(context);
}

/// 区块标题（含分隔条与可选刷新按钮）的内边距，真实页与骨架共用。
EdgeInsets mangaSectionHeaderPadding(BuildContext context) {
  final m = appMetrics;
  return EdgeInsets.fromLTRB(
    m.kSpace16,
    m.kSpace20,
    m.kSpace16,
    m.kSpace4,
  );
}

/// 推荐集合小标题的内边距，真实页与骨架共用。
EdgeInsets mangaCollectionTitlePadding(BuildContext context) {
  final m = appMetrics;
  return EdgeInsets.fromLTRB(
    m.kSpace16,
    m.kSpace8,
    m.kSpace16,
    m.kSpace6,
  );
}

/// 随机推荐网格的 SliverPadding，真实页与骨架共用。
EdgeInsets mangaComicGridPadding(BuildContext context) {
  final m = appMetrics;
  return EdgeInsets.fromLTRB(
    m.kSpace16,
    m.kSpace4,
    m.kSpace16,
    m.kSpace8,
  );
}

/// 单行文本在给定样式与系统字号缩放下的实际行高。
double mangaTextLineHeight(BuildContext context, TextStyle style) {
  final fontSize = style.fontSize ?? 13;
  final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
  return scaled * (style.height ?? 1.2);
}

/// 首屏骨架网格的占位数量：覆盖当前视口可见行数，加载完成后槽位不减少。
int mangaFirstScreenSlotCount(
  BuildContext context,
  double contentWidth,
  double viewportExtent,
) {
  final delegate = mangaGridDelegate(context, contentWidth);
  final cardHeight = delegate.mainAxisExtent ?? 0;
  if (cardHeight <= 0 || viewportExtent <= 0) {
    return delegate.crossAxisCount * 2;
  }
  final rowExtent = cardHeight + delegate.mainAxisSpacing;
  final rows = ((viewportExtent + delegate.mainAxisSpacing) / rowExtent)
      .ceil()
      .clamp(2, 8)
      .toInt();
  return delegate.crossAxisCount * rows;
}

/// 首页横向集合列表的整行高度（含上下投影留白）。
double mangaCollectionRowHeight(BuildContext context) =>
    mangaComicCardHeight(context, mangaCollectionCardWidth(context)) +
    appMetrics.kSpace8;

/// 扣除网格内边距后的可用内容宽度。
double mangaGridContentWidth(double viewportWidth, EdgeInsets padding) {
  final width = viewportWidth - padding.horizontal;
  return width > 0 ? width : 0.0;
}

/// 与真实网格共用的列数、间距和卡片高度。
SliverGridDelegateWithFixedCrossAxisCount mangaGridDelegate(
  BuildContext context,
  double availableContentWidth,
) {
  final m = appMetrics;
  final gap = m.kSpace8;
  final columns = mangaGridColumnsFor(availableContentWidth);
  final cardWidth =
      (availableContentWidth - gap * (columns - 1)) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: gap,
    crossAxisSpacing: gap,
    mainAxisExtent: mangaComicCardHeight(context, cardWidth),
  );
}

/// 漫画卡片的统一骨架布局：封面槽、印记、分类标签和底部文字槽位固定。
class MangaComicCardLayout extends StatelessWidget {
  const MangaComicCardLayout({
    super.key,
    required this.cover,
    required this.title,
    required this.author,
    required this.meta,
    this.finishedBadge,
    this.categoryOverlay,
  });

  final Widget cover;
  final Widget title;
  final Widget author;
  final Widget meta;
  final Widget? finishedBadge;
  final Widget? categoryOverlay;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = appMetrics;
    final radius = m.radiusCard;
    final titleHeight = _lineHeight(
      context,
      mangaCardTitleStyle(context),
      2,
    );
    final authorHeight = _lineHeight(
      context,
      mangaCardAuthorStyle(context),
      1,
    );
    final metaHeight = _lineHeight(context, mangaCardMetaStyle(context), 1);
    return Container(
      decoration: AppCard.glassDecoration(context, borderRadius: radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(top: radius.topLeft),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover,
                  if (finishedBadge != null)
                    Positioned(
                      top: m.kSpace6,
                      right: m.kSpace6,
                      child: finishedBadge!,
                    ),
                  if (categoryOverlay != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: categoryOverlay!,
                    ),
                ],
              ),
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(
              m.kSpace6,
              m.kSpace6,
              m.kSpace6,
              m.kSpace8,
            ),
            decoration: BoxDecoration(
              color: s.surface,
              borderRadius: BorderRadius.vertical(bottom: radius.bottomRight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  height: titleHeight,
                  child: title,
                ),
                SizedBox(height: m.kSpace2),
                SizedBox(
                  width: double.infinity,
                  height: authorHeight,
                  child: author,
                ),
                SizedBox(height: m.kSpace3),
                SizedBox(
                  width: double.infinity,
                  height: metaHeight,
                  child: meta,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
