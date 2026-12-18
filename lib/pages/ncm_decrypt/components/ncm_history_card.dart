import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/ncm_decrypt_history.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 展示最近 N 次 NCM 解密结果并支持清空。
class NcmHistoryCard extends StatelessWidget {
  final List<NcmDecryptHistoryEntry> entries;
  final String Function(double seconds) formatDuration;
  final VoidCallback? onClear;

  const NcmHistoryCard({
    super.key,
    required this.entries,
    required this.formatDuration,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    return Card(
      child: Padding(
        padding: EdgeInsets.all(m.kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('解密历史', style: AppTextStyles.cardTitle(context)),
                ),
                TextButton(
                  key: const Key('ncm_history_clear'),
                  onPressed: onClear,
                  child: const Text('清空历史'),
                ),
              ],
            ),
            SizedBox(height: m.kSpace4),
            ...entries.asMap().entries.map((item) {
              final entry = item.value;
              final isLast = item.key == entries.length - 1;
              return Padding(
                padding: EdgeInsets.only(top: m.kSpace8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatTime(entry.completedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        height: 1.6,
                        weight: FontWeight.w600,
                        color: s.textPrimary,
                      ),
                    ),
                    SizedBox(height: m.kSpace2),
                    Text(
                      '共 ${entry.totalFiles} 个 · 成功 ${entry.successCount} · 失败 ${entry.failedCount} · 耗时 ${formatDuration(entry.elapsedSeconds)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        height: 1.6,
                        color: entry.failedCount > 0 ? s.warning.color : s.textTertiary,
                      ),
                    ),
                    if (!isLast) ...[
                      SizedBox(height: m.kSpace8),
                      Divider(
                        height: m.kSpace8,
                        thickness: AppTheme.metrics.strokeUltraThin,
                        color: s.border,
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  /// 将完成时间格式化为本地日期时间。
  String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }
}
