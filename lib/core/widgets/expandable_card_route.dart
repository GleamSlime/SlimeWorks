import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show VelocityTracker;
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 记录卡片点击瞬间在根 Overlay 坐标系里的矩形，供后续详情路由从卡片位置展开。
///
/// GoRouter 会把页面 location 重新解析成新的路由实例，无法把矩形直接挂在
/// 路由对象上，因此按书籍 id 暂存并在短时间内可重复读取，保证多次 buildPage
/// 都能拿到同一展开起点；深链、键盘触发或过期后回退普通转场。
class ExpandableCardOrigin {
  ExpandableCardOrigin._();

  static Rect? _pending;
  static final Map<String, _OriginEntry> _bound = <String, _OriginEntry>{};
  static final Map<LocalKey, Rect> _routeOrigins = <LocalKey, Rect>{};
  static const Duration _ttl = Duration(seconds: 3);

  static Rect? capture(BuildContext context) {
    final rect = expandableCardGlobalRect(context);
    if (rect != null) _pending = rect;
    return rect;
  }

  /// 把刚捕获的矩形绑定到具体目标 id（如 novel.id）。
  static void bind(String id) {
    final rect = _pending;
    _pending = null;
    if (rect == null) return;
    _bound[id] = _OriginEntry(rect, DateTime.now());
  }

  /// 读取未过期的绑定矩形；不立即删除，允许同一页面被重新 buildPage。
  static Rect? originFor(String id) {
    final entry = _bound[id];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.time) > _ttl) {
      _bound.remove(id);
      return null;
    }
    return entry.rect;
  }

  /// 按路由页 key 固定展开起点，直到路由销毁。
  ///
  /// GoRouter 会在页面存续期间反复重建 Page；若后续某次取不到起点而回退成
  /// 普通页面，Navigator 会把路由替换成另一种类型，表现为详情页再次以侧滑
  /// 转场推入、下拉返回也随作用域丢失而失效。
  static Rect? routeOriginFor(LocalKey pageKey, String id) {
    final cached = _routeOrigins[pageKey];
    if (cached != null) return cached;
    final origin = originFor(id);
    if (origin != null) _routeOrigins[pageKey] = origin;
    return origin;
  }

  static void releaseRouteOrigin(LocalKey pageKey) {
    _routeOrigins.remove(pageKey);
  }

  static Rect? take() {
    final rect = _pending;
    _pending = null;
    return rect;
  }

  static void clear() {
    _pending = null;
    _bound.clear();
    _routeOrigins.clear();
  }
}

class _OriginEntry {
  _OriginEntry(this.rect, this.time);

  final Rect rect;
  final DateTime time;
}

/// 取 [context] 对应元素首个 RenderBox 在根 Navigator Overlay 中的矩形。
Rect? expandableCardGlobalRect(BuildContext context) {
  final renderObject = context.findRenderObject();
  if (renderObject is! RenderBox || !renderObject.hasSize) return null;
  final navigator = Navigator.maybeOf(context, rootNavigator: true);
  final overlayContext = navigator?.overlay?.context;
  final overlayObject = overlayContext?.findRenderObject();
  if (overlayObject is! RenderBox || !overlayObject.hasSize) {
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }
  final transform = renderObject.getTransformTo(overlayObject);
  return MatrixUtils.transformRect(transform, Offset.zero & renderObject.size);
}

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

/// 从卡片位置展开到整屏的自定义 Page。
class ExpandableCardPage<T> extends Page<T> {
  const ExpandableCardPage({
    super.key,
    super.name,
    super.arguments,
    required this.startRect,
    required this.builder,
  });

  final Rect startRect;
  final WidgetBuilder builder;

  @override
  Route<T> createRoute(BuildContext context) {
    return ExpandableCardRoute<T>(
      settings: this,
      startRect: startRect,
      builder: builder,
      releaseOriginKey: key,
    );
  }
}

/// 自定义过渡路由：既能从卡片展开，也能在展开后下拉跟手关闭。
class ExpandableCardRoute<T> extends PageRoute<T> {
  ExpandableCardRoute({
    required RouteSettings settings,
    required this.startRect,
    required this.builder,
    this.releaseOriginKey,
    this.duration = AppMotion.base,
    this.reverseDuration = AppMotion.fast,
  }) : super(settings: settings);

  final Rect startRect;
  final WidgetBuilder builder;
  final LocalKey? releaseOriginKey;
  final Duration duration;
  final Duration reverseDuration;

  AnimationController? _routeController;

  @override
  void dispose() {
    final key = releaseOriginKey;
    if (key != null) ExpandableCardOrigin.releaseRouteOrigin(key);
    super.dispose();
  }

