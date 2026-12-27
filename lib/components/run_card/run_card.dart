import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

import 'run_card_models.dart';

part 'run_card_header_progress.dart';
part 'run_card_steps.dart';
part 'run_card_shelf_footer.dart';

/// 通用 Agent 运行卡片（Flutter 版 Run card）。
///
/// 一张卡片展示整次 Agent 运行：头部 Agent/标题、状态胶囊与步骤进度、步骤时间线
/// （状态、工具图标、耗时、详情、当前步骤进度行、产物链接）、产物货架与页脚。
/// Pause / Resume / Stop / Retry / Approve / Deny 只在对应回调传入时出现。
class RunCard extends StatefulWidget {
  const RunCard({
    super.key,
    required this.steps,
    this.title = 'Agent run',
    this.overline = 'Agent',
    this.status = RunCardStatus.running,
    this.progress = RunCardProgress.current,
    this.artifacts = const <RunCardArtifact>[],
    this.onOpenArtifact,
    this.approval,
    this.onApprove,
    this.onDeny,
    this.elapsed,
    this.startedAt,
    this.finishedAt,
    this.onPause,
    this.onResume,
    this.onStop,
    this.onRetry,
    this.linesOpen,
    this.defaultLinesOpen = true,
    this.onLinesOpenChange,
  });

  final List<RunCardStep> steps;
  final String title;
  final String overline;
  final RunCardStatus status;
  final RunCardProgress progress;
  final List<RunCardArtifact> artifacts;
  final ValueChanged<RunCardArtifact>? onOpenArtifact;
  final RunCardApproval? approval;
  final VoidCallback? onApprove;
  final VoidCallback? onDeny;
  final String? elapsed;
  final String? startedAt;
  final String? finishedAt;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onStop;
  final VoidCallback? onRetry;
  final bool? linesOpen;
  final bool defaultLinesOpen;
  final ValueChanged<bool>? onLinesOpenChange;

  @override
  State<RunCard> createState() => _RunCardState();
}

class _RunCardState extends State<RunCard> {
  bool _expanded = true;
  late bool _linesOpen;

  @override
  void initState() {
    super.initState();
    _linesOpen = widget.linesOpen ?? widget.defaultLinesOpen;
  }

  @override
  void didUpdateWidget(covariant RunCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.linesOpen != null && widget.linesOpen != oldWidget.linesOpen) {
      _linesOpen = widget.linesOpen!;
    } else if (widget.linesOpen == null &&
        widget.defaultLinesOpen != oldWidget.defaultLinesOpen) {
      _linesOpen = widget.defaultLinesOpen;
    }
  }

  void _toggleExpanded() => setState(() => _expanded = !_expanded);

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final doneCount = widget.steps
        .where((step) => step.status == RunCardStepStatus.done)
        .length;
    final currentNumber = _currentStepNumber();
    final runEnded =
        widget.status == RunCardStatus.done ||
        widget.status == RunCardStatus.failed ||
        widget.status == RunCardStatus.stopped;
    final announcement = _statusAnnouncement(widget.status);
    final radius = BorderRadius.circular(scaleW(20));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: s.shadowKey.withValues(alpha: 0.12),
                blurRadius: scaleW(28),
                offset: Offset(0, scaleW(12)),
              ),
            ],
          ),
          child: Material(
            color: s.surfaceRaised,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: s.hairline, width: m.strokeHairline),
              ),
              padding: EdgeInsets.all(m.kSpace20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _RunHeader(
                    overline: widget.overline,
                    title: widget.title,
                    expanded: _expanded,
                    onToggle: _toggleExpanded,
                  ),
                  AnimatedSize(
                    duration: reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 300),
                    curve: const Cubic(0.4, 0, 0.1, 1),
                    alignment: Alignment.topCenter,
                    child: _expanded
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(height: m.kSpace16),
                              _RunStatusRow(
                                status: widget.status,
                                steps: widget.steps,
                                progress: widget.progress,
                                doneCount: doneCount,
                                currentNumber: currentNumber,
                                elapsed: widget.elapsed,
                                reduceMotion: reduce,
                              ),
                              SizedBox(height: m.kSpace16),
                              _RunStepsList(
                                steps: widget.steps,
                                artifacts: widget.artifacts,
                                runStatus: widget.status,
                                linesOpen: _linesOpen,
                                reduceMotion: reduce,
                                onOpenArtifact: widget.onOpenArtifact,
                              ),
                              if (runEnded && widget.artifacts.isNotEmpty) ...[
                                SizedBox(height: m.kSpace16),
                                _RunArtifactsShelf(
                                  artifacts: widget.artifacts,
                                  onOpenArtifact: widget.onOpenArtifact,
                                ),
                              ],
                              if (widget.status ==
                                      RunCardStatus.needsApproval &&
                                  widget.approval != null) ...[
                                SizedBox(height: m.kSpace16),
                                _RunApprovalNotice(
                                  approval: widget.approval!,
                                  onApprove: widget.onApprove,
                                  onDeny: widget.onDeny,
                                ),
                              ],
                              SizedBox(height: m.kSpace16),
                              _RunFooter(
                                status: widget.status,
                                elapsed: widget.elapsed,
                                startedAt: widget.startedAt,
                                finishedAt: widget.finishedAt,
                                approval: widget.approval,
                                onPause: widget.onPause,
                                onResume: widget.onResume,
                                onStop: widget.onStop,
                                onRetry: widget.onRetry,
                              ),
                            ],
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (announcement != null)
          Semantics(
            container: true,
            liveRegion: true,
            label: announcement,
            child: const SizedBox.shrink(),
          ),
      ],
    );
  }

  int _currentStepNumber() {
    for (var i = 0; i < widget.steps.length; i++) {
      if (widget.steps[i].status != RunCardStepStatus.done) return i + 1;
    }
    return widget.steps.isEmpty ? 0 : widget.steps.length;
  }

  String? _statusAnnouncement(RunCardStatus status) {
    switch (status) {
      case RunCardStatus.done:
        return 'Run done';
      case RunCardStatus.failed:
        return 'Run failed';
      case RunCardStatus.stopped:
        return 'Run stopped';
      case RunCardStatus.running:
      case RunCardStatus.paused:
      case RunCardStatus.queued:
      case RunCardStatus.needsApproval:
        return null;
    }
  }
}
