import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 下拉收拢的行程：页面从铺满收回到卡片矩形所需的下拉位移（逻辑像素）。
/// 下拉壳与退出转场共用，保证松手瞬间两侧进度无缝衔接。
const double kExpandPullTravel = 440.0;

/// 把可下拉关闭的滚动控制器下发给详情页，详情页的主滚动组件接上即可。
class ExpandablePullScope extends InheritedWidget {
  const ExpandablePullScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final ScrollController controller;

  static ScrollController? maybeControllerOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ExpandablePullScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(ExpandablePullScope oldWidget) =>
      controller != oldWidget.controller;
}

/// 下拉关闭时可拦截顶部滚动偏移的控制器。
///
/// 当滚动已到顶部仍有向下拖动时，剩余位移交给 [onPullDelta]，
/// 再往上推时优先收回下拉量，避免列表和页面同时动。
class ExpandablePullScrollController extends ScrollController {
  ExpandablePullScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
  });

  void Function(double delta)? onPullDelta;
  double Function()? pullValue;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _ExpandablePullScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
      owner: this,
    );
  }
}

class _ExpandablePullScrollPosition extends ScrollPositionWithSingleContext {
  _ExpandablePullScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.owner,
  });

  final ExpandablePullScrollController owner;

  @override
  void applyUserOffset(double delta) {
    final onPullDelta = owner.onPullDelta;
    final pullValue = owner.pullValue;
    if (onPullDelta == null || pullValue == null) {
      super.applyUserOffset(delta);
      return;
    }
    if (delta > 0) {
      final room = math.max(0.0, pixels - minScrollExtent);
      final scrollPart = math.min(delta, room);
      final pullPart = delta - scrollPart;
      if (scrollPart > 0) super.applyUserOffset(scrollPart);
      if (pullPart > 0) onPullDelta(pullPart);
      return;
    }
    final currentPull = pullValue();
    if (currentPull > 0) {
      final consume = math.min(-delta, currentPull);
      onPullDelta(-consume);
      final remaining = delta + consume;
      if (remaining < 0) super.applyUserOffset(remaining);
      return;
    }
    super.applyUserOffset(delta);
  }
}
