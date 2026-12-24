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

  /// 仅在用户明确选择小尺寸或空间确实很窄时压缩辅助信息。
  /// 不能因为卡片不到 280px 宽就删掉图表和说明：窄桌面的两列布局
  /// 也会经过这里，隐藏核心内容会让卡片只剩标题和数值。
  bool get minimal =>
      size == DashboardWidgetSize.small ||
      compact ||
      (height < 140 && width < 180);

  /// 描述与底部入口按实际高度逐级收敛；默认功能卡保留完整内容。
  bool get showDescription => height >= 176 && width >= 150;

  /// 「进入」和说明是两层信息，高度只够标题时才一起收起。
  bool get showFooter => height >= 176 && width >= 140;

  /// 趋势图只需要标题行之外约 40px；不能把宽度阈值设到 220，
  /// 否则窄桌面的指标卡会全部变成空白。
  bool get showHistory => height >= 128 && width >= 120;

  /// 峰值/谷值/均值会和标题争抢横向空间，只在较宽卡片展示。
  bool get showMetricStats => !minimal && width >= 240 && height >= 136;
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
        radius: AppTheme.metrics.kSpace16,
        child: Padding(
          padding: EdgeInsets.all(AppTheme.metrics.kSpace6),
          child: icon,
        ),
      ),
    );
  }
}

/// 卡片右键/长按菜单的构建入口；菜单项由页面按当前文档生成。
class DashboardCardMenuAnchor extends StatefulWidget {
  const DashboardCardMenuAnchor({
    super.key,
    required this.items,
    required this.child,
    this.onOpenChanged,
  });

  final List<SmartContextMenuItem> items;
  final Widget child;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<DashboardCardMenuAnchor> createState() =>
      DashboardCardMenuAnchorState();
}

class DashboardCardMenuAnchorState extends State<DashboardCardMenuAnchor> {
  final GlobalKey<DashboardCardContextMenuState> _menuKey =
      GlobalKey<DashboardCardContextMenuState>();

  /// 自定义长按/右键识别器在确认不是拖拽后调用。
  Future<void> open() => _menuKey.currentState?.open() ?? Future.value();

  @override
  Widget build(BuildContext context) {
    return DashboardCardContextMenu(
      key: _menuKey,
      items: widget.items,
      onOpenChanged: widget.onOpenChanged,
      // 长按由卡片的拖拽识别器统一判定，避免 500ms 时菜单与拖拽竞争。
      gestureActivation: false,
      child: widget.child,
    );
  }
}
