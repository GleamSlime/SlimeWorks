import 'dart:math' as math;
import 'dart:ui';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoButton, CupertinoIcons;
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
const double kMediaCardMenuWidth = 250;

/// 兼容既有子菜单调用点：菜单项内距统一走项目度量 token。
EdgeInsets get kMediaCardMenuItemPadding => EdgeInsets.symmetric(
  horizontal: AppTheme.metrics.kSpace16,
  vertical: AppTheme.metrics.kSpace12,
);

/// 兼容既有子菜单调用点：图标与文字间距统一走项目度量 token。
double get kMediaCardMenuItemChildrenGap => AppTheme.metrics.kSpace12;

/// 快捷操作气泡与卡片预览之间的空白：必须留出明确间距，不能贴住卡片。
double get kMediaQuickActionGap => AppTheme.metrics.kSpace12;

/// 一级项与字幕等二级项共用的文字样式，保留项目字体和完整中文回退。
TextStyle buildMediaCardMenuTitleStyle(
  BuildContext context, {
  required Color color,
  FontWeight weight = FontWeight.w400,
}) {
  return AppTextStyles.role(
    context,
    fontSize: AppTheme.metrics.fontSize17,
    weight: weight,
    height: 1.25,
    letterSpacing: -0.2,
    color: color,
  );
}

/// 媒体操作对应的 iOS 图标。
///
/// 仅菜单使用 Cupertino 图标；卡片封面、工具栏等仍使用项目 StrokeIcons。
IconData? _cupertinoMenuIcon(StrokeIcon icon) {
  // 生成文件里的静态常量都是同一个 StrokeIcon 实例，可用 == 稳定映射。
  if (icon == StrokeIcons.driveFileRenameOutline || icon == StrokeIcons.edit) {
    return CupertinoIcons.pencil;
  }
  if (icon == StrokeIcons.driveFileMove ||
      icon == StrokeIcons.driveFileMoveOutline ||
      icon == StrokeIcons.driveFolderUpload) {
    return CupertinoIcons.folder;
  }
  if (icon == StrokeIcons.folderOpen) return CupertinoIcons.folder_open;
  if (icon == StrokeIcons.link) return CupertinoIcons.link;
  if (icon == StrokeIcons.settingsSuggest) return CupertinoIcons.settings;
  if (icon == StrokeIcons.search) return CupertinoIcons.search;
  if (icon == StrokeIcons.download) return CupertinoIcons.cloud_download;
  if (icon == StrokeIcons.checklist) return CupertinoIcons.checkmark_square;
  if (icon == StrokeIcons.deleteOutline) return CupertinoIcons.trash;
  if (icon == StrokeIcons.deleteSweep) return CupertinoIcons.trash;
  if (icon == StrokeIcons.cloudOff) return CupertinoIcons.cloud;
  // 图片/相册类操作继续走项目 DrawIcon：Cupertino 的 photo 字形在快捷栏
  // 与玻璃底上辨识度低，甚至近似空白；项目描边图标语义与对比度更稳定。
  if (icon == StrokeIcons.recordVoiceOver) return CupertinoIcons.waveform;
  if (icon == StrokeIcons.translate) return CupertinoIcons.textformat;
  if (icon == StrokeIcons.label) return CupertinoIcons.tag;
  if (icon == StrokeIcons.infoOutline) return CupertinoIcons.info;
  if (icon == StrokeIcons.star) return CupertinoIcons.star_fill;
  if (icon == StrokeIcons.starBorder) return CupertinoIcons.star;
  if (icon == StrokeIcons.check) return CupertinoIcons.checkmark;
  return null;
}

/// 菜单图标统一使用项目 20px 图标档，不再额外加宽占位。
Widget buildMediaCardMenuLeading(StrokeIcon icon, {Color? color}) {
  final size = AppTheme.metrics.iconSize20;
  final cupertinoIcon = _cupertinoMenuIcon(icon);
  if (cupertinoIcon != null) {
    return Icon(cupertinoIcon, size: size, color: color);
  }
  return DrawIcon(icon, size: size, color: color, trigger: StrokeTrigger.none);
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
    this.isFavorited,
  });

  final String id;
  final String label;
  final VoidCallback onTap;
  final StrokeIcon? icon;
  final bool destructive;
  final bool selected;

  /// 收藏操作的两态。`favorite` / `favoriteBorder` 在图标生成后可能是同一
  /// StrokeIcon 实例，不能再用 icon == favorite 反推是否已收藏。
  final bool? isFavorited;
}