  @override
  AnimationController createAnimationController() {
    final controller = AnimationController(
      debugLabel: '$runtimeType',
      duration: duration,
      reverseDuration: reverseDuration,
      vsync: navigator!.overlay!,
    );
    _routeController = controller;
    return controller;
  }

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => reverseDuration;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  bool get opaque => false;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return ExpandableCardSurface(
      animation: animation,
      startRect: startRect,
      onDismiss: () {
        if (navigator != null && isCurrent) {
          // 使用路由自身 reverse，让下拉结束后的收起动画从当前位置继续。
          if (_routeController?.value != null) {
            Navigator.of(context).maybePop();
          }
        }
      },
      child: Builder(builder: builder),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// 展开/下拉关闭的视觉壳：全尺寸子页按当前进度裁剪缩放到卡片矩形与全屏之间。
class ExpandableCardSurface extends StatefulWidget {
  const ExpandableCardSurface({
    super.key,
    required this.animation,
    required this.startRect,
    required this.child,
    this.onDismiss,
  });

  final Animation<double> animation;
  final Rect startRect;
  final Widget child;
  final VoidCallback? onDismiss;

  @override
  State<ExpandableCardSurface> createState() => _ExpandableCardSurfaceState();
}

class _ExpandableCardSurfaceState extends State<ExpandableCardSurface>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _pull = ValueNotifier<double>(0);
  late final AnimationController _settle;
  late final ExpandablePullScrollController _scrollController;
  int? _pointerId;
  VelocityTracker? _tracker;
  double _maxPull = 800;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController.unbounded(vsync: this);
    _settle.addListener(() {
      _pull.value = _settle.value.clamp(0.0, _maxPull);
    });
    _scrollController = ExpandablePullScrollController();
    _scrollController.onPullDelta = _applyPullDelta;
    _scrollController.pullValue = () => _pull.value;
  }

  @override
  void dispose() {
    _scrollController.onPullDelta = null;
    _scrollController.pullValue = null;
    _scrollController.dispose();
    _settle.dispose();
    _pull.dispose();
    super.dispose();
  }

  void _applyPullDelta(double delta) {
    if (_settle.isAnimating) _settle.stop();
    final next = (_pull.value + delta).clamp(0.0, _maxPull);
    if (next != _pull.value) _pull.value = next;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (widget.animation.value < 0.999 || _pointerId != null) return;
    _pointerId = event.pointer;
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    _tracker?.addPosition(event.timeStamp, event.position);
  }

  void _onPointerEnd(int pointer, double velocity) {
    if (pointer != _pointerId) return;
    _pointerId = null;
    _tracker = null;
    if (_pull.value <= 0) return;
    final threshold = math.min(160.0, _maxPull * 0.25);
    if (_pull.value > threshold || velocity > 900) {
      if (widget.onDismiss != null) {
        widget.onDismiss!();
      } else {
        _settleTo(0);
      }
    } else {
      _settleTo(0);
    }
  }

