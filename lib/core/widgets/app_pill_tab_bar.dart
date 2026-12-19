import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 单个页签项：文字 + 可选图标。
class AppTabItem {
  const AppTabItem({required this.label, this.icon, this.key});

  final String label;
  final StrokeIcon? icon;
  final Key? key;
}

/// 应用统一胶囊页签条。
///
/// 选中与悬停都走圆角状态层（accentContainer / surfaceHover），
/// 不使用 Material TabBar 默认的矩形 hover 覆盖和底部粗分割线。
class AppPillTabBar extends StatelessWidget {
  const AppPillTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.padding,
  });

  final List<AppTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final bar = Container(
      padding: EdgeInsets.all(m.kSpace4),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radiusPill),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int i = 0; i < items.length; i++)
              _AppPillTabButton(
                item: items[i],
                selected: i == selectedIndex,
                onTap: () => onSelected(i),
              ),
          ],
        ),
      ),
    );
    return padding == null ? bar : Padding(padding: padding!, child: bar);
  }
}

class _AppPillTabButton extends StatefulWidget {
  const _AppPillTabButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final AppTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_AppPillTabButton> createState() => _AppPillTabButtonState();
}

class _AppPillTabButtonState extends State<_AppPillTabButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final bool selected = widget.selected;
    final Color background = selected
        ? s.accentContainer
        : _pressed
        ? s.surfaceActive
        : _hovered
        ? s.surfaceHover
        : Colors.transparent;
    final Color foreground = selected
        ? s.accentText
        : _hovered
        ? s.textPrimary
        : s.textSecondary;
    final Color borderColor = selected ? s.accentContainerBorder : Colors.transparent;

    return Semantics(
      button: true,
      selected: selected,
      label: widget.item.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          key: widget.item.key ?? ValueKey('app-pill-tab-${widget.item.label}'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace14,
              vertical: m.kSpace8,
            ),
            decoration: BoxDecoration(
              color: background,
              borderRadius: m.radiusPill,
              border: Border.all(
                color: borderColor,
                width: m.strokeHairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.item.icon != null) ...<Widget>[
                  DrawIcon(
                    widget.item.icon!,
                    size: m.iconSize16,
                    color: foreground,
                  ),
                  SizedBox(width: m.kSpace6),
                ],
                Text(
                  widget.item.label,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: foreground,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
