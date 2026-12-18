library;

/// 漫画详情页共享布局结构：真实内容与骨架屏共用同一套尺寸、圆角、样式和组件，
/// 调整详情页时只改这里，骨架不会再和真实布局漂移。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 详情页共享尺寸常量与间距规则。
class MangaDetailLayout {
  MangaDetailLayout._();

  /// 封面宽度；高度按 3:4 漫画封面比例计算。
  static double coverWidth() => scaleW(110);
  static double coverHeight() => coverWidth() * 4 / 3;

  /// 各区块外层左右边距。
  static EdgeInsets horizontalGap() {
    final m = AppTheme.metrics;
    return EdgeInsets.symmetric(horizontal: m.kSpace16);
  }

  /// 顶部区块（第一张卡片）。
  static EdgeInsets firstSectionPadding() {
    final m = AppTheme.metrics;
    return EdgeInsets.fromLTRB(m.kSpace16, m.kSpace16, m.kSpace16, 0);
  }

  /// 相邻卡片区块的顶部间距。
  static EdgeInsets sectionGap() {
    final m = AppTheme.metrics;
    return EdgeInsets.fromLTRB(m.kSpace16, m.kSpace12, m.kSpace16, 0);
  }

  /// 章节列表标题行。
  static EdgeInsets chapterHeaderPadding() {
    final m = AppTheme.metrics;
    return EdgeInsets.fromLTRB(m.kSpace16, m.kSpace20, m.kSpace16, m.kSpace8);
  }
}

/// 详情页共享文字样式；骨架占位文本使用同一份定义保证行高一致。
class MangaDetailTextStyles {
  MangaDetailTextStyles._();

  static TextStyle title(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize18,
      weight: FontWeight.w600,
      color: s.textPrimary,
      height: 1.35,
    );
  }

  static TextStyle creator(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      weight: FontWeight.w500,
      color: s.accentText,
    );
  }

  static TextStyle author(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.accentText,
    );
  }

  static TextStyle metaSecondary(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textSecondary,
    );
  }

  static TextStyle description(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textSecondary,
      height: 1.6,
    );
  }

  static TextStyle expandAction(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize11,
      color: s.accentText,
      weight: FontWeight.w600,
      letterSpacing: 0.6,
    );
  }

  static TextStyle chip(BuildContext context, {bool highlight = false}) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize11,
      color: highlight ? s.accentText : s.textSecondary,
      weight: highlight ? FontWeight.w600 : FontWeight.w500,
    );
  }

  static TextStyle category(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize11,
      color: s.accentText,
      weight: FontWeight.w500,
    );
  }

  static TextStyle tag(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize11,
      color: s.textSecondary,
    );
  }

  static TextStyle metadata(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textTertiary,
    );
  }
}

/// 详情页统一卡片容器（真实内容与骨架共用，层级、圆角、内边距一致）。
class MangaDetailCard extends StatelessWidget {
  const MangaDetailCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      width: double.infinity,
      padding: padding ?? EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(
        context,
        borderRadius: m.radiusCard,
      ),
      child: child,
    );
  }
}

/// 封面容器：固定 3:4 比例与统一圆角，真实图片与骨架占位都放在这里。
class MangaDetailCover extends StatelessWidget {
  const MangaDetailCover({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return SizedBox(
      width: MangaDetailLayout.coverWidth(),
      height: MangaDetailLayout.coverHeight(),
      child: ClipRRect(
        borderRadius: m.radius12,
        child: child,
      ),
    );
  }
}

/// 头部「封面 + 信息」两栏结构。
class MangaDetailHeaderFrame extends StatelessWidget {
  const MangaDetailHeaderFrame({
    super.key,
    required this.cover,
    required this.info,
  });

  final Widget cover;
  final Widget info;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cover,
        SizedBox(width: m.kSpace16),
        Expanded(child: info),
      ],
    );
  }
}

/// 详情页胶囊标签：统计信息、分类、Tags 共用同一套尺寸与圆角。
class MangaDetailChip extends StatelessWidget {
  const MangaDetailChip({
    super.key,
    required this.label,
    this.icon,
    this.style,
    this.padding,
    this.highlight = false,
    this.outlined = false,
    this.placeholder = false,
    this.onTap,
  });

