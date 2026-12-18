import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 小节标题
///
/// 项目中原先是这一角色最严重的重复源：仅在设置模块就有 7 份签名相同、
/// 实现各异的写法，加上其他模块共约 12 份。统一到此组件后，标题的字阶、
/// 上下间距、是否带说明行、是否可折叠都由一处控制。
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.leading,
    this.icon,
    this.titleColor,
    this.iconColor,
    this.dense = false,
    this.padding,
    this.collapsible = false,
    this.expanded = true,
    this.onToggleExpanded,
  });

  final String title;

  /// 标题下方的一行解释；为空则不占位
  final String? subtitle;
  final Widget? trailing;
  final Widget? leading;
  final StrokeIcon? icon;

  /// 语义色标题（如错误级别区分）；默认走主题字色
  final Color? titleColor;
  final Color? iconColor;

  /// dense 用于卡片内部的小标题，regular 用于页面分节
  final bool dense;
  final EdgeInsetsGeometry? padding;

  final bool collapsible;
  final bool expanded;
  final VoidCallback? onToggleExpanded;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    final effectivePadding =
        padding ??
        EdgeInsets.only(
          bottom: dense ? m.kSpace8 : m.kSpace12,
          top: dense ? 0 : m.kSpace4,
        );

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (icon != null) ...[
          DrawIcon(
            icon!,
            size: dense ? m.iconSize14 : m.iconSize16,
            color: iconColor ?? s.textTertiary,
            // 小节标题在页面上成排出现，只播入场；跟着点击重播会满屏乱闪
            trigger: StrokeTrigger.appear,
          ),
          SizedBox(width: m.kSpace8),
        ],
        if (leading != null) ...[leading!, SizedBox(width: m.kSpace8)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: (dense
                        ? AppTextStyles.cardTitle(context)
                        : AppTextStyles.sectionTitle(context))
                    .copyWith(color: titleColor),
              ),
              if (subtitle != null) ...[
                SizedBox(height: m.kSpace3),
                Text(
                  subtitle!,
                  style: AppTextStyles.caption(context),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[SizedBox(width: m.kSpace12), trailing!],
        if (collapsible)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggleExpanded,
            child: Padding(
              padding: EdgeInsets.only(left: m.kSpace6),
              child: AnimatedRotation(
                duration: AppMotion.base,
                curve: AppMotion.standard,
                turns: expanded ? 0 : -0.25,
                child: DrawIcon(
                  StrokeIcons.expandMore,
                  size: m.iconSize18,
                  color: s.textTertiary,
                ),
              ),
            ),
          ),
      ],
    );

    return Padding(padding: effectivePadding, child: row);
  }
}

/// 带图标底板的小节标题（设置页与密集表单用）
///
/// 设置模块原先有 7 份签名相同、实现各异的 `_buildSectionTitle`，加上 manga / media
/// 两份私有类；统一到这一处后，图标底板的尺寸、底色与标题字阶只有一份。
class SectionBadgeTitle extends StatelessWidget {
  const SectionBadgeTitle(
    this.title, {
    super.key,
    this.icon,
    this.padding,
  });

  final String title;

  /// 为空时不画底板，只留标题
  final StrokeIcon? icon;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final row = Row(
      children: [
        if (icon != null) ...[
          Container(
            width: m.kSpace24,
            height: m.kSpace24,
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radius6,
            ),
            child: DrawIcon(icon!, size: m.iconSize12, color: s.accent),
          ),
          SizedBox(width: m.kSpace8),
        ],
        Text(title, style: AppTextStyles.sectionTitle(context)),
      ],
    );
    return padding == null ? row : Padding(padding: padding!, child: row);
  }
}

/// 分组标签（全大写小字，用于侧栏分组、密集表单的段落名）
class OverlineLabel extends StatelessWidget {
  const OverlineLabel(this.text, {super.key, this.spacing});

  final String text;

  /// 与上方内容的间距；为 null 时走页面默认节奏
  final double? spacing;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(top: spacing ?? m.kSpace20, bottom: m.kSpace8),
      child: Text(text.toUpperCase(), style: AppTextStyles.overline(context)),
    );
  }
}
