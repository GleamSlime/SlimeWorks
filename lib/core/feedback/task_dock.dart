import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart'
    show goRouter, navigatorKey;
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/glass_surface.dart';

import 'app_sheet.dart';
import 'task_center.dart';
import 'task_dock_route_observer.dart';

/// 全局任务坞：N/N 为已结束任务组（含失败）/ 总任务组。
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

  /// 弹窗打开时仅隐藏而不卸载，保留固定展开等组件状态。
  final bool hidden;

  /// 用于判断阅读器隐藏；为空时取最近 GoRouter，再回退全局路由。
  final GoRouter? router;

  /// 根 Navigator 直接 push 的阅读器观察器。
  final TaskDockRouteObserver? routeObserver;

  @override
  State<TaskDock> createState() => _TaskDockState();
}

class _TaskDockState extends State<TaskDock> {
  bool _pinned = false;
  bool _hovered = false;
  Timer? _closeTimer;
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
      // 弹窗打开时清理悬停态，关闭后只恢复用户固定展开的状态。
      _closeTimer?.cancel();
      _hovered = false;
    }
    _bindRouter();
    _bindRouteObserver(widget.routeObserver ?? TaskDockRouteObserver.shared);
  }

  void _bindRouteObserver(TaskDockRouteObserver next) {
    if (identical(next, _routeObserver)) return;
    _routeObserver?.removeListener(_onReaderRoutesChanged);
    _routeObserver = next..addListener(_onReaderRoutesChanged);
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
    setState(() => _location = next);
  }

  void _onReaderRoutesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _routeObserver?.removeListener(_onReaderRoutesChanged);
    widget.center.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  bool get _expanded => _pinned || _hovered;

  Future<void> _openMobileSheet() async {
    // 普通页面优先使用当前 Navigator，避免测试或多个 MaterialApp 之间残留
    // 全局 key 上下文。TaskDock 位于 MaterialApp.builder 的根 Stack 时，
    // 自身 context 在 Navigator 外，再回退到 GoRouter 的根 Navigator context。
    final hasRootNavigator =
        Navigator.maybeOf(context, rootNavigator: true) != null;
    final navigatorContext = hasRootNavigator
        ? context
        : navigatorKey.currentContext;
    if (navigatorContext == null || !navigatorContext.mounted) return;
    await AppSheet.show<void>(
      navigatorContext,
      title: '任务详情',
      subtitle:
          '${widget.center.finishedGroups}/${widget.center.totalGroups} 组已结束 · 失败记录会保留',
      initialChildSize: .68,
      minChildSize: .35,
      maxChildSize: .92,
      builder: (_) =>
          TaskList(center: widget.center, onCancel: widget.onCancel),
      actionsBuilder: (sheetContext) => [
        TextButton(
          onPressed: () {
            widget.center.clearFinished();
            Navigator.of(sheetContext).pop();
          },
          child: const Text('清理完成'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) return const SizedBox.shrink();
    if (!taskDockVisibleForLocation(_location) ||
        (_routeObserver?.readerIn(
              _router?.routerDelegate.navigatorKey.currentState,
            ) ??
            false)) {
      return const SizedBox.shrink();
    }
    final tasks = widget.center;
    if (tasks.totalGroups == 0) return const SizedBox.shrink();
    final mobile = !isDesktop || MediaQuery.sizeOf(context).width <= 600;
    final bottom = mobile
        ? MediaQuery.paddingOf(context).bottom + scaleW(64)
        : scaleW(16);

    return Positioned(
      right: scaleW(16),
      bottom: bottom,
      child: mobile
          ? _buildTrigger(context, mobile: true)
          : _buildDesktop(context),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        _closeTimer?.cancel();
        setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_pinned) return;
        _closeTimer?.cancel();
        _closeTimer = Timer(const Duration(milliseconds: 220), () {
          if (mounted) setState(() => _hovered = false);
        });
      },
      child: SizedBox(
        width: scaleW(320),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: _expanded
                  ? Padding(
                      padding: EdgeInsets.only(bottom: scaleW(8)),
                      child: TaskPanel(
                        center: widget.center,
                        onCancel: widget.onCancel,
                        onClose: () => setState(() {
                          _pinned = false;
                          _hovered = false;
                        }),
                        onOpenNotifications: widget.onOpenNotifications,
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            _buildTrigger(context, mobile: false),
          ],
        ),
      ),
    );
  }

  Widget _buildTrigger(BuildContext context, {required bool mobile}) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final center = widget.center;
    final failed = center.hasFailures;
    final active = center.activeTasks;
    final running = active.any((task) => task.status != AppTaskStatus.paused);
    final paused = active.isNotEmpty && !running;
    final allFinished = center.finishedGroups == center.totalGroups;
    final title = failed
        ? (active.isNotEmpty ? '后台任务 · 有失败项' : '任务已结束 · 有待处理失败')
        : allFinished
        ? '后台任务已完成'
        : '后台任务';
    final current = active.isEmpty ? null : active.first;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('task-dock-trigger'),
        borderRadius: m.radiusPill,
        onTap: mobile
            ? _openMobileSheet
            : () => setState(() => _pinned = !_pinned),
        child: GlassFloat(
          borderRadius: m.radiusPill,
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace12,
            vertical: m.kSpace8,
          ),
          child: SizedBox(
            width: mobile ? null : scaleW(296),
            child: Row(
              mainAxisSize: mobile ? MainAxisSize.min : MainAxisSize.max,
              children: [
                _TaskStatusIcon(
                  running: running,
                  failed: failed,
                  paused: paused,
                ),
                SizedBox(width: m.kSpace8),
                if (!mobile)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: AppTextStyles.rowTitle(context),
                          maxLines: 1,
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
                  )
                else
                  Text(title, style: AppTextStyles.rowTitle(context)),
                SizedBox(width: m.kSpace8),
                Text(
                  '${center.finishedGroups}/${center.totalGroups}',
                  key: const ValueKey('task-dock-count'),
                  style: AppTextStyles.caption(context).copyWith(
                    color: failed ? s.danger.color : s.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (!mobile) ...[
                  SizedBox(width: m.kSpace4),
                  DrawIcon(
                    _expanded ? StrokeIcons.close : StrokeIcons.expandLess,
                    size: m.iconSize12,
                    color: s.textTertiary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TaskPanel extends StatelessWidget {
  const TaskPanel({
    super.key,
    required this.center,
    this.onCancel,
    this.onClose,
    this.onOpenNotifications,
  });

  final TaskCenter center;
  final ValueChanged<String>? onCancel;
  final VoidCallback? onClose;
  final VoidCallback? onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return GlassFloat(
      borderRadius: m.radiusPanel,
      padding: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: scaleW(420)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                m.kSpace14,
                m.kSpace12,
                m.kSpace8,
                m.kSpace8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '任务中心',
                          style: AppTextStyles.sectionTitle(context),
                        ),
                        SizedBox(height: scaleW(2)),
                        Text(
                          '${center.finishedGroups}/${center.totalGroups} 组结束${center.hasFailures ? ' · ${center.failedGroups} 项失败' : ''}',
                          style: AppTextStyles.caption(context),
                        ),
                      ],
                    ),
                  ),
                  if (onClose != null)
                    IconButton(
                      tooltip: '收起任务面板',
                      onPressed: onClose,
                      icon: DrawIcon(StrokeIcons.close, size: m.iconSize14),
                    ),
                ],
              ),
            ),
            Flexible(
              child: TaskList(center: center, onCancel: onCancel),
            ),
            Divider(height: scaleW(1), color: s.hairline),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m.kSpace10,
                vertical: m.kSpace4,
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: center.clearFinished,
                    child: const Text('清理完成记录'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: onOpenNotifications,
                    child: const Text('通知历史'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TaskList extends StatelessWidget {
  const TaskList({super.key, required this.center, this.onCancel});

  final TaskCenter center;
  final ValueChanged<String>? onCancel;

  @override
  Widget build(BuildContext context) {
    final tasks = center.visibleTasks;
    if (tasks.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
        child: Text('暂无任务', style: AppTextStyles.caption(context)),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace10),
      itemCount: tasks.length,
      separatorBuilder: (_, _) => SizedBox(height: AppTheme.metrics.kSpace6),
      itemBuilder: (context, index) => TaskRow(
        task: tasks[index],
        onCancel: onCancel,
        onRemove: () => center.remove(tasks[index].id),
      ),
    );
  }
}

class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.task, this.onCancel, this.onRemove});

  final AppTask task;
  final ValueChanged<String>? onCancel;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final color = task.failed
        ? s.danger.color
        : task.status == AppTaskStatus.done
        ? s.success.color
        : s.accent;
    final ratio = task.ratio;
    final statusText = switch (task.status) {
      AppTaskStatus.queued => '等待中',
      AppTaskStatus.running =>
        task.indeterminate
            ? '处理中'
            : ratio == null
            ? '处理中'
            : '${(ratio * 100).round()}%',
      AppTaskStatus.paused => '已暂停',
      AppTaskStatus.done => '已完成',
      AppTaskStatus.failed => '需要处理',
      AppTaskStatus.cancelled => '已取消',
    };

    return Container(
      key: ValueKey('task-row-${task.id}'),
      padding: EdgeInsets.all(m.kSpace10),
      decoration: BoxDecoration(
        color: task.failed
            ? s.danger.color.withValues(alpha: .06)
            : s.surfaceSunken,
        borderRadius: m.radiusCard,
        border: Border.all(
          color: task.failed
              ? s.danger.color.withValues(alpha: .22)
              : s.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DrawIcon(
                task.failed
                    ? StrokeIcons.errorOutline
                    : StrokeIcons.recordVoiceOver,
                size: m.iconSize16,
                color: color,
              ),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: AppTextStyles.rowTitle(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (task.detail != null)
                      Padding(
                        padding: EdgeInsets.only(top: scaleW(2)),
                        child: Text(
                          task.detail!,
                          style: AppTextStyles.caption(
                            context,
                          ).copyWith(color: s.textTertiary),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: m.kSpace8),
              Text(
                statusText,
                style: AppTextStyles.caption(context).copyWith(color: color),
              ),
            ],
          ),
          if (!task.finished) ...[
            SizedBox(height: m.kSpace8),
            ClipRRect(
              borderRadius: m.radiusPill,
              child: LinearProgressIndicator(
                value: task.indeterminate ? null : ratio,
                minHeight: scaleW(3),
                backgroundColor: s.surfaceRaised,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ],
          if (!task.finished && task.items.isNotEmpty)
            for (final item in task.items)
              _TaskItemRow(
                item: item,
                fallbackGroupId: task.id,
                onCancel: onCancel,
                color: s.accent,
              ),
          Row(
            children: [
              Expanded(
                child: Text(
                  task.failed
                      ? '失败项已保留，可查看日志后处理'
                      : task.totalItems > 0
                      ? '${task.doneItems}/${task.totalItems} 项'
                      : '',
                  style: AppTextStyles.caption(
                    context,
                  ).copyWith(color: s.textTertiary),
                ),
              ),
              if (task.onTogglePause != null)
                _TaskAction(
                  key: ValueKey('task-toggle-pause-${task.id}'),
                  label: task.status == AppTaskStatus.paused ? '继续' : '暂停',
                  onTap: task.onTogglePause,
                ),
              if (task.route != null)
                _TaskAction(
                  label: '查看',
                  onTap: () {
                    // 只关闭任务详情自身的弹层；桌面任务面板不是路由，不能 pop
                    // 当前业务页。路由跳转由 GoRouter 统一处理。
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    }
                    goRouter.go(task.route!);
                  },
                ),
              if (task.onRetry != null)
                _TaskAction(label: '重试', onTap: task.onRetry),
              if (task.canCancel)
                _TaskAction(label: '取消', onTap: () => onCancel?.call(task.id)),
              if (task.finished) _TaskAction(label: '移除', onTap: onRemove),
            ],
          ),
        ],
      ),
    );
  }
}

