import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';

part 'content_resolve_painter.dart';

/// 内容解析顺序。
enum ContentResolveOrder {
  /// 按阅读顺序逐块解析。
  flow,

  /// 所有块同时解析。
  together,

  /// 按种子随机顺序解析。
  random,
}

enum _ResolvePhase { pending, resolving, done }

/// 通用「内容解析」组件（Flutter 版 Content resolve）。
///
/// [loading] 为 true 时，把子树里标记为 [ContentResolvePiece] 的文字、图片、
/// 标签、按钮等量成精确位置的骨架条并缓慢流光；切到 false 时，紫色柔光沿骨架
/// 扫过，真实内容按指定顺序从左侧擦除显现；再次切回 true 会折回骨架。
///
/// 与 React 版一样，真实内容在 loading 时也参与布局（只是被隐藏），骨架完全由
/// 真实排版量出，卡片/面板等外层表面始终保留。
class ContentResolve extends StatefulWidget {
  const ContentResolve({
    super.key,
    required this.loading,
    required this.child,
    this.order = ContentResolveOrder.flow,
    this.speed = 1,
    this.seed = 7,
    this.label = 'Generating',
    this.onResolved,
  });

  /// 正在生成时为 true：显示骨架；false：解析出真实内容；再次 true 折回骨架。
  final bool loading;

  /// 真实内容；内部需要解析的块用 [ContentResolvePiece] 包起来。
  final Widget child;

  /// 解析顺序，默认按阅读顺序。
  final ContentResolveOrder order;

  /// 速度倍率：1 为默认，2 快一倍，0.5 慢一半（限制在 0.25–4）。
  final double speed;

  /// random 顺序使用的随机种子。
  final int seed;

  /// 读屏器在加载时播报的文案。
  final String label;

  /// 最后一块解析完成时回调一次。
  final VoidCallback? onResolved;

  @override
  State<ContentResolve> createState() => _ContentResolveState();
}

/// 标记一个需要参与解析显现的真实内容块。
///
/// 文字默认按实际换行拆成多行骨架条；图片、标签、按钮等整体表面把 [block]
/// 设为 true，按整块圆角骨架测量。[radius] 为整块骨架的圆角半径，默认至少 8。
class ContentResolvePiece extends StatefulWidget {
  const ContentResolvePiece({
    super.key,
    required this.child,
    this.block = false,
    this.radius,
  });

  final Widget child;
  final bool block;
  final double? radius;

  @override
  State<ContentResolvePiece> createState() => _ContentResolvePieceState();
}

class _ContentResolveScope extends InheritedWidget {
  const _ContentResolveScope({required this.controller, required super.child});

  final _ContentResolveController controller;

  static _ContentResolveController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_ContentResolveScope>()
      ?.controller;

  @override
  bool updateShouldNotify(_ContentResolveScope oldWidget) => false;
}

class _ContentResolveController extends ChangeNotifier {
  _ContentResolveController(this._owner);

  final _ContentResolveState _owner;

  final List<_ContentResolvePieceState> pieces = <_ContentResolvePieceState>[];
  final Map<_ContentResolvePieceState, int> pieceOrder =
      <_ContentResolvePieceState, int>{};

  _ResolvePhase phase = _ResolvePhase.done;
  bool reduce = false;
  bool pendingFade = false;
  double wipeMs = 760;
  List<double> delays = const <double>[];
  double elapsedMs = 0;

  AnimationController get timeline => _owner._timeline;
  AnimationController get hide => _owner._hide;

  void register(_ContentResolvePieceState piece) {
    if (pieces.contains(piece)) return;
    pieces.add(piece);
    _owner._scheduleMeasure();
  }

  void unregister(_ContentResolvePieceState piece) {
    if (!pieces.remove(piece)) return;
    pieceOrder.remove(piece);
    _owner._scheduleMeasure();
  }

  int indexOfPiece(_ContentResolvePieceState piece) {
    final index = pieceOrder[piece];
    if (index != null) return index;
    return pieces.indexOf(piece);
  }

  void notify() => notifyListeners();
}

