import 'package:material_ui/material_ui.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 概览卡片统一的智能上下文菜单。
///
/// 长按与桌面右键都由同一个组件识别，避免在卡片内部再叠一套手势；
/// 菜单项使用稳定 id，Widget 测试和无障碍节点可以直接定位。
class DashboardCardContextMenu extends StatefulWidget {
  const DashboardCardContextMenu({
    super.key,
    required this.items,
    required this.child,
    this.onOpenChanged,
    this.gestureActivation = true,
  });

  final List<SmartContextMenuItem> items;
  final Widget child;

  /// 菜单打开/关闭时通知页面，用于暂时隐藏该卡片的编辑小按钮。
  final ValueChanged<bool>? onOpenChanged;

  /// 非编辑态由组件识别长按；编辑态关闭内置长按，把拖动手势留给整卡拖拽。
  final bool gestureActivation;

  @override
  State<DashboardCardContextMenu> createState() =>
      DashboardCardContextMenuState();
}

class DashboardCardContextMenuState extends State<DashboardCardContextMenu> {
  final SmartContextMenuController _controller = SmartContextMenuController();
  bool _reportedOpen = false;

  /// 编辑态右上角“更多”按钮与卡片共用同一个菜单控制器。
  Future<void> open() => _controller.open();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleControllerChanged);
  }

  void _handleControllerChanged() {
    if (_reportedOpen == _controller.isOpen) return;
    _reportedOpen = _controller.isOpen;
    final open = _controller.isOpen;
    // 控制器可能在菜单路由构建期间同步通知，延后一帧再让页面重建。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onOpenChanged?.call(open);
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_handleControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return SmartContextMenu(
      controller: _controller,
      config: SmartContextMenuConfig(
        activationMode: widget.gestureActivation
            ? SmartContextMenuActivationMode.longPress
            : SmartContextMenuActivationMode.manual,
        menuWidth: scaleW(232),
        menuHeightFactor: SmartContextMenuDefaults.menuHeightFactor,
        menuGap: SmartContextMenuDefaults.menuGap,
        screenPadding: SmartContextMenuDefaults.screenPadding,
        labels: const SmartContextMenuLabels(
          back: '返回',
          retry: '重试',
          loading: '加载中…',
          error: '加载失败',
          empty: '暂无项目',
        ),
        style: SmartContextMenuStyle(
          menuColor: s.surfaceRaised,
          borderColor: s.hairline,
          borderRadius: SmartContextMenuDefaults.borderRadius,
          menuBlur: SmartContextMenuBlur.small,
          backgroundBlur: SmartContextMenuBlur.medium,
          backButtonStyle: SmartContextMenuBackButtonStyle(
            foregroundColor: s.textPrimary,
            titleStyle: AppTextStyles.rowTitle(context),
          ),
          destructiveColor: s.danger.color,
          dividerColor: s.hairline,
          separatorThickness: SmartContextMenuDefaults.separatorThickness,
          highlightColor: s.surfaceHover,
          defaultIconSize: m.iconSize20,
          titleStyle: AppTextStyles.rowTitle(context),
        ),
      ),
      items: widget.items,
      child: widget.child,
    );
  }
}

/// 构造普通菜单项，统一文字颜色与危险操作语义。
SmartContextMenuItem buildDashboardMenuItem(
  BuildContext context, {
  required String id,
  required String title,
  VoidCallback? onTap,
  bool selected = false,
  bool destructive = false,
  bool disabled = false,
}) {
  final s = AppSemantic.of(context);
  return SmartContextMenuItem.simple(
    id: id,
    title: title,
    isDestructive: destructive,
    isDisabled: disabled,
    leading: selected
        ? Icon(
            Icons.check,
            size: AppTheme.metrics.iconSize18,
            color: s.accentText,
          )
        : null,
    titleStyle: AppTextStyles.rowTitle(
      context,
    ).copyWith(color: destructive ? s.danger.color : null),
    onTap: onTap,
  );
}

/// 构造带子菜单的条目。
SmartContextMenuItem buildDashboardSubmenu(
  BuildContext context, {
  required String id,
  required String title,
  required List<SmartContextMenuItem> children,
}) {
  return SmartContextMenuItem.submenu(
    id: id,
    title: title,
    titleStyle: AppTextStyles.rowTitle(context),
    children: children,
  );
}
