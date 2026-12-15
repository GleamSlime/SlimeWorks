import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';

/// 压缩总览：总进度、计数、累计实际耗时、ETA 与环境异常提示。
///
/// 桌面任务页与 iOS 只读页共用，只读页传 [readOnly] 隐藏管理动作。
class AdaptiveCompressionSummaryPanel extends StatelessWidget {
  const AdaptiveCompressionSummaryPanel({
    super.key,
    required this.status,
    this.readOnly = false,
    this.actions = const <Widget>[],
    this.pendingDeleteAction,
  });

  final CompressionStatus? status;
  final bool readOnly;

  /// 右上角管理动作（添加目录 / 清除记录等）；只读页为空。
  final List<Widget> actions;
  final Widget? pendingDeleteAction;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final current = status;

    return AppCard(
      fullWidth: true,
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('自适应压缩', style: AppTextStyles.sectionTitle(context)),
                    CompressionTag(
                      label: compressionOverallLabel(current),
                      color: compressionOverallColor(context, current),
                    ),
                    if (current != null && current.scanning)
                      CompressionTag(
                        label: '扫描中，数量可能增加',
                        color: s.info.color,
                      ),
                    if (current != null && current.diskWaiting)
                      CompressionTag(
                        label: '等待磁盘可用',
                        color: s.warning.color,
                      ),
                    if (current != null && !current.ffmpegAvailable)
                      CompressionTag(
                        label: 'FFmpeg 不可用',
                        color: s.danger.color,
                        icon: StrokeIcons.warningAmber,
                      ),
                  ],
                ),
              ),
              if (!readOnly && actions.isNotEmpty)
                Wrap(spacing: m.kSpace8, children: actions),
            ],
          ),
          SizedBox(height: m.kSpace12),
          _buildProgress(context, current),
          SizedBox(height: m.kSpace12),
          Wrap(
            spacing: m.kSpace24,
            runSpacing: m.kSpace10,
            children: [
              CompressionMetric(
                label: '已处理/有效总数',
                value: current == null ? '—' : current.countLabel,
              ),
              CompressionMetric(
                label: '成功',
                value: '${current?.succeeded ?? 0}',
                tone: s.success.color,
              ),
              CompressionMetric(label: '跳过', value: '${current?.skipped ?? 0}'),
              CompressionMetric(
                label: '失败',
                value: '${current?.failed ?? 0}',
                tone: (current?.failed ?? 0) > 0 ? s.danger.color : null,
              ),
              CompressionMetric(label: '取消', value: '${current?.cancelled ?? 0}'),
              CompressionMetric(
                label: '累计实际耗时',
                value: CompressionFormat.duration(current?.elapsedSeconds),
              ),
              CompressionMetric(
                label: '预计剩余',
                value: CompressionFormat.eta(current?.etaSeconds),
              ),
              CompressionMetric(
                label: '预计完成',
                value: CompressionFormat.clock(current?.etaAt),
              ),
            ],
          ),
          if (current != null && current.environmentMessage.isNotEmpty) ...[
            SizedBox(height: m.kSpace8),
            Text(
              current.environmentMessage,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                color: s.warning.color,
                height: 1.5,
              ),
            ),
          ],
          if (current != null && current.hasPendingDelete) ...[
            SizedBox(height: m.kSpace10),
            Row(
              children: [
                CompressionTag(
                  label: '待确认删除 ${current.pendingDeleteCount} 项',
                  color: s.warning.color,
                  icon: StrokeIcons.deleteSweep,
                ),
                if (!readOnly && pendingDeleteAction != null) ...[
                  SizedBox(width: m.kSpace8),
                  pendingDeleteAction!,
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProgress(BuildContext context, CompressionStatus? current) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final progress = current?.progress ?? 0;
    // 扫描阶段分母仍在增长，用不确定进度条，避免“卡在 0%”被误读成没开始。
    final indeterminate = current == null ||
        (current.scanning && progress <= 0 && current.running == 0);
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: m.radius2,
            child: LinearProgressIndicator(
              value: indeterminate ? null : progress,
              minHeight: m.kSpace6,
              backgroundColor: s.surfaceSunken,
              valueColor: AlwaysStoppedAnimation<Color>(
                compressionOverallColor(context, current),
              ),
            ),
          ),
        ),
        SizedBox(width: m.kSpace10),
        SizedBox(
          width: scaleW(48),
          child: Text(
            indeterminate ? '—' : CompressionFormat.percent(progress),
            textAlign: TextAlign.end,
            style: AppTextStyles.caption(context),
          ),
        ),
      ],
    );
  }
}
