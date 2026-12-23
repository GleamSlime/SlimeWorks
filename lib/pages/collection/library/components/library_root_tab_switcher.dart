import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';

/// 书库根页签内容切换：首页、全部书籍与缓存之间使用淡入 + 横向滑动过渡。
class LibraryRootTabSwitcher extends StatelessWidget {
  const LibraryRootTabSwitcher({
    super.key,
    required this.tabIndex,
    required this.home,
    required this.grid,
    required this.cached,
  });

  /// 根页签索引：0 首页，1 全部书籍，2 缓存。
  final int tabIndex;
  final Widget home;
  final Widget grid;
  final Widget cached;

  String get _tabKey => switch (tabIndex) {
    0 => 'library-root-tab-home',
    1 => 'library-root-tab-grid',
    _ => 'library-root-tab-cached',
  };

  Widget get _activeChild => switch (tabIndex) {
    0 => home,
    1 => grid,
    _ => cached,
  };

  @override
  Widget build(BuildContext context) {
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
        key: ValueKey(_tabKey),
        child: _activeChild,
      ),
    );
  }
}
