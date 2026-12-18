import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';
import 'package:slime_works/view_models/compression/compression_task_viewmodel.dart';

/// 文件任务列表：筛选、进度、结果码率与失败原因。
///
/// 只渲染当前已加载的一页（默认 100 条），"加载更多"交给服务端游标，
/// 不在客户端一次拉全量历史。
class AdaptiveCompressionJobList extends StatelessWidget {
  const AdaptiveCompressionJobList({
    super.key,
    required this.viewModel,
    this.readOnly = false,
    this.title = '文件任务',
  });

  final CompressionTaskViewModel viewModel;
  final String title;

  /// iOS 只读：不显示取消/重试。
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: AppTextStyles.sectionTitle(context)),
            ),
            if (!readOnly)
              TextButton(
                onPressed: viewModel.refreshJobs,
                child: const Text('刷新'),
              ),
          ],
        ),
        SizedBox(height: m.kSpace8),
        _buildFilterBar(context),
        SizedBox(height: m.kSpace8),
        Obx(() {
          if (viewModel.loadingJobs.value && viewModel.jobs.isEmpty) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: m.kSpace24),
              child: Center(
                child: SizedBox(
                  width: m.iconSize20,
                  height: m.iconSize20,
                  child: CircularProgressIndicator(
                    strokeWidth: AppTheme.metrics.strokeRegular,
                  ),
                ),
              ),
            );
          }
          if (viewModel.jobsError.value.isNotEmpty && viewModel.jobs.isEmpty) {
            return Text(
              viewModel.jobsError.value,
              style: AppTextStyles.body(context),
            );
          }
          if (viewModel.jobs.isEmpty) {
            return Text('当前筛选下没有文件任务', style: AppTextStyles.caption(context));
          }
          return Column(
            children: [
              for (final job in viewModel.jobs) ...[
                _JobRow(
                  job: job,
                  readOnly: readOnly,
                  busy: viewModel.actionBusy.value,
                  onCancel: () => viewModel.cancelJob(job.id),
                  onRetry: () => viewModel.retryJob(job.id),
                ),
                SizedBox(height: m.kSpace8),
              ],
              if (viewModel.hasMoreJobs)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: viewModel.loadingJobs.value
                        ? null
                        : viewModel.loadMoreJobs,
                    child: const Text('加载更多'),
                  ),
                ),
            ],
          );
        }),
      ],
    );
  }

  Widget _buildFilterBar(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final selected = viewModel.filter.value;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in CompressionJobFilter.values) ...[
              _FilterChip(
                label: filter.label,
                selected: filter == selected,
                onTap: () => viewModel.setFilter(filter),
              ),
              SizedBox(width: m.kSpace8),
            ],
          ],
        ),
      );
    });
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return InkWell(
      onTap: onTap,
      borderRadius: m.radiusPill,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace10,
          vertical: m.kSpace4,
        ),
        decoration: BoxDecoration(
          color: selected ? s.accentContainer : s.surfaceSunken,
          borderRadius: m.radiusPill,
          border: Border.all(
            color: selected ? s.accentContainerBorder : s.hairline,
            width: scaleW(1),
          ),
        ),
        child: Text(
          label,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize11,
            weight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? s.accentText : s.textTertiary,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({
    required this.job,
    required this.readOnly,
    required this.busy,
    required this.onCancel,
    required this.onRetry,
  });

  final CompressionJob job;
  final bool readOnly;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = compressionStateColor(context, job.state);
    final canCancel =
        !readOnly &&
        (job.state.isActive || job.state == CompressionJobState.queued);
    final canRetry =
        !readOnly &&
        (job.state == CompressionJobState.failed ||
            job.state == CompressionJobState.cancelled ||
            job.state == CompressionJobState.needsAttention);

    return AppCard(
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: m.kSpace8,
                height: m.kSpace8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: tone),
              ),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: Text(
                  job.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.rowTitle(context),
                ),
              ),
              if (job.state.isActive && !job.indeterminate)
                Text(
                  CompressionFormat.percent(job.progress),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    weight: FontWeight.w600,
                    color: tone,
                    height: 1.5,
                  ),
                ),
              SizedBox(width: m.kSpace8),
              CompressionTag(label: job.state.label, color: tone),
              if (canCancel) ...[
                SizedBox(width: m.kSpace4),
                IconButton(
                  tooltip: '取消该文件',
                  onPressed: busy ? null : onCancel,
                  icon: DrawIcon(StrokeIcons.close, size: m.iconSize14),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (canRetry) ...[
                SizedBox(width: m.kSpace4),
                IconButton(
                  tooltip: '重试',
                  onPressed: busy ? null : onRetry,
                  icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize14),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ],
          ),
          if (job.relativePath.isNotEmpty) ...[
            SizedBox(height: m.kSpace2),
            Text(
              job.directoryName.isEmpty
                  ? job.relativePath
                  : '${job.directoryName} / ${job.relativePath}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption(context),
            ),
          ],
          if (job.state.isActive ||
              job.state == CompressionJobState.queued) ...[
            SizedBox(height: m.kSpace6),
            ClipRRect(
              borderRadius: m.radius2,
              child: LinearProgressIndicator(
                value: job.indeterminate ? null : job.progress,
                minHeight: m.kSpace4,
                backgroundColor: s.surfaceSunken,
                valueColor: AlwaysStoppedAnimation<Color>(tone),
              ),
            ),
            SizedBox(height: m.kSpace4),
            Wrap(
              spacing: m.kSpace16,
              runSpacing: m.kSpace2,
              children: [
                Text(
                  '已耗时 ${CompressionFormat.duration(job.elapsedSeconds)}',
                  style: AppTextStyles.caption(context),
                ),
                Text(
                  '剩余 ${CompressionFormat.eta(job.etaSeconds)}',
                  style: AppTextStyles.caption(context),
                ),
                if (job.speed != null)
                  Text(
                    '速度 ${CompressionFormat.speed(job.speed)}',
                    style: AppTextStyles.caption(context),
                  ),
              ],
            ),
          ],
          if (job.state.isTerminal || job.outputBytes != null) ...[
            SizedBox(height: m.kSpace6),
            Wrap(
              spacing: m.kSpace16,
              runSpacing: m.kSpace2,
              children: [
                Text(
                  job.hasRetainedOutput
                      ? '原 ${CompressionFormat.bytes(job.sourceBytes)} → 新 ${CompressionFormat.bytes(job.outputBytes)}'
                      : '原 ${CompressionFormat.bytes(job.sourceBytes)} · 未生成成品',
                  style: AppTextStyles.caption(context),
                ),
                Text(
                  job.hasRetainedOutput
                      ? '节省 ${CompressionFormat.savedRatio(job.effectiveSavedRatio)}'
                      : '无成品压缩率',
                  key: ValueKey('compression-savings-${job.id}'),
                  style: AppTextStyles.caption(context).copyWith(
                    color: (job.effectiveSavedRatio ?? 0) > 0
                        ? s.success.color
                        : null,
                  ),
                ),
                Text(
                  '视频 ${CompressionFormat.bitrateCompare(job.videoBitrateBefore, job.videoBitrateAfter)}',
                  style: AppTextStyles.caption(context),
                ),
                Text(
                  '音频 ${CompressionFormat.bitrateList(job.audioBitratesBefore)} → ${CompressionFormat.bitrateList(job.audioBitratesAfter)}',
                  style: AppTextStyles.caption(context),
                ),
                Text(
                  '耗时 ${CompressionFormat.duration(job.elapsedSeconds)}',
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
          ],
          if (job.error.isNotEmpty) ...[
            SizedBox(height: m.kSpace4),
            Text(
              job.error,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                // 跳过/无收益的说明是中性的，只有失败和需人工处理才用危险色。
                color:
                    job.state == CompressionJobState.failed ||
                        job.state == CompressionJobState.needsAttention
                    ? s.danger.color
                    : s.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
