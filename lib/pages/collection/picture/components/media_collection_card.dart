import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/asr/asr_models.dart';
import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/picture/components/lost_badge.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class MediaCollectionCard extends StatefulWidget {
  const MediaCollectionCard({
    super.key,
    required this.collection,
    required this.coverSource,
    required this.isSelected,
    required this.isSelecting,
    required this.isRemote,
    required this.nodeName,
    required this.resourceCount,
    required this.totalSize,
    required this.isFavorited,
    required this.onTap,
    required this.onLongPress,
    required this.onRename,
    required this.onDelete,
    required this.onMove,
    required this.onOpenFolder,
    required this.onToggleFavorite,
    this.onSimilarSearch,
    this.onOpenConfigDir,
    this.onDeleteFolder,
    this.onPullToLocal,
    this.onDeleteNodeFiles,
    this.onRecognizeSubtitles,
    this.onTranslateSubtitles,
    this.hoverCoverSources,
    this.onHoverEnter,
    this.onRequestVideoFrame,
    this.isLost = false,
    this.coverLoading = false,
    this.displayTitle,
  });

  final media_api.MediaCollection collection;

  /// 同名集合分组内的区分性标题（父级目录名）；为 null 时显示集合原标题。
  final String? displayTitle;
  final String? coverSource;
  final bool isSelected;
  final bool isSelecting;
  final bool isRemote;
  final String? nodeName;

  /// 仍然存在的资源条数（失效资源不计）
  final int resourceCount;

  /// 仍然存在的资源体积
  final BigInt totalSize;
  final bool isFavorited;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onMove;
  final VoidCallback onOpenFolder;
  final VoidCallback onToggleFavorite;

  /// 相似查找回调，为 null 时不显示「相似查找」菜单项。
  final VoidCallback? onSimilarSearch;

  /// 打开集合配置目录（.SlimeWorks）回调，为 null 时不显示该菜单项（远程集合无本地目录）。
  final VoidCallback? onOpenConfigDir;

  final VoidCallback? onDeleteFolder;

  /// 拉取集合文件到本地回调（仅远程集合时有意义）。
  final VoidCallback? onPullToLocal;

  /// 删除节点本地文件回调（仅远程集合时有意义）。
  final VoidCallback? onDeleteNodeFiles;

  /// 批量识别集合音视频字幕；语言代码同 `kAsrLanguages`。
  final void Function(String language)? onRecognizeSubtitles;

  /// 批量翻译集合已有字幕为中文。
  final VoidCallback? onTranslateSubtitles;

  /// 悬停预览封面列表，可为空或 null。
  final List<String?>? hoverCoverSources;

  /// 悬停进入时回调（如预加载视频帧）。
  final VoidCallback? onHoverEnter;

  /// 悬停时按水平比例 [fraction]∊[0,1] 实时请求视频帧路径。
  /// 返回 null 表示帧未就绪。
  final String? Function(double fraction)? onRequestVideoFrame;

  final bool isLost;

  /// 集合封面正在生成（本地视频/音频封面尚未就绪）：图区显示加载态。
  final bool coverLoading;

  @override
  State<MediaCollectionCard> createState() => _MediaCollectionCardState();
}

class _MediaCollectionCardState extends State<MediaCollectionCard> {
  bool _hovering = false;
  double _hoverLocalX = 0;
  double _cardWidth = 1;

  /// 实时视频帧（优先级最高）。
  String? _realtimeVideoFrame;

  /// 悬停进入 3s 后才触发预取的计时器。
  Timer? _hoverTimer;

  /// 3s 阈值是否已达到（预取已触发）。
  bool _hoverPreviewActive = false;

  // ── 移动端滑动预览状态 ──────────────────────────────────────────────────────
  /// 移动端是否处于滑动预览激活状态。
  bool _swipePreviewActive = false;

  /// 滑动预览当前进度 [0,1]，映射到 hoverCoverSources 索引。
  double _swipeFraction = 0.5;

  Worker? _privacyWorker;