class _ContentResolveState extends State<ContentResolve>
    with TickerProviderStateMixin {
  final GlobalKey _contentKey = GlobalKey();

  late final _ContentResolveController _controller;
  late final AnimationController _timeline;
  late final AnimationController _hide;
  late final AnimationController _barsFade;
  late final AnimationController _shimmer;

  List<_ResolveBar> _bars = const <_ResolveBar>[];
  double _contentWidth = 1;
  bool _shown = false;
  bool _motionSetup = false;
  bool _measureScheduled = false;
  int _cycle = 0;

  @override
  void initState() {
    super.initState();
    _controller = _ContentResolveController(this);
    _timeline = AnimationController(vsync: this)
      ..addListener(_onTimelineTick)
      ..addStatusListener(_onTimelineStatus);
    _hide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _barsFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _shimmer = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _shown = !widget.loading;
    _controller.phase = widget.loading
        ? _ResolvePhase.pending
        : _ResolvePhase.done;
    if (widget.loading) _scheduleMeasure();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final changed = _controller.reduce != reduce;
    _controller.reduce = reduce;
    if (!_motionSetup) {
      _motionSetup = true;
      if (_controller.phase == _ResolvePhase.pending) {
        if (reduce) {
          _barsFade.value = 1;
        } else {
          _barsFade.forward();
          _shimmer.repeat();
        }
      }
      return;
    }
    if (!changed) return;
    if (reduce) {
      _shimmer.stop();
      _barsFade.value = 1;
      _hide.value = 1;
      if (_controller.phase == _ResolvePhase.resolving && _cycle > 0) {
        _finishResolve(_cycle);
      }
    } else if (_controller.phase == _ResolvePhase.pending) {
      if (!_shimmer.isAnimating) _shimmer.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant ContentResolve oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading) {
      if (widget.loading) {
        _enterPending();
      } else {
        _startResolving();
      }
      return;
    }
    if (widget.loading) _scheduleMeasure();
  }

  @override
  void dispose() {
    _timeline.removeListener(_onTimelineTick);
    _timeline.removeStatusListener(_onTimelineStatus);
    _timeline.dispose();
    _hide.dispose();
    _barsFade.dispose();
    _shimmer.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _enterPending() {
    _cycle++;
    _timeline.stop();
    _timeline.value = 0;
    _hide.stop();
    _hide.value = 0;
    _barsFade.stop();
    _barsFade.value = 0;
    final fade = _shown && !_controller.reduce;
    _controller.pendingFade = fade;
    if (!_controller.reduce) {
      if (fade) _hide.forward(from: 0);
      _barsFade.forward(from: 0);
      if (!_shimmer.isAnimating) _shimmer.repeat();
    } else {
      _hide.value = 1;
      _barsFade.value = 1;
      _shimmer.stop();
    }
    _controller.elapsedMs = 0;
    _controller.phase = _ResolvePhase.pending;
    _controller.notify();
    _scheduleMeasure();
  }

  void _startResolving() {
    final cycle = ++_cycle;
    _hide.stop();
    _hide.value = 0;
    final pieces = List<_ContentResolvePieceState>.of(_controller.pieces);
    _controller.phase = _ResolvePhase.resolving;
    if (_controller.reduce || pieces.isEmpty) {
      _finishResolve(cycle);
      return;
    }
    _shown = true;
    final speed = widget.speed.isFinite ? widget.speed : 1.0;
    final pace = speed.clamp(0.25, 4.0).toDouble();
    final wipe = 760 / pace;
    final stagger = widget.order == ContentResolveOrder.together
        ? 0.0
        : 95 / pace;
    final ranks = _resolveRanks(pieces.length, widget.order, widget.seed);
    final delays = List<double>.generate(
      pieces.length,
      (i) => ranks[i] * stagger,
    );
    _controller.wipeMs = wipe;
    _controller.delays = delays;
    _controller.elapsedMs = 0;
    _controller.notify();
    final maxDelay = delays.isEmpty ? 0.0 : delays.reduce(math.max);
    final total = math.max(0.0, maxDelay) + wipe * 1.1 + 40;
    _timeline.duration = Duration(milliseconds: total.round());
    _timeline.forward(from: 0);
    if (!_shimmer.isAnimating) _shimmer.repeat();
  }

  void _finishResolve(int cycle) {
    if (cycle != _cycle || _controller.phase == _ResolvePhase.done) return;
    _timeline.stop();
    _shimmer.stop();
    _hide.stop();
    _controller.phase = _ResolvePhase.done;
    _controller.notify();
    if (mounted) setState(() {});
    final callback = widget.onResolved;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || cycle != _cycle || widget.loading) return;
      callback();
    });
  }

  void _onTimelineTick() {
    final duration = _timeline.duration;
    if (duration == null) return;
    _controller.elapsedMs = _timeline.value * duration.inMilliseconds;
    _controller.notify();
  }

  void _onTimelineStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _controller.phase == _ResolvePhase.resolving) {
      _finishResolve(_cycle);
    }
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    final rootContext = _contentKey.currentContext;
    final rootObject = rootContext?.findRenderObject();
    if (rootObject is! RenderBox || !rootObject.hasSize) return;
    final pieces = List<_ContentResolvePieceState>.of(_controller.pieces);
    final order = <_ContentResolvePieceState, int>{};
    for (var i = 0; i < pieces.length; i++) {
      order[pieces[i]] = i;
    }
    _controller.pieceOrder
      ..clear()
      ..addAll(order);
    _contentWidth = math.max(1.0, rootObject.size.width);
    final pad = scaleW(6);
    final bars = <_ResolveBar>[];
    for (var i = 0; i < pieces.length; i++) {
      final piece = pieces[i];
      final box = piece.findBox();
      if (box == null || !box.hasSize) continue;
      final origin = box.localToGlobal(Offset.zero, ancestor: rootObject);
      if (piece.widget.block) {
        _addBlockBar(bars, i, origin, box.size, piece.widget.radius);
        continue;
      }
      final paragraphs = piece.collectParagraphs();
      var added = false;
      for (final paragraph in paragraphs) {
        final plain = paragraph.text.toPlainText();
        if (plain.trim().isEmpty) continue;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: plain.length),
        );
        if (boxes.isEmpty) continue;
        final paraOrigin = paragraph.localToGlobal(
          Offset.zero,
          ancestor: rootObject,
        );
        final lineBoxes = <_LineBox>[];
        for (final b in boxes) {
          final l = paraOrigin.dx + b.left;
          final r = paraOrigin.dx + b.right;
          final m = paraOrigin.dy + (b.top + b.bottom) / 2;
          final h = b.bottom - b.top;
          if (r - l <= 1 || h <= 1) continue;
          lineBoxes.add(_LineBox(l: l, r: r, m: m, h: h));
        }
        lineBoxes.sort((a, b) => a.m.compareTo(b.m));
        final lines = <_LineBox>[];
        for (final q in lineBoxes) {
          if (lines.isNotEmpty) {
            final last = lines.last;
            if ((q.m - last.m).abs() < math.max(last.h, q.h) * 0.5) {
              last.l = math.min(last.l, q.l);
              last.r = math.max(last.r, q.r);
              last.h = math.max(last.h, q.h);
              continue;
            }
          }
          lines.add(_LineBox(l: q.l, r: q.r, m: q.m, h: q.h));
        }
        final fontSize = paragraph.text.style?.fontSize ?? 14.0;
        final barH = math.max(scaleW(6), (fontSize * 0.62).roundToDouble());
        final lx = origin.dx - pad;
        final lw = math.max(1.0, box.size.width + pad * 2);
        for (var j = 0; j < lines.length; j++) {
          final ln = lines[j];
          final w = ln.r - ln.l;
          if (w <= 1) continue;
          final p0 = ((ln.l - lx) / lw).clamp(0.0, 1.0).toDouble();
          final p1 = ((ln.r - lx) / lw).clamp(0.0, 1.0).toDouble();
          bars.add(
            _ResolveBar(
              key: '$i-$j',
              piece: i,
              x: ln.l,
              y: ln.m - barH / 2,
              w: w,
              h: barH,
              r: barH / 2,
              p0: p0,
              p1: math.max(p0, p1),
            ),
          );
          added = true;
        }
      }
      if (!added) {
        _addBlockBar(bars, i, origin, box.size, piece.widget.radius);
      }
    }
    if (_sameBars(_bars, bars)) return;
    if (mounted) setState(() => _bars = bars);
  }

  void _addBlockBar(
    List<_ResolveBar> bars,
    int pieceIndex,
    Offset origin,
    Size size,
    double? radius,
  ) {
    final w = size.width;
    final h = size.height;
    if (w < 2 || h < 2) return;
    final r = math.min(math.max(radius ?? 0, scaleW(8)), math.min(w, h) / 2);
    bars.add(
      _ResolveBar(
        key: '$pieceIndex',
        piece: pieceIndex,
        x: origin.dx,
        y: origin.dy,
        w: w,
        h: h,
        r: r,
        p0: 0,
        p1: 1,
      ),
    );
  }

  bool _sameBars(List<_ResolveBar> a, List<_ResolveBar> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Widget _buildOverlay(BuildContext context, AppSemantic s) {
    if (_controller.phase == _ResolvePhase.done || _bars.isEmpty) {
      return const SizedBox.shrink();
    }
    final reduce = _controller.reduce;
    final phase = _controller.phase;
    final opacity = phase == _ResolvePhase.pending && !reduce
        ? Curves.easeOut.transform(_barsFade.value)
        : 1.0;
    return CustomPaint(
      key: const ValueKey<String>('content-resolve-overlay'),
      size: Size.infinite,
      painter: _ResolveBarsPainter(
        bars: _bars,
        phase: phase,
        elapsedMs: _controller.elapsedMs,
        wipeMs: _controller.wipeMs,
        delays: _controller.delays,
        shimmerT: reduce ? 0 : _shimmer.value,
        contentWidth: _contentWidth,
        reduce: reduce,
        isDark: s.isDark,
        fg: s.textPrimary,
        barOpacity: opacity,
        lightHalfWidth: scaleW(12),
        lightPad: scaleW(6),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final phase = _controller.phase;
    if (phase == _ResolvePhase.pending) _scheduleMeasure();
    Widget content = KeyedSubtree(
      key: _contentKey,
      child: _ContentResolveScope(controller: _controller, child: widget.child),
    );
    if (phase == _ResolvePhase.pending) {
      content = IgnorePointer(child: ExcludeSemantics(child: content));
    }
    content = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        if (_controller.phase == _ResolvePhase.pending) _scheduleMeasure();
        return false;
      },
      child: SizeChangedLayoutNotifier(child: content),
    );
    return Semantics(
      container: true,
      liveRegion: phase == _ResolvePhase.pending,
      label: phase == _ResolvePhase.pending ? '${widget.label}…' : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          content,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: Listenable.merge(<Listenable>[
                  _controller,
                  _timeline,
                  _shimmer,
                  _barsFade,
                ]),
                builder: (context, _) => _buildOverlay(context, s),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentResolvePieceState extends State<ContentResolvePiece> {
  _ContentResolveController? _controller;
  Listenable? _listen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _ContentResolveScope.maybeOf(context);
    if (next == _controller) return;
    _controller?.unregister(this);
    _controller = next;
    if (next != null) {
      _listen = Listenable.merge(<Listenable>[next, next.timeline, next.hide]);
      next.register(this);
    } else {
      _listen = null;
    }
  }

  @override
  void dispose() {
    _controller?.unregister(this);
    super.dispose();
  }

  RenderBox? findBox() {
    final object = context.findRenderObject();
    return object is RenderBox && object.hasSize ? object : null;
  }

  List<RenderParagraph> collectParagraphs() {
    final out = <RenderParagraph>[];
    void walk(RenderObject node) {
      if (node is RenderParagraph) {
        out.add(node);
        return;
      }
      node.visitChildren(walk);
    }

    final root = context.findRenderObject();
    if (root != null) walk(root);
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final listen = _listen;
    if (controller == null || listen == null) return widget.child;
    return ListenableBuilder(
      listenable: listen,
      child: widget.child,
      builder: (context, child) {
        final phase = controller.phase;
        if (phase == _ResolvePhase.done) return child!;
        if (phase == _ResolvePhase.pending) {
          return _wrapPending(controller, child!);
        }
        return _wrapResolving(controller, child!);
      },
    );
  }

  Widget _wrapPending(_ContentResolveController controller, Widget child) {
    double opacity = 0;
    double blur = 0;
    if (!controller.reduce && controller.pendingFade) {
      final p = Curves.easeOut.transform(controller.hide.value);
      opacity = 1 - p;
      blur = 4 * p;
    }
    Widget result = child;
    if (blur > 0.01) {
      result = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: result,
      );
    }
    if (opacity < 0.999) {
      result = Opacity(opacity: opacity.clamp(0.0, 1.0), child: result);
    }
    return result;
  }

  Widget _wrapResolving(_ContentResolveController controller, Widget child) {
    final index = controller.indexOfPiece(this);
    final delay = index >= 0 && index < controller.delays.length
        ? controller.delays[index]
        : 0.0;
    final wipe = controller.wipeMs;
    final local = controller.elapsedMs - delay;
    final clipProgress = wipe <= 0
        ? 1.0
        : (local / wipe).clamp(0.0, 1.0).toDouble();
    final reveal = wipe <= 0
        ? 1.0
        : (local / (wipe * 1.1)).clamp(0.0, 1.0).toDouble();
    final eased = local <= 0
        ? 0.0
        : const Cubic(0.22, 1, 0.36, 1).transform(reveal);
    final opacity = local <= 0 ? 0.0 : eased;
    final blur = (1 - eased) * 6;
    final scale = widget.block ? 1.03 - 0.03 * eased : 1.0;
    Widget result = child;
    if (blur > 0.01) {
      result = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: result,
      );
    }
    if ((scale - 1).abs() > 0.0001) {
      result = Transform.scale(scale: scale, child: result);
    }
    if (opacity < 0.999) {
      result = Opacity(opacity: opacity.clamp(0.0, 1.0), child: result);
    }
    if (clipProgress < 0.9999) {
      result = ClipRect(
        clipper: _LeftWipeClipper(progress: clipProgress, pad: scaleW(6)),
        child: result,
      );
    }
    return result;
  }
}