/// 把媒体卡片操作转换成 smart_context_menu 的条目。
///
/// 字幕语言这类二级菜单直接使用 [SmartContextMenuItem.submenu]，
/// 由调用方在构建菜单时提供 children。
SmartContextMenuItem buildMediaCardMenuAction(BuildContext context, MediaCardMenuAction action) {
  final s = AppSemantic.of(context);
  final m = AppTheme.metrics;
  final foreground = action.destructive
      ? s.danger.color
      : action.selected
      ? s.accentText
      : s.textPrimary;
  // 已收藏是“选中态”而不是普通操作项，实心爱心统一走主题强调色。
  final favorited = action.isFavorited ?? (action.id == 'favorite' && action.selected);
  final leadingColor = favorited ? s.accent : foreground;
  final titleStyle = buildMediaCardMenuTitleStyle(context, color: foreground);
  final leading = action.selected
      ? buildMediaCardMenuLeading(StrokeIcons.check, color: foreground)
      : action.icon == null
      ? null
      : action.id == 'favorite'
      ? Icon(
          favorited ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
          size: m.iconSize20,
          color: leadingColor,
        )
      : buildMediaCardMenuLeading(action.icon!, color: leadingColor);
  return SmartContextMenuItem.simple(
    id: action.id,
    title: action.label,
    // 危险项前景色已由 titleStyle/leading 计算；关闭 simple 自带着色，
    // 避免组件自动叠加淡红底，改由 customBuilder 使用透明背景。
    isDestructive: false,
    leading: leading,
    titleStyle: titleStyle,
    padding: EdgeInsets.zero,
    childrenGap: kMediaCardMenuItemChildrenGap,
    customBuilder: (context, state) {
      return Container(
        padding: kMediaCardMenuItemPadding,
        color: s.surface.withValues(alpha: 0.5),
        child: Row(
          children: [
            if (leading != null) ...[leading, SizedBox(width: kMediaCardMenuItemChildrenGap)],
            Expanded(
              child: Text(
                action.label,
                style: titleStyle,
                maxLines: SmartContextMenuDefaults.titleMaxLines,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    },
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
  final m = AppTheme.metrics;
  return SmartContextMenuStyle(
    // 菜单面板透明，只靠背景模糊、hairline 描边与阴影区分层级。
    menuColor: Colors.transparent,
    borderColor: s.hairline,
    borderRadius: m.radiusOverlay,
    menuShadows: s.elevation(Elevation.floating),
    menuBlur: SmartContextMenuBlur.small,
    backgroundBlur: SmartContextMenuBlur.medium,
    backButtonStyle: SmartContextMenuBackButtonStyle(
      borderRadius: BorderRadius.vertical(top: Radius.circular(m.radiusOverlay.topLeft.x)),
      foregroundColor: s.textPrimary,
      titleStyle: buildMediaCardMenuTitleStyle(
        context,
        color: s.textPrimary,
        weight: FontWeight.w600,
      ),
    ),
    destructiveColor: s.danger.color,
    dividerColor: s.hairline,
    // 分组只留透明留白，避免包默认的 8px 实色横带。
    separatorColor: Colors.transparent,
    separatorThickness: m.kSpace8,
    highlightColor: s.surfaceHover,
    defaultIconSize: m.iconSize20,
    itemPadding: kMediaCardMenuItemPadding,
    itemChildrenGap: kMediaCardMenuItemChildrenGap,
    titleStyle: buildMediaCardMenuTitleStyle(context, color: s.textPrimary),
  );
}

/// 资源库卡片的统一悬浮预览上下文菜单。
///
/// 移动端使用组件内置长按识别，保留滑到菜单项后松手执行；PC 右键由本
/// 组件转发给控制器。桌面长按是否进入多选仍由各卡片决定，避免改变既有
/// 桌面框选/多选习惯。
class MediaCardContextMenu extends StatefulWidget {
  const MediaCardContextMenu({
    super.key,
    required this.items,
    required this.child,
    required this.onPreviewTap,
    this.quickActionIds = const {},
    this.enabled = true,
  });

  final List<SmartContextMenuItem> items;
  final Widget child;
  final VoidCallback onPreviewTap;

  /// 显示在预览上方胶囊快捷栏中的操作 id。
  ///
  /// 同一个 item 同时提供图标、标题和回调，快捷栏只改变展示位置，
  /// 不复制业务动作；这些项会从下方普通列表移除。
  final Set<String> quickActionIds;

  /// 多选/拖拽等特殊交互期间关闭悬浮菜单，把长按保留给原页面。
  final bool enabled;

  @override
  State<MediaCardContextMenu> createState() => MediaCardContextMenuState();
}

class MediaCardContextMenuState extends State<MediaCardContextMenu> {
  final SmartContextMenuController _controller = SmartContextMenuController();

  /// 供卡片上的“更多”按钮等显式入口打开同一个菜单。
  void open() {
    if (!widget.enabled) return;
    _openFromSecondaryTap();
  }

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
    if (!widget.enabled) return widget.child;

    final allItems = widget.items;
    final quickItems = <SmartContextMenuSimpleItem>[];
    final listItems = <SmartContextMenuItem>[];
    for (final item in allItems) {
      if (widget.quickActionIds.contains(item.id) &&
          item is SmartContextMenuSimpleItem &&
          item.onTap != null) {
        quickItems.add(item);
      } else {
        listItems.add(item);
      }
    }

    // 没有普通列表项时组件不会打开；此时保留原列表，不能只留下预览上方的
    // 快捷栏而导致右键/长按完全无响应。
    final showQuickBar = quickItems.isNotEmpty && listItems.isNotEmpty;
    final visibleItems = showQuickBar ? listItems : allItems;
    final m = AppTheme.metrics;
    final config = SmartContextMenuConfig(
      activationMode: mediaCardIsMobile
          ? SmartContextMenuActivationMode.longPress
          : SmartContextMenuActivationMode.manual,
      menuWidth: kMediaCardMenuWidth,
      menuHeightFactor: SmartContextMenuDefaults.menuHeightFactor,
      menuGap: m.kSpace12,
      // 顶部多留一段呼吸空间，避免贴近窗口/状态栏；左右和底部保持 16。
      screenPadding: EdgeInsets.fromLTRB(m.kSpace16, m.kSpace32, m.kSpace16, m.kSpace16),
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
      onSecondaryTapDown: !mediaCardIsMobile && visibleItems.isNotEmpty
          ? (_) => _openFromSecondaryTap()
          : null,
      child: SmartContextMenu(
        controller: _controller,
        config: config,
        items: visibleItems,
        onPreviewTap: widget.onPreviewTap,
        headerSliversBuilder: showQuickBar
            ? (context, header) => [
                SliverToBoxAdapter(
                  child: Padding(
                    // 快捷栏（收藏等）与预览卡片之间留出明确空白，不能贴边；
                    // 只加底部留白，上方 Align/ScaleTransition 的锚点与对齐保持不变。
                    padding: EdgeInsets.only(bottom: kMediaQuickActionGap),
                    child: Align(
                      alignment: header.alignment,
                      child: ScaleTransition(
                        scale: header.animation.drive(CurveTween(curve: AppMotion.springCurve)),
                        alignment: Alignment(header.alignment.x, 1),
                        child: _MediaQuickActionBar(
                          items: quickItems,
                          onSelected: (item) async {
                            await header.close();
                            await item.onTap?.call();
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ]
            : null,
        child: widget.child,
      ),
    );
  }
}

/// 预览上方的高频操作胶囊，替代参考聊天场景中的表情栏。
class _MediaQuickActionBar extends StatelessWidget {
  const _MediaQuickActionBar({required this.items, required this.onSelected});

  final List<SmartContextMenuSimpleItem> items;
  final ValueChanged<SmartContextMenuSimpleItem> onSelected;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final iconSize = m.iconSize22;
    // 投影画在圆角裁剪层外，避免胶囊裁剪切平投影外缘。
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: m.radiusPill,
        boxShadow: s.elevation(Elevation.floating),
      ),
      child: ClipRRect(
        borderRadius: m.radiusPill,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: AppGlass.blurSoft, sigmaY: AppGlass.blurSoft),
          child: Container(
            width: math.min(kMediaCardMenuWidth, m.kSpace8 + items.length * m.kSpace56),
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: m.kSpace4, vertical: m.kSpace3),
            decoration: BoxDecoration(
              color: s.glassPanelTint.withAlpha(100),
              borderRadius: m.radiusPill,
              border: Border.all(color: s.glassBorder.withAlpha(50), width: m.strokeHairline),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in items)
                    Tooltip(
                      message: item.title,
                      waitDuration: const Duration(milliseconds: 350),
                      child: Semantics(
                        button: true,
                        label: item.title,
                        child: CupertinoButton(
                          key: ValueKey('media-menu-quick-${item.id}'),
                          padding: EdgeInsets.zero,
                          minimumSize: Size(m.kSpace44, m.kSpace40),
                          onPressed: () => onSelected(item),
                          child: IconTheme.merge(
                            data: IconThemeData(
                              size: iconSize,
                              color: item.isDestructive ? s.danger.color : s.textPrimary,
                            ),
                            child: item.leading ?? SizedBox(width: iconSize, height: iconSize),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
