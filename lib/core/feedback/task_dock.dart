import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart' show goRouter;
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/glass_surface.dart';

import 'task_center.dart';
import 'task_dock_progress_ring.dart';
import 'task_dock_route_observer.dart';

part 'task_dock_panel.dart';

/// 任务坞三态：最小圆环、当前任务展开、列表展开。
enum _TaskDockView { minimal, peek, list }

/// 全局任务坞：除阅读器 / 全屏查看器外均正常显示；书库专属任务仅在书库展示，
/// N/N 为当前页面可见任务组的已结束任务组（含失败）/ 总任务组。
class TaskDock extends StatefulWidget {
  const TaskDock({
    super.key,
    required this.center,
    this.onCancel,
    this.onOpenNotifications,
    this.router,
    this.routeObserver,
    this.hidden = false,
  });

  final TaskCenter center;
  final ValueChanged<String>? onCancel;
  final VoidCallback? onOpenNotifications;

  /// 弹窗打开时仅隐藏而不卸载，保留列表展开等组件状态。
  final bool hidden;

  /// 用于判断路由可见性；为空时取最近 GoRouter，再回退全局路由。
  final GoRouter? router;

  /// 根 Navigator 直接 push 的非书库路由观察器。
  final TaskDockRouteObserver? routeObserver;

  @override
  State<TaskDock> createState() => _TaskDockState();
}

class _TaskDockState extends State<TaskDock> {
  _TaskDockView _view = _TaskDockView.minimal;
  bool _pointerInside = false;
  Timer? _collapseTimer;
  GoRouter? _router;
  TaskDockRouteObserver? _routeObserver;
  String _location = '';

  @override
  void initState() {
    super.initState();
    widget.center.addListener(_onChanged);
    _bindRouteObserver(widget.routeObserver ?? TaskDockRouteObserver.shared);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindRouter();
  }

