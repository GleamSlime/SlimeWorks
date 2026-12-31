import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/logger.dart';

/// 媒体浏览/集合详情切换时的方向感知过渡。
///
/// 有 [expandOrigin]（点击卡片时捕获的矩形）时采用文章式卡片展开：
/// 前进时新页面从卡片矩形放大铺满（封面先行、正文延迟淡入），旧页面静止垫底；
/// 返回时旧页面收回到进入时的卡片矩形，父级页面垫底。
/// 两个方向的动画都必须经过 [AnimatedBuilder] 监听动画——transitionBuilder
/// 产出的组件不会因 AnimatedSwitcher 的动画逐帧重建，直接读 animation.value
/// 会让页面永远停在起始帧（表现为点开文件夹后页面一直保持缩小状态）。
class MediaAnimatedSwitcherWrapper extends StatelessWidget {
  const MediaAnimatedSwitcherWrapper({
    super.key,
    required this.animation,
    required this.navForward,
    required this.pageContentKey,
    required this.child,
    this.expandOrigin,
    this.expandCover,
    this.exitStartPull = 0,
  });

  final Animation<double> animation;
  final bool navForward;
  final String pageContentKey;
  final Widget child;
  final Rect? expandOrigin;
  final WidgetBuilder? expandCover;

  /// 松手关闭瞬间的下拉位移，返回收回动画从该状态继续，而不是先弹回全屏。
  final double exitStartPull;

  @override
  Widget build(BuildContext context) {
    final isIncoming =
        (child.key as ValueKey<String>?)?.value == pageContentKey;
    final origin = expandOrigin;
    if (origin != null) {
      if (navForward) {
        if (isIncoming) {
          return _ExpandFromCard(
            animation: animation,
            startRect: origin,
            cover: expandCover,
            child: child,
          );
        }
        // 展开入场时旧页面保持原样垫在下面，不再同时向左滑走，
        // 否则会看起来像“同时打开了两次”。
        return child;
      }
      // 返回上一级：非当前页（旧页面）收回到进入时的卡片矩形，
      // 父级页面垫底，页面看起来是缩回卡片里而不是滑走。
      if (!isIncoming) {
        return _ExpandFromCard(
          animation: animation,
          startRect: origin,
          cover: expandCover,
          startPull: exitStartPull,
          child: child,
        );
      }
      return child;
    }
    final dir = navForward ? 1.0 : -1.0;
    final tween = isIncoming
        ? Tween<Offset>(begin: Offset(dir, 0), end: Offset.zero)
        : Tween<Offset>(begin: Offset.zero, end: Offset(-dir, 0));
    return ClipRect(
      child: ColoredBox(
        // 转场时得有一层底，否则新旧两页互相透出来。用和内容区同一档玻璃透明度，
        // 而不是 scaffoldBackgroundColor 的实心画布——后者会把整页的磨砂彻底盖掉。
        color: AppSemantic.of(
          context,
        ).canvas.withAlpha(WindowGlass.contentAlpha),
        child: SlideTransition(
          position: tween.animate(
            CurvedAnimation(parent: animation, curve: AppMotion.decelerate),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 卡片矩形与内容区之间的双向缩放过渡：前进时展开、返回时收回。
///
/// [startRect] 是被点卡片的矩形（切换区域局部坐标）。
/// [cover] 是卡片视觉副本：展开初期铺在矩形里（页面看起来是“卡片自己长大”），
/// 正文从 35% 进度开始淡入、封面随之淡出；收起时反向（正文先淡出、封面浮现，
/// 页面缩回卡片）。[startPull] 是松手瞬间的下拉位移，动画从中断处继续。
class _ExpandFromCard extends StatelessWidget {
  const _ExpandFromCard({
    required this.animation,
    required this.startRect,
    required this.child,
    this.cover,
    this.startPull = 0,
  });

  final Animation<double> animation;
  final Rect startRect;
  final Widget child;
  final WidgetBuilder? cover;

  /// 松手关闭时的下拉位移（进入方向恒为 0）。
  final double startPull;

  @override
  Widget build(BuildContext context) {
    final coverBuilder = cover;
    Widget? coverWidget;
    if (coverBuilder != null) {
      try {
        coverWidget = coverBuilder(context);
      } catch (error) {
        logger.e('媒体卡片封面副本构建失败，退化为正文直出', error);
        coverWidget = null;
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final full = Offset.zero & size;
        final clampedStart = Rect.fromLTWH(
          startRect.left
              .clamp(0.0, size.width > 1 ? size.width - 1 : 0.0)
              .toDouble(),
          startRect.top
              .clamp(0.0, size.height > 1 ? size.height - 1 : 0.0)
              .toDouble(),
          startRect.width
              .clamp(1.0, size.width > 1 ? size.width : 1.0)
              .toDouble(),
          startRect.height
              .clamp(1.0, size.height > 1 ? size.height : 1.0)
              .toDouble(),
        );
        // 布局参数不随动画逐帧变化，放在 AnimatedBuilder 外面。
        final startWidth = clampedStart.width;
        final baseRadius = AppTheme.metrics.radius16.topLeft.x;
        // 下拉关闭延续：从松手时的位移/缩放/圆角状态继续收回到卡片。
        final pullQuota = (startPull.abs() / 280).clamp(0.0, 1.0).toDouble();
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final t = Curves.easeOutCubic.transform(
              animation.value.clamp(0.0, 1.0),
            );
            final rect = Rect.lerp(clampedStart, full, t)!;
            final pullOffset = startPull * t;
            final pullScale = 1.0 - 0.06 * pullQuota * t;
            // 圆角：收回终点是卡片的 16，松手瞬间带下拉时是 16*q（与下拉壳一致）。
            final radius = lerpDouble(
              baseRadius * pullQuota,
              baseRadius,
              t,
            )!;
            final scrimAlpha = 0.28 * pullQuota * t;
            final contentOpacity = const Interval(
              0.35,
              0.85,
            ).transform(t);
            final coverOpacity = coverWidget == null
                ? 0.0
                : 1.0 - const Interval(0.5, 0.85).transform(t);
            final scale = size.width <= 0 ? 1.0 : rect.width / size.width;
            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                if (scrimAlpha > 0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: scrimAlpha),
                      ),
                    ),
                  ),
                Positioned.fromRect(
                  rect: rect,
                  child: Transform.translate(
                    offset: Offset(0, pullOffset),
                    child: Transform.scale(
                      alignment: Alignment.topCenter,
                      scale: pullScale,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: size.width,
                          maxWidth: size.width,
                          minHeight: size.height,
                          maxHeight: size.height,
                          child: Transform.scale(
                            scale: scale,
                            alignment: Alignment.topLeft,
                            child: Opacity(
                              opacity: contentOpacity,
                              child: SizedBox(
                                width: size.width,
                                height: size.height,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 封面副本层：与卡片矩形同源同尺寸，随矩形一起放大/收回。
                if (coverWidget != null && coverOpacity > 0)
                  Positioned.fromRect(
                    rect: rect.translate(0, pullOffset),
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: coverOpacity,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: FittedBox(
                            fit: BoxFit.fill,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox.fromSize(
                              size: Size(startWidth, clampedStart.height),
                              child: coverWidget,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
