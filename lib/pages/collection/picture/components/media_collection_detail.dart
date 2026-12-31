import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/services/asr/subtitle_action.dart';
import 'package:slime_works/core/services/asr/subtitle_entry_policy.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/pages/collection/picture/components/masonry_media_grid.dart';
import 'package:slime_works/pages/collection/picture/components/media_load_states.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tag_dialog.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tile.dart';
import 'package:slime_works/pages/collection/picture/components/media_novel_opener.dart';
import 'package:slime_works/pages/collection/picture/components/media_viewer_page.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';

/// 集合详情首格的封面交接源：集合卡封面（点击来源、已解码缓存）垫底秒出，
/// 条目缩略图首帧到达后移除，避免首次打开集合详情首格白屏。
/// 仅本地路径；远程 URL 会多打一次下载，不启用。
String? _firstCoverHandoffSource(MediaLibraryViewModel viewModel) {
  final collection = viewModel.currentCollection;
  if (collection == null) return null;
  final cover = viewModel.buildCollectionCoverSource(collection);
  if (cover == null || cover.isEmpty || cover.startsWith('http')) return null;
  return cover;
}

/// 媒体集合详情视图（集合内的媒体列表）
///
/// 负责展示集合内的 [MediaItem] 瀑布流，以及打开 [MediaViewerPage] 预览。
class MediaCollectionDetailView extends StatelessWidget {
  final MediaLibraryViewModel viewModel;

  /// 瀑布流列数
  final int columnCount;

  /// 确认删除条目（本地集合）
  final Future<void> Function(media_api.MediaItem item) onConfirmDelete;

  /// 确认删除节点本地文件（远程集合）；null 表示当前集合不支持
  final Future<void> Function(media_api.MediaItem item)? onConfirmDeleteNodeLocalFile;

  /// 查看器打开/关闭时回调（桌面端用于重定向操作栏返回按钮）
  final void Function(bool isActive)? onViewerStateChanged;

  /// 主滚动控制器，由外层塞入以支持展开后的下拉跟手返回
  final ScrollController? scrollController;

