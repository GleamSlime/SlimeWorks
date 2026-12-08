import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';

/// 菜单采用接近 iOS 上下文菜单的固定可读宽度。
///
/// 不使用 scaleW：桌面窗口缩小时，菜单不能跟着页面网格一起变成小字窄栏；
/// 可用空间不足时由组件自身收敛到屏幕边距内。
const double kMediaCardMenuWidth = 272;
const double kMediaCardMenuIconSize = 20;
const double _menuFontSize = 17;
const EdgeInsets kMediaCardMenuItemPadding = EdgeInsets.symmetric(
  horizontal: 16,
  vertical: 12,
);

/// 一级项与字幕等二级项共用的文字样式，保留项目字体和中文回退。
TextStyle buildMediaCardMenuTitleStyle(
  BuildContext context, {
  required Color color,
}) {
  return AppTextStyles.role(
    context,
    fontSize: _menuFontSize,
    weight: FontWeight.w400,
    height: 1.25,
    letterSpacing: -0.2,
    color: color,
  );
}

/// 统一图标占位，保证所有级别的标题左边缘对齐。
Widget buildMediaCardMenuLeading(StrokeIcon icon, {Color? color}) {
  return SizedBox(
    width: kMediaCardMenuIconSize + 14,
    child: DrawIcon(
      icon,
      size: kMediaCardMenuIconSize,
      color: color,
      trigger: StrokeTrigger.none,
    ),
  );
}

/// 这组卡片是否按移动端处理。
///
/// 仅在这里响应 Flutter 的平台覆盖，供 Widget 测试模拟长按；不要改变
/// 全局 [PlatformUtil.isMobile]，否则无关页面的测试平台分支也会被带动。
bool get mediaCardIsMobile {
  final platform = debugDefaultTargetPlatformOverride;
  if (platform != null) {
    return platform == TargetPlatform.iOS || platform == TargetPlatform.android;
  }
  return PlatformUtil.isMobile;
}

/// 卡片上下文菜单的一项。
///
/// [id] 在同一个菜单及其子菜单内必须唯一；固定 id 还能避免每次 build
/// 重新生成，导致智能菜单缓存的异步子菜单失效。
class MediaCardMenuAction {
  const MediaCardMenuAction({
    required this.id,
    required this.label,
    required this.onTap,
    this.icon,
    this.destructive = false,
    this.selected = false,
  });

  final String id;
  final String label;
  final VoidCallback onTap;
  final StrokeIcon? icon;
  final bool destructive;
  final bool selected;
}

/// 把媒体卡片操作转换成 smart_context_menu 的条目。
///
/// 字幕语言这类二级菜单直接使用 [SmartContextMenuItem.submenu]，
/// 由调用方在构建菜单时提供 children。
SmartContextMenuItem buildMediaCardMenuAction(
  BuildContext context,
  MediaCardMenuAction action,
) {
  final s = AppSemantic.of(context);
  final foreground = action.destructive
      ? s.danger.color
      : action.selected
          ? s.accentText
          : s.textPrimary;
  final titleStyle = buildMediaCardMenuTitleStyle(context, color: foreground);
  return SmartContextMenuItem.simple(
    id: action.id,
    title: action.label,
    // 不设置 isDestructive/tintColor：两者都会触发常驻染色背景。
    // 红色只用于文字与图标，按压时仍走统一的柔和 highlightColor。
    leading: action.selected
        ? buildMediaCardMenuLeading(StrokeIcons.check, color: foreground)
        : action.icon == null
            ? null
            : buildMediaCardMenuLeading(action.icon!, color: foreground),
    titleStyle: titleStyle,
    padding: kMediaCardMenuItemPadding,
    childrenGap: 14,
    onTap: action.onTap,
  );
}

/// 危险操作分组前的透明间隔；普通项之间不画细线，保留 iOS 式留白。
SmartContextMenuItem mediaCardMenuDivider(String id) {
  return SmartContextMenuItem.separator(id: id);
}

/// 统一的菜单视觉参数，供卡片和视觉回归测试复用。
SmartContextMenuStyle buildMediaCardMenuStyle(BuildContext context) {
  final s = AppSemantic.of(context);
  return SmartContextMenuStyle(
    menuColor: s.glassPanelTint.withValues(alpha: 0.88),
    borderColor: s.glassBorder,
    borderRadius: BorderRadius.circular(14),
    menuBlur: SmartContextMenuBlur.strong,
    backgroundBlur: SmartContextMenuBlur.medium,
    backButtonStyle: SmartContextMenuBackButtonStyle(
      blur: SmartContextMenuBlur.strong,
      foregroundColor: s.textPrimary,
      titleStyle: AppTextStyles.role(
        context,
        fontSize: _menuFontSize,
        weight: FontWeight.w600,
        color: s.textPrimary,
      ),
    ),
    backgroundColor: s.scrim.withValues(alpha: 0.24),
    destructiveColor: s.danger.color,
    disabledForegroundColor: s.textDisabled,
    dividerColor: s.hairline,
    dividersBetweenItems: false,
    separatorThickness: 8,
    separatorColor: Colors.transparent,
    highlightColor: s.surfaceHover,
    defaultIconColor: s.textSecondary,
    defaultIconSize: kMediaCardMenuIconSize,
    itemPadding: kMediaCardMenuItemPadding,
    itemChildrenGap: 14,
    titleStyle: AppTextStyles.role(
      context,
      fontSize: _menuFontSize,
      weight: FontWeight.w400,
      height: 1.25,
      letterSpacing: -0.2,
      color: s.textPrimary,
    ),
  );
}

/// 资源库卡片的统一悬浮预览上下文菜单。
///
/// 移动端使用组件内置长按识别，保留滑到菜单项后松手执行；PC 右键由本
/// 组件转发给控制器。桌面长按是否进入多选仍由各卡片决定，避免改变既有
/// 桌面框选/多选习惯。
class MediaCardContextMenu extends StatefulWidget {
  const MediaCardContextMenu(
      {super.key,
      required this.items,
      required this.child,
      required this.onPreviewTap});

  final List<SmartContextMenuItem> items;
  final Widget child;
  final VoidCallback onPreviewTap;

  @override
  State<MediaCardContextMenu> createState() => _MediaCardContextMenuState();
}

class _MediaCardContextMenuState extends State<MediaCardContextMenu> {
  final SmartContextMenuController _controller = SmartContextMenuController();

  void _openFromSecondaryTap() {
    if (widget.items.isEmpty || _controller.isOpen) return;
    _controller.open();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = SmartContextMenuConfig(
      activationMode: mediaCardIsMobile
          ? SmartContextMenuActivationMode.longPress
          : SmartContextMenuActivationMode.manual,
      menuWidth: kMediaCardMenuWidth,
      menuHeightFactor: 0.72,
      menuGap: 12,
      screenPadding: const EdgeInsets.all(12),
      labels: const SmartContextMenuLabels(
        back: '返回',
        retry: '重试',
        loading: '加载中…',
        error: '加载失败',
        empty: '暂无项目',
      ),
      style: buildMediaCardMenuStyle(context),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      // 移动端由组件统一处理长按和右键；桌面为保留长按多选使用手动模式，
      // 在这里转发右键，避免同一次 secondary down 被打开两次。
      onSecondaryTapDown: !mediaCardIsMobile && widget.items.isNotEmpty
          ? (_) => _openFromSecondaryTap()
          : null,
      child: SmartContextMenu(
        controller: _controller,
        config: config,
        items: widget.items,
        onPreviewTap: widget.onPreviewTap,
        child: widget.child,
      ),
    );
  }
}
