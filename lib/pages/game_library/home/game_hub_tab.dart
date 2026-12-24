import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_home_viewmodel.dart';

/// 统一游戏页的「概览」页签：最近游玩、统计卡与快速入口。
class GameHubTab extends StatelessWidget {
  const GameHubTab({
    super.key,
    required this.viewModel,
    required this.onBrowseLibrary,
    required this.onOpenCategories,
    required this.onOpenStats,
    required this.onOpenSettings,
  });

  final GameLibraryHomeViewModel viewModel;
  final VoidCallback onBrowseLibrary;
  final VoidCallback onOpenCategories;
  final VoidCallback onOpenStats;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final GameLibraryHomeData? data = viewModel.homeData.value;
      if (data == null) {
        return const AppLoading(message: '正在加载游戏概览...');
      }
      final GameItem? lastGame = data.lastPlayedGame;

      return Builder(
        builder: (BuildContext bodyContext) => ListView(
          padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
          children: <Widget>[
            const SectionBadgeTitle('游戏概览', icon: StrokeIcons.sportsEsports),
            SizedBox(height: m.kSpace12),
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final List<Widget> cards = <Widget>[
                  StatCard(
                    label: '今日游玩',
                    value: viewModel.formatDuration(data.todayPlayTimeSec),
                    icon: StrokeIcons.schedule,
                  ),
                  StatCard(
                    label: '本周游玩',
                    value: viewModel.formatDuration(data.weekPlayTimeSec),
                    icon: StrokeIcons.dateRange,
                  ),
                  StatCard(
                    label: '游戏数',
                    value: '${data.totalGames}',
                    icon: StrokeIcons.libraryBooks,
                  ),
                  StatCard(
                    label: '总时长',
                    value: viewModel.formatDuration(data.totalPlayTimeSec),
                    icon: StrokeIcons.timer,
                  ),
                ];
                if (constraints.maxWidth >= 760) {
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
            const SectionBadgeTitle('最近游玩', icon: StrokeIcons.history),
            SizedBox(height: m.kSpace12),
            if (lastGame == null)
              AppCard(
                hoverable: false,
                padding: EdgeInsets.zero,
                child: EmptyState(
                  title: '还没有游玩记录',
                  description: '先去添加游戏，开始记录游玩时间吧。',
                  icon: StrokeIcons.sportsEsports,
                  compact: true,
                  action: AnimatedButton(
                    onTap: onBrowseLibrary,
                    icon: StrokeIcons.libraryBooks,
                    label: '浏览游戏库',
                  ),
                ),
              )
            else
              _RecentGameCard(game: lastGame, viewModel: viewModel),
            SizedBox(height: m.kSpace20),
            const SectionBadgeTitle('快速入口', icon: StrokeIcons.dashboard),
            SizedBox(height: m.kSpace12),
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: <Widget>[
                _QuickEntry(
                  label: '游戏库',
                  icon: StrokeIcons.libraryBooks,
                  onTap: onBrowseLibrary,
                ),
                _QuickEntry(
                  label: '分类管理',
                  icon: StrokeIcons.folderCopy,
                  onTap: onOpenCategories,
                ),
                _QuickEntry(
                  label: '游玩统计',
                  icon: StrokeIcons.queryStats,
                  onTap: onOpenStats,
                ),
                _QuickEntry(
                  label: '游戏设置',
                  icon: StrokeIcons.tune,
                  onTap: onOpenSettings,
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

class _RecentGameCard extends StatelessWidget {
  const _RecentGameCard({required this.game, required this.viewModel});

  final GameItem game;
  final GameLibraryHomeViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppCard(
      onTap: () => GameDetailRoute(gameId: game.id).push<void>(context),
      padding: EdgeInsets.all(m.kSpace16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: scaleW(112),
            height: scaleW(156),
            child: ClipRRect(
              borderRadius: m.radiusCard,
              child: _buildCover(context, game.coverPath),
            ),
          ),
          SizedBox(width: m.kSpace16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  game.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.sectionTitle(context),
                ),
                SizedBox(height: m.kSpace6),
                if (game.lastPlayedAt != null)
                  Text(
                    '上次游玩: ${_formatDateTime(game.lastPlayedAt!)}',
                    style: AppTextStyles.caption(context),
                  ),
                SizedBox(height: m.kSpace2),
                Text(
                  '总时长: ${viewModel.formatDuration(game.totalPlayTimeSec)}',
                  style: AppTextStyles.caption(context),
                ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: <Widget>[
                    AnimatedButton(
                      onTap: () => viewModel.launchGame(game),
                      icon: StrokeIcons.playArrow,
                      iconSize: m.iconSize16,
                      label: '继续游玩',
                    ),
                    if (game.status != GameStatus.notStarted)
                      StatusChip(
                        label: game.status.label,
                        tone: Tone.accent,
                        dense: true,
                      ),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                Text(
                  '点击卡片查看详情与游玩记录',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize11,
                    color: s.textTertiary,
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

  /// 按本地文件或网络 URL 加载最近游玩封面。
  Widget _buildCover(BuildContext context, String coverPath) {
    final String value = coverPath.trim();
    final AppSemantic s = AppSemantic.of(context);
    final Widget placeholder = DecoratedBox(
      decoration: BoxDecoration(color: s.surfaceSunken),
      child: Center(
        child: DrawIcon(
          StrokeIcons.imageNotSupported,
          color: s.textDisabled,
          size: AppTheme.metrics.iconSize32,
        ),
      ),
    );
    if (value.isEmpty) return placeholder;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: value,
        fit: BoxFit.cover,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => placeholder,
      );
    }
    final File file = File(value);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover);
    }
    return placeholder;
  }

  /// 格式化最近游玩时间。
  String _formatDateTime(DateTime dt) {
    return '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }
}

class _QuickEntry extends StatelessWidget {
  const _QuickEntry({required this.label, required this.icon, required this.onTap});

  final String label;
  final StrokeIcon icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: m.kSpace32,
            height: m.kSpace32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radiusCard,
            ),
            child: DrawIcon(icon, size: m.iconSize16, color: s.accentText),
          ),
          SizedBox(width: m.kSpace8),
          Text(label, style: AppTextStyles.rowTitle(context)),
        ],
      ),
    );
  }
}
