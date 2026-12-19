import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_works/pages/game_library/library/game_library_dialogs.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';

/// 游戏库网格卡片：封面 + 信息区 + 右键菜单。
class GameLibraryCard extends StatefulWidget {
  const GameLibraryCard({
    super.key,
    required this.game,
    required this.isFavorite,
    required this.isRunning,
    required this.isSelected,
    required this.formatDuration,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleFavorite,
    required this.onLaunch,
    required this.onDelete,
    required this.onSelect,
    required this.onRefreshMeta,
  });

  final GameItem game;
  final bool isFavorite;
  final bool isRunning;
  final bool isSelected;
  final String Function(int) formatDuration;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onToggleFavorite;
  final VoidCallback onLaunch;
  final VoidCallback onDelete;
  final VoidCallback onSelect;
  final VoidCallback onRefreshMeta;

  @override
  State<GameLibraryCard> createState() => _GameLibraryCardState();
}

class _GameLibraryCardState extends State<GameLibraryCard> {
  /// 右键菜单：选择 / 启动 / 收藏 / 刷新元数据 / 打开目录 / 删除。
  void _showContextMenu(BuildContext context, Offset globalPosition) {
    final RenderBox? overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final Offset localPos = overlay.globalToLocal(globalPosition);
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        localPos.dx,
        localPos.dy,
        overlay.size.width - localPos.dx,
        overlay.size.height - localPos.dy,
      ),
      items: <PopupMenuEntry<String>>[
        GlassMenuItem<String>(
          value: 'select',
          label: widget.isSelected ? '取消选择' : '选择',
          icon: widget.isSelected ? StrokeIcons.checkBox : StrokeIcons.checkBoxOutlineBlank,
        ),
        const PopupMenuDivider(),
        GlassMenuItem<String>(
          value: 'launch',
          label: '启动游戏',
          icon: StrokeIcons.playCircleOutline,
        ),
        const PopupMenuDivider(),
        GlassMenuItem<String>(
          value: 'favorite',
          label: widget.isFavorite ? '取消收藏' : '添加收藏',
          icon: widget.isFavorite ? StrokeIcons.favorite : StrokeIcons.favoriteBorder,
        ),
        GlassMenuItem<String>(
          value: 'refresh_meta',
          label: '刷新元数据',
          icon: StrokeIcons.cloudDownload,
        ),
        GlassMenuItem<String>(
          value: 'open_folder',
          label: '打开所在文件夹',
          icon: StrokeIcons.folderOpen,
        ),
        const PopupMenuDivider(),
        GlassMenuItem<String>(
          value: 'delete',
          label: '删除',
          icon: StrokeIcons.deleteOutline,
          destructive: true,
        ),
      ],
    ).then((String? value) {
      switch (value) {
        case 'select':
          widget.onSelect();
          break;
        case 'launch':
          widget.onLaunch();
          break;
        case 'favorite':
          widget.onToggleFavorite();
          break;
        case 'refresh_meta':
          widget.onRefreshMeta();
          break;
        case 'open_folder':
          _openContainingFolder();
          break;
        case 'delete':
          widget.onDelete();
          break;
      }
    });
  }

  /// 打开游戏目录或默认 exe 所在目录。
  void _openContainingFolder() {
    final String openPath = widget.game.gameDir.trim().isNotEmpty
        ? widget.game.gameDir.trim()
        : (widget.game.path.trim().isNotEmpty ? File(widget.game.path).parent.path : '');
    openPathInFileManager(openPath);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final bool isSelected = widget.isSelected;

    return GestureDetector(
      onSecondaryTapUp: (TapUpDetails details) => _showContextMenu(context, details.globalPosition),
      onLongPress: widget.onLongPress,
      child: AppCard(
        onTap: widget.onTap,
        selected: isSelected,
        borderRadius: m.radiusCard,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 封面图（占卡片上方约 65%）
            Expanded(
              flex: 65,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _buildCover(context),
                  if (isSelected)
                    Positioned(
                      top: m.kSpace4,
                      left: m.kSpace4,
                      child: Container(
                        decoration: BoxDecoration(
                          color: s.accentSolid,
                          shape: BoxShape.circle,
                        ),
                        child: DrawIcon(
                          StrokeIcons.check,
                          color: s.accentOn,
                          size: m.iconSize16,
                        ),
                      ),
                    ),
                  Positioned(
                    top: m.kSpace4,
                    right: m.kSpace4,
                    child: AppPopupMenuButton<String>(
                      tooltip: '更多操作',
                      icon: Container(
                        decoration: BoxDecoration(
                          color: s.mediaStage.withValues(alpha: .38),
                          shape: BoxShape.circle,
                        ),
                        child: DrawIcon(
                          StrokeIcons.moreVert,
                          color: s.onMedia,
                          size: m.iconSize18,
                        ),
                      ),
                      onSelected: (String value) {
                        switch (value) {
                          case 'favorite':
                            widget.onToggleFavorite();
                            break;
                          case 'launch':
                            widget.onLaunch();
                            break;
                          case 'delete':
                            widget.onDelete();
                            break;
                          case 'open_folder':
                            _openContainingFolder();
                            break;
                        }
                      },
                      itemBuilder: (_) => <PopupMenuEntry<String>>[
                        GlassMenuItem<String>(
                          value: 'favorite',
                          label: widget.isFavorite ? '取消收藏' : '添加收藏',
                          icon: widget.isFavorite ? StrokeIcons.favorite : StrokeIcons.favoriteBorder,
                        ),
                        GlassMenuItem<String>(
                          value: 'launch',
                          label: '启动游戏',
                          icon: StrokeIcons.playCircleOutline,
                        ),
                        GlassMenuItem<String>(
                          value: 'open_folder',
                          label: '打开所在文件夹',
                          icon: StrokeIcons.folderOpen,
                        ),
                        GlassMenuItem<String>(
                          value: 'delete',
                          label: '删除',
                          icon: StrokeIcons.deleteOutline,
                          destructive: true,
                        ),
                      ],
                    ),
                  ),
                  // 状态徽章（左下角）
                  Positioned(
                    left: m.kSpace6,
                    bottom: m.kSpace6,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace6,
                        vertical: m.kSpace2,
                      ),
                      decoration: BoxDecoration(
                        color: s.mediaScrimMedium,
                        borderRadius: m.radiusPill,
                      ),
                      child: Text(
                        widget.game.status.label,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize10,
                          color: s.onMedia,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ),
                  if (widget.isRunning)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: s.mediaStage.withAlpha(100)),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            SizedBox(
                              width: m.kSpace24,
                              height: m.kSpace24,
                              child: CircularProgressIndicator(
                                strokeWidth: m.strokeRegular,
                                color: s.onMedia,
                              ),
                            ),
                            SizedBox(height: m.kSpace6),
                            Text(
                              '游戏运行中',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize11,
                                weight: FontWeight.w600,
                                color: s.onMedia,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // 信息区（占约 35%）
            Expanded(
              flex: 35,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace8,
                  vertical: m.kSpace6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      widget.game.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        weight: FontWeight.w600,
                        color: s.textPrimary,
                      ),
                    ),
                    SizedBox(height: m.kSpace2),
                    if (widget.game.company.isNotEmpty && widget.game.company != '未知')
                      Text(
                        widget.game.company,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textTertiary,
                          height: 1.6,
                        ),
                      ),
                    const Spacer(),
                    Row(
                      children: <Widget>[
                        if (widget.game.rating > 0) ...<Widget>[
                          DrawIcon(
                            StrokeIcons.star,
                            size: m.iconSize12,
                            color: s.warning.color,
                          ),
                          SizedBox(width: m.kSpace2),
                          Text(
                            widget.game.rating.toStringAsFixed(1),
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize11,
                              weight: FontWeight.w600,
                              color: s.textTertiary,
                              height: 1.5,
                              letterSpacing: 0.6,
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                        ],
                        Expanded(
                          child: Text(
                            widget.formatDuration(widget.game.totalPlayTimeSec),
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize11,
                              weight: FontWeight.w600,
                              color: s.textSecondary,
                              height: 1.5,
                              letterSpacing: 0.6,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (widget.isFavorite)
                          DrawIcon(
                            StrokeIcons.favorite,
                            size: m.iconSize12,
                            color: s.accent,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 按本地文件或网络 URL 加载封面。
  Widget _buildCover(BuildContext context) {
    final String value = widget.game.coverPath.trim();
    if (value.isEmpty) {
      return _placeholder(context);
    }
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: value,
        fit: BoxFit.cover,
        placeholder: (_, _) => _placeholder(context),
        errorWidget: (_, _, _) => _placeholder(context),
      );
    }
    final File file = File(value);
    if (file.existsSync()) {
      return Image.file(file, fit: BoxFit.cover, alignment: Alignment.center);
    }
    return _placeholder(context);
  }

  /// 无封面时的占位图。
  Widget _placeholder(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DrawIcon(StrokeIcons.sportsEsports, size: m.iconSize32, color: s.accent),
            SizedBox(height: m.kSpace4),
            Text(
              widget.game.name.isNotEmpty ? widget.game.name[0].toUpperCase() : '?',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize20,
                weight: FontWeight.w700,
                color: s.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
