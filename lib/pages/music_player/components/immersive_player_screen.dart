import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_works/pages/music_player/components/eq_panel.dart';
import 'package:slime_works/pages/music_player/components/player_controls.dart';
import 'package:slime_works/pages/music_player/components/player_tool_sheets.dart';
import 'package:slime_works/pages/music_player/components/waveform_seek_bar.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';

part 'immersive_player_lyrics.dart';

/// 沉浸式页面画在封面模糊层上，底色恒为深色，所以这一页的文字/轨道色不走主题语义色：
/// 语义色（textSecondary 等）是按"压在浅色表面上"设计的，放到深色 art 上会直接看不见。
/// 这里把原先散落的二十多处 `Colors.white.withValues(alpha: x)` 收成一套档位，
/// 保证同一层信息在页面各处是同一个白度。
///
/// 档位全部从媒体 chrome 令牌取（DESIGN §2.7）：逐字节对上命名档的就用命名档
/// （primary→`onMedia`、muted→`onMediaSecondary`），对不上的（40%/90%/30% 白）
/// 按原像素写算式，不往邻近档靠——收编是治理，改了渲染像素就算失败。
/// 之所以是"由 [AppSemantic] 构造出来的实例"而不是 static const 一族：
/// 取色入口必须留在 `s.` 上，业务侧不需要知道这族不跟主题走。
final class _OnArt {
  const _OnArt(this._s);

  final AppSemantic _s;

  /// 主字/主图标（恒白）
  Color get primary => _s.onMedia;

  /// 70%，说明文字与未选中态
  Color get muted => _s.onMediaSecondary;

  /// 40%，歌词的未播放行
  Color get faint => _s.onMedia.withValues(alpha: .4);

  /// 90%，滑块与波形的已走段
  Color get track => _s.onMedia.withValues(alpha: .9);

  /// 30%，滑块与波形的未走段
  Color get trackDim => _s.onMedia.withValues(alpha: .3);
}

/// 当前主题解析出来的 art 档位表
_OnArt _onArt(BuildContext context) => _OnArt(AppSemantic.of(context));

/// 压在 art 上的滑块：进度条和音量条用同一份轨道口径
///
/// 截图里的进度/音量条没有独立圆形滑块，已播放段与未播放段直接拼接成一条
/// 圆角轨道；这里把 thumb 收到 0，只保留 overlay 作为拖拽热区。
SliderThemeData _onArtSliderTheme(AppSemantic s) {
  final art = _OnArt(s);
  return SliderThemeData(
    trackHeight: scaleW(6),
    trackShape: const RoundedRectSliderTrackShape(),
    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0),
    overlayShape: RoundSliderOverlayShape(overlayRadius: scaleW(14)),
    activeTrackColor: art.muted,
    inactiveTrackColor: art.trackDim,
    thumbColor: art.muted,
    overlayColor: art.primary.withValues(alpha: 0.12),
  );
}

/// art 上的小号说明文字：进度时间、按钮标签、歌词行标签共用一档
TextStyle _artCaption(BuildContext context) =>
    AppTextStyles.caption(context).copyWith(color: _onArt(context).muted);

/// 把 `formatDuration` 的 `01:03` 去掉分钟前导零，贴合截图里的 `1:03` 口径。
String _displayClock(String value) =>
    value.startsWith('0') ? value.substring(1) : value;

/// 沉浸式播放器页面（全屏唱片机）
///
/// 点击底部播放栏展开，无侧边栏，专注播放体验。
/// 视觉按「封面 + 歌曲信息 + 进度 + 播放控制 + 音量 + 次要入口」纵向排布，
/// 桌面端限制内容最大宽度居中，窄窗/矮窗回退为可滚动，避免溢出。
class ImmersivePlayerScreen extends StatelessWidget {
  final MusicPlayerViewModel viewModel;

