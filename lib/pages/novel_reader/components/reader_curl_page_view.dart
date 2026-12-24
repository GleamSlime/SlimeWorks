import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_effect.dart';

/// 带纸张卷曲效果的分页阅读器。
///
/// 真实 PageView 始终是页码控制器；卷曲期间仅额外构建目标页并把翻动页
/// 栅格化，避免逐帧重排正文。调用方仍通过 [onPageChanged] 保存进度。
/// 卷曲翻页的离屏快照页标记：仅渲染正文，不挂载选区/批注气泡等交互状态。
class ReaderCurlPagePreviewScope extends InheritedWidget {
  const ReaderCurlPagePreviewScope({super.key, required super.child});

  static bool isPreview(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ReaderCurlPagePreviewScope>() !=
      null;

  @override
  bool updateShouldNotify(ReaderCurlPagePreviewScope oldWidget) => false;
}

class ReaderCurlPageView extends StatefulWidget {
  const ReaderCurlPageView({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.itemBuilder,
    required this.onPageChanged,
    this.enabled = true,
    this.pageColor,
    this.pageViewKey,
    this.physics,
    this.onPreviousChapter,
    this.onNextChapter,
    this.onTurnStart,
    this.onUserSwipe,
    this.canStartDrag,
  });

  final PageController controller;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ValueChanged<int> onPageChanged;
  final bool enabled;

  /// 阅读页纸张底色，用于给栅格化快照补不透明背景，避免下一页透出。
  final Color? pageColor;
  final Key? pageViewKey;
  final ScrollPhysics? physics;
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;
  final VoidCallback? onTurnStart;

  /// 真实左右拖动开始；按钮/键盘的程序翻页不会触发。
  final VoidCallback? onUserSwipe;

  /// 外层长按进入文字选择或命中批注后返回 false，本次触摸不再参与翻页。
  final bool Function(int pointer)? canStartDrag;

  @override
  State<ReaderCurlPageView> createState() => ReaderCurlPageViewState();
}

class ReaderCurlPageViewState extends State<ReaderCurlPageView> {
  final GlobalKey _boundaryKey = GlobalKey();
  final GlobalKey _fallbackTargetKey = GlobalKey();
  final GlobalKey<ReaderCurlEffectState> _effectKey = GlobalKey();
  final ReaderCurlGesture _gesture = ReaderCurlGesture();
  VelocityTracker? _velocityTracker;
  int? _pointer;
  int? _targetIndex;
  ReaderCurlDirection? _direction;
  bool _capturing = false;
  bool _baseReady = false;
  bool _needsFallbackTarget = false;
  Offset? _touchPosition;
  Offset? _dragStart;
  final Map<int, GlobalKey> _pageKeys = <int, GlobalKey>{};
  bool _settling = false;
  bool? _pendingCommit;
  double _lastProgress = 0;

  @override
  void didUpdateWidget(covariant ReaderCurlPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount) {
      _pageKeys.removeWhere((index, key) => index >= widget.itemCount);
    }
  }

  int get _currentIndex {
    if (widget.controller.hasClients) {
      final position = widget.controller.position;
      if (position.hasPixels && position.viewportDimension > 0) {
        return (position.pixels / position.viewportDimension).round().clamp(
          0,
          widget.itemCount - 1,
        );
      }
    }
    return widget.controller.initialPage.clamp(0, widget.itemCount - 1);
  }

  bool get _canPrevious =>
      _currentIndex > 0 || widget.onPreviousChapter != null;
  bool get _canNext =>
      _currentIndex < widget.itemCount - 1 || widget.onNextChapter != null;

