import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/music_player/components/music_cover_art.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 底部悬浮播放控制栏（网易音乐风格）
///
/// 布局：顶部可拖动进度条 → 下方左封面+歌名信息 | 中播放控件 | 右功能按钮
class BottomPlayerBar extends StatelessWidget {
  final MusicPlayerViewModel viewModel;
  final VoidCallback? onTapExpand;
  final VoidCallback? onShowPlaylists;

  const BottomPlayerBar({
    super.key,
    required this.viewModel,
    this.onTapExpand,
    this.onShowPlaylists,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final hasItem = viewModel.currentIndex.value >= 0;
      // 有歌时显示悬浮玻璃播放条，无歌时收起占位，显隐都走尺寸+淡入位移动画。
      return AnimatedSize(
        duration: AppMotion.slow,
        curve: AppMotion.decelerate,
        alignment: Alignment.bottomCenter,
        // 显隐动画不裁剪玻璃播放条的投影。
        clipBehavior: Clip.none,
        child: AnimatedSwitcher(
          duration: AppMotion.slow,
          reverseDuration: AppMotion.base,
          switchInCurve: AppMotion.decelerate,
          switchOutCurve: AppMotion.accelerate,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.12),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: !hasItem
              ? const SizedBox(key: ValueKey('bottom-player-bar-empty'))
              : Padding(
                  key: const ValueKey('bottom-player-bar'),
                  padding: EdgeInsets.fromLTRB(
                    m.kSpace16,
                    0,
                    m.kSpace16,
                    m.kSpace12,
                  ),
                  child: GestureDetector(
                    onTap: onTapExpand,
                    child: Container(
                      height: scaleW(72),
                      decoration: AppCard.glassDecoration(
                        context,
                        borderRadius: m.radiusPanel,
                        lifted: true,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          // 顶部进度条
                          _buildProgressBar(context),
                          // 下方内容区
                          Expanded(child: _buildContentRow(context)),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      );
    });
  }

  /// 进度条（细条，可拖动）
  Widget _buildProgressBar(BuildContext context) {
    final s = AppSemantic.of(context);
    final position = viewModel.currentPositionMs.value;
    final duration = viewModel.durationMs.value;
    final progress = duration > 0 ? position / duration : 0.0;

    return SizedBox(
      height: scaleW(3),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            onHorizontalDragUpdate: (details) {
              final ratio = (details.localPosition.dx / constraints.maxWidth).clamp(0.0, 1.0);
              viewModel.seekTo((ratio * duration).toInt());
            },
            child: Stack(
              children: [
                // 背景轨道
                Positioned.fill(child: ColoredBox(color: s.border)),
                // 已播放进度
                FractionallySizedBox(
                  widthFactor: progress.clamp(0.0, 1.0),
                  child: ColoredBox(color: s.accent),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 内容行：左信息 | 中控件 | 右功能
  Widget _buildContentRow(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace16),
      child: Row(
        children: [
          // 左侧：封面 + 歌曲信息
          Expanded(flex: 3, child: _buildSongInfo(context)),
          // 中间：播放控件
          Expanded(flex: 4, child: _buildPlayControls(context)),
          // 右侧：功能按钮
          Expanded(flex: 3, child: _buildRightActions(context)),
        ],
      ),
    );
  }

  /// 左侧歌曲信息
  Widget _buildSongInfo(BuildContext context) {
    final m = AppTheme.metrics;
    final coverPath = viewModel.currentCoverPath.value;
    final title = viewModel.currentTitle.value;
    final artist = viewModel.currentArtist.value;

    return Row(
      children: [
        // 封面
        MusicCoverArt(coverPath: coverPath, size: m.kSpace44),
        SizedBox(width: m.kSpace10),
        // 歌名 + 艺术家
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title.isEmpty ? '未选择歌曲' : title,
                style: AppTextStyles.cardTitle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (artist != null)
                Text(
                  artist,
                  style: AppTextStyles.caption(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 中间播放控件
  Widget _buildPlayControls(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final playing = viewModel.isPlaying.value;
    final mode = viewModel.playMode.value;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 播放模式
        IconButton(
          onPressed: viewModel.cyclePlayMode,
          icon: DrawIcon(mode.icon, size: m.iconSize18),
          tooltip: mode.label,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(
            minWidth: m.kSpace32,
            minHeight: m.kSpace32,
          ),
          color: mode != PlayerPlayMode.sequential ? s.accent : s.textTertiary,
        ),
        SizedBox(width: m.kSpace4),
        // 上一曲
        IconButton(
          onPressed: viewModel.playPrevious,
          icon: DrawIcon(StrokeIcons.skipPrevious),
          iconSize: m.iconSize22,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(
            minWidth: scaleW(36),
            minHeight: scaleW(36),
          ),
        ),
        SizedBox(width: m.kSpace4),
        // 播放/暂停
        IconButton(
          onPressed: viewModel.togglePlayPause,
          icon: DrawIcon(
            playing ? StrokeIcons.pause : StrokeIcons.playArrow,
          ),
          iconSize: scaleW(26),
          // 底色必须走 styleFrom 而不是外面套一个圆形 Container：Container 在
          // InkWell 之下，涟漪会方形溢出圆钮，圆形底也吃不到按压反馈。
          style: IconButton.styleFrom(
            backgroundColor: s.accentSolid,
            foregroundColor: s.accentOn,
            padding: EdgeInsets.zero,
            minimumSize: Size(scaleW(40), scaleW(40)),
            shape: const CircleBorder(),
          ),
        ),
        SizedBox(width: m.kSpace4),
        // 下一曲
        IconButton(
          onPressed: viewModel.playNext,
          icon: DrawIcon(StrokeIcons.skipNext),
          iconSize: m.iconSize22,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(
            minWidth: scaleW(36),
            minHeight: scaleW(36),
          ),
        ),
        SizedBox(width: m.kSpace4),
        // 收藏
        Obx(() {
          final item = viewModel.currentItem;
          final isFav = item?.isFavorite ?? false;
          return IconButton(
            onPressed: item != null ? () => viewModel.toggleFavorite(item.id) : null,
            icon: DrawIcon(
              isFav ? StrokeIcons.favorite : StrokeIcons.favoriteBorder,
              size: m.iconSize18,
            ),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints(
              minWidth: m.kSpace32,
              minHeight: m.kSpace32,
            ),
            // 收藏是"选中"，不是"危险"：用强调色，和全站选中态一个口径。
            color: isFav ? s.accent : s.textTertiary,
          );
        }),
      ],
    );
  }

  /// 右侧功能按钮
  Widget _buildRightActions(BuildContext context) {
    final m = AppTheme.metrics;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        // 播放顺序指示
        Obx(() {
          final mode = viewModel.playMode.value;
          return ToolIconButton(
            icon: mode.icon,
            tooltip: mode.label,
            selected: mode != PlayerPlayMode.sequential,
            onPressed: viewModel.cyclePlayMode,
          );
        }),
        SizedBox(width: m.kSpace4),
        // 歌词
        Obx(() => ToolIconButton(
          icon: StrokeIcons.lyrics,
          tooltip: '歌词',
          selected: viewModel.showLyricsPanel.value,
          onPressed: viewModel.toggleLyricsPanel,
        )),
        SizedBox(width: m.kSpace4),
        // 音量
        _VolumePopup(viewModel: viewModel),
        SizedBox(width: m.kSpace4),
        // 播放列表：桌面端切到左侧业务菜单，移动端打开列表面板
        ToolIconButton(
          key: const ValueKey('bottom-player-playlists'),
          icon: StrokeIcons.queueMusic,
          tooltip: '播放列表',
          onPressed: onShowPlaylists,
        ),
      ],
    );
  }
}

/// 音量弹出调节
class _VolumePopup extends StatelessWidget {
  final MusicPlayerViewModel viewModel;
  const _VolumePopup({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return AppPopupMenuButton<void>(
      icon: Obx(() {
        final v = viewModel.volume.value;
        return DrawIcon(
          v == 0
              ? StrokeIcons.volumeOff
              : v < 50
              ? StrokeIcons.volumeDown
              : StrokeIcons.volumeUp,
          size: m.iconSize20,
          color: s.textTertiary,
        );
      }),
      padding: EdgeInsets.zero,
      constraints: BoxConstraints(
        minWidth: m.kSpace32,
        minHeight: m.kSpace32,
      ),
      position: PopupMenuPosition.over,
      itemBuilder: (ctx) => [
        // 菜单里塞控件：这条必须是 enabled:false，否则点滑块会直接关掉整个菜单。
        AppMenuItem<void>(
          enabled: false,
          height: scaleW(34),
          child: Obx(() => Row(
            children: [
              DrawIcon(
                viewModel.volume.value == 0
                    ? StrokeIcons.volumeOff
                    : StrokeIcons.volumeDown,
                size: m.iconSize18,
                color: s.textTertiary,
              ),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: scaleW(3),
                    thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: m.kSpace6,
                    ),
                  ),
                  child: Slider(
                    value: viewModel.volume.value.toDouble(),
                    min: 0,
                    max: 100,
                    onChanged: (v) => viewModel.setVolume(v.toInt()),
                  ),
                ),
              ),
              SizedBox(width: m.kSpace4),
              SizedBox(
                width: m.kSpace32,
                child: Text(
                  '${viewModel.volume.value}',
                  style: AppTextStyles.caption(context),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          )),
        ),
      ],
    );
  }
}