  const ImmersivePlayerScreen({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    final art = _onArt(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Obx(() {
        final coverPath = viewModel.currentCoverPath.value;
        final title = viewModel.currentTitle.value;
        final artist = viewModel.currentArtist.value;

        return Stack(
          fit: StackFit.expand,
          children: [
            // 封面高斯模糊背景 + 上下压暗渐变
            Positioned.fill(child: _BlurredBackground(coverPath: coverPath)),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pageWidth = math.min(constraints.maxWidth, scaleW(520));
                  // 封面按截图约占内容宽度 64%，同时受可用高度约束，矮窗不把按钮顶出去
                  final coverSize = math.min(
                    math.min(pageWidth * 0.64, constraints.maxHeight * 0.32),
                    scaleW(340),
                  );

                  return SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Center(
                        child: SizedBox(
                          width: pageWidth,
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: scaleW(28)),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildGrabber(context),
                                SizedBox(height: scaleH(64)),
                                _buildArtworkArea(context, coverPath, coverSize),
                                SizedBox(height: scaleH(56)),
                                _buildTrackInfo(context, title, artist),
                                SizedBox(height: scaleH(20)),
                                _buildProgressBar(context),
                                SizedBox(height: scaleH(24)),
                                // 播放控制（紧凑模式：仅上一首/播放/下一首，白色图标）
                                PlayerControls(
                                  viewModel: viewModel,
                                  compact: true,
                                  color: art.primary,
                                ),
                                SizedBox(height: scaleH(28)),
                                _buildVolumeRow(context),
                                SizedBox(height: scaleH(16)),
                                _buildBottomActions(context),
                                SizedBox(height: scaleH(20)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      }),
    );
  }

  /// 顶部抓条：截图里没有返回按钮，点抓条/下滑区域收起全屏
  Widget _buildGrabber(BuildContext context) {
    final art = _onArt(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(top: scaleW(4)),
      child: Semantics(
        button: true,
        label: '收起播放器',
        child: Tooltip(
          message: '收起',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: viewModel.exitImmersiveMode,
            child: SizedBox(
              width: scaleW(88),
              height: scaleW(24),
              child: Center(
                child: Container(
                  key: const ValueKey('immersive-grabber'),
                  width: scaleW(52),
                  height: scaleW(4),
                  decoration: BoxDecoration(
                    color: art.primary.withValues(alpha: 0.35),
                    borderRadius: m.radiusPill,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 中间主区域：封面或歌词面板
  Widget _buildArtworkArea(
    BuildContext context,
    String? coverPath,
    double size,
  ) {
    return Obx(() {
      final showLyrics = viewModel.showLyricsPanel.value;
      if (showLyrics && viewModel.currentLyrics.isNotEmpty) {
        return SizedBox(
          height: size,
          child: GlassSurface(
            asPanel: true,
            padding: EdgeInsets.symmetric(vertical: scaleW(8)),
            child: _LyricsPanel(viewModel: viewModel),
          ),
        );
      }
      return _AlbumArt(coverPath: coverPath, size: size);
    });
  }

  /// 歌曲标题、作者与「更多」入口
  Widget _buildTrackInfo(BuildContext context, String title, String? artist) {
    final m = AppTheme.metrics;
    final art = _onArt(context);
    final hasArtist = artist != null && artist.trim().isNotEmpty;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title.isEmpty ? '未选择歌曲' : title,
                key: const ValueKey('immersive-title'),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize22,
                  weight: FontWeight.w600,
                  color: art.primary,
                  height: 1.25,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (hasArtist) ...[
                SizedBox(height: m.kSpace4),
                Text(
                  artist,
                  key: const ValueKey('immersive-artist'),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize15,
                    color: art.muted,
                    height: 1.35,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        SizedBox(width: m.kSpace8),
        IconButton(
          key: const ValueKey('immersive-more'),
          onPressed: () => _showMoreOptions(context),
          icon: DrawIcon(StrokeIcons.moreHoriz, size: m.iconSize24, color: art.primary),
          tooltip: '更多',
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(minWidth: scaleW(40), minHeight: scaleW(40)),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  /// 进度条（普通模式或波形模式）+ 已播放 / 剩余时间
  Widget _buildProgressBar(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final art = _OnArt(s);
    return Obx(() {
      final position = viewModel.currentPositionMs.value;
      final duration = viewModel.durationMs.value;
      final showWaveform = viewModel.showWaveformMode.value;
      final waveform = viewModel.currentWaveform;
      final isLoading = viewModel.isWaveformLoading.value;
      final canSeek = duration > 0;
      final remaining = math.max(0, duration - position);

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showWaveform && (waveform.isNotEmpty || isLoading))
            WaveformSeekBar(
              waveform: waveform,
              positionMs: position,
              durationMs: duration,
              onSeek: viewModel.seekTo,
              activeColor: art.track,
              inactiveColor: art.trackDim,
              isLoading: isLoading,
            )
          else
            SliderTheme(
              data: _onArtSliderTheme(s),
              child: Slider(
                key: const ValueKey('immersive-progress'),
                value: canSeek ? position.clamp(0, duration).toDouble() : 0,
                min: 0,
                max: canSeek ? duration.toDouble() : 1,
                onChanged: canSeek ? (v) => viewModel.seekTo(v.toInt()) : null,
              ),
            ),
          SizedBox(height: m.kSpace4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _displayClock(viewModel.formatDuration(position)),
                key: const ValueKey('immersive-elapsed'),
                style: _artCaption(context),
              ),
              Text(
                '-${_displayClock(viewModel.formatDuration(remaining))}',
                key: const ValueKey('immersive-remaining'),
                style: _artCaption(context),
              ),
            ],
          ),
        ],
      );
    });
  }

  /// 音量行：低音量图标（可静音） + 滑块 + 高音量图标
  Widget _buildVolumeRow(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final art = _OnArt(s);
    return Obx(() {
      final volume = viewModel.volume.value;
      return Row(
        children: [
          IconButton(
            key: const ValueKey('immersive-mute'),
            onPressed: () => viewModel.setVolume(volume > 0 ? 0 : 100),
            icon: DrawIcon(
              volume == 0 ? StrokeIcons.volumeOff : StrokeIcons.volumeDown,
              size: m.iconSize20,
              color: art.muted,
            ),
            tooltip: volume == 0 ? '取消静音' : '静音',
            padding: EdgeInsets.zero,
            constraints: BoxConstraints(minWidth: scaleW(36), minHeight: scaleW(36)),
          ),
          Expanded(
            child: SliderTheme(
              data: _onArtSliderTheme(s),
              child: Slider(
                key: const ValueKey('immersive-volume'),
                value: volume.toDouble().clamp(0, 100).toDouble(),
                min: 0,
                max: 100,
                onChanged: (v) => viewModel.setVolume(v.toInt()),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(left: m.kSpace6, right: m.kSpace4),
            child: DrawIcon(
              StrokeIcons.volumeUp,
              size: m.iconSize24,
              color: art.muted,
            ),
          ),
        ],
      );
    });
  }

  /// 底部次要入口：歌词 / 均衡器 / 播放队列
  Widget _buildBottomActions(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Obx(
          () => _ActionButton(
            key: const ValueKey('immersive-lyrics'),
            icon: StrokeIcons.lyrics,
            tooltip: '歌词',
            active: viewModel.showLyricsPanel.value,
            onTap: viewModel.toggleLyricsPanel,
          ),
        ),
        _ActionButton(
          key: const ValueKey('immersive-equalizer'),
          icon: StrokeIcons.equalizer,
          tooltip: '均衡器',
          onTap: () => _showEqPanel(context),
        ),
        _ActionButton(
          key: const ValueKey('immersive-queue'),
          icon: StrokeIcons.queueMusic,
          tooltip: '播放队列',
          onTap: () => _showQueueSheet(context),
        ),
      ],
    );
  }

  void _showMoreOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final mode = viewModel.playMode.value;
        final item = viewModel.currentItem;
        final isFav = item?.isFavorite ?? false;
        final waveformOn = viewModel.showWaveformMode.value;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: DrawIcon(mode.icon),
                title: const Text('播放模式'),
                trailing: Text(mode.label, style: AppTextStyles.caption(ctx)),
                onTap: () {
                  Navigator.pop(ctx);
                  viewModel.cyclePlayMode();
                },
              ),
              ListTile(
                leading: DrawIcon(isFav ? StrokeIcons.favorite : StrokeIcons.favoriteBorder),
                title: Text(isFav ? '取消收藏' : '收藏'),
                onTap: () {
                  Navigator.pop(ctx);
                  if (item != null) viewModel.toggleFavorite(item.id);
                },
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.graphicEq),
                title: const Text('波形进度'),
                trailing: Text(
                  waveformOn ? '已开启' : '关闭',
                  style: AppTextStyles.caption(ctx),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  viewModel.toggleWaveformMode();
                },
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.equalizer),
                title: const Text('均衡器'),
                onTap: () {
                  Navigator.pop(ctx);
                  _showEqPanel(context);
                },
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('immersive_menu_speed'),
                  leading: DrawIcon(StrokeIcons.speed),
                  title: const Text('播放速度'),
                  trailing: Text(
                    formatPlaybackRate(viewModel.playbackRate.value),
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showPlaybackSpeedSheet(context, viewModel);
                  },
                ),
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('immersive_menu_sleep'),
                  leading: DrawIcon(StrokeIcons.timer),
                  title: const Text('睡眠定时器'),
                  trailing: Text(
                    viewModel.sleepTimerRemainingSeconds.value > 0
                        ? formatSleepTimerRemaining(
                            viewModel.sleepTimerRemainingSeconds.value,
                          )
                        : '关闭',
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showSleepTimerSheet(context, viewModel);
                  },
                ),
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('immersive_menu_ab_repeat'),
                  leading: DrawIcon(StrokeIcons.eventRepeat),
                  title: const Text('A-B 复读'),
                  trailing: Text(
                    viewModel.abRepeatActive ? '已设置' : '未设置',
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showABRepeatSheet(context, viewModel);
                  },
                ),
              ),
              const Divider(),
              ListTile(
                leading: DrawIcon(StrokeIcons.share),
                title: const Text('分享'),
                onTap: () => Navigator.pop(ctx),
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.playlistAdd),
                title: const Text('添加到播放列表'),
                onTap: () => Navigator.pop(ctx),
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.infoOutline),
                title: const Text('歌曲信息'),
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 播放队列抽屉：直接复用 currentItems 与 playItem，不复制播放逻辑
  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.55,
        minChildSize: 0.3,
        maxChildSize: 0.85,
        expand: false,
        builder: (_, scrollController) => Obx(() {
          final items = viewModel.currentItems;
          final currentIndex = viewModel.currentIndex.value;
          final s = AppSemantic.of(ctx);
          final m = AppTheme.metrics;
          return Column(
            children: [
              Padding(
                padding: EdgeInsets.all(m.kSpace16),
                child: Row(
                  children: [
                    DrawIcon(StrokeIcons.queueMusic, size: m.iconSize18, color: s.accent),
                    SizedBox(width: m.kSpace8),
                    Text('播放队列', style: AppTextStyles.sectionTitle(ctx)),
                    const Spacer(),
                    Text('${items.length} 首', style: AppTextStyles.caption(ctx)),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: items.isEmpty
                    ? Center(child: Text('暂无歌曲', style: AppTextStyles.caption(ctx)))
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: items.length,
                        itemBuilder: (_, index) {
                          final item = items[index];
                          final selected = index == currentIndex;
                          return ListTile(
                            dense: true,
                            selected: selected,
                            leading: DrawIcon(
                              StrokeIcons.musicNote,
                              size: m.iconSize18,
                              color: selected ? s.accent : s.textTertiary,
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.rowTitle(ctx).copyWith(
                                color: selected ? s.accentText : null,
                              ),
                            ),
                            subtitle: item.artist != null && item.artist!.isNotEmpty
                                ? Text(
                                    item.artist!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.caption(ctx),
                                  )
                                : null,
                            onTap: () {
                              Navigator.pop(ctx);
                              viewModel.playItem(index);
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        }),
      ),
    );
  }

  void _showEqPanel(BuildContext context) {
    // 复用主页面那份 EqPanel：这里原先自己写过一套 _EqSliders，
    // 拖滑块只改本地状态、不 applyEqBands，沉浸式里调 EQ 等于没调。
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => const EqPanel(),
    );
  }
}

/// 专辑封面（方形圆角）
class _AlbumArt extends StatelessWidget {
  final String? coverPath;
  final double size;

  const _AlbumArt({this.coverPath, required this.size});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final hasCover = coverPath != null && File(coverPath!).existsSync();

    return Container(
      key: const ValueKey('immersive-cover'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: m.radiusCard,
        color: s.surfaceSunken,
        boxShadow: s.elevation(Elevation.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasCover
          ? Image.file(
              File(coverPath!),
              fit: BoxFit.cover,
              width: size,
              height: size,
              errorBuilder: (_, _, _) => _buildPlaceholder(context, size),
            )
          : _buildPlaceholder(context, size),
    );
  }

  Widget _buildPlaceholder(BuildContext context, double size) {
    final s = AppSemantic.of(context);
    return Container(
      color: s.surfaceSunken,
      child: Center(
        child: DrawIcon(
          StrokeIcons.musicNote,
          size: size * 0.3,
          color: s.onMedia.withValues(alpha: 0.4),
          trigger: StrokeTrigger.none,
        ),
      ),
    );
  }
}

/// 半透明黑色高斯模糊背景
class _BlurredBackground extends StatelessWidget {
  final String? coverPath;
  const _BlurredBackground({this.coverPath});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final hasCover = coverPath != null && File(coverPath!).existsSync();
    return Stack(
      fit: StackFit.expand,
      children: [
        // 无封面时兜底为媒体舞台黑，保证压在 art 上的白色文字始终可读
        ColoredBox(color: s.mediaStage),
        // 封面模糊层（如果有封面）
        if (hasCover)
          ImageFiltered(
            // 压成"化成一团"的重模糊，量级超出 AppGlass 的三档玻璃，走 blurArtwork
            imageFilter: ImageFilter.blur(
              sigmaX: AppGlass.blurArtwork,
              sigmaY: AppGlass.blurArtwork,
            ),
            child: Image.file(
              File(coverPath!),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        // 上下渐变压暗：顶部保留氛围色，底部压到足够深以托住进度/按钮/说明文字
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [s.mediaScrimSoft, s.mediaScrimMedium, s.scrim],
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// 功能按钮（沉浸式页面底部入口只用图标）
class _ActionButton extends StatelessWidget {
  final StrokeIcon icon;
  final bool active;
  final VoidCallback? onTap;
  final String? tooltip;

  const _ActionButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.active = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // 选中用纯白、未选中用 70% 白：这页压在深色 art 上，
    // 语义强调色在亮色模式下是深色，选中态会变成"看不见的那一档"。
    final art = _onArt(context);
    final color = active ? art.primary : art.muted;
    final m = AppTheme.metrics;

    final button = IconButton(
      onPressed: onTap,
      icon: DrawIcon(icon, size: m.iconSize24, color: color),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}
