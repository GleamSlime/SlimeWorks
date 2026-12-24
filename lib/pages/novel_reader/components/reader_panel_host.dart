import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';

enum ReaderPanelKind { catalog, notes, settings, more, search }

class ReaderPanelHost extends StatefulWidget {
  const ReaderPanelHost({
    required this.panelKey,
    required this.paperColor,
    required this.builders,
    this.onOpenChanged,
    this.onPanelChanged,
  }) : super(key: panelKey);

  final GlobalKey<ReaderPanelHostState> panelKey;
  final Color paperColor;
  final Map<ReaderPanelKind, WidgetBuilder> builders;
  final ValueChanged<bool>? onOpenChanged;

  /// 面板切换回调，供阅读页同步常驻底栏的选中态。
  final ValueChanged<ReaderPanelKind?>? onPanelChanged;

  /// 将面板类型映射为底栏选中项索引；隐藏笔记入口时目录/设置顺移为 0/1。
  static int selectedIndexFor(
    ReaderPanelKind? panel, {
    bool showNotes = true,
  }) => switch (panel) {
    ReaderPanelKind.catalog => 0,
    ReaderPanelKind.notes => showNotes ? 1 : -1,
    ReaderPanelKind.settings => showNotes ? 2 : 1,
    _ => -1,
  };

  @override
  State<ReaderPanelHost> createState() => ReaderPanelHostState();
}

