part of '../power_stats_screen.dart';

extension _PowerStatsSummarySection on _PowerStatsScreenState {
  Widget _buildDescText(PowerStatsPalette p, String desc) {
    final m = AppTheme.metrics;
    return Text(
      desc,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
    );
  }

  Widget _buildMiniStat(ThemeMetrics m, _SummaryCardData data) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        DrawIcon(data.icon, size: m.iconSize12, color: data.color),
        SizedBox(width: m.kSpace6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PsSectionLabel(data.label, color: data.color.withAlpha(200)),
            SizedBox(height: m.kSpace2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                PsRollingNumber(
                  value: data.value,
                  majorStyle: TextStyle(
                    fontSize: m.fontSize16,
                    fontWeight: FontWeight.w700,
                    color: data.color,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  formatMajor: data.format,
                ),
                SizedBox(width: m.kSpace4),
                Text(
                  data.unit,
                  style: TextStyle(
                    fontSize: m.fontSize10,
                    color: data.color.withAlpha(160),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _SummaryCardData {
  final StrokeIcon icon;
  final String label;

  /// 原始值：电量一律存 kWh，展示换算交给 [format]
  final double value;
  final String unit;
  final Color color;

  /// 滚动数字的取值→文本换算：单位切换后同一个数要换个写法，所以格式必须是纯函数
  final String Function(double) format;
  const _SummaryCardData({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
    required this.format,
  });
}
