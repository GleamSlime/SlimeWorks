import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_utils.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 游戏详情头部：封面、标题、启动与状态胶囊、元数据与简介。
class GameDetailHeader extends StatelessWidget {
  const GameDetailHeader({
    super.key,
    required this.game,
    required this.viewModel,
  });

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppCard(
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace16),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double coverWidth = (constraints.maxWidth * 0.36).clamp(
            scaleW(104),
            scaleW(180),
          );
          final double coverHeight = coverWidth * 250 / 180;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _CoverCard(
                game: game,
                width: coverWidth,
                height: coverHeight,
              ),
              SizedBox(width: m.kSpace14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      game.name,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize18,
                        weight: FontWeight.w700,
                        color: AppSemantic.of(context).textPrimary,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: m.kSpace8),
                    _ActionRow(game: game, viewModel: viewModel),
                    SizedBox(height: m.kSpace12),
                    _MetaGrid(game: game, viewModel: viewModel),
                    if (game.summary.trim().isNotEmpty) ...<Widget>[
                      SizedBox(height: m.kSpace10),
                      _Summary(summary: game.summary),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CoverCard extends StatelessWidget {
  const _CoverCard({
    required this.game,
    required this.width,
    required this.height,
  });

  final GameItem game;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: m.radiusCard,
        color: s.surfaceSunken,
        boxShadow: s.elevation(Elevation.floating),
      ),
      child: ClipRRect(
        borderRadius: m.radiusCard,
        child: _buildCover(context),
      ),
    );
  }

  /// 按本地文件或网络 URL 加载封面。
  Widget _buildCover(BuildContext context) {
    final String coverPath = game.coverPath.trim();
    if (coverPath.isEmpty) return _placeholder(context);
    if (coverPath.startsWith('http://') || coverPath.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: coverPath,
        fit: BoxFit.cover,
        placeholder: (_, _) => _placeholder(context),
        errorWidget: (_, _, _) => _placeholder(context),
      );
    }
    final File file = File(coverPath);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover);
    }
    return _placeholder(context);
  }

  /// 封面缺失时的渐变占位。
  Widget _placeholder(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            s.accentContainer,
            Theme.of(context).colorScheme.secondaryContainer,
          ],
        ),
      ),
      child: Center(
        child: DrawIcon(
          StrokeIcons.sportsEsports,
          size: m.iconSize40,
          color: s.accent,
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.game, required this.viewModel});

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Wrap(
      spacing: m.kSpace6,
      runSpacing: m.kSpace6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Obx(() {
          final bool running = viewModel.processTracker.isRunning(game.id);
          if (running) {
            return FilledButton.icon(
              onPressed: null,
              icon: SizedBox(
                width: m.kSpace16,
                height: m.kSpace16,
                child: CircularProgressIndicator(
                  strokeWidth: m.strokeRegular,
                  color: s.success.color,
                ),
              ),
              label: const Text('游戏运行中...'),
            );
          }

          final List<String> exePaths = viewModel.gameExePaths;
          final Widget launchButton = FilledButton.icon(
            onPressed: () => launchGameWithFeedback(viewModel),
            icon: DrawIcon(StrokeIcons.playArrow, size: m.iconSize18),
            label: const Text('启动游戏'),
          );
          if (exePaths.length <= 1) return launchButton;

          return Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              launchButton,
              SizedBox(width: m.kSpace4),
              AppPopupMenuButton<String>(
                tooltip: '选择其他可执行文件启动',
                onSelected: (String path) =>
                    launchGameWithFeedback(viewModel, overrideExePath: path),
                itemBuilder: (_) => exePaths.map((String path) {
                  final bool isDefault =
                      path.trim() == (viewModel.game.value?.path.trim() ?? '');
                  return AppMenuItem<String>(
                    value: path,
                    child: Row(
                      children: <Widget>[
                        DrawIcon(
                          isDefault ? StrokeIcons.star : StrokeIcons.playArrow,
                          size: m.iconSize16,
                          color: isDefault ? s.warning.color : null,
                        ),
                        SizedBox(width: m.kSpace8),
                        Flexible(
                          child: Text(path.split(Platform.pathSeparator).last),
                        ),
                      ],
                    ),
                  );
                }).toList(growable: false),
                child: Container(
                  padding: EdgeInsets.all(m.kSpace8),
                  decoration: BoxDecoration(
                    color: s.accentContainer,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: s.accentContainerBorder,
                      width: m.strokeHairline,
                    ),
                  ),
                  child: DrawIcon(
                    StrokeIcons.arrowDropDown,
                    color: s.accentText,
                    size: m.iconSize18,
                  ),
                ),
              ),
            ],
          );
        }),
        ...GameStatus.values.map(
          (GameStatus status) => _StatusPill(
            label: status.label,
            icon: gameStatusIcon(status),
            active: game.status == status,
            onTap: () async => viewModel.updateGame(game.copyWith(status: status)),
          ),
        ),
        _StatusPill(
          label: viewModel.isFavorite ? '已收藏' : '收藏',
          icon: viewModel.isFavorite ? StrokeIcons.favorite : StrokeIcons.favoriteBorder,
          active: viewModel.isFavorite,
          activeColor: s.accent,
          onTap: () => viewModel.toggleFavorite(!viewModel.isFavorite),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.activeColor,
  });

  final String label;
  final StrokeIcon icon;
  final bool active;
  final VoidCallback onTap;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final Color resolvedColor = activeColor ?? s.accent;
    final Color background = active ? s.accentContainer : s.surfaceSunken;
    final Color foreground = active ? (activeColor ?? s.accentText) : s.textSecondary;
    final Color borderColor = active ? s.accentContainerBorder : s.hairline;

    return Tooltip(
      message: label,
      child: Hoverable(
        onTap: onTap,
        borderRadius: m.radiusPill,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          padding: EdgeInsets.symmetric(
            horizontal: active ? m.kSpace10 : m.kSpace8,
            vertical: m.kSpace6,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: m.radiusPill,
            border: Border.all(color: borderColor, width: m.strokeHairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              DrawIcon(icon, size: m.iconSize15, color: active ? resolvedColor : foreground),
              if (active) ...<Widget>[
                SizedBox(width: m.kSpace4),
                Text(
                  label,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize11,
                    weight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaGrid extends StatelessWidget {
  const _MetaGrid({required this.game, required this.viewModel});

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final List<_MetaItem> items = <_MetaItem>[
      _MetaItem(
        label: '开发商',
        value: game.company.trim().isNotEmpty && game.company != '未知'
            ? game.company
            : '-',
      ),
      _MetaItem(
        label: '评分',
        value: game.rating > 0 ? '${game.rating.toStringAsFixed(1)} / 10' : '-',
      ),
      _MetaItem(
        label: '发售日期',
        value: game.releaseDate.trim().isNotEmpty ? game.releaseDate : '-',
      ),
      _MetaItem(
        label: '游玩时长',
        value: viewModel.formatDuration(game.totalPlayTimeSec),
      ),
    ];

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int cols = constraints.maxWidth >= 360
            ? 4
            : constraints.maxWidth >= 200
            ? 2
            : 1;
        final double spacing = m.kSpace12;
        final double width = (constraints.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: m.kSpace8,
          children: items
              .map(
                (_MetaItem item) => SizedBox(
                  width: width,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        item.label,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize11,
                          weight: FontWeight.w600,
                          color: AppSemantic.of(context).textTertiary,
                          height: 1.4,
                        ),
                      ),
                      SizedBox(height: m.kSpace2),
                      Text(
                        item.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize13,
                          color: AppSemantic.of(context).textSecondary,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(growable: false),
        );
      },
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.summary});

  final String summary;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '简介',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize11,
            weight: FontWeight.w600,
            color: s.textTertiary,
            height: 1.4,
          ),
        ),
        SizedBox(height: m.kSpace4),
        Text(
          summary,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textSecondary,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

class _MetaItem {
  const _MetaItem({required this.label, required this.value});

  final String label;
  final String value;
}
