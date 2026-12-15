import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';

/// 自适应压缩各入口共用的状态色：运行中强调色、失败危险色、待确认警告色，
/// 其余终态用中性色。只在这一处定义，卡片/悬浮窗/任务页不会各调一套。
Color compressionStateColor(BuildContext context, CompressionJobState state) {
  final s = AppSemantic.of(context);
  return switch (state) {
    CompressionJobState.running ||
    CompressionJobState.starting ||
    CompressionJobState.verifying ||
    CompressionJobState.finalizing ||
    CompressionJobState.deletingSource ||
    CompressionJobState.restoringName => s.accent,
    CompressionJobState.completed => s.success.color,
    CompressionJobState.skipped => s.info.color,
    CompressionJobState.failed => s.danger.color,
    CompressionJobState.cancelled => s.textTertiary,
    CompressionJobState.pendingDeleteConfirmation => s.warning.color,
    CompressionJobState.needsAttention => s.danger.color,
    _ => s.textTertiary,
  };
}

/// 全局状态一句话描述：扫描中 / 等待磁盘 / FFmpeg 缺失 / 运行中 / 已完成。
String compressionOverallLabel(CompressionStatus? status) {
  if (status == null) return '加载中';
  if (status.diskWaiting) return '等待磁盘';
  if (!status.ffmpegAvailable) return 'FFmpeg 不可用';
  if (status.scanning && status.running == 0) return '扫描中';
  if (status.running > 0) return '压缩中';
  if (status.queued > 0) return '排队中';
  if (status.failed > 0) return '存在失败';
  if (status.pendingDeleteCount > 0) return '待确认删除';
  if (status.cancelled > 0) return '已取消部分任务';
  if (status.hasTasks) return '已完成';
  return '暂无任务';
}

/// 全局状态对应的强调色。
Color compressionOverallColor(BuildContext context, CompressionStatus? status) {
  final s = AppSemantic.of(context);
  if (status == null) return s.textTertiary;
  if (status.diskWaiting) return s.warning.color;
  if (!status.ffmpegAvailable) return s.danger.color;
  if (status.scanning && status.running == 0) return s.info.color;
  if (status.running > 0) return s.accent;
  if (status.failed > 0) return s.danger.color;
  if (status.pendingDeleteCount > 0) return s.warning.color;
  if (status.hasTasks) return s.success.color;
  return s.textTertiary;
}

/// 目录当轮是否“等待磁盘/环境失败”等异常。
bool compressionDirectoryHasError(CompressionDirectorySummary directory) =>
    directory.scanFailed || directory.error.isNotEmpty;

/// 小号标签胶囊。
class CompressionTag extends StatelessWidget {
  const CompressionTag({super.key, required this.label, this.color, this.icon});

  final String label;
  final Color? color;
  final StrokeIcon? icon;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = color ?? s.textTertiary;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: s.isDark ? 0.18 : 0.12),
        borderRadius: m.radiusPill,
        border: Border.all(
          color: tone.withValues(alpha: 0.35),
          width: scaleW(1),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            DrawIcon(icon!, size: m.iconSize12, color: tone),
            SizedBox(width: m.kSpace4),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize10,
              weight: FontWeight.w600,
              color: tone,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// 指标块：标签 + 数值，任务页与只读页共用。
class CompressionMetric extends StatelessWidget {
  const CompressionMetric({
    super.key,
    required this.label,
    required this.value,
    this.tone,
  });

  final String label;
  final String value;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppTextStyles.caption(context), maxLines: 1),
        SizedBox(height: m.kSpace2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize15,
            weight: FontWeight.w600,
            color: tone ?? s.textPrimary,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

/// 当前正在处理的文件卡片（任务页与 iOS 只读页共用）。
///
/// 只展示状态与进度，不含取消按钮：桌面端的取消放在文件列表行内，
/// 避免同一个动作在两处出现不同口径。
class CompressionActiveJobCard extends StatelessWidget {
  const CompressionActiveJobCard({super.key, required this.job});

  final CompressionJob job;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = compressionStateColor(context, job.state);
    return AppCard(
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  job.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.rowTitle(context),
                ),
              ),
              Text(
                job.indeterminate
                    ? '估算中'
                    : CompressionFormat.percent(job.progress),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  weight: FontWeight.w600,
                  color: tone,
                  height: 1.5,
                ),
              ),
            ],
          ),
          if (job.directoryName.isNotEmpty) ...[
            SizedBox(height: m.kSpace2),
            Text(job.directoryName, style: AppTextStyles.caption(context)),
          ],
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
            spacing: m.kSpace12,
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
      ),
    );
  }
}

/// 当前环境是否允许在本机/该节点使用本机目录选择器。
///
/// 远程模式下必须用节点目录浏览器，绝不能把客户端本机路径发给节点。
bool compressionUsesLocalDirectoryPicker() =>
    !Platform.isAndroid && !Platform.isIOS;

/// 页面统一的键值说明行。
class CompressionInfoRow extends StatelessWidget {
  const CompressionInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.tone,
  });

  final String label;
  final String value;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: scaleW(96),
          child: Text(label, style: AppTextStyles.caption(context)),
        ),
        Expanded(
          child: Text(
            value,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              weight: FontWeight.w500,
              color: tone ?? s.textSecondary,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
