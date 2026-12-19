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

/// 全局统一胶囊页签条。
///
/// 选中走强调容器，悬停/按下走圆角水洗层；支持受控选中项或 [TabController]，
/// 长标签行横向滚动不换行，工具栏中请用 [preferredHeight] 预留高度避免裁字。
class AppPillTabBar extends StatelessWidget {
  const AppPillTabBar({
    super.key,
    required this.items,
    this.selectedIndex,
    this.onSelected,
    this.controller,
    this.padding,
    this.dense = false,
    this.expand = false,
    this.framed = true,
    this.decoration,
  }) : assert(
         controller != null || (selectedIndex != null && onSelected != null),
         '必须提供 controller，或同时提供 selectedIndex 与 onSelected',
       );

  final List<AppTabItem> items;

  /// 受控选中下标；与 [controller] 二选一。
  final int? selectedIndex;

  /// 点击页签回调；使用 [controller] 时可选。
  final ValueChanged<int>? onSelected;

  /// 与 [TabController] 绑定时自动跟随滑动/切换更新选中态。
  final TabController? controller;

  final EdgeInsetsGeometry? padding;

  /// 紧凑档：用于侧栏等受限高度场景。
  final bool dense;

  /// 是否让各页签等分可用宽度（侧栏切换条使用）。
  final bool expand;

  /// 是否绘制外层胶囊底板；关闭后只保留页签项。
  final bool framed;

  /// 自定义外层底板装饰；不传时按 [framed] 使用全局玻璃胶囊。
  final BoxDecoration? decoration;

  /// 计算不裁字的推荐容器高度，供顶栏/工具栏预留空间。
  static double preferredHeight(
    BuildContext context, {
    bool dense = false,
    bool framed = true,
  }) {
    final m = AppTheme.metrics;
    final double baseFont = dense ? m.fontSize11 : m.fontSize13;
    final double lineHeight = dense ? 1.2 : 1.3;
    final double scaledFont =
        MediaQuery.maybeTextScalerOf(context)?.scale(baseFont) ?? baseFont;
    final double barPadding = framed ? (dense ? m.kSpace2 * 2 : m.kSpace4 * 2) : 0;
    final double itemPadding = dense ? m.kSpace6 * 2 : m.kSpace8 * 2;
    return barPadding + itemPadding + scaledFont * lineHeight + m.strokeHairline * 2 + 2;
  }

  @override
  Widget build(BuildContext context) {
    final Widget bar = controller != null
        ? AnimatedBuilder(
            animation: controller!,
            builder: (BuildContext context, _) => _buildBar(context, controller!.index),
          )
        : _buildBar(context, selectedIndex ?? 0);
    return padding == null ? bar : Padding(padding: padding!, child: bar);
  }

  /// 点击后回调并驱动 [TabController] 切换。
  void _handleTap(int index) {
    onSelected?.call(index);
    final TabController? tabController = controller;
    if (tabController != null && tabController.index != index) {
      tabController.animateTo(index, duration: AppMotion.base, curve: AppMotion.standard);
    }
  }

  /// 组装胶囊底板与页签项。
  Widget _buildBar(BuildContext context, int activeIndex) {
    final m = AppTheme.metrics;
    final BoxDecoration barDecoration =
        decoration ??
        (framed
            ? AppCard.glassDecoration(context, borderRadius: m.radiusPill)
            : const BoxDecoration());
    final EdgeInsetsGeometry barPadding = framed
        ? EdgeInsets.all(dense ? m.kSpace2 : m.kSpace4)
        : EdgeInsets.zero;

    final List<Widget> children = <Widget>[];
    for (int i = 0; i < items.length; i++) {
      if (i > 0) children.add(SizedBox(width: m.kSpace4));
      final Widget button = _AppPillTabButton(
        item: items[i],
        selected: i == activeIndex,
        dense: dense,
        expand: expand,
        onTap: () => _handleTap(i),
      );
      children.add(expand ? Expanded(child: button) : button);
    }

    final Widget content = expand
        ? Row(children: children)
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: children),
          );

    return Container(
      decoration: barDecoration,
      padding: barPadding,
      child: content,
    );
  }
}

class _AppPillTabButton extends StatefulWidget {
  const _AppPillTabButton({
    required this.item,
    required this.selected,
    required this.dense,
    required this.expand,
    required this.onTap,
  });

  final AppTabItem item;
  final bool selected;
  final bool dense;
  final bool expand;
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
        : (_hovered || _pressed)
        ? s.textPrimary
        : s.textSecondary;
    final Color borderColor = selected ? s.accentContainerBorder : Colors.transparent;
    final double iconSize = widget.dense ? m.iconSize14 : m.iconSize16;
    final double fontSize = widget.dense ? m.fontSize11 : m.fontSize13;
    final double lineHeight = widget.dense ? 1.2 : 1.3;
    final EdgeInsetsGeometry itemPadding = widget.dense
        ? EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6)
        : EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace8);

    // 字重不随选中态变化，保证选中与悬停的高亮层尺寸、位置完全一致。
    final TextStyle textStyle = AppTextStyles.role(
      context,
      fontSize: fontSize,
      weight: FontWeight.w500,
      color: foreground,
      height: lineHeight,
    ).copyWith(decoration: TextDecoration.none);

    final Widget label = Text(
      widget.item.label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: textStyle,
    );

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
            padding: itemPadding,
            decoration: BoxDecoration(
              color: background,
              borderRadius: m.radiusPill,
              border: Border.all(
                color: borderColor,
                width: m.strokeHairline,
              ),
            ),
            child: Row(
              mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment:
                  widget.expand ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: <Widget>[
                if (widget.item.icon != null) ...<Widget>[
                  DrawIcon(
                    widget.item.icon!,
                    size: iconSize,
                    color: foreground,
                  ),
                  SizedBox(width: m.kSpace6),
                ],
                if (widget.expand) Flexible(child: label) else label,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