  final String label;
  final StrokeIcon? icon;
  final TextStyle? style;
  final EdgeInsetsGeometry? padding;
  final bool highlight;
  final bool outlined;
  final bool placeholder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final fg = highlight ? s.accentText : s.textSecondary;
    final paddingValue =
        padding ?? EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace4);
    final content = Container(
      padding: paddingValue,
      decoration: BoxDecoration(
        color: placeholder
            ? Colors.transparent
            : (highlight ? s.accentContainer : s.surfaceSunken),
        borderRadius: m.radius12,
        border: outlined && !placeholder
            ? Border.all(color: s.hairline, width: m.strokeHairline)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            DrawIcon(
              icon!,
              size: m.iconSize12,
              color: placeholder ? s.textSecondary : fg,
            ),
            SizedBox(width: m.kSpace3),
          ],
          Text(label, style: style ?? MangaDetailTextStyles.chip(context, highlight: highlight)),
        ],
      ),
    );

    if (placeholder) {
      return SkeletonMask(
        widthFactor: 1,
        radius: m.radius12,
        placeholder: content,
      );
    }
    if (onTap == null) return content;
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: content,
      ),
    );
  }
}

/// 互动操作按钮：点赞 / 收藏 / 评论共用，真实与骨架同高同圆角。
class MangaDetailActionButton extends StatelessWidget {
  const MangaDetailActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
    this.activeColor,
    this.placeholder = false,
  });

  final StrokeIcon icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final Color? activeColor;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final color = active ? (activeColor ?? s.accent) : s.textSecondary;
    final bgColor = active ? color.withValues(alpha: 0.1) : s.surfaceSunken;
    final content = Container(
      constraints: BoxConstraints(minHeight: m.kSpace40),
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace10,
      ),
      decoration: BoxDecoration(
        color: placeholder ? Colors.transparent : bgColor,
        borderRadius: m.radius12,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (placeholder)
            SizedBox(width: m.iconSize18, height: m.iconSize18)
          else
            DrawIcon(icon, size: m.iconSize18, color: color),
          SizedBox(width: m.kSpace6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: color,
                weight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    if (placeholder) {
      return SkeletonMask(
        widthFactor: 1,
        radius: m.radius12,
        placeholder: content,
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: m.radius12,
      child: content,
    );
  }
}

/// 章节列表标题：强调条与标题尺寸真实/骨架共用。
class MangaDetailChapterHeader extends StatelessWidget {
  const MangaDetailChapterHeader({super.key, this.placeholder = false});

  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Row(
      children: [
        if (placeholder)
          SkeletonLine(
            width: m.kSpace4,
            height: m.kSpace20,
            radius: m.radius2,
          )
        else
          Container(
            width: m.kSpace4,
            height: m.kSpace20,
            decoration: BoxDecoration(
              color: s.accent,
              borderRadius: m.radius2,
            ),
          ),
        SizedBox(width: m.kSpace10),
        if (placeholder)
          SkeletonMask(
            widthFactor: 0.75,
            placeholder: Text('章节列表', style: AppTextStyles.sectionTitle(context)),
          )
        else
          Text('章节列表', style: AppTextStyles.sectionTitle(context)),
      ],
    );
  }
}

/// 章节格子：真实按钮与骨架占位共用同一格高与圆角。
class MangaDetailChapterButton extends StatelessWidget {
  const MangaDetailChapterButton({
    super.key,
    this.title,
    this.onTap,
    this.downloaded = false,
    this.placeholder = false,
  });

  final String? title;
  final VoidCallback? onTap;
  final bool downloaded;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    if (placeholder) {
      return SizedBox(
        height: m.kSpace40,
        child: SkeletonLine(
          width: double.infinity,
          height: double.infinity,
          radius: m.radiusControl,
        ),
      );
    }
    return SizedBox(
      height: m.kSpace40,
      child: OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
          minimumSize: Size(0, m.kSpace40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: m.radiusControl),
        ),
        icon: downloaded
            ? DrawIcon(
                StrokeIcons.check,
                size: m.iconSize14,
                color: s.success.color,
              )
            : const SizedBox.shrink(),
        label: Text(
          title ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}
