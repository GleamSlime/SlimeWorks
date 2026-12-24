import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

/// 米家抓取日志卡片：展示最近抓取结果并可清空。
class MijiaLogCard extends StatelessWidget {
  const MijiaLogCard({super.key, required this.viewModel});

  final MijiaViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final p = PowerStatsPalette.of(context);
    return Obx(() {
      final logs = viewModel.logs;
      return PsGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DrawIcon(StrokeIcons.history, size: m.iconSize14, color: p.accentDeep),
                SizedBox(width: m.kSpace8),
                Text(
                  '抓取日志',
                  style: TextStyle(
                    fontSize: m.fontSize15,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: logs.isEmpty ? null : () => viewModel.clearLogs(),
                  child: const Text('清空'),
                ),
              ],
            ),
            if (logs.isEmpty)
              Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: m.kSpace24),
                  child: Text(
                    '暂无日志',
                    style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(100)),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.30,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: logs.length,
                  separatorBuilder: (context, index) =>
                      Divider(height: m.strokeHairline, color: p.ink.withAlpha(20)),
                  itemBuilder: (context, i) {
                    final log = logs[i];
                    final success = log['success'] as bool? ?? false;
                    final ts = (log['timestamp'] as String? ?? '').split(' ').lastOrNull ?? '';
                    final msg = log['message'] as String? ?? '';
                    final isLatest = i == logs.length - 1;
                    return Padding(
                      padding: EdgeInsets.symmetric(vertical: m.kSpace6),
                      child: Row(
                        children: [
                          Container(
                            width: m.kSpace6,
                            height: m.kSpace6,
                            decoration: BoxDecoration(
                              color: success ? s.success.color : s.danger.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          SizedBox(
                            width: m.kSpace80,
                            child: Text(
                              ts,
                              style: TextStyle(
                                fontSize: m.fontSize11,
                                color: p.ink.withAlpha(isLatest ? 190 : 110),
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: Text(
                              msg,
                              style: TextStyle(
                                fontSize: m.fontSize12,
                                color: success
                                    ? p.ink.withAlpha(isLatest ? 230 : 170)
                                    : s.danger.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    });
  }
}
