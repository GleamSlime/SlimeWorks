import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_fold_geometry.dart';

/// 仿真翻页绘制层。
///
/// 只消费阅读器已经捕获的页面快照，不构建正文，也不持有第二套页码控制器。
/// 拖动时折点跟随手指；松手后从同一折点翻完或回弹。
class ReaderCurlEffect extends StatefulWidget {
  const ReaderCurlEffect({super.key});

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
  double? _settleX;
  double? _settleY;

  /// 拖动/松手动画只通知几何层重绘，不重建整棵效果子树和静态页面图层。
  final ValueNotifier<int> _frame = ValueNotifier<int>(0);
  int _revision = 0;
  ReaderCurlFold? _foldCache;
  int _foldCacheRevision = -1;
  Size _foldCacheSize = Size.zero;

  bool get isActive => _active;
  double get progress => _progress;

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
    _settleX = null;
    _settleY = null;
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
    final width = _viewportSize.width;
    final height = _viewportSize.height;
    final startX =
        _touchPosition?.dx ??
        width - start * width * ReaderCurlGesture.travelFraction;
    final startY = _touchPosition?.dy ?? _dragStart?.dy ?? height * 0.78;
    final dragStart = _dragStart;
    final sideStart =
        dragStart != null &&
        ReaderCurlFold.isSideStart(dragStart, _viewportSize);
    final topCornerStart =
        dragStart != null &&
        !sideStart &&
        dragStart.dy < _viewportSize.height / 2;
    final sideBackward =
        _direction == ReaderCurlDirection.backward && sideStart;
    final endX = commit
        ? (sideBackward ? width * 2 : -width)
        : (sideBackward ? 0.0 : width);
    // 上角卷曲保持向上收起；侧边与下角仍向底部收束。
    final endY = topCornerStart ? 0.0 : height;
    _settleX = startX;
    _settleY = startY;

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
      _settleX = ui.lerpDouble(startX, endX, t);
      _settleY = ui.lerpDouble(startY, endY, t);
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
    final height = size.height > 0 ? size.height : 1.0;
    final width = size.width > 0 ? size.width : 1.0;
    final dragX =
        width - _progress * width * ReaderCurlGesture.travelFraction;
    final touch = Offset(
      _settleX ?? _touchPosition?.dx ?? dragX,
      (_settleY ?? _touchPosition?.dy ?? height * 0.78)
          .clamp(1.0, height)
          .toDouble(),
    );
    final dragStart = _dragStart;
    final fold = dragStart == null
        ? ReaderCurlFold(touch, size)
        : ReaderCurlFold.sideDrag(
            touch: touch,
            start: dragStart,
            size: size,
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

    final paperColor = Theme.of(context).canvasColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mirror = _direction == ReaderCurlDirection.backward;
    // 页面快照图层只在这里构建一次；后续拖动仅刷新 ClipPath/CustomPaint。
    final turningLayer = RepaintBoundary(
      child: RawImage(image: turningPage, fit: BoxFit.fill),
    );
    final backPaperColor = Color.alphaBlend(
      Colors.black.withValues(alpha: 0.06),
      paperColor,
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
                child: ColoredBox(color: paperColor),
              ),
              if (_targetPage case final target?)
                RepaintBoundary(
                  key: const ValueKey<String>('reader-curl-target-layer'),
                  child: RawImage(image: target, fit: BoxFit.fill),
                ),
              ValueListenableBuilder<int>(
                valueListenable: _frame,
                builder: (context, _, __) {
                  final fold = _resolveFold(size);
                  if (fold.pageFullyTurned) return const SizedBox.expand();
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipPath(
                        clipper: ReaderCurlFrontClipper(fold, mirror: mirror),
                        child: turningLayer,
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
