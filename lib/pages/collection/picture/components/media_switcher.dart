import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart'
    show kExpandPullTravel;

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

  /// 卡片视觉副本：点击瞬间构建好的 Widget 实例（延迟构建会踩到来源卡片
  /// 已 unmount 的失效 context，真机上表现为封面白屏）。
  final Widget? expandCover;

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
/// 页面缩回卡片）。[startPull] 是松手瞬间的下拉位移，退出转场从该状态对应的
/// 收拢进度继续（与下拉壳同一 [kExpandPullTravel] 行程，衔接处不跳变）。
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

  /// 点击瞬间构建好的卡片视觉副本实例。
  final Widget? cover;

  /// 松手关闭时的下拉位移（进入方向恒为 0）。
  final double startPull;

  @override
  Widget build(BuildContext context) {
    final coverWidget = cover;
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
        final baseRadius = AppTheme.metrics.radius16.topLeft.x;
        // 下拉关闭延续：松手时页面已朝卡片收拢了一段（与下拉壳同一行程），
        // 退出转场从该档位继续收进卡片。
        final c0 = (startPull.abs() / kExpandPullTravel)
            .clamp(0.0, 1.0)
            .toDouble();
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final raw = animation.value.clamp(0.0, 1.0);
            // 收起进度：0=铺满，1=回到卡片。退出时从松手档位 c0 继续，
            // 展开时 c0=0，三种状态共用同一插值，衔接处不跳变。
            final collapse = raw < 1.0
                ? c0 + (1.0 - c0) * Curves.easeOutCubic.transform(1.0 - raw)
                : c0;
            final rect = Rect.lerp(clampedStart, full, 1.0 - collapse)!;
            final radius = baseRadius * collapse;
            final scrimAlpha = 0.28 * collapse;
            final contentOpacity = const Interval(
              0.35,
              0.85,
            ).transform(raw);
            // 封面副本驻留到动画末段才交棒：正文里的封面首帧要解码，
            // 提前淡出会露出一段白底（真机上感知就是“先白屏再出封面”）。
            final coverOpacity = coverWidget == null
                ? 0.0
                : 1.0 - const Interval(0.75, 1.0).transform(raw);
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
                            // RepaintBoundary：缩放/透明度逐帧变化时页面
                            // 子树不再整页重录，真机上展开动画才不掉帧。
                            child: RepaintBoundary(child: child),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 封面副本层：与卡片矩形同源同尺寸，随矩形一起放大/收回。
                if (coverWidget != null && coverOpacity > 0)
                  Positioned.fromRect(
                    rect: rect,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: coverOpacity,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: FittedBox(
                            fit: BoxFit.fill,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox.fromSize(
                              size: clampedStart.size,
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
