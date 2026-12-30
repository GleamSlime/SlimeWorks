import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/novel_cover_image.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';

/// 书库书籍横向列表项：搜索结果、为你推荐、已缓存列表共用同一套信息布局。
///
/// 统一展示封面、书名、作者/格式/大小、标签、阅读进度与收藏状态，避免各页面
/// 各写一份导致信息缺项和样式漂移。
class LibraryBookListTile extends StatelessWidget {
  const LibraryBookListTile({
    super.key,
    required this.metadata,
    required this.onTap,
    this.reason,
    this.infoSuffix,
    this.actions = const <Widget>[],
    this.padding,
    this.backgroundColor,
    this.borderRadius,
    this.border,
    this.coverWidth,
    this.coverHeight,
    this.showFavorite = true,
    this.showArrow = true,
    this.showProgress = true,
  });

  final NovelMetadata metadata;
  final VoidCallback onTap;

  /// 推荐理由等额外说明行（可选）。
  final String? reason;

  /// 追加在作者/格式/大小之后的额外信息（如累计阅读时长）。
  final String? infoSuffix;

  /// 收藏状态之后、箭头之前的自定义操作（如展开正文、多选复选框）。
  final List<Widget> actions;

  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;
  final BorderRadius? borderRadius;
  final BoxBorder? border;
  final double? coverWidth;
  final double? coverHeight;
  final bool showFavorite;
  final bool showArrow;
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final m = metrics;
    final tilePadding =
        padding ?? EdgeInsets.symmetric(horizontal: metrics.kSpace16, vertical: metrics.kSpace10);
    final radius = borderRadius;
    final content = InkWell(
      borderRadius: radius,
      onTap: () {
        ExpandableCardOrigin.capture(context);
        onTap();
      },
      child: Padding(
        padding: tilePadding,
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                LibraryBookTileCover(metadata: metadata, width: coverWidth, height: coverHeight),
                SizedBox(width: m.kSpace12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      PrivateText(
                        metadata.title.isEmpty ? '[未命名书籍]' : metadata.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize14,
                          weight: FontWeight.w600,
                          color: semantic.textPrimary,
                          height: 1.25,
                        ),
                      ),
                      SizedBox(height: m.kSpace4),
                      PrivateText(
                        _metaLine(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption(context),
                      ),
                      if (metadata.tags.isNotEmpty) ...[
                        SizedBox(height: m.kSpace4),
                        PrivateText(
                          metadata.tags.take(3).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption(
                            context,
                          ).copyWith(color: semantic.textTertiary),
                        ),
                      ],
                      if (reason != null && reason!.isNotEmpty) ...[
                        SizedBox(height: m.kSpace6),
                        Row(
                          children: [
                            DrawIcon(
                              StrokeIcons.autoAwesome,
                              size: m.kSpace12,
                              color: semantic.accent,
                            ),
                            SizedBox(width: m.kSpace4),
                            Expanded(
                              child: Text(
                                reason!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: m.fontSize11,
                                  color: semantic.accent,
                                  weight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (showFavorite && metadata.isFavorite)
                  LibraryBookFavoriteStatus(accent: semantic.accent),
                ...actions,
                if (showArrow) ...[
                  DrawIcon(
                    StrokeIcons.chevronRight,
                    size: metrics.kSpace16,
                    color: semantic.textTertiary,
                  ),
                ],
              ],
            ),
            if (showProgress) ...[
              SizedBox(height: m.kSpace6),
              _buildProgress(context, semantic, metrics),
            ],
          ],
        ),
      ),
    );
    final decorated = border == null
        ? content
        : Container(
            decoration: BoxDecoration(borderRadius: radius, border: border),
            child: content,
          );
    if (backgroundColor == null) return decorated;
    return Material(
      color: backgroundColor,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: decorated,
    );
  }

  String _metaLine() {
    final author = (metadata.author ?? '').trim();
    return [
      if (author.isNotEmpty) author,
      metadata.format.name.toUpperCase(),
      formatFileSize(metadata.fileSize),
      if ((infoSuffix ?? '').trim().isNotEmpty) infoSuffix!.trim(),
    ].join(' · ');
  }

  Widget _buildProgress(BuildContext context, AppSemantic semantic, ThemeMetrics metrics) {
    final progress = metadata.progress.clamp(0.0, 1.0);
    final status = readingStatusLabel(progress);
    final percent = '${(progress * 100).round()}%';
    return Row(
      children: [
        Text(
          status,
          style: AppTextStyles.caption(
            context,
          ).copyWith(color: progress > 0 ? semantic.accentText : semantic.textTertiary),
        ),
        if (progress > 0) ...[
          SizedBox(width: metrics.kSpace6),
          Expanded(
            child: ClipRRect(
              borderRadius: metrics.radiusPill,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: metrics.kSpace3,
                backgroundColor: semantic.border.withValues(alpha: 0.5),
                valueColor: AlwaysStoppedAnimation<Color>(semantic.accent),
              ),
            ),
          ),
          SizedBox(width: metrics.kSpace6),
          Text(
            percent,
            style: AppTextStyles.caption(context).copyWith(color: semantic.textTertiary),
          ),
        ],
      ],
    );
  }
}