  @override
  void didUpdateWidget(covariant TaskDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.center, widget.center)) {
      oldWidget.center.removeListener(_onChanged);
      widget.center.addListener(_onChanged);
    }
    if (widget.hidden && !oldWidget.hidden) {
      // 弹窗打开时清理悬停/长按瞬时态，关闭后只恢复用户点击固定的列表态。
      _collapseTimer?.cancel();
      _collapseTimer = null;
      _pointerInside = false;
      if (_view == _TaskDockView.peek) {
        _view = _TaskDockView.minimal;
      }
    }
    _bindRouter();
    _bindRouteObserver(widget.routeObserver ?? TaskDockRouteObserver.shared);
  }

  void _bindRouteObserver(TaskDockRouteObserver next) {
    if (identical(next, _routeObserver)) return;
    _routeObserver?.removeListener(_onOverlayRoutesChanged);
    _routeObserver = next..addListener(_onOverlayRoutesChanged);
  }

  void _bindRouter() {
    final next = widget.router ?? GoRouter.maybeOf(context) ?? goRouter;
    if (identical(next, _router)) return;
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _router = next;
    _router?.routerDelegate.addListener(_onRouteChanged);
    _location = _readLocation();
  }

  String _readLocation() {
    final configuration = _router?.routerDelegate.currentConfiguration;
    return configuration != null && configuration.isNotEmpty
        ? configuration.uri.path
        : '';
  }

  void _onRouteChanged() {
    if (!mounted) return;
    final next = _readLocation();
    if (next == _location) return;
    setState(() {
      _location = next;
      if (!taskDockVisibleForLocation(next)) _resetInteraction();
    });
  }

  void _onOverlayRoutesChanged() {
    if (!mounted) return;
    final binding = WidgetsBinding.instance;
    // 路由观察器可能在构建阶段同步回调（如根 Navigator 首次 push），
    // 此时延迟到帧后刷新，避免 setState during build。
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (mounted) _applyOverlayRouteChange();
      });
      return;
    }
    _applyOverlayRouteChange();
  }

  void _applyOverlayRouteChange() {
    setState(() {
      if (_readerOverlayActive) _resetInteraction();
    });
  }

  bool get _readerOverlayActive =>
      _routeObserver?.readerIn(_router?.routerDelegate.navigatorKey.currentState) ??
      false;

  /// 当前页面应展示的任务：书库相关任务只在书库页面出现，其他页面过滤掉。
  List<AppTask> get _locationTasks {
    final tasks = widget.center.visibleTasks;
    if (isLibraryRouteForTaskDock(_location)) return tasks;
    return tasks.where((task) => !task.libraryOnly).toList(growable: false);
  }

  int get _locationFinishedGroups =>
      _locationTasks.where((task) => task.finished).length;

  int get _locationFailedGroups =>
      _locationTasks.where((task) => task.failed).length;

  bool get _visible =>
      taskDockVisibleForLocation(_location) &&
      !_readerOverlayActive &&
      _locationTasks.isNotEmpty;

  void _resetInteraction() {
    _collapseTimer?.cancel();
    _collapseTimer = null;
    _pointerInside = false;
    _view = _TaskDockView.minimal;
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _routeObserver?.removeListener(_onOverlayRoutesChanged);
    widget.center.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _handleTap(bool mobile) {
    _collapseTimer?.cancel();
    setState(() {
      if (_view == _TaskDockView.list) {
        _view = mobile
            ? _TaskDockView.minimal
            : _pointerInside
            ? _TaskDockView.peek
            : _TaskDockView.minimal;
      } else {
        _view = _TaskDockView.list;
      }
    });
  }

  void _handleHoverEnter() {
    _collapseTimer?.cancel();
    if (_view == _TaskDockView.minimal) {
      setState(() => _view = _TaskDockView.peek);
    }
  }

  void _handleHoverExit() {
    if (_view != _TaskDockView.peek) return;
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      if (_view == _TaskDockView.peek && !_pointerInside) {
        setState(() => _view = _TaskDockView.minimal);
      }
    });
  }

  void _handleLongPressStart() {
    if (_view == _TaskDockView.list) return;
    _collapseTimer?.cancel();
    setState(() => _view = _TaskDockView.peek);
  }

  void _handleLongPressEnd() {
    if (_view == _TaskDockView.peek) {
      setState(() => _view = _TaskDockView.minimal);
    }
  }

  void _closeList() {
    _collapseTimer?.cancel();
    setState(() => _view = _TaskDockView.minimal);
  }

  double _progressOf(List<AppTask> tasks) {
    if (tasks.isEmpty) return 0;
    var sum = 0.0;
    for (final task in tasks) {
      sum += task.finished ? 1 : (task.ratio ?? 0).clamp(0.0, 1.0);
    }
    return (sum / tasks.length).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) return const SizedBox.shrink();
    final show = _visible;
    final mobile = !isDesktop || MediaQuery.sizeOf(context).width <= 600;
    final bottom = mobile
        ? MediaQuery.paddingOf(context).bottom + scaleW(64)
        : scaleW(16);
    return Positioned(
      right: scaleW(16),
      bottom: bottom,
      child: IgnorePointer(
        ignoring: !show,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          reverseDuration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: .92, end: 1).animate(animation),
              alignment: Alignment.bottomRight,
              child: child,
            ),
          ),
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.bottomRight,
            children: [...previousChildren, ?currentChild],
          ),
          child: show
              ? KeyedSubtree(
                  key: const ValueKey('task-dock-visible'),
                  child: _buildDock(context, mobile: mobile),
                )
              : const SizedBox.shrink(key: ValueKey('task-dock-hidden')),
        ),
      ),
    );
  }

  Widget _buildDock(BuildContext context, {required bool mobile}) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final panelWidth = math.min(
      scaleW(320),
      math.max(scaleW(200), screenWidth - scaleW(32)),
    );
    final peekWidth = math.min(
      scaleW(296),
      math.max(scaleW(180), screenWidth - scaleW(32)),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomRight,
          // 列表展开动画不裁剪面板投影，否则玻璃面板阴影会在边缘被切平。
          clipBehavior: Clip.none,
          child: _view == _TaskDockView.list
              ? Padding(
                  key: const ValueKey('task-dock-list'),
                  padding: EdgeInsets.only(bottom: scaleW(8)),
                  child: SizedBox(
                    width: panelWidth,
                    child: TaskPanel(
                      center: widget.center,
                      tasks: _locationTasks,
                      onCancel: widget.onCancel,
                      onClose: _closeList,
                      onOpenNotifications: widget.onOpenNotifications,
                    ),
                  ),
                )
              : const SizedBox.shrink(key: ValueKey('task-dock-list-empty')),
        ),
        _buildTrigger(context, mobile: mobile, peekWidth: peekWidth),
      ],
    );
    if (mobile) return content;
    return MouseRegion(
      onEnter: (_) {
        _pointerInside = true;
        _handleHoverEnter();
      },
      onExit: (_) {
        _pointerInside = false;
        _handleHoverExit();
      },
      child: content,
    );
  }

  Widget _buildTrigger(
    BuildContext context, {
    required bool mobile,
    required double peekWidth,
  }) {
    final m = AppTheme.metrics;
    final collapsedSize = scaleW(56);
    final minimal = _view == _TaskDockView.minimal;
    return GestureDetector(
      key: const ValueKey('task-dock-trigger'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _handleTap(mobile),
      onLongPressStart: mobile ? (_) => _handleLongPressStart() : null,
      onLongPressEnd: mobile ? (_) => _handleLongPressEnd() : null,
      onLongPressCancel: mobile ? _handleLongPressEnd : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: minimal ? collapsedSize : peekWidth,
        height: collapsedSize,
        child: GlassFloat(
          borderRadius: m.radiusPill,
          padding: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: m.radiusPill,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                fit: StackFit.expand,
                alignment: Alignment.center,
                children: [...previousChildren, ?currentChild],
              ),
              child: minimal
                  ? _buildMinimal(context)
                  : _buildPeek(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinimal(BuildContext context) {
    final tasks = _locationTasks;
    return SizedBox.expand(
      key: const ValueKey('task-dock-minimal'),
      child: TaskDockProgressRing(
        key: const ValueKey('task-dock-progress-ring'),
        progress: _progressOf(tasks),
        label: '$_locationFinishedGroups/${tasks.length}',
        failed: _locationFailedGroups > 0,
      ),
    );
  }

  Widget _buildPeek(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final tasks = _locationTasks;
    final failed = _locationFailedGroups > 0;
    final active = tasks
        .where((task) => !task.finished)
        .toList(growable: false);
    final running = active.any((task) => task.status != AppTaskStatus.paused);
    final paused = active.isNotEmpty && !running;
    final allFinished = _locationFinishedGroups == tasks.length;
    final title = failed
        ? (active.isNotEmpty ? '后台任务 · 有失败项' : '任务已结束 · 有待处理失败')
        : allFinished
        ? '后台任务已完成'
        : '后台任务';
    final current = active.isEmpty ? null : active.first;
    return SizedBox.expand(
      key: ValueKey(
        _view == _TaskDockView.list
            ? 'task-dock-list-trigger'
            : 'task-dock-peek',
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
        child: Row(
          children: [
            _TaskStatusIcon(running: running, failed: failed, paused: paused),
            SizedBox(width: m.kSpace8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: AppTextStyles.rowTitle(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: scaleW(1)),
                  Text(
                    current?.title ??
                        (failed ? '失败项已保留，展开查看' : '全部任务已结束'),
                    style: AppTextStyles.caption(
                      context,
                    ).copyWith(color: s.textTertiary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            SizedBox(width: m.kSpace8),
            Text(
              '$_locationFinishedGroups/${tasks.length}',
              key: const ValueKey('task-dock-peek-count'),
              style: AppTextStyles.caption(context).copyWith(
                color: failed ? s.danger.color : s.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(width: m.kSpace4),
            DrawIcon(
              _view == _TaskDockView.list
                  ? StrokeIcons.close
                  : StrokeIcons.expandLess,
              size: m.iconSize12,
              color: s.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
