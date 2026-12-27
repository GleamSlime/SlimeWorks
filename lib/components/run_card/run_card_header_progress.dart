part of 'run_card.dart';

class _RunHeader extends StatelessWidget {
  const _RunHeader({
    required this.overline,
    required this.title,
    required this.expanded,
    required this.onToggle,
  });

  final String overline;
  final String title;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final iconSize = scaleW(40);
    final radius = scaleW(14);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: iconSize,
          height: iconSize,
          decoration: BoxDecoration(
            color: s.surface,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: s.hairline, width: m.strokeHairline),
          ),
          alignment: Alignment.center,
          child: DrawIcon(
            StrokeIcons.smartToy,
            size: scaleW(20),
            color: s.textPrimary,
            trigger: StrokeTrigger.none,
          ),
        ),
        SizedBox(width: m.kSpace12),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: scaleW(2)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  overline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    weight: FontWeight.w500,
                    color: s.textSecondary,
                    height: 1.35,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize17,
                    weight: FontWeight.w500,
                    color: s.textPrimary,
                    height: 24 / 17,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(width: m.kSpace8),
        Semantics(
          button: true,
          expanded: expanded,
          label: 'Steps',
          child: Tooltip(
            message: expanded ? '收起步骤' : '展开步骤',
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey<String>('run-card-collapse'),
                onTap: onToggle,
                child: SizedBox(
                  width: scaleW(32),
                  height: scaleW(32),
                  child: Center(
                    child: DrawIcon(
                      expanded
                          ? StrokeIcons.expandLess
                          : StrokeIcons.expandMore,
                      size: scaleW(16),
                      color: s.textSecondary,
                      trigger: StrokeTrigger.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RunStatusRow extends StatelessWidget {
  const _RunStatusRow({
    required this.status,
    required this.steps,
    required this.progress,
    required this.doneCount,
    required this.currentNumber,
    required this.elapsed,
    required this.reduceMotion,
  });

  final RunCardStatus status;
  final List<RunCardStep> steps;
  final RunCardProgress progress;
  final int doneCount;
  final int currentNumber;
  final String? elapsed;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final suffix = elapsed == null || elapsed!.isEmpty ? '' : ' · $elapsed';
    final tabular = <FontFeature>[const FontFeature.tabularFigures()];
    final countSpan = progress == RunCardProgress.completed
        ? <InlineSpan>[
            TextSpan(
              text: '$doneCount',
              style: TextStyle(
                color: s.textPrimary,
                fontFeatures: tabular,
                fontWeight: FontWeight.w500,
              ),
            ),
            TextSpan(text: ' of ${steps.length} steps$suffix'),
          ]
        : <InlineSpan>[
            const TextSpan(text: 'Step '),
            TextSpan(
              text: '$currentNumber',
              style: TextStyle(
                color: s.textPrimary,
                fontFeatures: tabular,
                fontWeight: FontWeight.w500,
              ),
            ),
            TextSpan(text: ' of ${steps.length}$suffix'),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: m.kSpace12,
          runSpacing: m.kSpace6,
          children: [
            _RunStatusPill(status: status, reduceMotion: reduceMotion),
            Text.rich(
              TextSpan(children: countSpan),
              key: const ValueKey<String>('run-card-count'),
              textAlign: TextAlign.right,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize15,
                color: s.textSecondary,
                height: 24 / 15,
              ).copyWith(fontFeatures: tabular),
            ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        _RunProgressLanes(
          steps: steps,
          mode: progress,
          currentNumber: currentNumber,
          doneCount: doneCount,
          reduceMotion: reduceMotion,
        ),
      ],
    );
  }
}

class _RunStatusPill extends StatelessWidget {
  const _RunStatusPill({required this.status, required this.reduceMotion});

  final RunCardStatus status;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final label = _statusLabel(status);
    final AppStatusRole role;
    switch (status) {
      case RunCardStatus.running:
        role = s.info;
      case RunCardStatus.paused:
      case RunCardStatus.needsApproval:
        role = s.warning;
      case RunCardStatus.done:
        role = s.success;
      case RunCardStatus.failed:
        role = s.danger;
      case RunCardStatus.stopped:
      case RunCardStatus.queued:
        role = s.neutral;
    }
    final bgAlpha = s.isDark ? 0.22 : 0.12;
    return Container(
      key: const ValueKey<String>('run-card-status-pill'),
      height: scaleW(28),
      padding: EdgeInsets.symmetric(horizontal: scaleW(10)),
      decoration: BoxDecoration(
        color: role.color.withValues(alpha: bgAlpha),
        borderRadius: BorderRadius.circular(scaleW(14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status == RunCardStatus.running)
            _RunPulsingDot(color: role.color, reduceMotion: reduceMotion)
          else
            Container(
              width: scaleW(6),
              height: scaleW(6),
              decoration: BoxDecoration(
                color: role.color,
                shape: BoxShape.circle,
              ),
            ),
          SizedBox(width: m.kSpace6),
          Text(
            label,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize14,
              weight: FontWeight.w500,
              color: role.onContainer,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }

  String _statusLabel(RunCardStatus status) {
    switch (status) {
      case RunCardStatus.running:
        return 'Running';
      case RunCardStatus.paused:
        return 'Paused';
      case RunCardStatus.done:
        return 'Done';
      case RunCardStatus.failed:
        return 'Failed';
      case RunCardStatus.stopped:
        return 'Stopped';
      case RunCardStatus.queued:
        return 'Queued';
      case RunCardStatus.needsApproval:
        return 'Needs approval';
    }
  }
}

class _RunPulsingDot extends StatefulWidget {
  const _RunPulsingDot({required this.color, required this.reduceMotion});

  final Color color;
  final bool reduceMotion;

  @override
  State<_RunPulsingDot> createState() => _RunPulsingDotState();
}

class _RunPulsingDotState extends State<_RunPulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reduceMotion) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _RunPulsingDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    } else if (!widget.reduceMotion && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: scaleW(6),
      height: scaleW(6),
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
    );
    if (widget.reduceMotion) return dot;
    return FadeTransition(
      opacity: Tween<double>(
        begin: 1,
        end: 0.35,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: dot,
    );
  }
}

class _RunProgressLanes extends StatelessWidget {
  const _RunProgressLanes({
    required this.steps,
    required this.mode,
    required this.currentNumber,
    required this.doneCount,
    required this.reduceMotion,
  });

  final List<RunCardStep> steps;
  final RunCardProgress mode;
  final int currentNumber;
  final int doneCount;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final total = steps.length;
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    final valueText = mode == RunCardProgress.completed
        ? '$doneCount of $total steps done'
        : 'Step $currentNumber of $total';
    final Widget bar;
    if (mode == RunCardProgress.completed) {
      bar = Row(
        children: [
          for (var i = 0; i < total; i++) ...[
            if (i > 0) SizedBox(width: scaleW(3)),
            Expanded(
              child: _ProgressFill(
                factor: steps[i].status == RunCardStepStatus.done ? 1 : 0,
                duration: duration,
                trackColor: s.surfaceActive,
                fillColor: steps[i].status == RunCardStepStatus.failed
                    ? s.danger.color
                    : s.accent,
              ),
            ),
          ],
        ],
      );
    } else {
      final factor = total == 0 ? 0.0 : currentNumber / total;
      bar = _ProgressFill(
        factor: factor.clamp(0.0, 1.0).toDouble(),
        duration: duration,
        trackColor: s.surfaceActive,
        fillColor: s.accent,
      );
    }
    return Semantics(
      label: 'Run progress',
      value: valueText,
      child: SizedBox(
        key: const ValueKey<String>('run-card-progress'),
        height: scaleW(6),
        child: bar,
      ),
    );
  }
}

class _ProgressFill extends StatelessWidget {
  const _ProgressFill({
    required this.factor,
    required this.duration,
    required this.trackColor,
    required this.fillColor,
  });

  final double factor;
  final Duration duration;
  final Color trackColor;
  final Color fillColor;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(scaleW(999));
    return ClipRRect(
      borderRadius: radius,
      child: ColoredBox(
        color: trackColor,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: factor.clamp(0.0, 1.0).toDouble()),
          duration: duration,
          curve: Cubic(0.22, 1, 0.36, 1),
          builder: (context, value, _) {
            return Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: value.clamp(0.0, 1.0).toDouble(),
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: radius,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
