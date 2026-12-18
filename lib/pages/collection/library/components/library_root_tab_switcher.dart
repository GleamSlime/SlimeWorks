import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';

/// 悬浮根页签占用的滚动内容顶部避让高度。
///
/// 页签本身是 Stack 悬浮层不占布局高度，滚动内容只在自身 padding 里
/// 预留一次页签高度；滚动时内容从页签后面穿过，且不重复叠加顶栏 inset。
class LibraryContentTopInset extends InheritedWidget {
  const LibraryContentTopInset({
    super.key,
    required this.value,
    required super.child,
  });

  final double value;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<LibraryContentTopInset>()
          ?.value ??
      0;

  @override
  bool updateShouldNotify(LibraryContentTopInset oldWidget) =>
      oldWidget.value != value;
}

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
