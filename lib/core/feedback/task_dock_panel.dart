part of 'task_dock.dart';

class TaskPanel extends StatelessWidget {
  const TaskPanel({
    super.key,
    required this.center,
    this.tasks,
    this.onCancel,
    this.onClose,
    this.onOpenNotifications,
  });

  final TaskCenter center;

  /// 当前页面可见的任务；为空时回退到任务中心全量列表。
  final List<AppTask>? tasks;
  final ValueChanged<String>? onCancel;
  final VoidCallback? onClose;
  final VoidCallback? onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final tasks = this.tasks ?? center.visibleTasks;
    final finishedGroups = tasks.where((task) => task.finished).length;
    final failedGroups = tasks.where((task) => task.failed).length;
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
                          '$finishedGroups/${tasks.length} 组结束${failedGroups > 0 ? ' · $failedGroups 项失败' : ''}',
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
              child: TaskList(center: center, tasks: tasks, onCancel: onCancel),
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
  const TaskList({super.key, required this.center, this.tasks, this.onCancel});

  final TaskCenter center;
  final List<AppTask>? tasks;
  final ValueChanged<String>? onCancel;

  @override
  Widget build(BuildContext context) {
    final tasks = this.tasks ?? center.visibleTasks;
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