class ReaderPanelHostState extends State<ReaderPanelHost>
    with TickerProviderStateMixin {
  static const Duration _sheetDuration = Duration(milliseconds: 300);
  static const double _dragCloseFactor = 0.3;

  ReaderPanelKind? _panel;
  bool _closing = false;
  int _animationGeneration = 0;

  // 用 notifier 而不是 setState：下拉时只平移面板，避免整块目录列表逐帧重建。
  final ValueNotifier<double> _dragOffset = ValueNotifier<double>(0);
  late final AnimationController _slideController;
  late final Animation<Offset> _slideAnimation;
  late final AnimationController _backdropController;
  late final Animation<double> _backdropAnimation;

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: _sheetDuration,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _slideController, curve: Curves.easeOut),
    );
    _backdropController = AnimationController(
      vsync: this,
      duration: _sheetDuration,
    );
    _backdropAnimation = CurvedAnimation(
      parent: _backdropController,
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _animationGeneration++;
    _slideController.dispose();
    _backdropController.dispose();
    _dragOffset.dispose();
    super.dispose();
  }

  bool get isOpen => _panel != null;

  void open(ReaderPanelKind panel) {
    if (!mounted) return;
    if (_panel == panel && !_closing) {
      close();
    } else {
      show(panel);
    }
  }

  void show(ReaderPanelKind panel) {
    if (!mounted) return;
    final wasOpen = _panel != null && !_closing;
    _animationGeneration++;
    _closing = false;
    _dragOffset.value = 0;
    _slideController.stop();
    _backdropController.stop();
    setState(() => _panel = panel);
    if (wasOpen) {
      // 切换面板时内容直接替换，只重新淡入遮罩。
      _slideController.value = 1;
      _backdropController.forward(from: 0);
    } else {
      _slideController.value = 0;
      _backdropController.value = 0;
      _slideController.forward();
      _backdropController.forward();
    }
    _notifyPanelChanged();
  }

  void close() {
    if (!mounted || _panel == null) return;
    _finishClose();
  }

  void _finishClose() {
    _animationGeneration++;
    _closing = false;
    _slideController.stop();
    _backdropController.stop();
    _slideController.value = 0;
    _backdropController.value = 0;
    _dragOffset.value = 0;
    setState(() => _panel = null);
    _notifyPanelChanged();
  }

  void _notifyPanelChanged() {
    widget.onPanelChanged?.call(_panel);
    widget.onOpenChanged?.call(_panel != null);
  }

  void _onDragStart(DragStartDetails details) {
    if (!_closing) return;
    // 收起动画途中重新抓住面板时，从当前位置恢复展开。
    _animationGeneration++;
    _closing = false;
    _slideController.forward();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    // 只累计向下拖动；向上拖动不做处理，避免和面板内部滚动冲突。
    final next = _dragOffset.value + details.delta.dy;
    final clamped = next < 0 ? 0.0 : next;
    if (clamped == _dragOffset.value) return;
    _dragOffset.value = clamped;
  }

  void _onDragEnd(DragEndDetails details) {
    final threshold =
        MediaQuery.sizeOf(context).height * _dragCloseFactor;
    if (_dragOffset.value > threshold) {
      _closeWithAnimation();
      return;
    }
    _dragOffset.value = 0;
  }

  void _onDragCancel() {
    if (_closing) return;
    _dragOffset.value = 0;
  }

  void _closeWithAnimation() {
    if (_panel == null) return;
    final generation = ++_animationGeneration;
    _closing = true;
    _slideController.reverse().whenCompleteOrCancel(() {
      if (!mounted || generation != _animationGeneration) return;
      _finishClose();
    });
  }

  double _dragOpacity(double threshold, double dragDistance) {
    final fadeStart = threshold * 0.5;
    final t = ((dragDistance - fadeStart) / (threshold - fadeStart)).clamp(
      0.0,
      1.0,
    );
    return 1.0 - t;
  }

  bool _showDragIndicator(ReaderPanelKind panel) =>
      panel != ReaderPanelKind.settings;

  @override
  Widget build(BuildContext context) {
    final panel = _panel;
    return PopScope(
      // 面板打开时先拦截系统返回并关闭面板；关闭后交还给阅读页退栈。
      canPop: panel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: panel == null
          ? const SizedBox.shrink()
          : _buildPanelOverlay(panel, context),
    );
  }

  Widget _buildPanelOverlay(ReaderPanelKind panel, BuildContext context) {
    final semantic = AppSemantic.of(context);
    final bottomBarHeight =
        ReaderMobileLayout.bottomBarHeight +
        MediaQuery.paddingOf(context).bottom;
    final closeThreshold =
        MediaQuery.sizeOf(context).height * _dragCloseFactor;
    final isSearch = panel == ReaderPanelKind.search;
    final sheet = _buildSheet(panel, context, semantic);
    // 面板滑入/拖拽独立成重绘边界，避免每帧连带重绘整页正文导致动画卡顿。
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: bottomBarHeight,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: close,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([
                          _backdropAnimation,
                          _dragOffset,
                        ]),
                        builder: (context, _) {
                          final opacity =
                              (_backdropAnimation.value *
                                      _dragOpacity(
                                        closeThreshold,
                                        _dragOffset.value,
                                      ))
                                  .clamp(0.0, 1.0);
                          // 搜索浮层是从正文直接铺开的整页，底板用纸张本身而不是半透明遮罩，
                          // 否则正文会从上面透出来，看起来像毛玻璃弹窗。
                          // 直接用带透明度的底色，避免整屏 Opacity 每帧开离屏图层。
                          final base = isSearch
                              ? widget.paperColor
                              : semantic.scrim.withValues(alpha: 0.35);
                          return ColoredBox(
                            color: base.withValues(
                              alpha: base.a * opacity,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: AnimatedBuilder(
                        animation: _slideAnimation,
                        child: RepaintBoundary(
                          child: ValueListenableBuilder<double>(
                            valueListenable: _dragOffset,
                            child: SizedBox(
                              width: double.infinity,
                              child: sheet,
                            ),
                            builder: (context, offset, child) {
                              final opacity = _dragOpacity(
                                closeThreshold,
                                offset,
                              ).clamp(0.5, 1.0);
                              return Transform.translate(
                                offset: Offset(0, offset),
                                child: Opacity(opacity: opacity, child: child),
                              );
                            },
                          ),
                        ),
                        builder: (context, child) => SlideTransition(
                          position: _slideAnimation,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSheet(
    ReaderPanelKind panel,
    BuildContext context,
    AppSemantic semantic,
  ) {
    final fullHeight =
        panel == ReaderPanelKind.catalog || panel == ReaderPanelKind.notes;
    final content = widget.builders[panel]!(context);
    final panelBody = Column(
      mainAxisSize: fullHeight ? MainAxisSize.max : MainAxisSize.min,
      children: [
        _buildDragHandle(semantic, panel),
        if (fullHeight)
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                SizedBox.expand(child: content),
                _buildContentDragArea(),
              ],
            ),
          )
        else
          Flexible(
            fit: FlexFit.loose,
            child: Stack(children: [content, _buildContentDragArea()]),
          ),
      ],
    );
    return Container(
      key: const ValueKey<String>('reader-panel-sheet'),
      decoration: BoxDecoration(
        color: widget.paperColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: fullHeight,
          bottom: false,
          // 宿主已通过 bottomBarHeight 避让底部安全区和底栏，
          // 面板内容不再重复消费一次安全区，避免底部出现双份留白。
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: panelBody,
          ),
        ),
      ),
    );
  }

  Widget _buildContentDragArea() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: scaleW(50),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: _onDragStart,
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        onVerticalDragCancel: _onDragCancel,
      ),
    );
  }

  /// 顶部拖拽提示条：既可视觉上提示「可下拉关闭」，也是稳定的拖拽落点。
  Widget _buildDragHandle(AppSemantic semantic, ReaderPanelKind panel) {
    final showIndicator = _showDragIndicator(panel);
    return GestureDetector(
      key: const ValueKey<String>('reader-panel-drag-handle'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      child: SizedBox(
        width: double.infinity,
        height: showIndicator ? scaleW(25) : scaleW(12),
        child: showIndicator
            ? Center(
                child: ValueListenableBuilder<double>(
                  valueListenable: _dragOffset,
                  builder: (context, offset, _) => CustomPaint(
                    size: Size(scaleW(72), scaleW(25)),
                    painter: _ArrowIndicatorPainter(
                      progress: (offset / 100).clamp(0.0, 1.0),
                      color: semantic.textTertiary.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// 下拉指示器：静止时是横线，向下拖动时渐变出箭头。
class _ArrowIndicatorPainter extends CustomPainter {
  _ArrowIndicatorPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = scaleW(4)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final lineWidth = size.width * 0.5;
    if (progress < 0.01) {
      final path = Path()
        ..moveTo(centerX - lineWidth / 2, centerY)
        ..lineTo(centerX + lineWidth / 2, centerY);
      canvas.drawPath(path, paint);
      return;
    }
    final arrowHeight = size.height * 0.2 * progress;
    final path = Path()
      ..moveTo(centerX - lineWidth / 2, centerY - arrowHeight / 2)
      ..lineTo(centerX, centerY + arrowHeight / 2)
      ..lineTo(centerX + lineWidth / 2, centerY - arrowHeight / 2);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ArrowIndicatorPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
