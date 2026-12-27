import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/run_card/run_card.dart';
import 'package:slime_works/components/run_card/run_card_models.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 通用实验室实验二：运行卡片（Run card）。
///
/// 复刻 uistacks.dev/components/run-card 的演示：整次 Agent 运行卡片，包含步骤
/// 时间线、泳道进度、当前步骤进度行、产物货架、页脚及按需操作按钮。
class RunCardExperiment extends StatefulWidget {
  const RunCardExperiment({super.key});

  @override
  State<RunCardExperiment> createState() => _RunCardExperimentState();
}

class _RunCardExperimentState extends State<RunCardExperiment> {
  static const List<RunCardStep> _baseSteps = <RunCardStep>[
    RunCardStep(
      id: 'pulls',
      label: 'Collect merged pull requests',
      detail: 'github.pulls(since: "v4.2.0")',
      icon: StrokeIcons.search,
      status: RunCardStepStatus.done,
      duration: '0:24',
    ),
    RunCardStep(
      id: 'group',
      label: 'Group changes by area',
      detail: '38 PRs in 6 areas',
      icon: StrokeIcons.layers,
      status: RunCardStepStatus.done,
      duration: '0:31',
    ),
    RunCardStep(
      id: 'draft',
      label: 'Write the draft',
      detail: '8 sections · 3 breaking changes',
      icon: StrokeIcons.edit,
      status: RunCardStepStatus.done,
      duration: '1:02',
      lines: <String>[
        'Drafting section 4 of 8',
        'Drafting section 7 of 8',
        'Draft saved',
      ],
    ),
    RunCardStep(
      id: 'links',
      label: 'List the links',
      detail: '31 links on 14 pages',
      icon: StrokeIcons.listAlt,
      status: RunCardStepStatus.done,
      duration: '0:19',
    ),
    RunCardStep(
      id: 'check',
      label: 'Validate links',
      detail: 'links.check(count: 31)',
      icon: StrokeIcons.public,
      status: RunCardStepStatus.done,
      duration: '1:04',
      lines: <String>[
        'Checked 12 of 31 links',
        'Checked 24 of 31 links',
        '31 links checked',
      ],
    ),
    RunCardStep(
      id: 'pr',
      label: 'Open the changelog PR',
      detail: 'docs/changelog/v4.3.md',
      icon: StrokeIcons.source,
      status: RunCardStepStatus.done,
      duration: '0:08',
    ),
  ];

  static const List<RunCardArtifact> _artifacts = <RunCardArtifact>[
    RunCardArtifact(
      id: 'draft',
      label: 'release-notes-draft.md',
      kind: 'markdown',
      stepId: 'draft',
      meta: '1.2 KB · Step 3',
    ),
    RunCardArtifact(
      id: 'links',
      label: 'links-report.csv',
      kind: 'csv',
      stepId: 'links',
      meta: '14 rows · Step 4',
    ),
  ];

  List<RunCardStep> _steps = _baseSteps;
  RunCardStatus _status = RunCardStatus.done;
  RunCardProgress _progress = RunCardProgress.completed;
  String? _elapsed = '3:28';
  String? _startedAt;
  String? _finishedAt = '9:45 AM';
  RunCardApproval? _approval;
  String? _openedArtifact;
  Timer? _timer;
  int _runningIndex = 0;
  int _elapsedSeconds = 208;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _replay() {
    _timer?.cancel();
    setState(() {
      _status = RunCardStatus.running;
      _startedAt = '9:41 AM';
      _finishedAt = null;
      _approval = null;
      _elapsedSeconds = 0;
      _elapsed = '0:00';
      _openedArtifact = null;
      _runningIndex = 0;
      _steps = <RunCardStep>[
        for (var i = 0; i < _baseSteps.length; i++)
          _copyStep(
            _baseSteps[i],
            status: i == 0
                ? RunCardStepStatus.running
                : RunCardStepStatus.pending,
            clearDuration: true,
          ),
      ];
    });
    _scheduleStep();
  }