  void _handleDown(PointerDownEvent event) {
    if (!widget.enabled || _settling) return;
    _pointer = event.pointer;
    _touchPosition = event.localPosition;
    _dragStart = event.localPosition;
    _gesture.down(event.localPosition);
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.localPosition);
  }

  void _handleMove(PointerMoveEvent event) {
    if (!widget.enabled || event.pointer != _pointer || _settling) return;
    if (_direction == null &&
        widget.canStartDrag?.call(event.pointer) == false) {
      _pointer = null;
      _gesture.reset();
      _velocityTracker = null;
      return;
    }
    _velocityTracker?.addPosition(event.timeStamp, event.localPosition);
    _touchPosition = event.localPosition;
    final accepted = _gesture.move(
      event.localPosition,
      width: context.size?.width ?? MediaQuery.sizeOf(context).width,
      canTurnForward: _canNext,
      canTurnBackward: _canPrevious,
    );
    if (!accepted) return;

    if (_direction == null) {
      final direction = _gesture.direction!;
      final forward = direction == ReaderCurlDirection.forward;
      final target = _currentIndex + (forward ? 1 : -1);
      _direction = direction;
      _targetIndex = target >= 0 && target < widget.itemCount ? target : null;
      _baseReady = false;
      _lastProgress = _gesture.progress;
      widget.onTurnStart?.call();
      widget.onUserSwipe?.call();
      setState(() {});
      _scheduleCapture();
    }
    _lastProgress = _gesture.progress;
    _effectKey.currentState?.updateProgress(
      _lastProgress,
      touchPosition: _touchPosition,
    );
  }

  void _scheduleCapture() {
    if (_capturing || _direction == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _capture());
  }

  Future<void> _capture() async {
    if (!mounted || _capturing || _direction == null) return;
    _capturing = true;
    final direction = _direction!;
    ui.Image? image;
    ui.Image? targetImage;
    try {
      // 两个方向都抓当前页；目标页在快照就绪后铺到纸张下面。
      var boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      // 上一页覆盖层刚插入时，等下一帧完成布局和绘制。
      if (boundary == null || !boundary.hasSize) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _direction != direction) return;
        boundary =
            _boundaryKey.currentContext?.findRenderObject()
                as RenderRepaintBoundary?;
      }
      if (boundary == null || !boundary.hasSize) {
        _fallbackAfterCaptureFailure();
        return;
      }
      final ratio = math.min(MediaQuery.devicePixelRatioOf(context), 2.0);
      image = await boundary.toImage(pixelRatio: ratio);
      if (!mounted || _direction != direction) return;
      final target = _targetIndex;
      if (target != null) {
        var targetBoundary =
            _pageKeys[target]?.currentContext?.findRenderObject()
                as RenderRepaintBoundary?;
        if (targetBoundary != null && targetBoundary.debugNeedsPaint) {
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || _direction != direction) return;
          targetBoundary =
              _pageKeys[target]?.currentContext?.findRenderObject()
                  as RenderRepaintBoundary?;
        }
        if (targetBoundary == null ||
            !targetBoundary.hasSize ||
            targetBoundary.debugNeedsPaint) {
          _needsFallbackTarget = true;
          if (mounted) setState(() {});
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || _direction != direction) return;
          targetBoundary =
              _fallbackTargetKey.currentContext?.findRenderObject()
                  as RenderRepaintBoundary?;
          if (targetBoundary?.debugNeedsPaint == true) {
            await WidgetsBinding.instance.endOfFrame;
            if (!mounted || _direction != direction) return;
          }
        }
        if (targetBoundary != null &&
            targetBoundary.hasSize &&
            !targetBoundary.debugNeedsPaint) {
          targetImage = await targetBoundary.toImage(pixelRatio: ratio);
        }
      }
      if (!mounted || _direction != direction) return;
      _baseReady = true;
      _needsFallbackTarget = false;
      _effectKey.currentState?.begin(
        direction: direction,
        turningPage: image,
        targetPage: targetImage,
        touchPosition: _touchPosition,
        dragStart: _dragStart,
      );
      _effectKey.currentState?.updateProgress(
        _lastProgress,
        touchPosition: _touchPosition,
      );
      if (mounted) setState(() {});
      _startPendingSettle();
    } catch (_) {
      _fallbackAfterCaptureFailure();
    } finally {
      image?.dispose();
      targetImage?.dispose();
      _capturing = false;
    }
  }

  void _fallbackAfterCaptureFailure() {
    if (_settling && _pendingCommit != null) {
      _complete(_pendingCommit!);
    }
  }

  void _handleUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final active = _direction != null;
    final velocity = _velocityTracker?.getVelocity().pixelsPerSecond.dx ?? 0;
    _pointer = null;
    _velocityTracker = null;
    if (!active) {
      _gesture.reset();
      return;
    }
    _finishGesture(_gesture.shouldCommit(velocityX: velocity));
  }

  void _handleCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _velocityTracker = null;
    if (_direction != null) _finishGesture(false);
  }

  void _finishGesture(bool commit) {
    if (_settling) return;
    _settling = true;
    _pendingCommit = commit;
    _gesture.reset();
    if (!_startPendingSettle()) {
      // 快照可能还在等第一帧。不能在这里直接结束，否则快速松手会吞掉翻页；
      // 捕获失败时 _fallbackAfterCaptureFailure 会走原页码切换兜底。
      _scheduleCapture();
    }
  }

  bool _startPendingSettle() {
    final commit = _pendingCommit;
    final effect = _effectKey.currentState;
    if (commit == null || effect == null || !effect.isActive) return false;
    effect.settle(commit: commit, onComplete: _complete);
    return true;
  }

  void _complete(bool commit) {
    final direction = _direction;
    if (direction == null) return;
    final target = _targetIndex;
    final shouldChangePage = commit && target != null;
    _direction = null;
    _targetIndex = null;
    _baseReady = false;
    _lastProgress = 0;
    _touchPosition = null;
    _dragStart = null;
    _settling = false;
    _pendingCommit = null;
    if (shouldChangePage) {
      // 底层 PageView 在卷曲期间被隐藏。先同步到目标页，再让它随
      // 本次构建恢复显示，避免恢复瞬间仍露出旧页。
      widget.controller.jumpToPage(target);
    }
    if (mounted) setState(() {});
    if (!commit) return;
    if (target != null) return;
    if (direction == ReaderCurlDirection.forward) {
      widget.onNextChapter?.call();
    } else {
      widget.onPreviousChapter?.call();
    }
  }

  /// 点按、键盘和按钮使用同一套翻完动画；章节边界直接交给换章回调。
  void turnPage(int delta) {
    if (!widget.enabled || _settling) return;
    final forward = delta > 0;
    final target = _currentIndex + (forward ? 1 : -1);
    if (target < 0 || target >= widget.itemCount) {
      if (forward) {
        widget.onNextChapter?.call();
      } else {
        widget.onPreviousChapter?.call();
      }
      return;
    }
    final direction = forward
        ? ReaderCurlDirection.forward
        : ReaderCurlDirection.backward;
    _direction = direction;
    _targetIndex = target;
    _baseReady = false;
    _lastProgress = 0;
    _touchPosition = null;
    _dragStart = null;
    _settling = true;
    _pendingCommit = true;
    widget.onTurnStart?.call();
    setState(() {});
    _scheduleCapture();
  }

  @override
  Widget build(BuildContext context) {
    final pageView = NotificationListener<ScrollStartNotification>(
      onNotification: (notification) {
        // 双栏/关闭仿真时仍由原生 PageView 处理横滑；只在真实拖动时进入沉浸。
        if (!widget.enabled &&
            notification.dragDetails != null &&
            notification.metrics.axis == Axis.horizontal) {
          widget.onUserSwipe?.call();
        }
        return false;
      },
      child: PageView.builder(
        key: widget.pageViewKey,
        controller: widget.controller,
        physics: widget.enabled
            ? const NeverScrollableScrollPhysics()
            : widget.physics,
        // 相邻 HTML 页共用选区 notifier，不能为快照预构建多页；
        // 目标页缺失时由下方 fallback 单独构建并栅格化。
        allowImplicitScrolling: false,
        scrollCacheExtent: const ScrollCacheExtent.viewport(0),
        itemCount: widget.itemCount,
        onPageChanged: widget.onPageChanged,
        itemBuilder: (context, index) {
          final key = _pageKeys.putIfAbsent(index, GlobalKey.new);
          return RepaintBoundary(
            key: key,
            child: widget.itemBuilder(context, index),
          );
        },
      ),
    );
    final direction = _direction;
    final target = _targetIndex;
    final pageColor = widget.pageColor ?? Theme.of(context).canvasColor;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleDown,
      onPointerMove: _handleMove,
      onPointerUp: _handleUp,
      onPointerCancel: _handleCancel,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_needsFallbackTarget && target != null)
            IgnorePointer(
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: 0.01,
                  child: RepaintBoundary(
                    key: _fallbackTargetKey,
                    child: ColoredBox(
                      color: pageColor,
                      child: ReaderCurlPagePreviewScope(
                        child: widget.itemBuilder(context, target),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          RepaintBoundary(
            key: _boundaryKey,
            child: ColoredBox(
              color: pageColor,
              child: Opacity(
                key: const ValueKey<String>('reader-curl-base-opacity'),
                opacity: _baseReady && direction != null ? 0 : 1,
                child: pageView,
              ),
            ),
          ),
          ReaderCurlEffect(key: _effectKey, pageColor: pageColor),
        ],
      ),
    );
  }
}
