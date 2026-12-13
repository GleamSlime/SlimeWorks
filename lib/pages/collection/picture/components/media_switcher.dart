import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';

/// 媒体浏览/集合详情切换时的方向感知过渡。
class MediaAnimatedSwitcherWrapper extends StatelessWidget {
  const MediaAnimatedSwitcherWrapper({
    super.key,
    required this.animation,
    required this.navForward,
    required this.pageContentKey,
    required this.child,
  });

  final Animation<double> animation;
  final bool navForward;
  final String pageContentKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isIncoming =
        (child.key as ValueKey<String>?)?.value == pageContentKey;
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
