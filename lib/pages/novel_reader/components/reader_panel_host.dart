import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/panel_snap_physics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';

enum ReaderPanelKind { catalog, notes, settings, more, search }

class ReaderPanelHost extends StatefulWidget {
  const ReaderPanelHost({
    required this.panelKey,
    required this.paperColor,
    required this.builders,
    this.onOpenChanged,
  }) : super(key: panelKey);

  final GlobalKey<ReaderPanelHostState> panelKey;
  final Color paperColor;
  final Map<ReaderPanelKind, WidgetBuilder> builders;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<ReaderPanelHost> createState() => ReaderPanelHostState();
}

class ReaderPanelHostState extends State<ReaderPanelHost>
    with SingleTickerProviderStateMixin {
  ReaderPanelKind? _panel;
  // 用 notifier 而不是 setState：下拉时只平移面板，避免整块目录列表逐帧重建。
  final ValueNotifier<double> _dragOffset = ValueNotifier<double>(0);
  late final AnimationController _springController;
  int _springGeneration = 0;

  @override
  void initState() {
    super.initState();
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(() => _dragOffset.value = _springController.value);
  }

  void _stopSpring() {
    _springGeneration++;
    _springController.stop();
  }

  @override
  void dispose() {
    _springGeneration++;
    _springController.dispose();
    _dragOffset.dispose();
    super.dispose();
  }

  bool get isOpen => _panel != null;

  void open(ReaderPanelKind panel) {
    if (!mounted) return;
    setState(() => _panel = _panel == panel ? null : panel);
    widget.onOpenChanged?.call(isOpen);
  }

  void show(ReaderPanelKind panel) {
    if (!mounted) return;
    _stopSpring();
    setState(() {
      _panel = panel;
      _dragOffset.value = 0;
    });
    widget.onOpenChanged?.call(isOpen);
  }

  void close() {
    if (mounted && _panel != null) {
      _stopSpring();
      setState(() {
        _panel = null;
        _dragOffset.value = 0;
      });
      widget.onOpenChanged?.call(false);
    }
  }

  void _onDragStart(DragStartDetails details) {
    // 弹簧/抛掷动画尚未结束时允许直接抓住，从当前位移继续跟手。
    _stopSpring();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _stopSpring();
    // 只累计向下拖动；向上拖动不做处理，避免和面板内部滚动冲突。
    final next = _dragOffset.value + details.delta.dy;
    final clamped = next < 0 ? 0.0 : next;
    if (clamped == _dragOffset.value) return;
    _dragOffset.value = clamped;
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset.value > scaleW(48) || velocity > 900) {
      close();
      return;
    }
    _springToZero(velocity);
  }

  void _onDragCancel() => _springToZero(0);

  void _springToZero(double velocity) {
    final start = _dragOffset.value;
    if (start == 0) return;
    final simulation = SpringSimulation(
      panelSpringDescription(),
      start,
      0,
      velocity,
    );
    final generation = ++_springGeneration;
    _springController.value = start;
    _springController.animateWith(simulation).whenCompleteOrCancel(() {
      // 被新手势取消的旧动画不得把当前跟手位移清零。
      if (generation == _springGeneration && mounted) {
        _dragOffset.value = 0;
      }
    });
  }

  void _select(ReaderPanelKind panel) {
    if (_panel == panel) {
      close();
    } else {
      show(panel);
    }
  }

  int get _selectedIndex => switch (_panel) {
    ReaderPanelKind.catalog => 0,
    ReaderPanelKind.notes => 1,
    ReaderPanelKind.settings => 2,
    _ => -1,
  };

  @override
  Widget build(BuildContext context) {
    final panel = _panel;
    return PopScope(
      // 面板打开时先拦截系统返回并关闭面板；关闭后交还给阅读页退栈。
      canPop: panel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: AnimatedSwitcher(
        duration: AppMotion.base,
        switchInCurve: AppMotion.decelerate,
        switchOutCurve: AppMotion.accelerate,
        transitionBuilder: (child, animation) {
          final position = Tween<Offset>(
            begin: const Offset(0, 0.06),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: position, child: child),
          );
        },
        child: panel == null
            ? const SizedBox.shrink(
                key: ValueKey<String>('reader-panel-closed'),
              )
            : KeyedSubtree(
                key: ValueKey<ReaderPanelKind>(panel),
                child: _buildPanelContent(panel, context),
              ),
      ),
    );
  }

  Widget _buildPanelContent(ReaderPanelKind panel, BuildContext context) {
    final semantic = AppSemantic.of(context);
    final bottomBarHeight =
        ReaderMobileLayout.bottomBarHeight +
        MediaQuery.paddingOf(context).bottom;
    final fullHeight =
        panel == ReaderPanelKind.catalog || panel == ReaderPanelKind.notes;
    final content = widget.builders[panel]!(context);
    final panelBody = Column(
      mainAxisSize: fullHeight ? MainAxisSize.max : MainAxisSize.min,
      children: [
        _buildDragHandle(semantic),
        if (fullHeight)
          Expanded(child: SizedBox.expand(child: content))
        else
          Flexible(fit: FlexFit.loose, child: content),
      ],
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: close,
            // 搜索浮层是从正文直接铺开的整页，底板用纸张本身而不是半透明遮罩，
            // 否则正文会从上面透出来，看起来像毛玻璃弹窗。
            child: ColoredBox(
              color: panel == ReaderPanelKind.search
                  ? widget.paperColor
                  : semantic.scrim.withValues(alpha: 0.35),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: bottomBarHeight,
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ValueListenableBuilder<double>(
                valueListenable: _dragOffset,
                // 宿主已通过 bottomBarHeight 避让底部安全区和底栏，
                // 面板内容不再重复消费一次安全区，避免底部出现双份留白。
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: panelBody,
                ),
                builder: (context, offset, child) => Transform.translate(
                  offset: Offset(0, offset.clamp(0, scaleW(120))),
                  child: child,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ReaderBottomBar(
            backgroundColor: widget.paperColor,
            selectedIndex: _selectedIndex,
            onCatalogPressed: () => _select(ReaderPanelKind.catalog),
            onNotesPressed: () => _select(ReaderPanelKind.notes),
            onSettingsPressed: () => _select(ReaderPanelKind.settings),
          ),
        ),
      ],
    );
  }

  /// 顶部拖拽提示条：既可视觉上提示「可下拉关闭」，也是稳定的拖拽落点。
  Widget _buildDragHandle(AppSemantic semantic) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      child: Container(
        key: const ValueKey<String>('reader-panel-drag-handle'),
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: scaleW(8)),
        decoration: BoxDecoration(
          color: widget.paperColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Center(
          child: Container(
            width: scaleW(36),
            height: scaleW(4),
            decoration: BoxDecoration(
              color: semantic.textTertiary.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(scaleW(2)),
            ),
          ),
        ),
      ),
    );
  }
}
