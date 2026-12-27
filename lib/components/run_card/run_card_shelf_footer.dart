part of 'run_card.dart';

class _RunArtifactsShelf extends StatelessWidget {
  const _RunArtifactsShelf({
    required this.artifacts,
    required this.onOpenArtifact,
  });

  final List<RunCardArtifact> artifacts;
  final ValueChanged<RunCardArtifact>? onOpenArtifact;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Semantics(
      container: true,
      label: 'Artifacts',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Artifacts',
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: s.textPrimary,
                  ),
                ),
                TextSpan(
                  text: '  ${artifacts.length}',
                  style: TextStyle(
                    color: s.textSecondary,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: s.textPrimary,
              height: 20 / 13,
            ),
          ),
          SizedBox(height: m.kSpace8),
          LayoutBuilder(
            builder: (context, constraints) {
              final twoColumns = constraints.maxWidth >= scaleW(480);
              if (!twoColumns) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < artifacts.length; i++) ...[
                      if (i > 0) SizedBox(height: m.kSpace8),
                      _ArtifactTile(
                        artifact: artifacts[i],
                        onTap: onOpenArtifact == null
                            ? null
                            : () => onOpenArtifact!(artifacts[i]),
                      ),
                    ],
                  ],
                );
              }
              final rows = <Widget>[];
              for (var i = 0; i < artifacts.length; i += 2) {
                final left = artifacts[i];
                final right = i + 1 < artifacts.length
                    ? artifacts[i + 1]
                    : null;
                rows.add(
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _ArtifactTile(
                          artifact: left,
                          onTap: onOpenArtifact == null
                              ? null
                              : () => onOpenArtifact!(left),
                        ),
                      ),
                      SizedBox(width: m.kSpace8),
                      Expanded(
                        child: right == null
                            ? const SizedBox.shrink()
                            : _ArtifactTile(
                                artifact: right,
                                onTap: onOpenArtifact == null
                                    ? null
                                    : () => onOpenArtifact!(right),
                              ),
                      ),
                    ],
                  ),
                );
                if (i + 2 < artifacts.length) {
                  rows.add(SizedBox(height: m.kSpace8));
                }
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ArtifactTile extends StatelessWidget {
  const _ArtifactTile({required this.artifact, this.onTap});

  final RunCardArtifact artifact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final radius = BorderRadius.circular(scaleW(16));
    final meta = artifact.meta;
    return Material(
      color: s.surfaceRaised,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: s.hairline, width: m.strokeHairline),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: s.shadowKey.withValues(alpha: 0.06),
              blurRadius: scaleW(10),
              offset: Offset(0, scaleW(3)),
            ),
          ],
        ),
        child: InkWell(
          key: ValueKey<String>('run-card-artifact-tile-${artifact.id}'),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              scaleW(10),
              scaleW(10),
              scaleW(12),
              scaleW(10),
            ),
            child: Row(
              children: [
                Container(
                  width: scaleW(40),
                  height: scaleW(40),
                  decoration: BoxDecoration(
                    color: s.surfaceSunken,
                    borderRadius: BorderRadius.circular(scaleW(12)),
                  ),
                  alignment: Alignment.center,
                  child: DrawIcon(
                    _artifactIcon(artifact.kind),
                    size: scaleW(20),
                    color: s.textPrimary,
                    trigger: StrokeTrigger.none,
                  ),
                ),
                SizedBox(width: m.kSpace12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        artifact.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize14,
                          weight: FontWeight.w500,
                          color: s.textPrimary,
                          height: 20 / 14,
                        ),
                      ),
                      if (meta != null && meta.isNotEmpty) ...[
                        SizedBox(height: scaleW(2)),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: s.textSecondary,
                                height: 16 / 12,
                              ).copyWith(
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: m.kSpace8),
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
    );
  }
}

class _RunApprovalNotice extends StatelessWidget {
  const _RunApprovalNotice({
    required this.approval,
    this.onApprove,
    this.onDeny,
  });

