import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_stats_viewmodel.dart';

/// 统一游戏页的「统计」页签：概览、日期范围与日维度趋势。
class GameStatsTab extends StatelessWidget {
  const GameStatsTab({super.key, required this.viewModel});

  final GameLibraryStatsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final GameStatsData? data = viewModel.statsData.value;
      if (data == null) {
        return const AppLoading(message: '正在加载游玩统计...');
      }

      return Builder(
        builder: (BuildContext bodyContext) => ListView(
          padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
          children: <Widget>[
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final bool wide = constraints.maxWidth >= 720;
                final List<Widget> cards = <Widget>[
                  StatCard(
                    label: '总时长',
                    value: viewModel.formatDuration(data.totalPlayTimeSec),
                    icon: StrokeIcons.timer,
                  ),
                  StatCard(
                    label: '会话次数',
                    value: '${data.sessionCount} 次',
                    icon: StrokeIcons.eventRepeat,
                  ),
                  _DateRangeCard(viewModel: viewModel),
                ];
                if (wide) {
                  return Row(
                    children: <Widget>[
                      for (int i = 0; i < cards.length; i++) ...<Widget>[
                        Expanded(child: cards[i]),
                        if (i != cards.length - 1) SizedBox(width: m.kSpace12),
                      ],
                    ],
                  );
                }
                return Column(
                  children: <Widget>[
                    for (int i = 0; i < cards.length; i++) ...<Widget>[
                      cards[i],
                      if (i != cards.length - 1) SizedBox(height: m.kSpace8),
                    ],
                  ],
                );
              },
            ),
            SizedBox(height: m.kSpace20),
            const SectionBadgeTitle('日维度趋势', icon: StrokeIcons.showChart),
            SizedBox(height: m.kSpace12),
            if (data.timeline.isEmpty)
              const EmptyState(
                title: '当前时间范围没有数据',
                description: '调整时间范围或先游玩一局游戏。',
                icon: StrokeIcons.showChart,
                compact: true,
              )
            else
              ..._buildTimeline(context, data),
          ],
        ),
      );
    });
  }

  /// 把日维度数据映射为带进度条的卡片列表。
  List<Widget> _buildTimeline(BuildContext context, GameStatsData data) {
    final m = AppTheme.metrics;
    final int maxValue = data.timeline
        .map((DayPlayTime e) => e.durationSec)
        .reduce((int a, int b) => a > b ? a : b);

    return data.timeline.map((DayPlayTime item) {
      final double progress = maxValue > 0 ? item.durationSec / maxValue : 0;
      final String date = item.date.toLocal().toString().split(' ').first;
      return Padding(
        padding: EdgeInsets.only(bottom: m.kSpace8),
        child: AppCard(
          hoverable: false,
          padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      date,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w500,
                        color: s(context).textSecondary,
                      ),
                    ),
                  ),
                  Text(
                    viewModel.formatDuration(item.durationSec),
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      weight: FontWeight.w600,
                      color: s(context).accentText,
                    ),
                  ),
                ],
              ),
              SizedBox(height: m.kSpace8),
              ClipRRect(
                borderRadius: m.radiusPill,
                child: LinearProgressIndicator(
                  value: progress.clamp(0.02, 1.0),
                  minHeight: m.kSpace6,
                  backgroundColor: s(context).surfaceSunken,
                  color: s(context).accent,
                ),
              ),
            ],
          ),
        ),
      );
    }).toList(growable: false);
  }

  /// 当前主题语义色。
  AppSemantic s(BuildContext context) => AppSemantic.of(context);
}

class _DateRangeCard extends StatelessWidget {
  const _DateRangeCard({required this.viewModel});

  final GameLibraryStatsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final String range =
        '${viewModel.startDate.value.toLocal().toString().split(' ').first} ~ '
        '${viewModel.endDate.value.toLocal().toString().split(' ').first}';
    return AppCard(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace14),
      onTap: () => pickStatsRange(context, viewModel),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Container(
            width: m.kSpace32,
            height: m.kSpace32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: s.info.container,
              borderRadius: m.radiusCard,
            ),
            child: DrawIcon(StrokeIcons.dateRange, size: m.iconSize16, color: s.info.color),
          ),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  range,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                    height: 1.3,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text('时间范围', style: AppTextStyles.caption(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 弹出日期范围选择器并刷新统计。
Future<void> pickStatsRange(
  BuildContext context,
  GameLibraryStatsViewModel viewModel,
) async {
  final DateTime now = DateTime.now();
  final DateTimeRange? range = await showDateRangePicker(
    context: context,
    firstDate: DateTime(now.year - 10),
    lastDate: now,
    initialDateRange: DateTimeRange(
      start: viewModel.startDate.value,
      end: viewModel.endDate.value,
    ),
  );
  if (range != null) {
    await viewModel.setRange(range.start, range.end);
  }
}
