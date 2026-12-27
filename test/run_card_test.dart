import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/run_card/run_card.dart';
import 'package:slime_works/components/run_card/run_card_models.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/general_lab/experiments/run_card_experiment.dart';

const List<RunCardStep> _doneSteps = <RunCardStep>[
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
    id: 'links',
    label: 'List the links',
    detail: '31 links on 14 pages',
    icon: StrokeIcons.listAlt,
    status: RunCardStepStatus.done,
    duration: '0:19',
  ),
];

const List<RunCardArtifact> _artifacts = <RunCardArtifact>[
  RunCardArtifact(
    id: 'links',
    label: 'links-report.csv',
    kind: 'csv',
    stepId: 'links',
    meta: '14 rows',
  ),
];

Widget _host(Widget child) {
  return ScreenMetricsScope(
    designSize: const Size(400, 800),
    builder: (context, _) {
      AppTheme.resetMetrics();
      return MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      );
    },
  );
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  testWidgets('完成态展示步骤、计数、产物货架与页脚，可折叠', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      _host(
        RunCard(
          title: 'Draft release notes',
          overline: 'Docs agent · Run 734',
          status: RunCardStatus.done,
          progress: RunCardProgress.completed,
          steps: _doneSteps,
          artifacts: _artifacts,
          elapsed: '1:14',
          finishedAt: '9:45 AM',
          onOpenArtifact: (_) => opened++,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Finished 9:45 AM'), findsOneWidget);
    final count = tester.widget<Text>(
      find.byKey(const ValueKey<String>('run-card-count')),
    );
    expect(count.textSpan!.toPlainText(), '3 of 3 steps · 1:14');
    expect(find.text('Collect merged pull requests'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('run-card-artifact-tile-links')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('run-card-artifact-chip-links')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('run-card-action-Replay')),
      findsNothing,
    );

    await _tapKey(tester, 'run-card-artifact-chip-links');
    expect(opened, 1);

    expect(
      find.byKey(const ValueKey<String>('run-card-steps')),
      findsOneWidget,
    );
    await _tapKey(tester, 'run-card-collapse');
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const ValueKey<String>('run-card-steps')), findsNothing);
    await _tapKey(tester, 'run-card-collapse');
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey<String>('run-card-steps')),
      findsOneWidget,
    );
  });

  testWidgets('运行态使用 current 进度并显示进度行与 Pause/Stop', (tester) async {
    var paused = 0;
    var stopped = 0;
    await tester.pumpWidget(
      _host(
        RunCard(
          status: RunCardStatus.running,
          progress: RunCardProgress.current,
          elapsed: '2:04',
          startedAt: '9:41 AM',
          steps: <RunCardStep>[
            ..._doneSteps.take(2),
            const RunCardStep(
              id: 'check',
              label: 'Validate links',
              detail: 'links.check(count: 31)',
              icon: StrokeIcons.public,
              status: RunCardStepStatus.running,
              lines: <String>[
                'Checked 12 of 31 links',
                'Checked 24 of 31 links',
              ],
            ),
            const RunCardStep(
              id: 'pr',
              label: 'Open the changelog PR',
              status: RunCardStepStatus.pending,
            ),
          ],
          onPause: () => paused++,
          onStop: () => stopped++,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('Running'), findsOneWidget);
    expect(find.text('Started 9:41 AM'), findsOneWidget);
    final count = tester.widget<Text>(
      find.byKey(const ValueKey<String>('run-card-count')),
    );
    expect(count.textSpan!.toPlainText(), 'Step 3 of 4 · 2:04');
    expect(find.text('Checked 24 of 31 links'), findsOneWidget);

    await _tapKey(tester, 'run-card-action-Pause');
    await _tapKey(tester, 'run-card-action-Stop');
    expect(paused, 1);
    expect(stopped, 1);
  });

  testWidgets('失败后 Retry、需要审批时的 Approve/Deny 按钮按回调显示', (tester) async {
    var retried = 0;
    await tester.pumpWidget(
      _host(
        RunCard(
          status: RunCardStatus.failed,
          finishedAt: '9:45 AM',
          steps: <RunCardStep>[
            const RunCardStep(
              id: 'draft',
              label: 'Write the draft',
              status: RunCardStepStatus.failed,
            ),
          ],
          onRetry: () => retried++,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Failed'), findsOneWidget);
    await _tapKey(tester, 'run-card-action-Retry');
    expect(retried, 1);
  });

  testWidgets('需要审批时显示审批提示与 Approve/Deny', (tester) async {
    var approved = 0;
    var denied = 0;
    await tester.pumpWidget(
      _host(
        RunCard(
          status: RunCardStatus.needsApproval,
          elapsed: '2:46',
          approval: const RunCardApproval(
            title: 'Approve opening the changelog PR?',
            description: 'The agent wants to open a pull request.',
            pausedAt: '2:46',
          ),
          steps: const <RunCardStep>[
            RunCardStep(
              id: 'pr',
              label: 'Open the changelog PR',
              status: RunCardStepStatus.pending,
            ),
          ],
          onApprove: () => approved++,
          onDeny: () => denied++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Needs approval'), findsOneWidget);
    expect(find.text('Approve opening the changelog PR?'), findsOneWidget);
    await _tapKey(tester, 'run-card-action-Approve');
    await _tapKey(tester, 'run-card-action-Deny');
    expect(approved, 1);
    expect(denied, 1);
  });

  testWidgets('通用实验室运行卡片窄宽度下可重播、暂停、停止与重试', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _host(const SizedBox(width: 343, child: RunCardExperiment())),
    );
    await tester.pump();
    expect(find.text('Draft release notes'), findsOneWidget);
    expect(find.text('Finished 9:45 AM'), findsOneWidget);

    await _tapKey(tester, 'run-card-replay');
    expect(find.text('Running'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    final count = tester.widget<Text>(
      find.byKey(const ValueKey<String>('run-card-count')),
    );
    expect(count.textSpan!.toPlainText(), startsWith('1 of 6 steps'));

    await _tapKey(tester, 'run-card-action-Pause');
    expect(find.text('Paused'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('run-card-action-Resume')),
      findsOneWidget,
    );
    await _tapKey(tester, 'run-card-action-Resume');
    expect(find.text('Running'), findsOneWidget);

    await _tapKey(tester, 'run-card-action-Stop');
    expect(find.text('Stopped'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('run-card-action-Retry')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 350));
    await _tapKey(tester, 'run-card-action-Retry');
    expect(find.text('Running'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('通用实验室运行卡片可预览审批并批准完成', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _host(const SizedBox(width: 343, child: RunCardExperiment())),
    );
    await tester.pump();
    await _tapKey(tester, 'run-card-approval-preview');
    expect(find.text('Needs approval'), findsOneWidget);
    expect(find.text('Approve opening the changelog PR?'), findsOneWidget);
    await _tapKey(tester, 'run-card-action-Approve');
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Finished 9:45 AM'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
