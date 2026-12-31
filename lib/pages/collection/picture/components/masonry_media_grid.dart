import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/services/asr/subtitle_action.dart';
import 'package:slime_works/core/services/asr/subtitle_entry_policy.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tag_dialog.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tile.dart';
import 'package:slime_works/pages/collection/picture/components/media_novel_opener.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:get/get.dart';

/// 瀑布流（Masonry）媒体网格。
/// 将 [items] 均匀分配到 [columnCount] 列，每个 tile 高度由图片自然宽高比决定；
/// 图片加载前按默认比例占位，加载完成后刷新实际宽高比。
class MasonryMediaGrid extends StatefulWidget {
  const MasonryMediaGrid({
    super.key,
    required this.items,
    required this.collectionId,
    required this.isRemote,
    required this.viewModel,
    required this.columnCount,
    required this.onOpenViewer,
    required this.onConfirmDelete,
    this.onConfirmDeleteNodeLocalFile,
    this.scrollController,
    this.firstCoverHandoffSource,
  });

  final List<media_api.MediaItem> items;
  final String collectionId;
  final bool isRemote;
  final MediaLibraryViewModel viewModel;
  final int columnCount;
  final void Function(int index) onOpenViewer;
  final Future<void> Function(media_api.MediaItem) onConfirmDelete;

  final Future<void> Function(media_api.MediaItem)? onConfirmDeleteNodeLocalFile;

  /// 首格封面降级交接源：集合卡封面（点击来源、已解码）垫底秒出，
  /// 条目缩略图首帧到达后移除，避免首次打开集合详情首格白屏。
  final String? firstCoverHandoffSource;

  final ScrollController? scrollController;

  @override
  State<MasonryMediaGrid> createState() => MasonryMediaGridState();
}

class MasonryMediaGridState extends State<MasonryMediaGrid> {
  ScrollController? _internalScrollController;
  ScrollController get _scrollController =>
      widget.scrollController ?? (_internalScrollController ??= ScrollController());
  // 缓存每张已加载图片的宽高比，key 为 source
  final Map<String, double> _aspectRatios = {};

  /// 每个 tile 的 GlobalKey（key = item.id），用于滚动定位。
  final Map<String, GlobalKey> _itemKeys = {};

  /// 高亮消退的定时器。
  Timer? _highlightTimer;

  /// 当前需要高亮的 item ID（从 lastViewedItemId 初始化，显示后自动清除）。
  String? _highlightId;

  /// 当前已渲染的 item 数量（逐行递增，产生横向加载效果）。
  int _visibleCount = 0;

  /// 逐行展开的定时器。使用 Timer 而非 addPostFrameCallback 来避免在
  /// LayoutBuilder 的 layout 阶段中触发 setState，导致重复 key 等异常。
  Timer? _revealTimer;

  /// 本帧是否已经安排过滚动补批（合并同一帧内的多条滚动通知）。
  bool _revealPending = false;

  /// 初始按行逐帧展开的最大行数；到这一层后停止自动展开，其余交给滚动补批。
  static const int _kInitialRevealRows = 12;

  /// 滚动时每批补充的行数。
  ///
  /// 不能像旧实现那样「超过初始行数就一次性展开全部」：网格是
  /// `SingleChildScrollView + Row(Column)` 的非懒加载结构，几千条的远程集合
  /// （实测 2991 条）会在单帧内建出全部卡片（每张还带网络封面与隐私模糊层），
  /// UI 线程与解码内存直接打满，表现就是打开集合瞬间卡死后崩溃。
  static const int _kRevealRowsPerBatch = 6;

  /// 距底部还剩多少像素时补下一批（约一屏半，滚动时不至于露白）。
  static const double _kRevealPrefetchExtent = 1200;

  /// 高亮标记驻留时长：两条路径（首帧、外部换 ID）必须同一条，否则从 Viewer
  /// 返回的那次高亮会比直接进来看久十倍。
  static const Duration _kHighlightDwell = Duration(milliseconds: 2500);

  StreamSubscription<bool>? _overlaySub;

  /// 「刚看过的条目」监听：由本网格自己订阅，而不是靠外层 Obx 把它当 prop 传进来。
  ///
  /// 原先外层详情的 Obx 在收集窗口里读 lastViewedItemId.value，点卡片进预览时
  /// 那次写入会把整个 Obx（= 整棵网格 + 所有卡片的 provider 重解析）重建一遍，
  /// 预览进出各一次。改成 ever 订阅后，写入只让本组件重画高亮那几张卡。
  Worker? _lastViewedWorker;