  void _scheduleStep() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 760), _completeCurrentStep);
  }

  void _completeCurrentStep() {
    if (!mounted || _status != RunCardStatus.running) return;
    final base = _baseSteps[_runningIndex];
    final nextIndex = _runningIndex + 1;
    final finished = nextIndex >= _baseSteps.length;
    setState(() {
      _elapsedSeconds += _parseDuration(base.duration);
      _elapsed = _formatDuration(_elapsedSeconds);
      _steps = <RunCardStep>[
        for (var i = 0; i < _steps.length; i++)
          if (i == _runningIndex)
            _copyStep(base, status: RunCardStepStatus.done)
          else if (i == nextIndex && !finished)
            _copyStep(_steps[i], status: RunCardStepStatus.running)
          else
            _steps[i],
      ];
      if (finished) {
        _status = RunCardStatus.done;
        _finishedAt = '9:45 AM';
      } else {
        _runningIndex = nextIndex;
      }
    });
    if (!finished) _scheduleStep();
  }

  void _pause() {
    if (_status != RunCardStatus.running) return;
    _timer?.cancel();
    setState(() => _status = RunCardStatus.paused);
  }

  void _resume() {
    if (_status != RunCardStatus.paused) return;
    setState(() => _status = RunCardStatus.running);
    _scheduleStep();
  }

  void _stop() {
    _timer?.cancel();
    setState(() {
      _status = RunCardStatus.stopped;
      _steps = <RunCardStep>[
        for (var i = 0; i < _steps.length; i++)
          if (i == _runningIndex)
            _copyStep(_steps[i], status: RunCardStepStatus.stopped)
          else
            _steps[i],
      ];
    });
  }

  void _showApproval() {
    _timer?.cancel();
    final steps = <RunCardStep>[
      for (var i = 0; i < _baseSteps.length; i++)
        if (i < 5)
          _copyStep(_baseSteps[i], status: RunCardStepStatus.done)
        else
          _copyStep(
            _baseSteps[i],
            status: RunCardStepStatus.pending,
            clearDuration: true,
          ),
    ];
    setState(() {
      _steps = steps;
      _status = RunCardStatus.needsApproval;
      _elapsed = '2:46';
      _startedAt = '9:41 AM';
      _finishedAt = null;
      _approval = const RunCardApproval(
        title: 'Approve opening the changelog PR?',
        description:
            'The agent wants to open a pull request with 3 breaking changes.',
        pausedAt: '2:46',
      );
    });
  }

  void _approve() {
    setState(() {
      _status = RunCardStatus.done;
      _approval = null;
      _steps = <RunCardStep>[
        for (var i = 0; i < _steps.length; i++)
          if (i == _steps.length - 1)
            _copyStep(_baseSteps[i], status: RunCardStepStatus.done)
          else
            _steps[i],
      ];
      _elapsed = '3:28';
      _finishedAt = '9:45 AM';
      _elapsedSeconds = 208;
    });
  }

  void _deny() {
    setState(() {
      _status = RunCardStatus.stopped;
      _approval = null;
      _steps = <RunCardStep>[
        for (var i = 0; i < _steps.length; i++)
          if (i == _steps.length - 1)
            _copyStep(_steps[i], status: RunCardStepStatus.stopped)
          else
            _steps[i],
      ];
    });
  }

  RunCardStep _copyStep(
    RunCardStep step, {
    required RunCardStepStatus status,
    String? duration,
    bool clearDuration = false,
  }) {
    return RunCardStep(
      id: step.id,
      label: step.label,
      detail: step.detail,
      icon: step.icon,
      status: status,
      duration: clearDuration ? null : (duration ?? step.duration),
      lines: step.lines,
    );
  }

  int _parseDuration(String? value) {
    if (value == null) return 0;
    final parts = value.split(':');
    if (parts.length != 2) return 0;
    final minutes = int.tryParse(parts[0]) ?? 0;
    final seconds = int.tryParse(parts[1]) ?? 0;
    return minutes * 60 + seconds;
  }

  String _formatDuration(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return LabCard(
      title: '实验 02 · 运行卡片',
      subtitle: 'Run card：整次 Agent 运行的时间线、泳道进度、步骤耗时、当前步骤进度行、产物货架与按需操作按钮。',
      children: [
        Wrap(
          spacing: m.kSpace12,
          runSpacing: m.kSpace12,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('进度样式', style: AppTextStyles.caption(context)),
                SizedBox(height: m.kSpace4),
                SizedBox(
                  width: scaleW(250),
                  child: AppPillTabBar(
                    selectedIndex: _progress == RunCardProgress.completed
                        ? 0
                        : 1,
                    onSelected: (index) => setState(
                      () => _progress = index == 0
                          ? RunCardProgress.completed
                          : RunCardProgress.current,
                    ),
                    items: const <AppTabItem>[
                      AppTabItem(label: 'Completed'),
                      AppTabItem(label: 'Current'),
                    ],
                  ),
                ),
              ],
            ),
            AnimatedButton(
              key: const ValueKey<String>('run-card-approval-preview'),
              label: '审批预览',
              onTap: _showApproval,
            ),
            Semantics(
              button: true,
              label: 'Replay',
              child: Tooltip(
                message: '重播',
                child: Material(
                  color: s.surfaceRaised,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey<String>('run-card-replay'),
                    onTap: _replay,
                    child: Container(
                      width: scaleW(40),
                      height: scaleW(40),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: s.hairline,
                          width: m.strokeHairline,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: DrawIcon(
                        StrokeIcons.refresh,
                        size: scaleW(18),
                        color: s.textPrimary,
                        trigger: StrokeTrigger.none,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_openedArtifact != null) ...[
          SizedBox(height: m.kSpace8),
          Text(
            '已打开产物：$_openedArtifact',
            key: const ValueKey<String>('run-card-opened-artifact'),
            style: AppTextStyles.caption(context),
          ),
        ],
        SizedBox(height: m.kSpace16),
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: scaleW(400)),
            child: RunCard(
              key: const ValueKey<String>('run-card-demo'),
              overline: 'Docs agent · Run 734',
              title: 'Draft release notes',
              steps: _steps,
              status: _status,
              progress: _progress,
              artifacts: _artifacts,
              approval: _approval,
              elapsed: _elapsed,
              startedAt: _startedAt,
              finishedAt: _finishedAt,
              onPause: _pause,
              onResume: _resume,
              onStop: _stop,
              onRetry: _replay,
              onApprove: _approve,
              onDeny: _deny,
              onOpenArtifact: (artifact) =>
                  setState(() => _openedArtifact = artifact.label),
            ),
          ),
        ),
      ],
    );
  }
}
