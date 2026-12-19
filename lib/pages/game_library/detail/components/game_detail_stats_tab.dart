import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_moegirl_panel.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 详情页「统计」页签：概览卡、游玩记录与窄屏回落的百科面板。
class GameDetailStatsTab extends StatelessWidget {
  const GameDetailStatsTab({
    super.key,
    required this.game,
    required this.viewModel,
    this.showMoegirlInline = false,
  });

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;
  final bool showMoegirlInline;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListView(
      padding: EdgeInsets.fromLTRB(m.kSpace4, m.kSpace8, m.kSpace4, m.kSpace16),
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final int cols = constraints.maxWidth >= 420 ? 3 : 1;
            final double spacing = m.kSpace8;
            final double width = (constraints.maxWidth - spacing * (cols - 1)) / cols;
            final List<_StatTileData> stats = <_StatTileData>[
              _StatTileData(
                label: '累计游玩',
                value: viewModel.formatDuration(game.totalPlayTimeSec),
                icon: StrokeIcons.timer,
              ),
              _StatTileData(
                label: '游玩次数',
                value: '${viewModel.sessions.length} 次',
                icon: StrokeIcons.eventRepeat,
              ),
              _StatTileData(
                label: '当前状态',
                value: game.status.label,
                icon: StrokeIcons.checkCircle,
              ),
            ];
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: stats
                  .map(
                    (_StatTileData stat) => SizedBox(
                      width: width,
                      child: _StatTile(data: stat),
                    ),
                  )
                  .toList(growable: false),
            );
          },
        ),
        SizedBox(height: m.kSpace16),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '游玩记录',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize14,
                  weight: FontWeight.w600,
                  color: AppSemantic.of(context).textPrimary,
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final DateTime end = DateTime.now();
                final DateTime start = end.subtract(const Duration(hours: 1));
                await viewModel.addManualSession(start: start, end: end);
              },
              icon: DrawIcon(StrokeIcons.add, size: m.iconSize16),
              label: const Text('追加记录'),
            ),
          ],
        ),
        SizedBox(height: m.kSpace8),
        if (viewModel.sessions.isEmpty)
          const EmptyState(
            title: '还没有游玩记录',
            description: '启动游戏或点击「追加记录」生成记录。',
            icon: StrokeIcons.history,
            compact: true,
          )
        else
          ...viewModel.sessions.map(
            (PlaySession session) => Padding(
              padding: EdgeInsets.only(bottom: m.kSpace8),
              child: AppCard(
                hoverable: false,
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace12,
                  vertical: m.kSpace10,
                ),
                child: Row(
                  children: <Widget>[
                    DrawIcon(
                      StrokeIcons.history,
                      size: m.iconSize18,
                      color: AppSemantic.of(context).textTertiary,
                    ),
                    SizedBox(width: m.kSpace10),
                    Expanded(
                      child: Text(
                        '${session.startTime} → ${session.endTime}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: AppSemantic.of(context).textSecondary,
                          height: 1.5,
                        ),
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    Text(
                      viewModel.formatDuration(session.durationSec),
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w600,
                        color: AppSemantic.of(context).accentText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (showMoegirlInline) ...<Widget>[
          SizedBox(height: m.kSpace16),
          GameDetailMoegirlPanel(viewModel: viewModel),
        ],
      ],
    );
  }
}

class _StatTileData {
  const _StatTileData({required this.label, required this.value, required this.icon});

  final String label;
  final String value;
  final StrokeIcon icon;
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.data});

  final _StatTileData data;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppCard(
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Row(
        children: <Widget>[
          Container(
            width: m.kSpace32,
            height: m.kSpace32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radiusCard,
            ),
            child: DrawIcon(data.icon, size: m.iconSize16, color: s.accentText),
          ),
          SizedBox(width: m.kSpace10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize11,
                    color: s.textTertiary,
                    height: 1.4,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  data.value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
