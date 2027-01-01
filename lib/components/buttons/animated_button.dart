import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/animations/state_transition_animation.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 动画按钮的视觉档位，用来替代各处直接使用的 `FilledButton`。
enum AnimatedButtonVariant {
  /// 主按钮：实心主按钮底 + 反相前景。
  primary,

  /// 次按钮：强调色容器底 + 强调文字。
  secondary,

  /// 危险操作：实心危险底 + 反相前景。
  danger,

  /// 危险操作的柔和档：危险容器底 + 容器文字。
  dangerTonal,
}

class AnimatedButton extends StatelessWidget {
  /// 点击回调；为 null 或 [loading] 为 true 时按钮处于禁用态。
  final VoidCallback? onTap;

  // All params forwarded to StateTransitionAnimation
  final StrokeIcon? icon;
  final String? label;

  /// 标签中保持静止的前缀。前缀不变而仅 [label] 变化时，只让变化的后缀做滚动换字动画。
  final String? labelPrefix;
  final StrokeIcon? hoverIcon;
  final bool enableScaleAnimation;
  final Duration animationDuration;

  /// 视觉档位；显式传入 [decoration] 时以 [decoration] 为准。
  final AnimatedButtonVariant variant;

  // style
  final double? height;
  final EdgeInsetsGeometry? padding;
  final BoxDecoration? decoration;
  final TextStyle? textStyle;
  final double? iconSize;
  final Color? iconColor;

  /// 覆盖档位底色与前景色，用于图片舞台等特殊场景。
  final Color? backgroundColor;
  final Color? foregroundColor;
  final double? spacing;
  final bool loading;

  /// 禁用时仍保持原底色/前景色（例如下载进度按钮）。
  final bool keepColorsWhenDisabled;

  /// 按钮底层的附加内容（如下载进度填充），铺满整个胶囊。
  final Widget? background;

  /// 内容对齐方式；按钮拉满宽度时传 [Alignment.center]。
  final AlignmentGeometry contentAlignment;

  const AnimatedButton({
    super.key,
    this.onTap,
    this.icon,
    this.label,
    this.labelPrefix,
    this.hoverIcon,
    this.enableScaleAnimation = true,
    // 默认档跟内层 StateTransitionAnimation 同一条：手写的 400ms 会把内层已经
    // 收好的 emphasis 顶掉，两处必须是一个数，否则同一动作两页不同速。
    this.animationDuration = AppMotion.emphasis,
    this.variant = AnimatedButtonVariant.primary,
    this.height,
    this.padding,
    this.decoration,
    this.textStyle,
    this.iconSize,
    this.iconColor,
    this.backgroundColor,
    this.foregroundColor,
    this.spacing,
    this.loading = false,
    this.keepColorsWhenDisabled = false,
    this.background,
    this.contentAlignment = Alignment.center,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final preset = AppTheme.accentPresetObs.value;

    // 先按档位取色，再允许调用方覆盖。
    Color fill;
    Color ink;
    switch (variant) {
      case AnimatedButtonVariant.primary:
        fill = preset.buttonFor(s.isDark);
        ink = preset.buttonOnFor(s.isDark);
      case AnimatedButtonVariant.secondary:
        fill = s.accentContainer;
        ink = s.accentText;
      case AnimatedButtonVariant.danger:
        fill = s.danger.color;
        ink = s.onStatusBadge;
      case AnimatedButtonVariant.dangerTonal:
        fill = s.danger.container;
        ink = s.danger.onContainer;
    }
    fill = backgroundColor ?? fill;
    ink = foregroundColor ?? ink;

    final interactive = onTap != null && !loading;
    if (!interactive && !keepColorsWhenDisabled) {
      // 与主题禁用按钮同口径：半透明墨色底 + 禁用文字角色。
      fill = s.textPrimary.withValues(alpha: 0.12);
      ink = s.textDisabled;
    }

    final resolvedDecoration =
        decoration ??
        BoxDecoration(
          color: fill,
          borderRadius: m.radiusControl,
          border:
              variant == AnimatedButtonVariant.secondary &&
                  backgroundColor == null
              ? Border.all(
                  color: s.accentContainerBorder,
                  width: m.strokeHairline,
                )
              : null,
        );

    final resolvedTextStyle =
        textStyle ??
        AppTextStyles.role(
          context,
          fontSize: m.fontSize13,
          color: ink,
          weight: FontWeight.w500,
          height: 1.2,
          letterSpacing: 0.2,
        );

    final cursor = loading
        ? SystemMouseCursors.noDrop
        : (onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click);

    return MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: interactive ? onTap : null,
        child: Semantics(
          button: true,
          enabled: interactive,
          child: StateTransitionAnimation(
            icon: icon,
            label: label,
            labelPrefix: labelPrefix,
            hoverIcon: hoverIcon,
            enableScaleAnimation: enableScaleAnimation,
            animationDuration: animationDuration,
            height: height ?? m.kSpace44,
            padding:
                padding ??
                EdgeInsets.symmetric(
                  horizontal: m.kSpace18,
                  vertical: m.kSpace10,
                ),
            decoration: resolvedDecoration,
            textStyle: resolvedTextStyle,
            iconSize: iconSize ?? m.iconSize18,
            spacing: spacing ?? m.kSpace8,
            iconColor: iconColor ?? ink,
            loading: loading,
            background: background,
            contentAlignment: contentAlignment,
          ),
        ),
      ),
    );
  }
}