  const MediaCollectionDetailView({
    super.key,
    required this.viewModel,
    required this.columnCount,
    required this.onConfirmDelete,
    this.onConfirmDeleteNodeLocalFile,
    this.onViewerStateChanged,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    // 独立 Obx：加载 / 条目变化时仅内部重建，不触发外层 AnimatedSwitcher 闪烁
    return Obx(() {
      final s = AppSemantic.of(context);
      // 在 Obx 的收集窗口内读一次封面版本：缩略图落地/失败时整体重建一次，
      // 卡片才能从加载态换成真实图片（itemBuilder 里的读取建立不了订阅）。
      viewModel.coverVersionTick;
      final isLoading = viewModel.isLoadingItems.value;
      final sortedItems = viewModel.sortedCurrentItems;
      final collectionId = viewModel.currentCollectionId.value ?? '';
      final isRemote = viewModel.isRemoteCollection(collectionId);
      final remoteNodeId =
          isRemote ? viewModel.getRemoteNodeId(collectionId) : null;
      final loadError = viewModel.collectionItemsError.value;
      Future<void> refresh() => viewModel.loadCurrentCollectionItems();

      // ── 加载中且无数据 ────────────────────────────────────────────────────
      if (sortedItems.isEmpty && isLoading) {
        if (isRemote) {
          final progress = viewModel.itemLoadProgress.value;
          final percent = progress != null ? '${(progress * 100).toInt()}%' : null;
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: scaleW(72),
                  height: scaleW(72),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(value: progress, strokeWidth: 5),
                      if (percent != null)
                        Text(percent, style: AppTextStyles.role(
                          context,
                          fontSize: AppTheme.metrics.fontSize12,
                          color: s.textSecondary,
                          weight: FontWeight.w500,
                        )),
                    ],
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace12),
                Text('正在加载远程资源…', style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize12,
                  color: s.textTertiary,
                )),
              ],
            ),
          );
        }
        return MediaCollectionLoadingSkeleton(
          columnCount: columnCount,
          masonry: viewModel.useMasonryGrid.value,
        );
      }

      // ── 空集合 ────────────────────────────────────────────────────────────
      if (sortedItems.isEmpty) {
        if (loadError != null) {
          return RefreshableEmptyView(
            onRefresh: refresh,
            child: AsyncErrorView(error: loadError, onRetry: refresh),
          );
        }
        final empty = Center(
          child: Container(
            padding: EdgeInsets.all(AppTheme.metrics.kSpace32),
            margin: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace24),
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: AppTheme.metrics.radius16,
              lifted: true,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: scaleW(72),
                  height: scaleW(72),
                  decoration: BoxDecoration(
                    color: s.accent.withValues(alpha: 0.12),
                    borderRadius: AppTheme.metrics.radius16,
                  ),
                  child: DrawIcon(StrokeIcons.collections,
                    size: scaleW(36),
                    color: s.accent,
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace20),
                Text(
                  '该集合暂无可预览媒体',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize14,
                    color: s.textPrimary.withValues(alpha: 0.7),
                    weight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace8),
                Text(
                  '导入文件后即可在此浏览',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize12,
                    color: s.textPrimary.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
        );
        return AppPullRefresh(
          onRefresh: refresh,
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: empty,
              ),
            ),
          ),
        );
      }

      // ── 瀑布流/网格布局切换 ───────────────────────────────────────────────────
      final useMasonry = viewModel.useMasonryGrid.value;
      final gridWidget = useMasonry
          ? MasonryMediaGrid(
              key: ValueKey('masonry_$collectionId'),
              items: sortedItems,
              collectionId: collectionId,
              isRemote: isRemote,
              viewModel: viewModel,
              columnCount: columnCount,
              scrollController: scrollController,
              // 首格交接：集合卡封面（点击来源、已解码）垫底秒出。
              // 仅本地路径；远程会多打一次下载，不启用。
              firstCoverHandoffSource: _firstCoverHandoffSource(viewModel),
              // 注意：这里**不要**再读 lastViewedItemId.value 传给网格。
              // 本方法在 Obx 的依赖收集窗口内，那次读取会把整个 Obx（= 整棵网格
              // 与全部卡片）登记成该 Rx 的订阅者，于是点卡片进预览时的写入会
              // 重建整棵网格——「返回列表 cover 重新加载」的第二个来源。
              // 高亮改由 MasonryMediaGrid 自己 ever 订阅，见该文件的 _lastViewedWorker。
              onOpenViewer: (index) {
                if (collectionId.isEmpty) return;
                if (index >= 0 && index < sortedItems.length) {
                  viewModel.lastViewedItemId.value = sortedItems[index].id;
                }
                final isMobile = Platform.isAndroid || Platform.isIOS;
                final route = PageRouteBuilder<void>(
                  settings: const RouteSettings(name: '/media-viewer'),
                  opaque: true,
                  barrierColor: s.scrim,
                  pageBuilder: (_, _, _) => MediaViewerPage(
                    items: sortedItems,
                    initialIndex: index,
                    collectionId: collectionId,
                    viewModel: viewModel,
                  ),
                  transitionDuration: AppMotion.slow,
                  reverseTransitionDuration: AppMotion.base,
                  transitionsBuilder: (_, animation, _, child) => FadeTransition(
                    opacity: CurvedAnimation(parent: animation, curve: AppMotion.accelerate),
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: AppMotion.scaleStage,
                        end: 1.0,
                      ).animate(CurvedAnimation(parent: animation, curve: AppMotion.decelerate)),
                      child: child,
                    ),
                  ),
                );
                if (isMobile) {
                  Navigator.of(context, rootNavigator: true).push(route);
                } else {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    onViewerStateChanged?.call(true);
                  });
                  Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      onViewerStateChanged?.call(false);
                    });
                  });
                }
              },
              onConfirmDelete: onConfirmDelete,
              onConfirmDeleteNodeLocalFile: isRemote ? onConfirmDeleteNodeLocalFile : null,
            )
          : LayoutBuilder(
              // 镂空卡的文字区定高、封面按比例，卡片总高必须按真实格宽反推，
              // 所以这里要先量一次宽度再交给 delegate
              builder: (context, constraints) {
                final spacing = AppTheme.metrics.kSpace12;
                final cellWidth =
                    (constraints.maxWidth -
                        2 * spacing -
                        spacing * (columnCount - 1)) /
                    columnCount;
                final textScale = MediaCutoutGeometry.textScaleOf(context);
                return GridView.builder(
                  key: ValueKey('grid_$collectionId'),
                  controller: scrollController,
                  padding: mobileContentPadding(context, EdgeInsets.all(spacing)),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columnCount,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    childAspectRatio: MediaCutoutGeometry.aspectFor(
                      cellWidth,
                      withFoot: false,
                      titleLines: 2,
                      textScale: textScale,
                    ),
                  ),
              itemCount: sortedItems.length,
              itemBuilder: (context, index) {
                final item = sortedItems[index];
                final source = viewModel.buildMediaSource(item, isCover: true);
                final fullSource = viewModel.buildMediaSource(item);
                return MediaItemTile(
                  key: ValueKey(item.id),
                  item: item,
                  source: source,
                  coverHandoffSource: index == 0
                      ? _firstCoverHandoffSource(viewModel)
                      : null,
                  // 兜底 URL 带缩略图宽度，避免慢节点下把原图整张解码进内存
                  coverFallbackSource: viewModel.buildRemoteOriginalMediaSource(
                    item,
                    collectionId: collectionId,
                    width: viewModel.mediaPrefs.effectiveRemoteCoverWidth,
                  ),
                  // 本地视频接上悬停帧处理器，避免把原始视频文件当图片解码抛「Invalid image data」，
                  // 同时与瀑布流一致，受「预生成视频悬停帧」开关控制。
                  onRequestScrubFrames:
                      (item.kind == media_api.MediaKind.video && !isRemote)
                          ? () => viewModel.getVideoScrubFrames(item.filePath)
                          : null,
                  tags: viewModel.itemTagsOf(item),
                  onEditTags: () => showMediaItemTagDialog(
                    context: context,
                    viewModel: viewModel,
                    item: item,
                  ),
                  resumeSource: (fullSource?.isNotEmpty ?? false)
                      ? fullSource
                      : null,
                  showOverlay: viewModel.showMediaOverlay.value,
                  isLost: viewModel.checkItemLost(item),
                  coverLoading: viewModel.isItemCoverGenerating(
                    item,
                    collectionId: collectionId,
                  ),
                  onSaveToGallery: (PlatformUtil.isMobile && item.kind == media_api.MediaKind.image)
                      ? () => MasonryMediaGridState.saveToGallery(context, fullSource)
                      : null,
                  onTap: () async {
                    if (collectionId.isEmpty) return;
                    final handled = await openMediaNovel(
                      context,
                      item,
                      collectionId: collectionId,
                      mediaLibrary: viewModel,
                    );
                    if (handled || !context.mounted) return;
                    viewModel.lastViewedItemId.value = item.id;
                    final isMobile = Platform.isAndroid || Platform.isIOS;
                    final route = PageRouteBuilder<void>(
                      settings: const RouteSettings(name: '/media-viewer'),
                      opaque: true,
                      barrierColor: s.scrim,
                      pageBuilder: (_, _, _) => MediaViewerPage(
                        items: sortedItems,
                        initialIndex: index,
                        collectionId: collectionId,
                        viewModel: viewModel,
                      ),
                      transitionDuration: AppMotion.slow,
                      reverseTransitionDuration: AppMotion.base,
                      transitionsBuilder: (_, animation, _, child) => FadeTransition(
                        opacity: CurvedAnimation(parent: animation, curve: AppMotion.accelerate),
                        child: ScaleTransition(
                          scale: Tween<double>(
                            begin: AppMotion.scaleStage,
                            end: 1.0,
                          ).animate(CurvedAnimation(parent: animation, curve: AppMotion.decelerate)),
                          child: child,
                        ),
                      ),
                    );
                    if (isMobile) {
                      Navigator.of(context, rootNavigator: true).push(route);
                    } else {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        onViewerStateChanged?.call(true);
                      });
                      Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          onViewerStateChanged?.call(false);
                        });
                      });
                    }
                  },
                  onDeleteFile: isRemote ? null : () => onConfirmDelete(item),
                  onDeleteNodeLocalFile: isRemote
                      ? () => onConfirmDeleteNodeLocalFile?.call(item)
                      : null,
                  // 与瀑布流/集合卡一致：远程音视频在节点执行识别与翻译
                  onRecognizeSubtitle: supportsSubtitleEntry(
                    isAudioOrVideo: item.kind == media_api.MediaKind.video ||
                        item.kind == media_api.MediaKind.audio,
                    isRemote: isRemote,
                    nodeId: remoteNodeId,
                  )
                      ? (language) => recognizeSubtitleAction(
                          context,
                          filePath: item.filePath,
                          displayName: item.title,
                          language: language,
                          nodeId: remoteNodeId,
                        )
                      : null,
                  // 翻译走同名 .srt，字幕还不存在时由动作内部提示"请先识别字幕"
                  onTranslateSubtitle: supportsSubtitleEntry(
                    isAudioOrVideo: item.kind == media_api.MediaKind.video ||
                        item.kind == media_api.MediaKind.audio,
                    isRemote: isRemote,
                    nodeId: remoteNodeId,
                  )
                      ? () => translateSubtitleAction(
                          context,
                          filePath: item.filePath,
                          displayName: item.title,
                          nodeId: remoteNodeId,
                        )
                      : null,
                  );
                },
              );
            },
          );

      // ── 瀑布流 + 进度条 ───────────────────────────────────────────────────
      return Column(
        children: [
          if (loadError != null)
            AsyncInlineError(
              error: loadError,
              onRetry: refresh,
              margin: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace12,
                vertical: AppTheme.metrics.kSpace8,
              ),
            ),
          Expanded(
            child: AppPullRefresh(
              onRefresh: refresh,
              child: Stack(
                children: [
                  gridWidget,
                  // 后台刷新保留旧内容，顶部细进度条表示请求仍在进行。
                  if (isLoading)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        minHeight: AppTheme.metrics.kSpace2,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}