  @override
  void initState() {
    super.initState();
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt.get<MediaPrefsService>()
        : null;
    if (prefs != null) {
      _privacyWorker = ever(prefs.privacyMode, (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _privacyWorker?.dispose();
    _hoverTimer?.cancel();
    super.dispose();
  }

  /// 根据悬停/滑动位置返回当前应显示的封面路径。
  /// 优先级：实时视频帧 > hoverCoverSources > coverSource。
  String? _activeDisplaySource() {
    final isActive = (_hovering && _hoverPreviewActive) || _swipePreviewActive;
    if (!isActive) return widget.coverSource;
    if (_realtimeVideoFrame != null && _realtimeVideoFrame!.isNotEmpty) {
      return _realtimeVideoFrame;
    }
    final sources = widget.hoverCoverSources;
    if (sources == null || sources.isEmpty) return widget.coverSource;
    final fraction = _swipePreviewActive
        ? _swipeFraction
        : (_cardWidth > 0 ? (_hoverLocalX / _cardWidth).clamp(0.0, 1.0) : 0.0);
    final count = sources.length;
    final idx = count == 1
        ? 0
        : (fraction * (count - 1)).round().clamp(0, count - 1);
    final src = sources[idx];
    if (src != null && src.isNotEmpty) return src;
    for (int d = 1; d < count; d++) {
      final left = idx - d;
      final right = idx + d;
      if (left >= 0 && sources[left] != null && sources[left]!.isNotEmpty) {
        return sources[left];
      }
      if (right < count &&
          sources[right] != null &&
          sources[right]!.isNotEmpty) {
        return sources[right];
      }
    }
    return widget.coverSource;
  }

  List<SmartContextMenuItem> _menuItems(BuildContext context) {
    return [
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'rename',
          label: '重命名集合',
          icon: StrokeIcons.driveFileRenameOutline,
          onTap: widget.onRename,
        ),
      ),
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'move',
          label: '移动到文件夹',
          icon: StrokeIcons.driveFileMove,
          onTap: widget.onMove,
        ),
      ),
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'open_folder',
          label: widget.isRemote ? '查看远程路径' : '打开所在文件夹',
          icon: widget.isRemote ? StrokeIcons.link : StrokeIcons.folderOpen,
          onTap: widget.onOpenFolder,
        ),
      ),
      if (!widget.isRemote && widget.onOpenConfigDir != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'open_config_dir',
            label: '打开配置目录',
            icon: StrokeIcons.settingsSuggest,
            onTap: widget.onOpenConfigDir!,
          ),
        ),
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'favorite',
          label: widget.isFavorited ? '取消收藏' : '收藏',
          icon: widget.isFavorited
              ? StrokeIcons.favorite
              : StrokeIcons.favoriteBorder,
          isFavorited: widget.isFavorited,
          onTap: widget.onToggleFavorite,
        ),
      ),
      if (widget.onSimilarSearch != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'similar',
            label: '相似查找',
            icon: StrokeIcons.search,
            onTap: widget.onSimilarSearch!,
          ),
        ),
      if (widget.onRecognizeSubtitles != null)
        SmartContextMenuItem.submenu(
          id: 'recognize_subtitles',
          title: '识别字幕',
          leading: buildMediaCardMenuLeading(
            StrokeIcons.recordVoiceOver,
            color: AppSemantic.of(context).textPrimary,
          ),
          titleStyle: buildMediaCardMenuTitleStyle(
            context,
            color: AppSemantic.of(context).textPrimary,
          ),
          padding: kMediaCardMenuItemPadding,
          childrenGap: kMediaCardMenuItemChildrenGap,
          children: _subtitleLanguageItems(),
        ),
      if (widget.onTranslateSubtitles != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'translate_subtitles',
            label: '翻译字幕为中文',
            icon: StrokeIcons.translate,
            onTap: widget.onTranslateSubtitles!,
          ),
        ),
      if (widget.isRemote && widget.onPullToLocal != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'pull_to_local',
            label: '拉取到本地',
            icon: StrokeIcons.download,
            onTap: widget.onPullToLocal!,
          ),
        ),
      if (mediaCardIsMobile)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'select',
            label: '进入多选',
            icon: StrokeIcons.checklist,
            onTap: widget.onLongPress,
          ),
        ),
      // 三个删除项统一收到最后，中间断一行，避免混在普通操作里误点。
      mediaCardMenuDivider('destructive_group'),
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'delete',
          label: '删除集合',
          icon: StrokeIcons.deleteOutline,
          destructive: true,
          onTap: widget.onDelete,
        ),
      ),
      if (widget.onDeleteFolder != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'delete_folder',
            label: '删除文件夹',
            icon: StrokeIcons.deleteSweep,
            destructive: true,
            onTap: widget.onDeleteFolder!,
          ),
        ),
      if (widget.isRemote && widget.onDeleteNodeFiles != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'delete_node_files',
            label: '删除节点本地文件',
            icon: StrokeIcons.cloudOff,
            destructive: true,
            onTap: widget.onDeleteNodeFiles!,
          ),
        ),
    ];
  }

  /// 识别字幕的语言子菜单，选中态取全局默认识别语言。
  List<SmartContextMenuItem> _subtitleLanguageItems() {
    final asr = getIt.isRegistered<AsrSettingsService>()
        ? getIt<AsrSettingsService>()
        : null;
    final preferred = asr?.defaultLanguage.value;
    return [
      for (final option in kAsrLanguages)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'language_${option.code}',
            label: option.label,
            icon: StrokeIcons.translate,
            selected: option.code == preferred,
            onTap: () => widget.onRecognizeSubtitles?.call(option.code),
          ),
        ),
    ];
  }

  /// 卡片完整视觉（含手势层），build 与展开转场的封面副本共用同一份。
  Widget buildCardVisual(BuildContext context) {
    final s = AppSemantic.of(context);
    final displaySource = _activeDisplaySource();
    final previewing =
        (_hovering && _hoverPreviewActive) || _swipePreviewActive;
    final timelineFraction = _cardWidth > 0
        ? (_swipePreviewActive ? _swipeFraction : _hoverLocalX / _cardWidth)
              .clamp(0.0, 1.0)
        : 0.0;
    // 时间线只在"真的在翻封面序列"时画；多选态下框选会打断它，不如不画
    final showTimeline =
        previewing &&
        !widget.isSelecting &&
        (widget.hoverCoverSources?.length ?? 0) > 1;
    void handleTap() {
      // 同文件夹卡：封面副本点击瞬间构建，避免延迟构建踩失效 context。
      ExpandableCardOrigin.capture(context, cover: buildCardVisual(context));
      widget.onTap();
    }

    return MediaCardContextMenu(
      items: _menuItems(context),
      quickActionIds: const {'rename', 'move', 'favorite', 'select'},
      onPreviewTap: handleTap,
      // 点击/横滑识别必须位于菜单手势检测器内层，避免移动端普通点击被吞。
      child: GestureDetector(
        onTap: handleTap,
        onLongPress: mediaCardIsMobile ? null : widget.onLongPress,
        // ── 移动端水平滑动预览 ──────────────────────────────────────────────
        onHorizontalDragStart:
            PlatformUtil.isMobile &&
                (widget.hoverCoverSources?.isNotEmpty ?? false)
            ? (d) {
                // 触发预取（对应鼠标 onHoverEnter）
                if (!_hoverPreviewActive) {
                  _hoverPreviewActive = true;
                  widget.onHoverEnter?.call();
                }
                setState(() {
                  _swipePreviewActive = true;
                  _swipeFraction = (d.localPosition.dx / _cardWidth).clamp(
                    0.0,
                    1.0,
                  );
                });
              }
            : null,
        onHorizontalDragUpdate:
            PlatformUtil.isMobile &&
                (widget.hoverCoverSources?.isNotEmpty ?? false)
            ? (d) {
                if (!_swipePreviewActive) return;
                setState(() {
                  _swipeFraction = (d.localPosition.dx / _cardWidth).clamp(
                    0.0,
                    1.0,
                  );
                });
              }
            : null,
        onHorizontalDragEnd:
            PlatformUtil.isMobile &&
                (widget.hoverCoverSources?.isNotEmpty ?? false)
            ? (_) {
                setState(() => _swipePreviewActive = false);
              }
            : null,
        onHorizontalDragCancel:
            PlatformUtil.isMobile &&
                (widget.hoverCoverSources?.isNotEmpty ?? false)
            ? () {
                setState(() => _swipePreviewActive = false);
              }
            : null,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            setState(() => _hovering = true);
            // 3s 后触发预取，避免进入就拉满 CPU
            _hoverTimer?.cancel();
            _hoverPreviewActive = false;
            _hoverTimer = Timer(const Duration(seconds: 3), () {
              if (!mounted) return;
              setState(() => _hoverPreviewActive = true);
              widget.onHoverEnter?.call();
            });
          },
          onExit: (_) {
            _hoverTimer?.cancel();
            _hoverTimer = null;
            setState(() {
              _hovering = false;
              _hoverLocalX = 0;
              _realtimeVideoFrame = null;
              _hoverPreviewActive = false;
            });
          },
          onHover: (e) {
            setState(() => _hoverLocalX = e.localPosition.dx);
            if (_hoverPreviewActive &&
                widget.onRequestVideoFrame != null &&
                _cardWidth > 0) {
              final fraction = (e.localPosition.dx / _cardWidth).clamp(
                0.0,
                1.0,
              );
              final frame = widget.onRequestVideoFrame!(fraction);
              if (frame != null && frame != _realtimeVideoFrame) {
                setState(() => _realtimeVideoFrame = frame);
              }
            }
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              _cardWidth = constraints.maxWidth > 0 ? constraints.maxWidth : 1;
              return MediaCutoutCard(
                selected: widget.isSelected,
                hovered: _hovering || _swipePreviewActive,
                label: '集合',
                // 主读数走右上标签：条数是这一格最该被扫见的数
                tagLabel: '${widget.resourceCount} 项',
                tagIcon: StrokeIcons.photoLibrary,
                // 同名分组内的集合卡显示父级目录名（xxx/1/哈哈哈 → 1），组内才分得清来源
                title: widget.displayTitle ?? widget.collection.title,
                // 目录整条留给正文：以前它哪都没露，恰恰是找文件时最想要的
                body: widget.collection.folderPath,
                footIcon: widget.isRemote
                    ? StrokeIcons.cloud
                    : StrokeIcons.computer,
                footName: widget.isRemote ? (widget.nodeName ?? '远程节点') : '本机',
                footReadout: formatFileSize(widget.totalSize),
                trailingIcon: widget.isFavorited
                    ? StrokeIcons.favorite
                    : StrokeIcons.favoriteBorder,
                trailingOnTap: widget.onToggleFavorite,
                // 已收藏的要一直看得见，不能只在悬停时露一下
                trailingAtRest: widget.isFavorited,
                media: AnimatedSwitcher(
                  duration: AppMotion.fast,
                  // 默认 layoutBuilder 用 Stack 的松约束，子级会按图片自身尺寸排布，
                  // BoxFit.cover 就变成「按原图宽度铺」，撑不满格子；
                  // 收紧成 StackFit.expand 才能和文件夹卡一样按格宽铺满裁切。
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    fit: StackFit.expand,
                    children: [...previousChildren, ?currentChild],
                  ),
                  // 悬停翻封面时按图源换页，不做淡入淡出会变成硬切闪屏
                  child: MediaCardCover(
                    key: ValueKey('${widget.collection.id}_$displaySource'),
                    source: displaySource,
                    placeholderIcon: StrokeIcons.collections,
                    lostIcon: StrokeIcons.brokenImage,
                    isLost: widget.isLost,
                    loading: widget.coverLoading,
                  ),
                ),
                mediaOverlay: (widget.isLost || showTimeline)
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          if (widget.isLost)
                            Positioned(
                              left: appMetrics.kSpace8,
                              top: appMetrics.kSpace8,
                              child: const LostBadge(),
                            ),
                          if (showTimeline)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(
                                value: timelineFraction,
                                minHeight: scaleW(3),
                                backgroundColor: s.surface,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  s.accent,
                                ),
                              ),
                            ),
                        ],
                      )
                    : null,
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return buildCardVisual(context);
  }
}