  void _settleTo(double target) {
    _settle.value = _pull.value;
    _settle.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // 路由本身是非 opaque 的（展开过程中要露出下面的卡片页面），页面内容必须
    // 自带一层不透明画布垫底，否则封面未命中时详情页的渐变背景会透出底层书库。
    final scopedChild = ExpandablePullScope(
      controller: _scrollController,
      child: ColoredBox(
        color: AppSemantic.of(context).canvas,
        child: widget.child,
      ),
    );
    if (reduceMotion) {
      return scopedChild;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        _maxPull = size.height * 0.7;
        final fullRect = Offset.zero & size;
        final startRect = _clampRect(widget.startRect, size);
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: (event) =>
              _onPointerEnd(event.pointer, _velocityDy()),
          onPointerCancel: (event) => _onPointerEnd(event.pointer, 0),
          child: AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[
              widget.animation,
              _pull,
            ]),
            child: scopedChild,
            builder: (context, child) {
              final raw = widget.animation.value.clamp(0.0, 1.0);
              final progress = Curves.easeOutCubic.transform(raw);
              final rect = Rect.lerp(startRect, fullRect, progress)!;
              final pull = _pull.value * raw;
              final dragProgress = (_pull.value / 280)
                  .clamp(0.0, 1.0)
                  .toDouble();
              final scale = 1.0 - 0.08 * dragProgress;
              final visualRect = Rect.fromCenter(
                center: rect.center.translate(0, pull),
                width: rect.width * scale,
                height: rect.height * scale,
              );
              final radius = lerpDouble(
                AppTheme.metrics.radius16.topLeft.x,
                0,
                progress,
              )!;
              final scrimAlpha = 0.28 * math.max(progress, dragProgress);
              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: scrimAlpha),
                      ),
                    ),
                  ),
                  Positioned.fromRect(
                    rect: visualRect,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(radius),
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topLeft,
                        clipBehavior: Clip.hardEdge,
                        child: SizedBox(
                          width: fullRect.width,
                          height: fullRect.height,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  double _velocityDy() {
    final tracker = _tracker;
    if (tracker == null) return 0;
    final estimate = tracker.getVelocity();
    return estimate.pixelsPerSecond.dy;
  }

  Rect _clampRect(Rect rect, Size size) {
    final left = rect.left
        .clamp(0.0, math.max(0.0, size.width - 1))
        .toDouble();
    final top = rect.top
        .clamp(0.0, math.max(0.0, size.height - 1))
        .toDouble();
    final width = rect.width.clamp(1.0, size.width).toDouble();
    final height = rect.height.clamp(1.0, size.height).toDouble();
    return Rect.fromLTWH(left, top, width, height);
  }
}

/// 非路由页面（媒体库内部子页）的下拉跟手返回壳。
///
/// 与 [ExpandableCardSurface] 共用同一套下拉滚动控制器；
/// 展开入场动画由外层转场负责，这里只负责展开后的下拉缩放与触发返回。
class ExpandableInPageSurface extends StatefulWidget {
  const ExpandableInPageSurface({
    super.key,
    required this.child,
    required this.scrollController,
    this.enabled = true,
    this.onDismiss,
  });

  final Widget child;
  final ExpandablePullScrollController scrollController;
  final bool enabled;
  final VoidCallback? onDismiss;

  @override
  State<ExpandableInPageSurface> createState() =>
      _ExpandableInPageSurfaceState();
}

class _ExpandableInPageSurfaceState extends State<ExpandableInPageSurface>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _pull = ValueNotifier<double>(0);
  late final AnimationController _settle;
  int? _pointerId;
  VelocityTracker? _tracker;
  double _maxPull = 800;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController.unbounded(vsync: this);
    _settle.addListener(() {
      _pull.value = _settle.value.clamp(0.0, _maxPull);
    });
    _attach();
  }

  @override
  void didUpdateWidget(covariant ExpandableInPageSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController ||
        oldWidget.enabled != widget.enabled) {
      _detach(oldWidget.scrollController);
      _attach();
    }
  }

  void _attach() {
    if (!widget.enabled) return;
    widget.scrollController.onPullDelta = _applyPullDelta;
    widget.scrollController.pullValue = () => _pull.value;
  }

  void _detach(ExpandablePullScrollController controller) {
    if (controller.onPullDelta == _applyPullDelta) {
      controller.onPullDelta = null;
      controller.pullValue = null;
    }
  }

  @override
  void dispose() {
    _detach(widget.scrollController);
    _settle.dispose();
    _pull.dispose();
    super.dispose();
  }

  void _applyPullDelta(double delta) {
    if (!widget.enabled) return;
    if (_settle.isAnimating) _settle.stop();
    final next = (_pull.value + delta).clamp(0.0, _maxPull);
    if (next != _pull.value) _pull.value = next;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!widget.enabled || _pointerId != null) return;
    _pointerId = event.pointer;
    _tracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    _tracker?.addPosition(event.timeStamp, event.position);
  }

  void _onPointerEnd(int pointer, double velocity) {
    if (pointer != _pointerId) return;
    _pointerId = null;
    _tracker = null;
    if (_pull.value <= 0) return;
    final threshold = math.min(160.0, _maxPull * 0.25);
    if (_pull.value > threshold || velocity > 900) {
      _pull.value = 0;
      widget.onDismiss?.call();
    } else {
      _settle.value = _pull.value;
      _settle.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  double _velocityDy() {
    final tracker = _tracker;
    if (tracker == null) return 0;
    return tracker.getVelocity().pixelsPerSecond.dy;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final scopedChild = ExpandablePullScope(
      controller: widget.scrollController,
      child: widget.child,
    );
    if (reduceMotion) return scopedChild;
    return LayoutBuilder(
      builder: (context, constraints) {
        _maxPull = constraints.maxHeight.isFinite
            ? constraints.maxHeight * 0.7
            : 800;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: (event) => _onPointerEnd(event.pointer, _velocityDy()),
          onPointerCancel: (event) => _onPointerEnd(event.pointer, 0),
          child: AnimatedBuilder(
            animation: _pull,
            child: scopedChild,
            builder: (context, child) {
              final pull = _pull.value;
              final dragProgress = (pull / 280).clamp(0.0, 1.0).toDouble();
              final scale = 1.0 - 0.06 * dragProgress;
              final radius = lerpDouble(
                0,
                AppTheme.metrics.radius16.topLeft.x,
                dragProgress,
              )!;
              return Transform.translate(
                offset: Offset(0, pull),
                child: Transform.scale(
                  alignment: Alignment.topCenter,
                  scale: scale,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: child,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
