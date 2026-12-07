import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';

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
SmartContextMenuItem buildMediaCardMenuAction(MediaCardMenuAction action) {
  return SmartContextMenuItem.simple(
    id: action.id,
    title: action.label,
    isDestructive: action.destructive,
    leading: SizedBox(
      width: appMetrics.iconSize16 + appMetrics.kSpace8,
      child: action.selected
          ? DrawIcon(StrokeIcons.check,
              size: appMetrics.iconSize16, trigger: StrokeTrigger.none)
          : action.icon == null
              ? null
              : DrawIcon(action.icon!,
                  size: appMetrics.iconSize16, trigger: StrokeTrigger.none),
    ),
    onTap: action.onTap,
  );
}

/// 危险操作分组前的分隔。
SmartContextMenuItem mediaCardMenuDivider(String id) {
  return SmartContextMenuItem.separator(id: id);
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
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final config = SmartContextMenuConfig(
      activationMode: mediaCardIsMobile
          ? SmartContextMenuActivationMode.longPress
          : SmartContextMenuActivationMode.manual,
      menuWidth: scaleW(232),
      menuHeightFactor: 0.68,
      menuGap: m.kSpace10,
      screenPadding: EdgeInsets.all(m.kSpace12),
      labels: const SmartContextMenuLabels(
          back: '返回',
          retry: '重试',
          loading: '加载中…',
          error: '加载失败',
          empty: '暂无项目'),
      style: SmartContextMenuStyle(
        menuColor: s.glassPanelTint,
        borderColor: s.glassBorder,
        borderRadius: m.radius16,
        menuBlur: SmartContextMenuBlur.medium,
        backgroundBlur: SmartContextMenuBlur.small,
        backButtonStyle: SmartContextMenuBackButtonStyle(
          blur: SmartContextMenuBlur.medium,
          foregroundColor: s.textPrimary,
          titleStyle: AppTextStyles.role(
            context,
            fontSize: m.fontSize13,
            weight: FontWeight.w600,
            color: s.textPrimary,
          ),
        ),
        backgroundColor: s.scrim.withValues(alpha: 0.28),
        destructiveColor: s.danger.color,
        disabledForegroundColor: s.textDisabled,
        dividerColor: s.hairline,
        separatorColor: s.hairline,
        highlightColor: s.surfaceHover,
        defaultIconColor: s.textSecondary,
        itemPadding:
            EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace6),
        itemChildrenGap: m.kSpace10,
        separatorThickness: m.kSpace8,
        titleStyle: AppTextStyles.role(
          context,
          fontSize: m.fontSize13,
          weight: FontWeight.w500,
          height: 1.25,
          color: s.textPrimary,
        ),
      ),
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
