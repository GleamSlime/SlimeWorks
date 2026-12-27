part of 'run_card.dart';

class _RunStepsList extends StatelessWidget {
  const _RunStepsList({
    required this.steps,
    required this.artifacts,
    required this.runStatus,
    required this.linesOpen,
    required this.reduceMotion,
    required this.onOpenArtifact,
  });

  final List<RunCardStep> steps;
  final List<RunCardArtifact> artifacts;
  final RunCardStatus runStatus;
  final bool linesOpen;
  final bool reduceMotion;
  final ValueChanged<RunCardArtifact>? onOpenArtifact;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final showToolIcons = constraints.maxWidth >= scaleW(340);
        return Container(
          key: const ValueKey<String>('run-card-steps'),
          padding: EdgeInsets.all(scaleW(8)),
          decoration: BoxDecoration(
            color: s.surfaceSunken,
            borderRadius: BorderRadius.circular(scaleW(18)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < steps.length; i++)
                _RunStepRow(
                  step: steps[i],
                  isLast: i == steps.length - 1,
                  showToolIcon: showToolIcons,
                  runStatus: runStatus,
                  linesOpen: linesOpen,
                  reduceMotion: reduceMotion,
                  artifacts: artifacts
                      .where((a) => a.stepId == steps[i].id)
                      .toList(growable: false),
                  onOpenArtifact: onOpenArtifact,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RunStepRow extends StatelessWidget {
  const _RunStepRow({
    required this.step,
    required this.isLast,
    required this.showToolIcon,
    required this.runStatus,
    required this.linesOpen,
    required this.reduceMotion,
    required this.artifacts,
    required this.onOpenArtifact,
  });

  final RunCardStep step;
  final bool isLast;
  final bool showToolIcon;
  final RunCardStatus runStatus;
  final bool linesOpen;
  final bool reduceMotion;
  final List<RunCardArtifact> artifacts;
  final ValueChanged<RunCardArtifact>? onOpenArtifact;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final hold =
        runStatus == RunCardStatus.paused ||
        runStatus == RunCardStatus.needsApproval;
    final titleColor =
        step.status == RunCardStepStatus.pending ||
            step.status == RunCardStepStatus.stopped
        ? s.textSecondary
        : s.textPrimary;
    final showLines =
        step.status == RunCardStepStatus.running &&
        linesOpen &&
        step.lines.isNotEmpty;
    final showChips =
        artifacts.isNotEmpty && step.status == RunCardStepStatus.done;
    final tabular = <FontFeature>[const FontFeature.tabularFigures()];
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: scaleW(12),
        vertical: scaleW(10),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (!isLast)
            Positioned.fill(
              child: CustomPaint(
                painter: _RunConnectorPainter(
                  color: s.surfaceActive,
                  x: scaleW(10),
                  top: scaleW(24),
                  overflow: scaleW(22),
                  strokeWidth: scaleW(1),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: scaleW(20),
                height: scaleW(24),
                child: Center(
                  child: _StepStatusIcon(
                    status: step.status,
                    hold: hold,
                    reduceMotion: reduceMotion,
                  ),
                ),
              ),
              SizedBox(width: scaleW(10)),
              if (showToolIcon) ...[
                SizedBox(
                  width: scaleW(20),
                  height: scaleW(24),
                  child: Center(
                    child: step.icon == null
                        ? const SizedBox.shrink()
                        : DrawIcon(
                            step.icon!,
                            size: scaleW(20),
                            color: s.textPrimary,
                            trigger: StrokeTrigger.none,
                          ),
                  ),
                ),
                SizedBox(width: scaleW(10)),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      step.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize15,
                        color: titleColor,
                        height: 24 / 15,
                      ),
                    ),
                    if (step.detail != null &&
                        step.detail!.trim().isNotEmpty) ...[
                      SizedBox(height: m.kSpace2),
                      Text(
                        step.detail!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _looksLikeToolCall(step.detail)
                            ? AppTextStyles.mono(
                                context,
                                size: m.fontSize13,
                              ).copyWith(
                                color: s.textSecondary,
                                height: 20 / 13,
                              )
                            : AppTextStyles.role(
                                context,
                                fontSize: m.fontSize13,
                                color: s.textSecondary,
                                height: 20 / 13,
                              ),
                      ),
                    ],
                    if (showLines) ...[
                      SizedBox(height: m.kSpace8),
                      _StepProgressLines(lines: step.lines),
                    ],
                    if (showChips) ...[
                      SizedBox(height: m.kSpace8),
                      Wrap(
                        spacing: m.kSpace6,
                        runSpacing: m.kSpace6,
                        children: [
                          for (final artifact in artifacts)
                            _ArtifactChip(
                              artifact: artifact,
                              onTap: onOpenArtifact == null
                                  ? null
                                  : () => onOpenArtifact!(artifact),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (step.duration != null) ...[
                SizedBox(width: scaleW(10)),
                Text(
                  step.duration!,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    color: s.textSecondary,
                    height: 24 / 14,
                  ).copyWith(fontFeatures: tabular),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  bool _looksLikeToolCall(String? detail) {
    if (detail == null) return false;
    return RegExp(r'^[a-zA-Z_][\w.]*\(.*\)$').hasMatch(detail.trim());
  }
}

class _RunConnectorPainter extends CustomPainter {
  const _RunConnectorPainter({
    required this.color,
    required this.x,
    required this.top,
    required this.overflow,
    required this.strokeWidth,
  });

  final Color color;
  final double x;
  final double top;
  final double overflow;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth;
    canvas.drawLine(Offset(x, top), Offset(x, size.height + overflow), paint);
  }

  @override
  bool shouldRepaint(covariant _RunConnectorPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.x != x ||
      oldDelegate.top != top ||
      oldDelegate.overflow != overflow ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _StepStatusIcon extends StatelessWidget {
  const _StepStatusIcon({
    required this.status,
    required this.hold,
    required this.reduceMotion,
  });

  final RunCardStepStatus status;
  final bool hold;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final Widget icon;
    switch (status) {
      case RunCardStepStatus.done:
        icon = DrawIcon(
          StrokeIcons.checkCircle,
          key: const ValueKey<String>('run-step-done'),
          size: scaleW(20),
          color: s.success.color,
          trigger: reduceMotion ? StrokeTrigger.none : StrokeTrigger.appear,
        );
      case RunCardStepStatus.failed:
        icon = DrawIcon(
          StrokeIcons.cancel,
          size: scaleW(20),
          color: s.danger.color,
          trigger: reduceMotion ? StrokeTrigger.none : StrokeTrigger.appear,
        );
      case RunCardStepStatus.stopped:
        icon = DrawIcon(
          StrokeIcons.removeCircleOutline,
          size: scaleW(20),
          color: s.textSecondary,
          trigger: StrokeTrigger.none,
        );
      case RunCardStepStatus.running:
        icon = _RunSpinner(color: s.accent, hold: hold || reduceMotion);
      case RunCardStepStatus.pending:
        icon = DrawIcon(
          StrokeIcons.radioButtonUnchecked,
          size: scaleW(20),
          color: s.textTertiary,
          trigger: StrokeTrigger.none,
        );
    }
    final label = switch (status) {
      RunCardStepStatus.pending => 'Pending: ',
      RunCardStepStatus.running => 'Running: ',
      RunCardStepStatus.done => 'Done: ',
      RunCardStepStatus.failed => 'Failed: ',
      RunCardStepStatus.stopped => 'Stopped: ',
    };
    return Semantics(
      label: label,
      child: ExcludeSemantics(child: icon),
    );
  }
}

class _RunSpinner extends StatefulWidget {
  const _RunSpinner({required this.color, required this.hold});

  final Color color;
  final bool hold;

  @override
  State<_RunSpinner> createState() => _RunSpinnerState();
}

class _RunSpinnerState extends State<_RunSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.hold) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _RunSpinner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hold && _controller.isAnimating) {
      _controller.stop();
    } else if (!widget.hold && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = scaleW(20);
    final child = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SpinnerArcPainter(
          color: widget.color,
          strokeWidth: scaleW(1.6),
        ),
      ),
    );
    if (widget.hold) return child;
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, child) {
        return Transform.rotate(
          angle: _controller.value * math.pi * 2,
          child: child,
        );
      },
    );
  }
}

class _SpinnerArcPainter extends CustomPainter {
  const _SpinnerArcPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final rect = Offset.zero & size;
    final inset = strokeWidth / 2;
    canvas.drawArc(
      rect.deflate(inset),
      -math.pi / 2,
      math.pi * 1.5,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _SpinnerArcPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

class _StepProgressLines extends StatelessWidget {
  const _StepProgressLines({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: scaleW(10),
        vertical: scaleW(8),
      ),
      decoration: BoxDecoration(
        color: s.surfaceRaised,
        borderRadius: BorderRadius.circular(scaleW(10)),
        border: Border.all(color: s.hairline, width: m.strokeHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : m.kSpace4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: scaleW(5)),
                    child: Container(
                      width: scaleW(5),
                      height: scaleW(5),
                      decoration: BoxDecoration(
                        color: i == lines.length - 1
                            ? s.accent
                            : s.textTertiary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  SizedBox(width: m.kSpace6),
                  Expanded(
                    child: Text(
                      lines[i],
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: i == lines.length - 1
                            ? s.textPrimary
                            : s.textSecondary,
                        height: 18 / 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ArtifactChip extends StatelessWidget {
  const _ArtifactChip({required this.artifact, this.onTap});

  final RunCardArtifact artifact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final radius = BorderRadius.circular(scaleW(999));
    return Material(
      color: s.surfaceRaised,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: s.hairline, width: m.strokeHairline),
        ),
        child: InkWell(
          key: ValueKey<String>('run-card-artifact-chip-${artifact.id}'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: scaleW(24)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: scaleW(8)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DrawIcon(
                    _artifactIcon(artifact.kind),
                    size: scaleW(16),
                    color: s.textSecondary,
                    trigger: StrokeTrigger.none,
                  ),
                  SizedBox(width: m.kSpace6),
                  Flexible(
                    child: Text(
                      artifact.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textPrimary,
                        height: 16 / 12,
                      ),
                    ),
                  ),
                  SizedBox(width: m.kSpace6),
                  DrawIcon(
                    StrokeIcons.arrowOutward,
                    size: scaleW(16),
                    color: s.textSecondary,
                    trigger: StrokeTrigger.none,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

StrokeIcon _artifactIcon(String? kind) {
  final value = (kind ?? '').toLowerCase();
  if (value == 'csv' || value == 'spreadsheet' || value == 'table') {
    return StrokeIcons.gridView;
  }
  return StrokeIcons.description;
}
