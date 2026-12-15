import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_floating_entry.dart';

/// 应用边缘悬浮任务宿主。
///
/// 右下角从下往上依次排列：语音识别队列卡片 → 自适应压缩入口。两者共用同一条
/// 纵向布局，压缩入口展开时向上生长，不会再和语音卡片重叠（PRD §3.4）。
class FloatingTaskProgress extends StatelessWidget {
  const FloatingTaskProgress({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      right: AppTheme.metrics.kSpace16,
      bottom: AppTheme.metrics.kSpace16,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: const [
          CompressionFloatingEntry(),
          _VoiceTaskProgressCard(),
        ],
      ),
    );
  }
}

/// 语音识别队列卡片：有任务或存在失败时显示。
class _VoiceTaskProgressCard extends StatelessWidget {
  const _VoiceTaskProgressCard();

  @override
  Widget build(BuildContext context) {
    final queue = getIt<TranscriptionTaskQueue>();

    return Obx(() {
      // 访问 .value 确保 Obx 追踪变化
      final completed = queue.completedCount.value;
      final total = queue.totalCount.value;
      final current = queue.currentTask.value;
      final taskList = queue.tasks;
      final hasActive = current != null || completed < total;

      // 无任务时不显示
      if (total == 0) return const SizedBox.shrink();

      // 全部完成且没有失败的也不显示
      final allDone = completed >= total && current == null;
      if (allDone) {
        final hasFailed = taskList.any((t) => t.state.value == TranscriptionTaskState.failed);
        if (!hasFailed) return const SizedBox.shrink();
      }

      final progress = total == 0 ? 0.0 : completed / total;
      final s = AppSemantic.of(context);

      return SizedBox(
        width: scaleW(280),
        child: GlassFloat(
          borderRadius: AppTheme.metrics.radiusCard,
          padding: EdgeInsets.all(AppTheme.metrics.kSpace12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 标题行
              Row(
                children: [
                  DrawIcon(StrokeIcons.recordVoiceOver,
                    size: AppTheme.metrics.iconSize16,
                    color: s.accent,
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace6),
                  Expanded(
                    child: Text(
                      hasActive ? '语音识别中...' : '识别完成',
                      style: AppTextStyles.cardTitle(context),
                    ),
                  ),
                  Text(
                    '$completed/$total',
                    style: AppTextStyles.caption(context),
                  ),
                ],
              ),
              SizedBox(height: AppTheme.metrics.kSpace8),
              // 进度条
              ClipRRect(
                borderRadius: AppTheme.metrics.radius2,
                child: LinearProgressIndicator(
                  value: hasActive ? progress : 1.0,
                  minHeight: AppTheme.metrics.kSpace4,
                  backgroundColor: s.surfaceSunken,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    hasActive ? s.accent : s.success.color,
                  ),
                ),
              ),
              // 当前任务名称和进度
              if (current != null) ...[
                SizedBox(height: AppTheme.metrics.kSpace6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        current.displayName,
                        style: AppTextStyles.caption(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Obx(() {
                      final p = current.progress.value;
                      // 内网转写等待结果期间没有可量化进度，不显示百分比
                      if (current.indeterminate.value || p <= 0) {
                        return const SizedBox.shrink();
                      }
                      return Text(
                        '${(p * 100).toStringAsFixed(0)}%',
                        style: AppTextStyles.caption(context).copyWith(color: s.accent),
                      );
                    }),
                  ],
                ),
                // 单任务进度条
                Obx(() {
                  final p = current.progress.value;
                  final unknown = current.indeterminate.value;
                  if (!unknown && p <= 0) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: EdgeInsets.only(top: AppTheme.metrics.kSpace4),
                    child: ClipRRect(
                      borderRadius: AppTheme.metrics.radius2,
                      child: LinearProgressIndicator(
                        // value 为 null 时是跑马灯，用于远程服务处理中
                        value: unknown ? null : p,
                        minHeight: AppTheme.metrics.kSpace2,
                        backgroundColor: s.surfaceSunken,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          s.accent.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  );
                }),
              ],
              // 完成后显示汇总
              if (!hasActive) ...[
                SizedBox(height: AppTheme.metrics.kSpace6),
                _buildSummary(context, taskList),
              ],
            ],
          ),
        ),
      );
    });
  }

  Widget _buildSummary(BuildContext context, List<TranscriptionTask> tasks) {
    final s = AppSemantic.of(context);
    final completed = tasks.where((t) => t.state.value == TranscriptionTaskState.completed).length;
    final failed = tasks.where((t) => t.state.value == TranscriptionTaskState.failed).length;

    return Row(
      children: [
        if (completed > 0)
          Text(
            '成功 $completed 个',
            style: AppTextStyles.caption(context).copyWith(color: s.success.color),
          ),
        if (completed > 0 && failed > 0)
          SizedBox(width: AppTheme.metrics.kSpace8),
        if (failed > 0)
          Text(
            '失败 $failed 个',
            style: AppTextStyles.caption(context).copyWith(color: s.danger.color),
          ),
      ],
    );
  }
}
