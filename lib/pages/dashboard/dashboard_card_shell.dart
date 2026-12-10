import 'package:material_ui/material_ui.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/dashboard/dashboard_context_menu.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';

/// 卡片在当前分区中的位置与可用空间。
class DashboardCardPlacement {
  const DashboardCardPlacement({
    required this.width,
    required this.height,
    required this.size,
    required this.compact,
  });

  final double width;
  final double height;
  final DashboardWidgetSize size;
  final bool compact;

  /// 小卡、窄高卡和实际空间不足的单行卡优先保留核心数值。
  /// 不能只看屏幕断点：平板窗口会使用移动设计稿缩放，桌面网格中的
  /// 默认卡也可能只有约 180px 宽、122px 高。
  bool get minimal =>
      size == DashboardWidgetSize.small ||
      size == DashboardWidgetSize.tall ||
      compact ||
      (height < 200 && width < 280);

  /// 单行高度的卡片不展示长篇描述；两行高度才展示说明。
  bool get showDescription => height >= 190 && !minimal;

  /// 高度不足以容纳标题和图表时不绘制趋势，避免 Expanded 被压成负数。
  bool get showHistory => height >= 150 && width >= 220 && !minimal;
}

/// 编辑态右上角操作区：智能菜单与移除。
///
/// 整卡任意非按钮区域均可长按拖动；这里的按钮位于 Draggable 子树之外，
/// 点击移除或打开菜单不会同时启动拖拽。
class DashboardEditControls extends StatelessWidget {
  const DashboardEditControls({
    super.key,
    required this.widgetId,
    required this.title,
    required this.onRemove,
  });

  final String widgetId;
  final String title;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Material(
      color: s.surface.withValues(alpha: 0.94),
      shape: StadiumBorder(side: BorderSide(color: s.accentContainerBorder)),
      elevation: 2,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Builder(
            builder: (buttonContext) => _ControlButton(
              key: ValueKey('dashboard-menu-$widgetId'),
              tooltip: '$title尺寸与分区',
              onTap: () => SmartContextMenu.of(buttonContext).open(),
              icon: DrawIcon(
                StrokeIcons.moreHoriz,
                size: m.iconSize16,
                color: s.textSecondary,
              ),
            ),
          ),
          _ControlButton(
            key: ValueKey('dashboard-remove-$widgetId'),
            tooltip: '移除$title',
            onTap: onRemove,
            icon: DrawIcon(
              StrokeIcons.close,
              size: m.iconSize16,
              color: s.danger.color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    super.key,
    required this.onTap,
    required this.tooltip,
    required this.icon,
  });

  final VoidCallback onTap;
  final String tooltip;
  final Widget icon;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 16,
        child: Padding(
          padding: EdgeInsets.all(AppTheme.metrics.kSpace6),
          child: icon,
        ),
      ),
    );
  }
}

/// 卡片右键/长按菜单的构建入口；菜单项由页面按当前文档生成。
class DashboardCardMenuAnchor extends StatelessWidget {
  const DashboardCardMenuAnchor({
    super.key,
    required this.items,
    required this.child,
    this.onOpenChanged,
    this.gestureActivation = true,
  });

  final List<SmartContextMenuItem> items;
  final Widget child;
  final ValueChanged<bool>? onOpenChanged;
  final bool gestureActivation;

  @override
  Widget build(BuildContext context) {
    return DashboardCardContextMenu(
      items: items,
      onOpenChanged: onOpenChanged,
      gestureActivation: gestureActivation,
      child: child,
    );
  }
}
