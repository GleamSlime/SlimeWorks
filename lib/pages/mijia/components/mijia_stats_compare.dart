part of '../mijia_stats_screen.dart';

extension _MijiaStatsCompareSection on _MijiaStatsScreenState {
  // ── 跨设备今日对比 ───────────────────────────────────────────────────────

  Widget _buildCompareCard(ThemeMetrics m, List<MijiaDeviceCard> supported) {
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DrawIcon(
                StrokeIcons.devices,
                size: m.iconSize14,
                color: p.accentDeep,
              ),
              SizedBox(width: m.kSpace8),
              Text(
                '各设备今日对比',
                style: TextStyle(
                  fontSize: m.fontSize15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            final values = {
              for (final c in supported) c.did: _compareToday[c.did] ?? 0.0,
            };
            final maxV = values.values.fold<double>(0, (a, b) => a > b ? a : b);
            return Column(
              children: [
                for (final c in supported)
                  Padding(
                    padding: EdgeInsets.only(bottom: m.kSpace10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: scaleW(96),
                          child: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: m.fontSize12,
                              color: p.ink.withAlpha(170),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(
                              begin: 0,
                              end: maxV > 0 ? (values[c.did] ?? 0) / maxV : 0,
                            ),
                            duration: AppMotion.emphasis,
                            curve: AppMotion.decelerate,
                            builder: (context, t, _) => ClipRRect(
                              borderRadius: m.radius6,
                              child: LinearProgressIndicator(
                                value: t,
                                minHeight: scaleW(8),
                                backgroundColor: p.ink.withAlpha(16),
                                valueColor: AlwaysStoppedAnimation(
                                  c.did == _selectedDid
                                      ? viz.amber.base
                                      : viz.sky.base,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        SizedBox(
                          width: scaleW(72),
                          child: Text(
                            '${(values[c.did] ?? 0).toStringAsFixed(3)} kWh',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: m.fontSize11,
                              fontWeight: FontWeight.w600,
                              color: p.ink.withAlpha(180),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }
}
