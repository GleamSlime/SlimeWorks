import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';

/// 本地与远程阅读器共用的 RK 风格顶部导航。
class ReaderTopBar extends StatelessWidget {
  const ReaderTopBar({
    super.key,
    this.backgroundColor,
    this.title,
    this.onTitlePressed,
    this.onBackPressed,
    this.onBookmarkPressed,
    this.isBookmarked = false,
    this.onFloatWindowPressed,
    this.hideFavorite = false,
    this.onMorePressed,
  });

  final Color? backgroundColor;
  final String? title;
  final VoidCallback? onTitlePressed;
  final VoidCallback? onBackPressed;
  final VoidCallback? onBookmarkPressed;
  final bool isBookmarked;
  final VoidCallback? onFloatWindowPressed;
  final bool hideFavorite;
  final VoidCallback? onMorePressed;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;

    return Material(
      color: backgroundColor ?? semantic.surface,
      elevation: 0,
      child: SizedBox(
        height: ReaderMobileLayout.topBarHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16),
          child: IconTheme(
            data: IconTheme.of(
              context,
            ).copyWith(color: semantic.textPrimary, size: metrics.iconSize20),
            child: Row(
              children: [
                _iconButton(
                  icon: StrokeIcons.arrowBack,
                  tooltip: '返回',
                  onPressed: onBackPressed,
                  size: metrics.kSpace44,
                ),
                if (title == null)
                  const Spacer()
                else
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onTitlePressed,
                      // 热区必须铺满 AppBar 剩余高度：只包 Text 时，
                      // 用户点在标题上方/下方 10px 都会被判为没点中。
                      child: SizedBox.expand(
                        child: Center(
                          child: Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: semantic.textPrimary,
                              fontSize: metrics.fontSize16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!hideFavorite)
                      _iconButton(
                        icon: isBookmarked
                            ? StrokeIcons.favorite
                            : StrokeIcons.favoriteBorder,
                        tooltip: isBookmarked ? '取消收藏' : '收藏',
                        onPressed: onBookmarkPressed,
                        color: isBookmarked ? semantic.accent : null,
                        iconWidget: AnimatedSwitcher(
                          duration: AppMotion.fast,
                          switchInCurve: AppMotion.decelerate,
                          switchOutCurve: AppMotion.accelerate,
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(scale: animation, child: child),
                          child: DrawIcon(
                            isBookmarked
                                ? StrokeIcons.favorite
                                : StrokeIcons.favoriteBorder,
                            key: ValueKey<bool>(isBookmarked),
                            color: isBookmarked ? semantic.accent : null,
                          ),
                        ),
                        size: metrics.kSpace44,
                      ),
                    if (onFloatWindowPressed != null) ...[
                      if (!hideFavorite) SizedBox(width: metrics.kSpace8),
                      _iconButton(
                        icon: StrokeIcons.moreHoriz,
                        tooltip: '悬浮窗阅读',
                        onPressed: onFloatWindowPressed,
                        size: metrics.kSpace44,
                        iconWidget: const Icon(Icons.picture_in_picture_alt),
                      ),
                    ],
                    SizedBox(width: metrics.kSpace16),
                    _iconButton(
                      icon: StrokeIcons.moreHoriz,
                      tooltip: '更多',
                      onPressed: onMorePressed,
                      size: metrics.kSpace44,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconButton({
    required StrokeIcon icon,
    required String tooltip,
    required VoidCallback? onPressed,
    required double size,
    Color? color,
    Widget? iconWidget,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      icon: iconWidget ?? DrawIcon(icon, color: color),
    );
  }
}

/// 本地与远程阅读器共用的 RK 风格底部导航。
class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    this.backgroundColor,
    this.onCatalogPressed,
    this.onAiPointsPressed,
    this.onNotesPressed,
    this.onExplainPressed,
    this.onSettingsPressed,
    this.selectedIndex = -1,
    this.trailing,
  });

  final Color? backgroundColor;
  final VoidCallback? onCatalogPressed;
  final VoidCallback? onAiPointsPressed;
  final VoidCallback? onNotesPressed;

  /// 非空时在笔记与设置之间显示“讲解”。
  final VoidCallback? onExplainPressed;
  final VoidCallback? onSettingsPressed;

  /// 当前显示项的索引；未显示“讲解”时按四项索引传入。
  final int selectedIndex;

  /// 贴在底栏右侧的附加控件（例如内嵌的页码/翻页胶囊）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final items = <({StrokeIcon icon, String label, VoidCallback? onTap})>[
      (icon: StrokeIcons.menuBook, label: '目录', onTap: onCatalogPressed),
      if (onAiPointsPressed != null)
        (
          icon: StrokeIcons.autoAwesome,
          label: 'AI要点',
          onTap: onAiPointsPressed,
        ),
      (icon: StrokeIcons.note, label: '笔记', onTap: onNotesPressed),
      if (onExplainPressed != null)
        (
          icon: StrokeIcons.recordVoiceOver,
          label: '讲解',
          onTap: onExplainPressed,
        ),
      (icon: StrokeIcons.settings, label: '设置', onTap: onSettingsPressed),
    ];

    return Material(
      color: backgroundColor ?? semantic.surface,
      elevation: 0,
      child: Container(
        height:
            ReaderMobileLayout.bottomBarHeight +
            MediaQuery.paddingOf(context).bottom,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).dividerColor.withValues(alpha: 0.25),
              width: metrics.strokeUltraThin,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < items.length; index++)
                Expanded(
                  child: _buildMenuItem(
                    context,
                    items[index],
                    selected: selectedIndex == index,
                  ),
                ),
              if (trailing != null)
                Padding(
                  padding: EdgeInsets.only(
                    top: metrics.kSpace8,
                    right: metrics.kSpace8,
                  ),
                  child: trailing!,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenuItem(
    BuildContext context,
    ({StrokeIcon icon, String label, VoidCallback? onTap}) item, {
    required bool selected,
  }) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final color = selected ? semantic.accent : semantic.textPrimary;

    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: item.onTap,
        child: Padding(
          padding: EdgeInsets.only(top: metrics.kSpace10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(item.icon, size: metrics.iconSize20, color: color),
              SizedBox(height: metrics.kSpace4),
              Text(
                item.label,
                maxLines: 1,
                style: TextStyle(
                  color: color,
                  fontSize: metrics.fontSize12,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderImmersiveSystemUi extends StatefulWidget {
  const ReaderImmersiveSystemUi({
    super.key,
    required this.immersive,
    required this.child,
  });

  final bool immersive;
  final Widget child;

  @override
  State<ReaderImmersiveSystemUi> createState() =>
      _ReaderImmersiveSystemUiState();
}

class _ReaderImmersiveSystemUiState extends State<ReaderImmersiveSystemUi> {
  bool _changedSystemUi = false;

  bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _apply(widget.immersive);
  }

  @override
  void didUpdateWidget(ReaderImmersiveSystemUi oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.immersive != widget.immersive) {
      _apply(widget.immersive);
    }
  }

  void _apply(bool immersive) {
    if (!_isMobile) return;
    _changedSystemUi = true;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
  }

  @override
  void dispose() {
    if (_changedSystemUi) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
        overlays: SystemUiOverlay.values,
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 沉浸模式工具栏覆盖层：顶部上滑、底部下滑，并同步淡入淡出。
class ReaderImmersiveOverlay extends StatelessWidget {
  const ReaderImmersiveOverlay({
    super.key,
    required this.visible,
    this.top,
    this.bottom,
  });

  final bool visible;
  final Widget? top;
  final Widget? bottom;

  static const _duration = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: _duration,
          curve: AppMotion.decelerate,
          child: SizedBox.expand(
            child: Stack(
              children: [
                if (top != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedSlide(
                      offset: visible ? Offset.zero : const Offset(0, -1),
                      duration: _duration,
                      curve: AppMotion.decelerate,
                      child: top,
                    ),
                  ),
                if (bottom != null)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedSlide(
                      offset: visible ? Offset.zero : const Offset(0, 1),
                      duration: _duration,
                      curve: AppMotion.decelerate,
                      child: bottom,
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

/// 阅读页左右边缘返回手势。
///
/// 阅读页本身占满了页面并拦截了水平拖拽（翻页），系统级边缘返回在部分平台
/// 会被吞掉。这里在左右两侧各留一条竖直手势带：
/// - 左边缘向右滑；
/// - 右边缘向左滑；
/// 任一方向超过阈值都会退出阅读、回到书库列表。
class ReaderEdgeBackGesture extends StatefulWidget {
  const ReaderEdgeBackGesture({
    super.key,
    required this.onBack,
    required this.fromLeft,
    this.width = 28,
  });

  final VoidCallback onBack;
  final bool fromLeft;
  final double width;

  @override
  State<ReaderEdgeBackGesture> createState() => _ReaderEdgeBackGestureState();
}

class _ReaderEdgeBackGestureState extends State<ReaderEdgeBackGesture> {
  double _dragDx = 0;

  bool _shouldGoBack(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final travel = widget.fromLeft ? _dragDx : -_dragDx;
    final velocityToEdge = widget.fromLeft ? velocity : -velocity;
    return travel > scaleW(36) || velocityToEdge > 500;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: scaleW(widget.width),
      height: double.infinity,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _dragDx = 0,
        onHorizontalDragUpdate: (details) => _dragDx += details.delta.dx,
        onHorizontalDragEnd: (details) {
          if (_shouldGoBack(details)) widget.onBack();
          _dragDx = 0;
        },
        onHorizontalDragCancel: () => _dragDx = 0,
      ),
    );
  }
}

/// 在内容中央 15% 高度区域监听轻点，不抢占正文的手势与文本选择。
class ReaderCenterTapRegion extends StatefulWidget {
  const ReaderCenterTapRegion({
    super.key,
    required this.child,
    required this.onTap,
  });

  final Widget child;
  final VoidCallback onTap;

  @override
  State<ReaderCenterTapRegion> createState() => _ReaderCenterTapRegionState();
}

class _ReaderCenterTapRegionState extends State<ReaderCenterTapRegion> {
  static const _heightFraction = 0.15;
  static const _widthFraction = 0.15;

  Offset? _downPosition;
  final Set<int> _annotationPointers = <int>{};

  bool _onAnnotationPointer(ReaderAnnotationPointerNotification notification) {
    _annotationPointers.add(notification.pointer);
    return false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _downPosition = event.localPosition;
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (_annotationPointers.remove(event.pointer)) return;
    final down = _downPosition;
    _downPosition = null;
    if (down != null && (event.localPosition - down).distance <= kTouchSlop) {
      widget.onTap();
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _annotationPointers.remove(event.pointer);
    _downPosition = null;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ReaderAnnotationPointerNotification>(
      onNotification: _onAnnotationPointer,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          if (!height.isFinite || height <= 0) return widget.child;

          return SizedBox.expand(
            child: Stack(
              children: [
                widget.child,
                Positioned(
                  top: height * ((1 - _heightFraction) / 2),
                  height: height * _heightFraction,
                  left: width * ((1 - _widthFraction) / 2),
                  width: width * _widthFraction,
                  child: Semantics(
                    button: true,
                    label: '切换阅读工具栏',
                    onTap: widget.onTap,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: _handlePointerDown,
                      onPointerUp: _handlePointerUp,
                      onPointerCancel: _handlePointerCancel,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
