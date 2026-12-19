import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/task_dock.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/debug_lab/lab_task_simulator.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 任务坞演示：使用独立 TaskCenter 驱动假任务，不触碰真实队列。
class TaskLabSection extends StatelessWidget {
  const TaskLabSection({super.key, required this.simulator});

  final LabTaskSimulator simulator;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AnimatedBuilder(
      animation: simulator.center,
      builder: (context, _) {
        final tasks = simulator.tasks;
        return LabPageBody(
          children: [
            LabCard(
              title: '任务操作',
              subtitle: '独立 TaskCenter + AppTask（与真实队列隔离）',
              children: [
                Wrap(
                  spacing: m.kSpace12,
                  runSpacing: m.kSpace12,
                  children: [
                    LabAction(
                      buttonKey: const ValueKey('lab-task-start'),
                      label: '开始任务',
                      method: 'TaskCenter.upsert(running)',
                      onPressed: simulator.startTask,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-advance'),
                      label: '推进进度',
                      method: 'TaskCenter.upsert(progress)',
                      onPressed: simulator.advanceProgress,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-success'),
                      label: '标记成功',
                      method: 'TaskCenter.upsert(done)',
                      onPressed: simulator.completeLatest,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-fail'),
                      label: '标记失败',
                      method: 'TaskCenter.upsert(failed)',
                      onPressed: simulator.failLatest,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-retry'),
                      label: '重试失败任务',
                      method: 'AppTask.onRetry',
                      onPressed: () {
                        if (!simulator.retryLatest()) {
                          AppFeedback.info('当前没有失败任务');
                        }
                      },
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-cancel'),
                      label: '取消任务',
                      method: 'TaskDock.onCancel',
                      onPressed: simulator.cancelLatest,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-pause'),
                      label: '暂停 / 恢复',
                      method: 'AppTask.onTogglePause',
                      onPressed: simulator.togglePauseLatest,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-items'),
                      label: '单文件明细',
                      method: 'AppTask.items / AppTaskItem',
                      onPressed: simulator.startItemTask,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-stack'),
                      label: '多任务叠加',
                      method: 'TaskCenter 多组任务',
                      onPressed: simulator.startStacked,
                    ),
                    LabAction(
                      buttonKey: const ValueKey('lab-task-clear'),
                      label: '清空模拟任务',
                      method: 'LabTaskSimulator.reset',
                      onPressed: simulator.reset,
                    ),
                  ],
                ),
                SizedBox(height: m.kSpace12),
                Text(
                  '当前模拟任务：${tasks.length} 组',
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
            LabCard(
              title: '任务坞面板预览',
              subtitle: 'TaskPanel / TaskRow（复用全局任务坞组件）',
              children: [
                SizedBox(
                  height: scaleW(360),
                  child: TaskPanel(
                    center: simulator.center,
                    onCancel: simulator.cancel,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
