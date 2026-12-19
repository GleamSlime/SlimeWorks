import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 业务内菜单通用行：与全局侧栏一致的圆角、hover 水洗和选中卡片态。
///
/// 播放器播放列表与备忘录目录树共用这一份实现，避免两套业务菜单视觉漂移。
class SidebarBusinessMenuRow extends StatefulWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool selected;
  final bool dense;
  final Color? titleColor;
  final double? fontSize;
  final FontWeight? fontWeight;
  final VoidCallback? onTap;

  const SidebarBusinessMenuRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.dense = false,
    this.titleColor,
    this.fontSize,
    this.fontWeight,
    this.onTap,
  });

  @override
  State<SidebarBusinessMenuRow> createState() => _SidebarBusinessMenuRowState();
}

class _SidebarBusinessMenuRowState extends State<SidebarBusinessMenuRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          margin: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace2),
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace12,
            vertical: widget.dense ? m.kSpace6 : m.kSpace8,
          ),
          decoration: BoxDecoration(
            color: widget.selected
                ? s.surface
                : _hovering
                ? s.surfaceHover
                : Colors.transparent,
            borderRadius: m.radiusControl,
            border: Border.all(
              color: widget.selected ? s.hairline : Colors.transparent,
              width: m.strokeHairline,
            ),
            boxShadow: widget.selected
                ? [
                    BoxShadow(
                      color: s.shadowKey,
                      blurRadius: scaleW(8),
                      offset: Offset(0, scaleW(2)),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              widget.leading,
              SizedBox(width: m.kSpace8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      style: AppTextStyles.rowTitle(context).copyWith(
                        fontSize: widget.fontSize ?? m.fontSize12,
                        fontWeight: widget.fontWeight ?? FontWeight.w500,
                        color: widget.titleColor ??
                            (widget.selected ? s.accentText : s.textPrimary),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.subtitle != null)
                      Padding(
                        padding: EdgeInsets.only(top: m.kSpace2),
                        child: Text(
                          widget.subtitle!,
                          style: AppTextStyles.caption(context).copyWith(
                            color: widget.selected ? s.accentText : s.textTertiary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.trailing != null) ...[
                SizedBox(width: m.kSpace4),
                widget.trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
