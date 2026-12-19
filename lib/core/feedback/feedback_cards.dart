import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/glass_surface.dart';

import 'feedback_center.dart';

/// 反馈色调到语义色与图标的映射。
class FeedbackPalette {
  const FeedbackPalette(this.color, this.icon);

  final Color color;
  final StrokeIcon icon;

  static FeedbackPalette of(BuildContext context, FeedbackTone tone) {
    final s = AppSemantic.of(context);
    switch (tone) {
      case FeedbackTone.success:
        return FeedbackPalette(s.success.color, StrokeIcons.checkCircle);
      case FeedbackTone.error:
        return FeedbackPalette(s.danger.color, StrokeIcons.errorOutline);
      case FeedbackTone.warning:
        return FeedbackPalette(s.warning.color, StrokeIcons.warning);
      case FeedbackTone.info:
        return FeedbackPalette(s.info.color, StrokeIcons.infoOutline);
      case FeedbackTone.neutral:
        return FeedbackPalette(s.neutral.color, StrokeIcons.assetTopBarNotice);
    }
  }
}

/// 全局或局部 Toast 卡片。
class FeedbackToastCard extends StatefulWidget {
  const FeedbackToastCard({
    super.key,
    required this.toast,
    required this.center,
  });

  final FeedbackToast toast;
  final FeedbackCenter center;

  @override
  State<FeedbackToastCard> createState() => _FeedbackToastCardState();
}

class _FeedbackToastCardState extends State<FeedbackToastCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final palette = FeedbackPalette.of(context, widget.toast.tone);
    final toast = widget.toast;

    return MouseRegion(
      onEnter: (_) {
        if (!mounted) return;
        setState(() => _hovered = true);
        widget.center.pauseToast(toast.id);
      },
      onExit: (_) {
        if (!mounted) return;
        setState(() => _hovered = false);
        widget.center.resumeToast(toast.id);
      },
      child: Focus(
        onFocusChange: (focused) {
          if (focused) {
            widget.center.pauseToast(toast.id);
          } else if (!_hovered) {
            widget.center.resumeToast(toast.id);
          }
        },
        child: GlassSurface(
          borderRadius: m.radiusCard,
          padding: EdgeInsets.fromLTRB(
            m.kSpace12,
            m.kSpace10,
            m.kSpace8,
            m.kSpace10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              FeedbackStatusIcon(palette: palette),
              SizedBox(width: m.kSpace8),
              Flexible(
                child: Column(
                  key: ValueKey('toast-text-${toast.id}'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: toast.title,
                        children: [
                          if (toast.repeatCount > 1)
                            TextSpan(
                              text: '  ×${toast.repeatCount}',
                              style: AppTextStyles.caption(context),
                            ),
                        ],
                      ),
                      style: AppTextStyles.rowTitle(context)
                          .copyWith(fontSize: m.fontSize12),
                    ),
                    if (toast.body != null) ...[
                      SizedBox(height: m.kSpace2),
                      Text(
                        toast.body!,
                        style: AppTextStyles.caption(context)
                            .copyWith(color: s.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              if (toast.action != null)
                FeedbackCompactAction(
                  key: ValueKey('toast-action-${toast.id}'),
                  label: toast.action!.label,
                  onTap: () async {
                    widget.center.dismissToast(toast.id);
                    await toast.action!.onPressed?.call();
                  },
                ),
              FeedbackIconButton(
                keyValue: 'toast-close-${toast.id}',
                tooltip: '关闭提示',
                icon: StrokeIcons.close,
                onTap: () => widget.center.dismissToast(toast.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 全局或局部 Message 卡片。
class FeedbackMessageCard extends StatelessWidget {
  const FeedbackMessageCard({
    super.key,
    required this.message,
    required this.global,
    required this.onClose,
  });

  final FeedbackMessage message;
  final bool global;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final palette = FeedbackPalette.of(context, message.tone);

    return GlassSurface(
      borderRadius: m.radiusCard,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FeedbackStatusIcon(palette: palette),
          SizedBox(width: m.kSpace8),
          Flexible(
            child: Column(
              key: ValueKey('message-text-${message.key}'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        message.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.rowTitle(context)
                            .copyWith(fontSize: m.fontSize12),
                      ),
                    ),
                    if (global && message.body != null) ...[
                      SizedBox(width: m.kSpace8),
                      Flexible(
                        child: Text(
                          message.body!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption(context)
                              .copyWith(color: s.textSecondary),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!global && message.body != null)
                  Padding(
                    padding: EdgeInsets.only(top: m.kSpace2),
                    child: Text(
                      message.body!,
                      style: AppTextStyles.caption(context),
                    ),
                  ),
              ],
            ),
          ),
          for (final action in message.actions)
            FeedbackCompactAction(
              key: ValueKey('message-action-${message.key}-${action.id}'),
              label: action.label,
              onTap: () => action.onPressed?.call(),
            ),
          if (message.dismissible)
            FeedbackIconButton(
              keyValue: 'message-close-${message.key}',
              tooltip: '关闭消息',
              icon: StrokeIcons.close,
              onTap: onClose,
            ),
        ],
      ),
    );
  }
}

/// 反馈状态图标底座。
class FeedbackStatusIcon extends StatelessWidget {
  const FeedbackStatusIcon({super.key, required this.palette});

  final FeedbackPalette palette;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      width: scaleW(24),
      height: scaleW(24),
      decoration: BoxDecoration(
        color: palette.color.withValues(alpha: .12),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: DrawIcon(
        palette.icon,
        size: m.iconSize14,
        color: palette.color,
        trigger: StrokeTrigger.appear,
      ),
    );
  }
}

/// 提示卡片内的紧凑胶囊操作按钮。
class FeedbackCompactAction extends StatelessWidget {
  const FeedbackCompactAction({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.only(left: m.kSpace6),
      child: Material(
        color: s.accentContainer,
        borderRadius: m.radiusPill,
        child: InkWell(
          borderRadius: m.radiusPill,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace8,
              vertical: m.kSpace4,
            ),
            child: Text(
              label,
              style: AppTextStyles.caption(context)
                  .copyWith(color: s.accentText, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}

/// 提示卡片右上角的图标关闭按钮。
class FeedbackIconButton extends StatelessWidget {
  const FeedbackIconButton({
    super.key,
    required this.keyValue,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String keyValue;
  final String tooltip;
  final StrokeIcon icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: ValueKey(keyValue),
      tooltip: tooltip,
      onPressed: onTap,
      icon: DrawIcon(
        icon,
        size: AppTheme.metrics.iconSize13,
        trigger: StrokeTrigger.press,
      ),
      visualDensity: VisualDensity.compact,
      constraints: BoxConstraints.tightFor(
        width: scaleW(26),
        height: scaleW(26),
      ),
      padding: EdgeInsets.zero,
    );
  }
}

/// 折叠提示数量按钮。
class FeedbackFoldedButton extends StatelessWidget {
  const FeedbackFoldedButton({
    super.key,
    required this.count,
    required this.label,
    required this.onTap,
  });

  final int count;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(
          horizontal: scaleW(10),
          vertical: scaleW(4),
        ),
        backgroundColor: s.glassTint,
        shape: RoundedRectangleBorder(
          borderRadius: AppTheme.metrics.radiusPill,
        ),
      ),
      child: Text('+$count $label', style: AppTextStyles.caption(context)),
    );
  }
}
