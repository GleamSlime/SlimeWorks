import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';

/// 书库根页签内容切换：首页与全部书籍之间使用淡入 + 横向滑动过渡。
class LibraryRootTabSwitcher extends StatelessWidget {
  const LibraryRootTabSwitcher({
    super.key,
    required this.tabIndex,
    required this.home,
    required this.grid,
  });

  final int tabIndex;
  final Widget home;
  final Widget grid;

  @override
  Widget build(BuildContext context) {
    final isHome = tabIndex == 0;
    return AnimatedSwitcher(
      duration: AppMotion.base,
      switchInCurve: AppMotion.decelerate,
      switchOutCurve: AppMotion.accelerate,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.decelerate,
          reverseCurve: AppMotion.accelerate,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.035, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(
          isHome ? 'library-root-tab-home' : 'library-root-tab-grid',
        ),
        child: isHome ? home : grid,
      ),
    );
  }
}