  final RunCardApproval approval;
  final VoidCallback? onApprove;
  final VoidCallback? onDeny;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final warning = s.warning;
    return Semantics(
      container: true,
      liveRegion: true,
      label: approval.title,
      child: Container(
        padding: EdgeInsets.all(scaleW(12)),
        decoration: BoxDecoration(
          color: warning.color.withValues(alpha: s.isDark ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(scaleW(14)),
          border: Border.all(
            color: warning.color.withValues(alpha: s.isDark ? 0.35 : 0.25),
            width: m.strokeHairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: scaleW(1)),
                  child: DrawIcon(
                    StrokeIcons.errorOutline,
                    size: scaleW(18),
                    color: warning.color,
                    trigger: StrokeTrigger.none,
                  ),
                ),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Text(
                    approval.title,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize14,
                      weight: FontWeight.w500,
                      color: s.textPrimary,
                      height: 20 / 14,
                    ),
                  ),
                ),
              ],
            ),
            if (approval.description != null &&
                approval.description!.isNotEmpty) ...[
              SizedBox(height: m.kSpace6),
              Text(
                approval.description!,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize13,
                  color: s.textSecondary,
                  height: 20 / 13,
                ),
              ),
            ],
            if (approval.pausedAt != null && approval.pausedAt!.isNotEmpty) ...[
              SizedBox(height: m.kSpace4),
              Text(
                'Paused at ${approval.pausedAt}',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textSecondary,
                  height: 16 / 12,
                ),
              ),
            ],
            if (onApprove != null || onDeny != null) ...[
              SizedBox(height: m.kSpace10),
              Wrap(
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                children: [
                  if (onDeny != null)
                    _RunActionButton(
                      label: 'Deny',
                      onTap: onDeny!,
                      keyValue: const ValueKey<String>('run-card-action-Deny'),
                    ),
                  if (onApprove != null)
                    _RunActionButton(
                      label: 'Approve',
                      onTap: onApprove!,
                      primary: true,
                      keyValue: const ValueKey<String>(
                        'run-card-action-Approve',
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RunFooter extends StatelessWidget {
  const _RunFooter({
    required this.status,
    required this.elapsed,
    required this.startedAt,
    required this.finishedAt,
    required this.approval,
    this.onPause,
    this.onResume,
    this.onStop,
    this.onRetry,
  });

  final RunCardStatus status;
  final String? elapsed;
  final String? startedAt;
  final String? finishedAt;
  final RunCardApproval? approval;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onStop;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final text = _footerText();
    final actions = <Widget>[];
    switch (status) {
      case RunCardStatus.running:
        if (onPause != null) {
          actions.add(
            _RunActionButton(
              label: 'Pause',
              onTap: onPause!,
              keyValue: const ValueKey<String>('run-card-action-Pause'),
            ),
          );
        }
        if (onStop != null) {
          actions.add(
            _RunActionButton(
              label: 'Stop',
              onTap: onStop!,
              keyValue: const ValueKey<String>('run-card-action-Stop'),
            ),
          );
        }
      case RunCardStatus.paused:
        if (onResume != null) {
          actions.add(
            _RunActionButton(
              label: 'Resume',
              onTap: onResume!,
              keyValue: const ValueKey<String>('run-card-action-Resume'),
            ),
          );
        }
        if (onStop != null) {
          actions.add(
            _RunActionButton(
              label: 'Stop',
              onTap: onStop!,
              keyValue: const ValueKey<String>('run-card-action-Stop'),
            ),
          );
        }
      case RunCardStatus.failed:
      case RunCardStatus.stopped:
        if (onRetry != null) {
          actions.add(
            _RunActionButton(
              label: 'Retry',
              onTap: onRetry!,
              keyValue: const ValueKey<String>('run-card-action-Retry'),
            ),
          );
        }
      case RunCardStatus.done:
      case RunCardStatus.queued:
      case RunCardStatus.needsApproval:
        break;
    }
    return Container(
      constraints: BoxConstraints(minHeight: scaleW(36)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              text,
              key: const ValueKey<String>('run-card-footer-text'),
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize15,
                color: s.textSecondary,
                height: 24 / 15,
              ),
            ),
          ),
          if (actions.isNotEmpty) ...[
            SizedBox(width: m.kSpace12),
            Wrap(
              spacing: m.kSpace8,
              runSpacing: m.kSpace8,
              alignment: WrapAlignment.end,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }

  String _footerText() {
    switch (status) {
      case RunCardStatus.running:
        if (startedAt != null && startedAt!.isNotEmpty) {
          return 'Started $startedAt';
        }
        return elapsed != null && elapsed!.isNotEmpty
            ? 'Running · $elapsed'
            : 'Running';
      case RunCardStatus.paused:
        return 'Paused at ${elapsed ?? '…'}';
      case RunCardStatus.done:
        return finishedAt != null && finishedAt!.isNotEmpty
            ? 'Finished $finishedAt'
            : 'Finished';
      case RunCardStatus.failed:
        return finishedAt != null && finishedAt!.isNotEmpty
            ? 'Failed $finishedAt'
            : 'Failed';
      case RunCardStatus.stopped:
        return elapsed != null && elapsed!.isNotEmpty
            ? 'Stopped at $elapsed'
            : 'Stopped';
      case RunCardStatus.queued:
        return 'Queued';
      case RunCardStatus.needsApproval:
        final pausedAt = approval?.pausedAt;
        if (pausedAt != null && pausedAt.isNotEmpty) {
          return 'Paused at $pausedAt';
        }
        return elapsed != null && elapsed!.isNotEmpty
            ? 'Paused at $elapsed'
            : 'Waiting for approval';
    }
  }
}

class _RunActionButton extends StatelessWidget {
  const _RunActionButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.keyValue,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final Key? keyValue;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final radius = BorderRadius.circular(scaleW(999));
    final bg = primary ? s.accentSolid : s.surfaceRaised;
    final fg = primary ? s.accentOn : s.textPrimary;
    return Material(
      color: bg,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: primary
            ? null
            : BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: s.hairline, width: m.strokeHairline),
              ),
        child: InkWell(
          key: keyValue,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: scaleW(36),
              minWidth: scaleW(36),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: scaleW(14)),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    weight: FontWeight.w500,
                    color: fg,
                    height: 1.3,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