  @override
  void initState() {
    super.initState();
    _scheduleReveal();
    _overlaySub = widget.viewModel.showMediaOverlay.listen((_) {
      if (mounted) setState(() {});
    });
    _lastViewedWorker = ever<String?>(
      widget.viewModel.lastViewedItemId,
      _onLastViewedChanged,
    );
    // 首帧高亮：延迟到 post-frame 再读值。
    // 不能在 initState 里直接读 lastViewedItemId.value——本方法是在外层 Obx 的
    // build 窗口内执行的，那次读取会把外层 Obx（整棵网格）重新登记成该 Rx 的
    // 订阅者，绕一圈又回到「写 ID 就重建全网格」。post-frame 时代理已释放，
    // 读值不建立任何订阅。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onLastViewedChanged(widget.viewModel.lastViewedItemId.value);
    });
  }

  /// 外部写入新的高亮 ID（点卡片进预览、或预览里翻页后返回）。
  void _onLastViewedChanged(String? id) {
    if (!mounted) return;
    // 自己消退时写的 null 不再触发；与当前高亮相同也无需重复调度
    if (id == null || id == _highlightId) return;
    _highlightTimer?.cancel();
    setState(() => _highlightId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToHighlighted();
      _highlightTimer = Timer(_kHighlightDwell, () {
        if (mounted) setState(() => _highlightId = null);
        widget.viewModel.lastViewedItemId.value = null;
      });
    });
  }

  @override
  void didUpdateWidget(MasonryMediaGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 高亮 ID 不再从这里传入：改由 initState 里的 ever 监听直接感知，
    // 见 _lastViewedWorker 的说明。
    if (oldWidget.collectionId != widget.collectionId ||
        oldWidget.columnCount != widget.columnCount) {
      // 切换了集合或列数变化：先立即显示前几行（避免空白闪烁），再继续逐行展开动画
      _revealTimer?.cancel();
      _itemKeys.clear();
      final initialCount = widget.items.isEmpty
          ? 0
          : (widget.columnCount * 2).clamp(0, widget.items.length);
      setState(() => _visibleCount = initialCount);
      // 下一帧继续展开剩余内容
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealNextBatch();
      });
    } else if (_visibleCount < widget.items.length) {
      // 同一集合内条目增加：继续展示，不重置
      _revealTimer?.cancel();
      _scheduleReveal();
      // 已经过了初始展开阶段（数量超过阈值）：直接补一批，否则新增条目永远不显示
      if (_visibleCount >= widget.columnCount * _kInitialRevealRows) {
        _revealMore();
      }
      // 清理已不在列表中的 GlobalKey
      final currentIds = widget.items.map((i) => i.id).toSet();
      _itemKeys.removeWhere((id, _) => !currentIds.contains(id));
    } else if (oldWidget.items.length > widget.items.length) {
      // 条目减少（删除）：直接收缩，清理缓存
      final currentIds = widget.items.map((i) => i.id).toSet();
      _itemKeys.removeWhere((id, _) => !currentIds.contains(id));
    }
  }

  void _scrollToHighlighted() {
    final id = _highlightId;
    if (id == null) return;
    // 目标条目可能还没展开（滚动补批结构下只建了前 N 条）：先补到它所在的批次
    final index = widget.items.indexWhere((item) => item.id == id);
    if (index >= _visibleCount) {
      setState(() => _visibleCount = (index + 1).clamp(0, widget.items.length));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToHighlighted();
      });
      return;
    }
    final key = _itemKeys[id];
    if (key == null) return;
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(ctx, alignment: 0.3, duration: AppMotion.emphasis);
  }

  void _scheduleReveal() {
    _revealTimer?.cancel();
    if (widget.items.isEmpty) {
      if (mounted) setState(() => _visibleCount = 0);
      return;
    }
    // 首批用 postFrameCallback 保证第一帧可见，后续用 Timer 避免在 layout 阶段 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _revealNextBatch();
    });
  }

  void _revealNextBatch() {
    if (!mounted) return;
    final total = widget.items.length;
    if (_visibleCount >= total) return;
    final n = widget.columnCount;
    final threshold = n * _kInitialRevealRows;
    // 初始逐行展开只做到 [threshold]：之后由滚动接近底部时用 [_revealMore] 补批。
    if (_visibleCount >= threshold) return;
    setState(() => _visibleCount = (_visibleCount + n).clamp(0, total));
    if (_visibleCount < total && _visibleCount < threshold) {
      // 16ms ≈ 1 frame；Timer 在事件循环中触发，不会打断 build/layout pipeline
      _revealTimer = Timer(const Duration(milliseconds: 16), _revealNextBatch);
    }
  }

  /// 再补一批可见条目（滚动接近底部时调用）。
  void _revealMore() {
    if (!mounted) return;
    final total = widget.items.length;
    if (_visibleCount >= total) return;
    final step = widget.columnCount * _kRevealRowsPerBatch;
    setState(() {
      _visibleCount = (_visibleCount + step).clamp(0, total);
    });
  }

  /// 滚动通知：剩余内容不足一屏半时补批，避免一次性建出全部卡片。
  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (_visibleCount >= widget.items.length) return false;
    if (notification.metrics.extentAfter >= _kRevealPrefetchExtent) return false;
    // 一帧内可能连收多条通知，指标还没更新：合并成一次补批
    if (_revealPending) return false;
    _revealPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealPending = false);
    _revealMore();
    return false;
  }

  @override
  void dispose() {
    _overlaySub?.cancel();
    _lastViewedWorker?.dispose();
    _revealTimer?.cancel();
    _highlightTimer?.cancel();
    _internalScrollController?.dispose();
    super.dispose();
  }

  /// 将 items 分配到 [columnCount] 列，使用交错（round-robin）策略。
  /// 仅分配 [_visibleCount] 个 items，实现逐行展开的横向加载效果。
  List<List<int>> _distributeColumns(double colWidth) {
    final cols = List.generate(widget.columnCount, (_) => <int>[]);
    final visible = _visibleCount.clamp(0, widget.items.length);
    for (int i = 0; i < visible; i++) {
      cols[i % widget.columnCount].add(i);
    }
    return cols;
  }

  Widget _buildTile(media_api.MediaItem item, int globalIndex, double colWidth) {
    // 注册 GlobalKey 以便 scrollToHighlighted 定位
    final tileKey = _itemKeys.putIfAbsent(item.id, GlobalKey.new);

    final source = widget.viewModel.buildMediaSource(item, isCover: true);
    final fullSource = widget.viewModel.buildMediaSource(item);
    final isVideo = item.kind == media_api.MediaKind.video;
    final isAudio = item.kind == media_api.MediaKind.audio;
    final isBook = item.kind == media_api.MediaKind.book;
    const defaultAr = (3.0 / 5.0);

    // 优先使用 MediaItem 中已有的宽高字段（扫描时由 Rust 填入），避免在 build() 阶段
    // 同步读取图片文件来解码尺寸（会导致"一列一列"的加载顺序问题）。
    double ar;
    if (source != null && source.isNotEmpty && _aspectRatios.containsKey(source)) {
      ar = _aspectRatios[source]!;
    } else if (item.width != null && item.height != null && item.height! > 0) {
      ar = item.width! / item.height!;
      // 立即缓存，下次直接命中
      if (source != null && source.isNotEmpty) {
        _aspectRatios[source] = ar.clamp(0.3, 3.0);
      }
    } else {
      ar = defaultAr;
    }
    // 镂空卡的封面按真实宽高比走，下面那块实色文字区是定高：卡片总高 = 图高 + 文字区
    final tileHeight =
        (colWidth / ar).clamp(60.0, colWidth * 2.5) +
        MediaCutoutGeometry.contentExtent(
          withFoot: false,
          titleLines: 2,
          textScale: MediaCutoutGeometry.textScaleOf(context),
        );

    // 仅对本地非视频且没有已知尺寸的 items 才异步解码真实宽高比（兜底）。
    // 音频封面由 _audioCoverPath 异步返回，不从 source(原始音频文件)解码宽高比。
    if (!isVideo && !isAudio && !isBook && source != null && source.isNotEmpty && !source.startsWith('http')) {
      if (!_aspectRatios.containsKey(source) &&
          (item.width == null || item.height == null || item.height == 0)) {
        _resolveAspectRatio(source, File(source));
      }
    }

    final isHighlighted = item.id == _highlightId;
    final remoteNodeId =
        widget.isRemote
            ? widget.viewModel.getRemoteNodeId(widget.collectionId)
            : null;
    final canSubtitle = supportsSubtitleEntry(
      isAudioOrVideo: isVideo || isAudio,
      isRemote: widget.isRemote,
      nodeId: remoteNodeId,
    );
    final tile = MediaItemTile(
      key: tileKey,
      item: item,
      source: source,
      // 首格交接：仅本地路径（远程会多打一次下载），组件内部与主源相同则跳过。
      coverHandoffSource:
          globalIndex == 0 ? widget.firstCoverHandoffSource : null,
      // 兜底 URL 也带缩略图宽度：不带 width 时节点直传原图，
      // 4K 原图整张解码进缓存，慢节点下同一屏反复兜底就会把内存吃穿。
      coverFallbackSource: widget.viewModel.buildRemoteOriginalMediaSource(
        item,
        collectionId: widget.viewModel.currentCollectionId.value,
        width: widget.viewModel.mediaPrefs.effectiveRemoteCoverWidth,
      ),
      fixedHeight: tileHeight,
      tags: widget.viewModel.itemTagsOf(item),
      onEditTags: () => showMediaItemTagDialog(
        context: context,
        viewModel: widget.viewModel,
        item: item,
      ),
      resumeSource: (fullSource?.isNotEmpty ?? false) ? fullSource : null,
      showOverlay: widget.viewModel.showMediaOverlay.value,
      // 远程条目由节点批量确认存在性，结论同样走 checkItemLost 的缓存
      isLost: widget.viewModel.checkItemLost(item),
      coverLoading: widget.viewModel.isItemCoverGenerating(
        item,
        collectionId: widget.collectionId,
      ),
      onTap: () async {
        final handled = await openMediaNovel(
          context,
          item,
          collectionId: widget.collectionId,
          mediaLibrary: widget.viewModel,
        );
        if (!handled) widget.onOpenViewer(globalIndex);
      },
      onRequestScrubFrames: (isVideo && !widget.isRemote)
          ? () => widget.viewModel.getVideoScrubFrames(item.filePath)
          : null,
      // 远程音频：widget.source 已经是 mode=cover URL，onRequestAudioCover 置 null
      // 令 _displaySource 直接返回 source，无需额外异步；本地音频走 ffmpeg 提取路径。
      onRequestAudioCover: isAudio
          ? (widget.isRemote ? null : () => widget.viewModel.getAudioCoverSource(item.filePath))
          : null,
      onOpenFolder: widget.isRemote ? null : () => widget.viewModel.openItemInFolder(item),
      onDeleteFile: widget.isRemote ? null : () => widget.onConfirmDelete(item),
      onDeleteNodeLocalFile: widget.isRemote
          ? () => widget.onConfirmDeleteNodeLocalFile?.call(item)
          : null,
      deleteNodeLocalFileLabel: widget.isRemote ? '删除节点本地文件' : null,
      // 移动端图片支持保存到相册（本地和远程均支持）
      onSaveToGallery: (PlatformUtil.isMobile && !isVideo && !isAudio && !isBook)
          ? () => saveToGallery(context, fullSource)
          : null,
      // 远程音视频的识别/翻译在节点执行，任务状态由全局任务坞轮询节点回传
      onRecognizeSubtitle: canSubtitle
          ? (language) => recognizeSubtitleAction(
              context,
              filePath: item.filePath,
              displayName: item.title,
              language: language,
              nodeId: remoteNodeId,
            )
          : null,
      // 翻译走同名 .srt，字幕还不存在时由动作内部提示"请先识别字幕"
      onTranslateSubtitle: canSubtitle
          ? () => translateSubtitleAction(
              context,
              filePath: item.filePath,
              displayName: item.title,
              nodeId: remoteNodeId,
            )
          : null,
    );

    if (!isHighlighted) return tile;
    // 高亮边框（主色 0.5 不透明度）
    return Stack(
      children: [
        tile,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: isHighlighted ? 1.0 : 0.0,
              duration: AppMotion.emphasis,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // 和卡片自己的圆角同源，否则高亮环会在角上露出缝隙
                  borderRadius: appMetrics.radiusCard,
                  border: Border.all(
                    color: AppSemantic.of(context).accent.withValues(alpha: 0.9),
                    width: appMetrics.strokeBold,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 带入场动画（淡入 + 向上滑入）的 tile 包装器。
  /// 每次 tile 首次插入 widget 树时，TweenAnimationBuilder 会从 0→1 播放一次。
  Widget _buildAnimatedTile(media_api.MediaItem item, int globalIndex, double colWidth) {
    return TweenAnimationBuilder<double>(
      key: ValueKey('anim_$globalIndex'),
      tween: Tween(begin: 0.0, end: 1.0),
      duration: AppMotion.emphasis,
      curve: AppMotion.decelerate,
      builder: (context, value, child) => Opacity(
        opacity: value.clamp(0.0, 1.0),
        child: Transform.translate(offset: Offset(0, AppMotion.travelLarge * (1 - value)), child: child),
      ),
      child: _buildTile(item, globalIndex, colWidth),
    );
  }

  void _resolveAspectRatio(String source, File file) async {
    try {
      final bytes = await file.openRead(0, 65536).expand((c) => c).toList();
      final bytesU8 = Uint8List.fromList(bytes);
      final codec = await ui.instantiateImageCodec(bytesU8);
      final frame = await codec.getNextFrame();
      final ar = frame.image.width / frame.image.height;
      frame.image.dispose();
      if (mounted && ar > 0 && !_aspectRatios.containsKey(source)) {
        setState(() => _aspectRatios[source] = ar.clamp(0.3, 3.0));
      }
    } catch (_) {}
  }

  /// 将图片保存到系统相册（支持本地路径和远程 HTTP URL）。
  static Future<void> saveToGallery(BuildContext context, String? source) async {
    if (source == null || source.isEmpty) return;
    // 最多请求 3 次权限
    const maxAttempts = 3;
    bool hasAccess = await Gal.hasAccess(toAlbum: true);
    for (int attempt = 0; !hasAccess && attempt < maxAttempts; attempt++) {
      hasAccess = await Gal.requestAccess(toAlbum: true);
      if (!hasAccess && attempt < maxAttempts - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    if (!hasAccess) {
      if (context.mounted) {
        AppFeedback.warning('没有相册写入权限，请在系统设置中手动授权');
      }
      return;
    }
    try {
      String localPath;
      File? tmpFile;
      if (source.startsWith('http')) {
        final resp = await http.get(Uri.parse(source)).timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200) {
          throw Exception('HTTP ${resp.statusCode}');
        }
        final tmpDir = await getTemporaryDirectory();
        // 保留原始扩展名，部分平台按扩展名识别图片格式
        final ext = source.split('?').first.split('.').last.toLowerCase();
        final validExt = ['jpg', 'jpeg', 'png', 'webp', 'gif'].contains(ext) ? ext : 'jpg';
        tmpFile = File(
          '${tmpDir.path}/slimeworks_img_${DateTime.now().millisecondsSinceEpoch}.$validExt',
        );
        await tmpFile.writeAsBytes(resp.bodyBytes);
        localPath = tmpFile.path;
      } else {
        localPath = source;
      }
      await Gal.putImage(localPath);
      tmpFile?.delete().ignore();
      if (context.mounted) {
        AppFeedback.success('已保存到相册');
      }
    } catch (e) {
      if (context.mounted) {
        AppFeedback.error('保存失败: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final crossAxisCount = widget.columnCount;
    final padding = AppTheme.metrics.kSpace12;
    final spacing = AppTheme.metrics.kSpace8;

    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final colWidth =
            (constraints.maxWidth - 2 * padding - (crossAxisCount - 1) * spacing) / crossAxisCount;
        final columns = _distributeColumns(colWidth);

        return NotificationListener<ScrollNotification>(
          // 非懒加载网格：滚动到底部附近时补下一批，绝不一次建出全部条目
          onNotification: _onScrollNotification,
          child: SingleChildScrollView(
            controller: _scrollController,
            padding: mobileContentPadding(context, EdgeInsets.all(padding)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int c = 0; c < crossAxisCount; c++) ...[
                  if (c > 0) SizedBox(width: spacing),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int i = 0; i < columns[c].length; i++) ...[
                          if (i > 0) SizedBox(height: spacing),
                          _buildAnimatedTile(
                            widget.items[columns[c][i]],
                            columns[c][i],
                            colWidth,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );

    return grid;
  }
}

/// 框选矩形绘制器，用于桌面端拖拽多选。
class SelectionBoxPainter extends CustomPainter {
  const SelectionBoxPainter({
    required this.start,
    required this.end,
    required this.color,
    required this.borderColor,
  });

  final Offset start;
  final Offset end;
  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromPoints(start, end);
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, fillPaint);
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = AppTheme.metrics.strokeThin;
    canvas.drawRect(rect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant SelectionBoxPainter oldDelegate) {
    return oldDelegate.start != start || oldDelegate.end != end;
  }
}