/// 列表项封面：与搜索页相同的隐私态与错误占位处理。
class LibraryBookTileCover extends StatelessWidget {
  const LibraryBookTileCover({super.key, required this.metadata, this.width, this.height});

  final NovelMetadata metadata;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final metrics = AppTheme.metrics;
    final w = width ?? scaleW(42);
    final h = height ?? scaleW(58);
    final radius = BorderRadius.circular(metrics.kSpace6);

    Widget fallback([bool privacy = false]) => NovelTextCover(
      title: privacy ? '' : metadata.title,
      fontSize: metrics.kSpace20,
      borderRadius: radius,
    );

    final prefs = getIt.isRegistered<MediaPrefsService>() ? getIt<MediaPrefsService>() : null;
    if (prefs == null) return _buildCoverImage(context, fallback, w, h);
    return Obx(() {
      // 隐私态不创建 ImageProvider，避免封面在列表里重新发起请求。
      if (prefs.privacyMode.value) return fallback(true);
      return _buildCoverImage(context, fallback, w, h);
    });
  }

  Widget _buildCoverImage(
    BuildContext context,
    Widget Function() fallback,
    double width,
    double height,
  ) {
    final radius = BorderRadius.circular(AppTheme.metrics.kSpace6);
    return ClipRRect(
      key: const ValueKey('library-search-cover'),
      borderRadius: radius,
      child: SizedBox(
        width: width,
        height: height,
        child: NovelCoverImage(
          novel: metadata,
          coverWidth: kNovelCoverListWidth,
          width: width,
          height: height,
          fit: BoxFit.cover,
          fallbackBuilder: (_) => fallback(),
        ),
      ),
    );
  }
}

/// 列表项收藏状态（隐私模式下隐藏）。
class LibraryBookFavoriteStatus extends StatelessWidget {
  const LibraryBookFavoriteStatus({super.key, required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    final prefs = getIt.isRegistered<MediaPrefsService>() ? getIt<MediaPrefsService>() : null;
    if (prefs == null) return _buildContent(context);
    return Obx(() {
      if (prefs.privacyMode.value) return const SizedBox.shrink();
      return _buildContent(context);
    });
  }

  Widget _buildContent(BuildContext context) {
    final metrics = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: metrics.kSpace8),
        DrawIcon(
          StrokeIcons.favorite,
          key: const ValueKey('library-search-favorite'),
          size: metrics.kSpace16,
          color: accent,
        ),
        SizedBox(width: metrics.kSpace4),
        Text('已收藏', style: AppTextStyles.caption(context).copyWith(color: accent)),
      ],
    );
  }
}