/// 组内当前文件的逐条进度与单文件取消。
class _TaskItemRow extends StatelessWidget {
  const _TaskItemRow({
    required this.item,
    required this.fallbackGroupId,
    required this.color,
    this.onCancel,
  });

  final AppTaskItem item;
  final String fallbackGroupId;
  final ValueChanged<String>? onCancel;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final progress = item.progress?.clamp(0.0, 1.0);
    return Container(
      key: ValueKey('task-item-${item.id}'),
      margin: EdgeInsets.only(top: m.kSpace8),
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace8,
        vertical: scaleW(6),
      ),
      decoration: BoxDecoration(
        color: s.surfaceRaised.withValues(alpha: .55),
        borderRadius: m.radiusCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
                  style: AppTextStyles.caption(
                    context,
                  ).copyWith(color: s.textSecondary, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (item.canCancel)
                _TaskAction(
                  key: ValueKey('task-item-cancel-${item.id}'),
                  label: '取消',
                  onTap:
                      item.onCancel ?? () => onCancel?.call(item.id.isEmpty ? fallbackGroupId : item.id),
                ),
            ],
          ),
          if (item.detail != null)
            Padding(
              padding: EdgeInsets.only(top: scaleW(1)),
              child: Text(
                item.detail!,
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: s.textTertiary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (progress != null) ...[
            SizedBox(height: scaleW(4)),
            ClipRRect(
              borderRadius: m.radiusPill,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: scaleW(2),
                backgroundColor: s.surfaceRaised,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TaskAction extends StatelessWidget {
  const _TaskAction({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: Size(scaleW(44), scaleW(28)),
        padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
      ),
      child: Text(label, style: AppTextStyles.caption(context)),
    );
  }
}

class _TaskStatusIcon extends StatefulWidget {
  const _TaskStatusIcon({
    required this.running,
    required this.failed,
    required this.paused,
  });

  final bool running;
  final bool failed;
  final bool paused;

  @override
  State<_TaskStatusIcon> createState() => _TaskStatusIconState();
}

class _TaskStatusIconState extends State<_TaskStatusIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  @override
  void initState() {
    super.initState();
    if (widget.running) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _TaskStatusIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.running && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.running && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final color = widget.failed ? s.danger.color : s.accent;
    if (widget.paused && !widget.running) {
      return DrawIcon(
        StrokeIcons.pauseCircleOutline,
        size: AppTheme.metrics.iconSize16,
        color: color,
      );
    }
    if (!widget.running) {
      return DrawIcon(
        widget.failed ? StrokeIcons.errorOutline : StrokeIcons.checkCircle,
        size: AppTheme.metrics.iconSize16,
        color: color,
      );
    }
    return RotationTransition(
      turns: _controller,
      child: DrawIcon(
        StrokeIcons.autorenew,
        size: AppTheme.metrics.iconSize16,
        color: color,
      ),
    );
  }
}
