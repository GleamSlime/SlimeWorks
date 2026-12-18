import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/core/widgets/novel_cover_image.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';

/// 首页区块容器：图标 + 标题/副标题 + 内容。
class LibraryHomeSection extends StatelessWidget {
  const LibraryHomeSection({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.subtitle,
    this.onMore,
  });

  final String title;
  final String? subtitle;
  final StrokeIcon icon;
  final Widget child;

  /// 右侧「更多」入口；为空时不展示。
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: m.kSpace32,
              height: m.kSpace32,
              decoration: BoxDecoration(
                color: s.accent.withValues(alpha: 0.12),
                borderRadius: m.radius10,
              ),
              child: Center(
                child: DrawIcon(icon, size: m.kSpace18, color: s.accent),
              ),
            ),
            SizedBox(width: m.kSpace10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize17,
                      weight: FontWeight.w600,
                      color: s.textPrimary,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                ],
              ),
            ),
            if (onMore != null)
              TextButton(
                key: ValueKey('library-home-more-$title'),
                onPressed: onMore,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: m.kSpace8,
                    vertical: m.kSpace4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '更多',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w500,
                        color: s.accent,
                      ),
                    ),
                    DrawIcon(
                      StrokeIcons.chevronRight,
                      size: m.kSpace14,
                      color: s.accent,
                    ),
                  ],
                ),
              ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        child,
      ],
    );
  }
}

/// 按累计阅读时长倒序筛选出有阅读记录的书。
List<NovelMetadata> libraryMostReadBooks(
  List<NovelMetadata> books,
  int Function(String novelId) secondsFor,
) =>
    books.where((book) => secondsFor(book.id) > 0).toList()
      ..sort((a, b) => secondsFor(b.id).compareTo(secondsFor(a.id)));

/// 首页空状态提示。
class LibraryHomeEmptyHint extends StatelessWidget {
  const LibraryHomeEmptyHint({
    super.key,
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final StrokeIcon icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace24,
      ),
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius16,
        border: Border.all(color: s.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        children: [
          DrawIcon(icon, size: m.kSpace24, color: s.textTertiary),
          SizedBox(height: m.kSpace8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: s.textSecondary,
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            SizedBox(height: m.kSpace12),
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// 首页与详情页共用封面：统一走缩略图磁盘缓存 + 固定档位解码。
class LibraryHomeCover extends StatelessWidget {
  const LibraryHomeCover({
    super.key,
    required this.novel,
    this.coverWidth = kNovelCoverListWidth,
  });

  final NovelMetadata novel;
  final int coverWidth;

  @override
  Widget build(BuildContext context) {
    return _HomeBookCover(novel: novel, coverWidth: coverWidth);
  }
}

class _HomeBookCover extends StatelessWidget {
  const _HomeBookCover({required this.novel, required this.coverWidth});

  final NovelMetadata novel;
  final int coverWidth;

  @override
  Widget build(BuildContext context) {
    return NovelCoverImage(
      novel: novel,
      coverWidth: coverWidth,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      fallbackBuilder: (context) =>
          NovelTextCover(title: novel.title, fontSize: scaleW(30)),
    );
  }
}
