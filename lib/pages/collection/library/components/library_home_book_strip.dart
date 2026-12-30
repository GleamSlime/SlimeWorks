import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';

/// 首页横向书籍卡片条。
class LibraryHomeBookStrip extends StatelessWidget {
  const LibraryHomeBookStrip({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: scaleH(250),
      child: ListView.separated(
        clipBehavior: Clip.none,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: children.length,
        separatorBuilder: (_, _) => SizedBox(width: AppTheme.metrics.kSpace12),
        itemBuilder: (context, index) => children[index],
      ),
    );
  }
}

/// 首页横向书籍卡片：展示封面、标题与阅读信息。
class LibraryHomeBookCard extends StatelessWidget {
  const LibraryHomeBookCard({
    super.key,
    required this.novel,
    required this.onTap,
    this.rank,
    this.readingSeconds,
  });

  final NovelMetadata novel;
  final VoidCallback onTap;
  final int? rank;
  final int? readingSeconds;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final width = scaleW(132);
    final subtitle = rank != null
        ? formatReadingDuration(readingSeconds ?? 0)
        : (novel.lastReadAt != null
              ? _relativeTime(libraryEpochMillis(novel.lastReadAt!.toInt()))
              : readingStatusLabel(novel.progress));
    final progress = novel.progress.clamp(0.0, 1.0);
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: m.radius16,
          onTap: () {
            ExpandableCardOrigin.capture(context);
            onTap();
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(m.kSpace12),
                      topRight: Radius.circular(m.kSpace12),
                      bottomLeft: Radius.circular(m.kSpace4),
                      bottomRight: Radius.circular(m.kSpace4),
                    ),
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: LibraryHomeCover(novel: novel),
                    ),
                  ),
                  if (rank != null)
                    Positioned(
                      left: m.kSpace6,
                      top: m.kSpace6,
                      child: Container(
                        padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: m.radiusPill,
                        ),
                        child: Text(
                          '#$rank',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize11,
                            weight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (novel.progress > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ClipRRect(
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(m.kSpace12)),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: m.kSpace4,
                          backgroundColor: Colors.black.withValues(alpha: 0.35),
                          valueColor: AlwaysStoppedAnimation<Color>(s.accent),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: m.kSpace8),
              PrivateText(
                novel.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize13,
                  weight: FontWeight.w600,
                  color: s.textPrimary,
                  height: 1.25,
                ),
              ),
              SizedBox(height: m.kSpace2),
              PrivateText(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize11,
                  color: rank != null ? s.accent : s.textTertiary,
                  weight: rank != null ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 把阅读时间转换为相对时间文案。
  static String _relativeTime(int millis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚阅读';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }
}
