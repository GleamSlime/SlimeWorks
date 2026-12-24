import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_fold_geometry.dart';

/// 仿真翻页绘制层。
///
/// 只消费阅读器已经捕获的页面快照，不构建正文，也不持有第二套页码控制器。
/// 拖动时折点跟随手指；松手后从同一折点翻完或回弹。
class ReaderCurlEffect extends StatefulWidget {
  const ReaderCurlEffect({super.key, this.pageColor});

  /// 阅读页纸张底色。快照本身可能缺少不透明背景，绘制层用它兜底，
  /// 避免翻页时下一页文字透过当前页与本页重合。
  final Color? pageColor;

  @override
  State<ReaderCurlEffect> createState() => ReaderCurlEffectState();
}

class ReaderCurlEffectState extends State<ReaderCurlEffect>
    with TickerProviderStateMixin {
  ui.Image? _turningPage;
  ui.Image? _targetPage;
  Offset? _touchPosition;
  Offset? _dragStart;
  ReaderCurlDirection _direction = ReaderCurlDirection.forward;
  double _progress = 0;
  bool _active = false;
  bool _settling = false;
  bool _completeNotified = false;
  AnimationController? _animation;
  ValueChanged<bool>? _onComplete;

  Size _viewportSize = Size.zero;

  /// 松手动画在规范坐标系里插值折点，再映射回真实坐标，
  /// 保证右下角/左上角/侧面三种镜像组合下收束方向都正确。
  Offset? _settleCanonical;

  /// 拖动/松手动画只通知几何层重绘，不重建整棵效果子树和静态页面图层。
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  int _revision = 0;
  ReaderCurlFold? _foldCache;
  int _foldCacheRevision = -1;
  Size _foldCacheSize = Size.zero;

  bool get isActive => _active;
  double get progress => _progress;

  bool get _mirrorX => _direction == ReaderCurlDirection.backward;

  bool _isSideMode(Size size) =>
      _dragStart != null &&
      size.width > 0 &&
      size.height > 0 &&
      !ReaderCurlFold.isCornerStart(_dragStart!, size);

  bool _anchorTop(Size size) {
    if (_isSideMode(size)) return false;
    final start = _dragStart;
    if (start != null) return start.dy < size.height / 2;
    // 程序翻页没有起点：向前默认右下角、向后默认左上角。
    return _direction == ReaderCurlDirection.backward;
  }

  Offset _toCanonical(Offset point, Size size) {
    final mirrorX = _mirrorX;
    final anchorTop = _anchorTop(size);
    return Offset(
      mirrorX ? size.width - point.dx : point.dx,
      anchorTop ? size.height - point.dy : point.dy,
    );
  }

  Offset _fromCanonical(Offset point, Size size) {
    final mirrorX = _mirrorX;
    final anchorTop = _anchorTop(size);
    return Offset(
      mirrorX ? size.width - point.dx : point.dx,
      anchorTop ? size.height - point.dy : point.dy,
    );
  }

  Offset _defaultTouch(Size size) =>
      _fromCanonical(Offset(size.width, size.height * 0.78), size);

  /// 书角折页时手指贴在页角附近会导致折痕角度失控，
  /// 这里给纵向留出最小折角高度。
  double _cornerCanonicalY(double y, Size size) {
    final minY = math.max(1.0, size.height * 0.03);
    final maxY = math.max(
      minY + 1.0,
      size.height - math.max(10.0, size.height * 0.06),
    );
    return y.clamp(minY, maxY).toDouble();
  }

  /// 拖动中的有效折点：书角模式按横向拖动距离从零展开，
  /// 避免起手点离页角有偏移时页面瞬间弹出折角。
  Offset _effectiveTouchDuringDrag(Size size) {
    final start = _dragStart;
    final raw = _touchPosition;
    if (start == null) return raw ?? _defaultTouch(size);
    if (_isSideMode(size)) return raw ?? start;
    final canonicalStart = _toCanonical(start, size);
    final canonicalTouch = _toCanonical(raw ?? start, size);
    final dragged = (canonicalStart.dx - canonicalTouch.dx)
        .clamp(0.0, size.width)
        .toDouble();
    final canonicalX = size.width - dragged;
    final canonicalY = _cornerCanonicalY(canonicalTouch.dy, size);
    return _fromCanonical(Offset(canonicalX, canonicalY), size);
  }

  Offset _currentCanonicalTouch(Size size) {
    if (_settling && _settleCanonical != null) return _settleCanonical!;
    if (_dragStart != null) {
      return _toCanonical(_effectiveTouchDuringDrag(size), size);
    }
    return _toCanonical(_touchPosition ?? _defaultTouch(size), size);
  }

  /// 开始一次翻页。组件只 clone 并持有自己的图片句柄，结束时负责释放。
  void begin({
    required ReaderCurlDirection direction,
    required ui.Image turningPage,
    ui.Image? targetPage,
    Offset? touchPosition,
    Offset? dragStart,
  }) {
    _releaseImages();
    _animation?.stop();
    _direction = direction;
    _turningPage = turningPage.clone();
    _targetPage = targetPage?.clone();
    _touchPosition = touchPosition;
    _dragStart = dragStart;
    _progress = 0;
    _active = true;
    _settling = false;
    _completeNotified = false;
    _onComplete = null;
    _settleCanonical = null;
    _revision++;
    _foldCache = null;
    if (mounted) setState(() {});
  }

  void updateProgress(double value, {Offset? touchPosition}) {
    if (!_active || _settling || !mounted) return;
    var changed = false;
    if (touchPosition != null && touchPosition != _touchPosition) {
      _touchPosition = touchPosition;
      changed = true;
    }
    final next = value.clamp(0.0, 1.0).toDouble();
    if (next != _progress) {
      _progress = next;
      changed = true;
    }
    if (!changed) return;
    _revision++;
    _frame.value++;
  }

  /// 从当前折点翻完或回弹。完成回调只触发一次，随后释放快照。
  void settle({required bool commit, required ValueChanged<bool> onComplete}) {
    if (!_active || _settling) return;
    _settling = true;
    _onComplete = (_) => onComplete(commit);
    final start = _progress;
    final target = commit ? 1.0 : 0.0;
    final distance = (target - start).abs();
    final size = _viewportSize;
    final safeSize = size.width > 0 && size.height > 0
        ? size
        : const Size(1, 1);
    final from = _currentCanonicalTouch(safeSize);
    final sideMode = _isSideMode(safeSize);
    final startCanonical = _dragStart != null
        ? _toCanonical(_dragStart!, safeSize)
        : from;
    final Offset to;
    if (sideMode) {
      to = commit
          ? Offset(startCanonical.dx - safeSize.width, from.dy)
          : Offset(startCanonical.dx, from.dy);
    } else {
      to = commit
          ? Offset(-safeSize.width, safeSize.height)
          : Offset(safeSize.width, safeSize.height);
    }
    _settleCanonical = from;

    final controller = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: (180 + 260 * distance).round().clamp(180, 440),
      ),
    );
    final curve = CurvedAnimation(
      parent: controller,
      curve: commit ? Curves.easeInOutCubic : Curves.easeOutCubic,
    );
    controller.addListener(() {
      if (!mounted) return;
      final t = curve.value;
      _progress = ui.lerpDouble(start, target, t) ?? start;
      _settleCanonical = Offset(
        ui.lerpDouble(from.dx, to.dx, t) ?? from.dx,
        ui.lerpDouble(from.dy, to.dy, t) ?? from.dy,
      );
      _revision++;
      _frame.value++;
    });
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _finishSettle(commit);
    });
    _animation?.dispose();
    _animation = controller;
    controller.forward(from: 0);
  }

  void _finishSettle(bool commit) {
    if (_completeNotified) return;
    _completeNotified = true;
    _progress = commit ? 1 : 0;
    _active = false;
    _settling = false;
    _settleCanonical = null;
    final callback = _onComplete;
    _onComplete = null;
    _releaseImages();
    if (mounted) setState(() {});
    callback?.call(commit);
    _animation?.dispose();
    _animation = null;
  }

  void cancel() {
    if (!_active) return;
    _animation?.stop();
    _active = false;
    _settling = false;
    _settleCanonical = null;
    _onComplete = null;
    _releaseImages();
    if (mounted) setState(() {});
  }

  void _releaseImages() {
    _turningPage?.dispose();
    _turningPage = null;
    _targetPage?.dispose();
    _targetPage = null;
  }

  @override
  void dispose() {
    _animation?.dispose();
    _frame.dispose();
    _releaseImages();
    super.dispose();
  }

  ReaderCurlFold _resolveFold(Size size) {
    final cached = _foldCache;
    if (cached != null &&
        _foldCacheRevision == _revision &&
        _foldCacheSize == size) {
      return cached;
    }
    final start = _dragStart;
    final Offset touch;
    if (_settling && _settleCanonical != null) {
      touch = _fromCanonical(_settleCanonical!, size);
    } else if (start != null) {
      touch = _effectiveTouchDuringDrag(size);
    } else {
      touch = _touchPosition ?? _defaultTouch(size);
    }
    final fold = start == null
        ? ReaderCurlFold(touch, size, direction: _direction)
        : ReaderCurlFold.sideDrag(
            touch: touch,
            start: start,
            size: size,
            direction: _direction,
          );
    _foldCache = fold;
    _foldCacheRevision = _revision;
    _foldCacheSize = size;
    return fold;
  }

  @override
  Widget build(BuildContext context) {
    final turningPage = _turningPage;
    if (!_active || turningPage == null) {
      return const SizedBox.expand();
    }

    final pageColor = widget.pageColor ?? Theme.of(context).canvasColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mirror = _direction == ReaderCurlDirection.backward;
    // 页面快照图层只在这里构建一次；后续拖动仅刷新 ClipPath/CustomPaint。
    final turningLayer = RepaintBoundary(
      child: RawImage(image: turningPage, fit: BoxFit.fill),
    );
    final backPaperColor = Color.alphaBlend(
      Colors.black.withValues(alpha: 0.06),
      pageColor,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest.isFinite
            ? constraints.biggest
            : MediaQuery.sizeOf(context);
        _viewportSize = size;

        return IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                key: const ValueKey<String>('reader-curl-paper-layer'),
                child: ColoredBox(color: pageColor),
              ),
              if (_targetPage case final target?)
                RepaintBoundary(
                  key: const ValueKey<String>('reader-curl-target-layer'),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: pageColor),
                      RawImage(image: target, fit: BoxFit.fill),
                    ],
                  ),
                ),
              ValueListenableBuilder<int>(
                valueListenable: _frame,
                builder: (context, _, _) {
                  final fold = _resolveFold(size);
                  if (fold.pageFullyTurned) return const SizedBox.expand();
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipPath(
                        clipper: ReaderCurlFrontClipper(fold, mirror: mirror),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: pageColor),
                            turningLayer,
                          ],
                        ),
                      ),
                      if (!fold.isFlat)
                        RepaintBoundary(
                          child: CustomPaint(
                            size: size,
                            painter: ReaderCurlFoldPainter(
                              fold: fold,
                              paperColor: backPaperColor,
                              isDark: isDark,
                              mirror: mirror,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
