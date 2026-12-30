import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 媒体浏览/集合详情切换时的方向感知过渡。
class MediaAnimatedSwitcherWrapper extends StatelessWidget {
  const MediaAnimatedSwitcherWrapper({
    super.key,
    required this.animation,
    required this.navForward,
    required this.pageContentKey,
    required this.child,
    this.expandOrigin,
  });

  final Animation<double> animation;
  final bool navForward;
  final String pageContentKey;
  final Widget child;
  final Rect? expandOrigin;

  @override
  Widget build(BuildContext context) {
    final isIncoming =
        (child.key as ValueKey<String>?)?.value == pageContentKey;
    final origin = expandOrigin;
    if (navForward && origin != null) {
      if (isIncoming) {
        return _ExpandFromCard(
          animation: animation,
          startRect: origin,
          child: child,
        );
      }
      // 展开入场时旧页面保持原样垫在下面，不再同时向左滑走，
      // 否则会看起来像“同时打开了两次”。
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

/// 从被点击卡片矩形放大到内容区的入场过渡。
class _ExpandFromCard extends StatelessWidget {
  const _ExpandFromCard({
    required this.animation,
    required this.startRect,
    required this.child,
  });

  final Animation<double> animation;
  final Rect startRect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final full = Offset.zero & size;
        final t = Curves.easeOutCubic.transform(
          animation.value.clamp(0.0, 1.0),
        );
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
        final rect = Rect.lerp(clampedStart, full, t)!;
        final radius = lerpDouble(
          AppTheme.metrics.radius16.topLeft.x,
          0,
          t,
        )!;
        final scale = size.width <= 0 ? 1.0 : rect.width / size.width;
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: rect,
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
                      child: SizedBox(
                        width: size.width,
                        height: size.height,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
