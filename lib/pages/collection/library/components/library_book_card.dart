import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/picture/components/lost_badge.dart';
import 'package:slime_works/pages/collection/library/components/library_cover_decode_width.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_works/pages/novel_reader/novel_reader_page.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';

Future<void> openLibraryNovel(
  BuildContext context,
  NovelLibraryViewModel viewModel,
  NovelMetadata metadata, {
  /// 搜索页等不在 ShellRoute 内容区里的页面会传 true：
  /// 这类页面本身挂在根 Navigator 上，本机阅读器也必须压到它上面才看得见。
  bool useRootNavigator = false,
}) async {
  if (viewModel.isRemoteNovel(metadata.id)) {
    // 桌面端与移动端统一走**全屏页面**。
    // 旧实现桌面端用 showDialog 弹窗，导致同一本书「本机打开是全屏阅读器、
    // 远程打开是个弹窗」，功能与观感都不一致（用户明确要求无感）。
    // 弹窗里还缺目录/沉浸/侧滑等能力，长期看只能废弃。
    final nodeId = viewModel.getRemoteNodeId(metadata.id);
    final nodeName = viewModel.getNovelNodeName(metadata.id);
    if (nodeId == null || nodeName == null) return;
    final s = AppSemantic.of(context);
    await Navigator.of(context, rootNavigator: true)
        .push(
          PageRouteBuilder<void>(
            // 页面转场：进场 slow、退场取相邻的 base 一档
            transitionDuration: AppMotion.slow,
            reverseTransitionDuration: AppMotion.base,
            pageBuilder: (_, _, _) => RemoteNovelReaderPage(
              metadata: metadata,
              nodeId: nodeId,
              nodeName: nodeName,
              onFavoriteChanged: viewModel.refreshRemoteNovels,
            ),
            transitionsBuilder: (_, animation, _, child) {
              final curved = CurvedAnimation(
                parent: animation,
                curve: AppMotion.decelerate,
              );
              return Stack(
                children: [
                  FadeTransition(
                    opacity: Tween<double>(begin: 0, end: 0.22).animate(curved),
                    child: Container(color: s.scrim),
                  ),
                  ScaleTransition(
                    scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
                    child: FadeTransition(opacity: curved, child: child),
                  ),
                ],
              );
            },
          ),
        )
        .whenComplete(viewModel.refreshRemoteNovels);
    return;
  }
  if (useRootNavigator) {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(builder: (_) => NovelReaderPage(novel: metadata)),
    );
    await viewModel.loadNovels();
    return;
  }
  await NovelReaderRoute($extra: metadata).push<void>(context);
  await viewModel.loadNovels();
}

class LibraryBookCard extends StatefulWidget {
  final NovelMetadata metadata;
  final NovelLibraryViewModel viewModel;
  final bool isSelected;
  final bool isSelecting;
  final bool isLost;

  const LibraryBookCard({
    super.key,
    required this.metadata,
    required this.viewModel,
    this.isSelected = false,
    this.isSelecting = false,
    this.isLost = false,
  });

  @override
  State<LibraryBookCard> createState() => _LibraryBookCardState();
}

class _LibraryBookCardState extends State<LibraryBookCard> {
  bool _hovering = false;

  /// data:image 解码缓存：父级重建/悬停切换时避免重复 base64 解码；
  /// 复用同一份字节才能让 Flutter 图片缓存命中（否则每次都是新 key 重解码）。
  String? _dataImagePath;
  Uint8List? _dataImageBytes;

  Uint8List? _decodeDataImage(String coverPath) {
    if (_dataImagePath == coverPath) return _dataImageBytes;
    final commaIndex = coverPath.indexOf(',');
    if (commaIndex <= 0 || commaIndex >= coverPath.length - 1) return null;
    try {
      final bytes = base64Decode(coverPath.substring(commaIndex + 1));
      _dataImagePath = coverPath;
      _dataImageBytes = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  void _onTagTap(String tag) {
    widget.viewModel.filterBySingleTag(tag);
  }

  void _onTap() {
    if (widget.isSelecting) {
      widget.viewModel.toggleSelection(widget.metadata.id);
      return;
    }
    openLibraryNovel(context, widget.viewModel, widget.metadata);
  }

  void _onLongPress() {
    if (!widget.isSelecting) {
      widget.viewModel.enterSelection(widget.metadata.id);
    }
  }

  /// 封面上的磨砂底。
  ///
  /// BackdropFilter 需要读回整块画面，卡片一多就是「每张卡 4 次模糊」，
  /// 打开大目录时直接吃掉 GPU 帧预算。这里只在鼠标悬停的那一张卡上启用模糊，
  /// 其余状态退回半透明水洗，观感接近但开销小一个数量级。
  Widget _glass({
    required Widget child,
    required BorderRadius borderRadius,
    double sigma = AppGlass.blurSoft,
  }) {
    if (!_hovering) {
      return ClipRRect(borderRadius: borderRadius, child: child);
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: child,
      ),
    );
  }

  // ── 右键菜单 ──────────────────────────────────────────────────────────────

  void _showContextMenu(BuildContext ctx, Offset globalPos) async {
    // 将全局坐标转换到 Overlay 的局部坐标系，避免全局缩放等变换导致偏移
    final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox;
    final localPos = overlay.globalToLocal(globalPos);
    final overlaySize = overlay.size;
    final meta = widget.metadata;
    final result = await showMenu<String>(
      context: ctx,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(localPos.dx, localPos.dy, 1, 1),
        Offset.zero & overlaySize,
      ),
      items: [
        GlassMenuItem<String>(
          value: 'info',
          label: '书籍信息',
          icon: StrokeIcons.infoOutline,
        ),
        GlassMenuItem<String>(
          value: 'rename',
          label: '重命名',
          icon: StrokeIcons.edit,
        ),
        GlassMenuItem<String>(
          value: 'cover',
          label: '编辑封面',
          icon: StrokeIcons.image,
        ),
        GlassMenuItem<String>(
          value: 'favorite',
          label: meta.isFavorite ? '取消收藏' : '加入收藏',
          icon: meta.isFavorite ? StrokeIcons.star : StrokeIcons.starBorder,
        ),
        GlassMenuItem<String>(
          value: 'move',
          label: '移动到文件夹',
          icon: StrokeIcons.driveFileMove,
        ),
        const PopupMenuDivider(),
        GlassMenuItem<String>(
          value: 'delete',
          label: '删除',
          icon: StrokeIcons.deleteOutline,
          destructive: true,
        ),
      ],
    );
    if (!ctx.mounted) return;
    switch (result) {
      case 'info':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showInfoDialog(context);
        });
        break;
      case 'rename':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _showRenameDialog(context);
        });
        break;
      case 'cover':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _pickAndSetCover(context);
        });
        break;
      case 'favorite':
        await widget.viewModel.toggleFavorite(widget.metadata.id);
        break;
      case 'move':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (ctx.mounted) _showMoveFolderDialog(ctx);
        });
        break;
      case 'delete':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (ctx.mounted) _confirmDelete(ctx);
        });
        break;
    }
  }

  void _showRenameDialog(BuildContext ctx) {
    if (!ensurePrivateNameEditingAllowed(ctx)) return;
    final controller = TextEditingController(text: widget.metadata.title);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx2) => AlertDialog(
        title: const Text('重命名书籍'),
        content: AppTextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入新的书名'),
          onSubmitted: (_) async {
            final title = controller.text.trim();
            if (ctx2.mounted) Navigator.of(ctx2).pop();
            await widget.viewModel.renameNovel(widget.metadata.id, title);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx2).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              final title = controller.text.trim();
              if (ctx2.mounted) Navigator.of(ctx2).pop();
              await widget.viewModel.renameNovel(widget.metadata.id, title);
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  void _showMoveFolderDialog(BuildContext ctx) async {
    final vm = widget.viewModel;
    final currentFolderId = widget.metadata.folderId;
    // 如果当前在文件夹内，显示该文件夹的子文件夹；否则显示所有顶级文件夹
    final contextFolderId = vm.currentFolderId.value;
    final List<NovelFolder> foldersToShow = contextFolderId != null
        ? vm.getChildFolders(contextFolderId)
        : vm.folders.where((f) => f.parentId == null).toList();

    if (!mounted) return;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx2) => SimpleDialog(
        title: const Text('移动到文件夹'),
        children: [
          if (currentFolderId != null)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx2).pop('__ROOT__'),
              child: Row(
                children: [
                  DrawIcon(StrokeIcons.home),
                  SizedBox(width: AppTheme.metrics.kSpace8),
                  const Text('移回根目录'),
                ],
              ),
            ),
          ...foldersToShow
              .where((f) => f.id != currentFolderId)
              .map(
                (f) => SimpleDialogOption(
                  onPressed: () => Navigator.of(ctx2).pop(f.id),
                  child: Row(
                    children: [
                      DrawIcon(StrokeIcons.folder),
                      SizedBox(width: AppTheme.metrics.kSpace8),
                      PrivateText(f.name),
                    ],
                  ),
                ),
              ),
          if (foldersToShow.where((f) => f.id != currentFolderId).isEmpty &&
              currentFolderId == null)
            SimpleDialogOption(
              child: Text(
                '暂无文件夹',
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize13,
                  color: AppSemantic.of(context).textTertiary,
                ),
              ),
            ),
        ],
      ),
    );
    if (result == null) return;
    await vm.moveNovelToFolder(
      widget.metadata.id,
      result == '__ROOT__' ? null : result,
    );
  }

  void _confirmDelete(BuildContext ctx) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx2) => AlertDialog(
        title: const Text('删除书籍'),
        content: Text(
          privacyModeEnabled()
              ? '确定要删除这本《$kPrivacyHiddenText》吗？'
              : '确定要删除《${widget.metadata.title}》吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx2).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: AppSemantic.of(context).danger.color,
            ),
            onPressed: () {
              Navigator.of(ctx2).pop();
              widget.viewModel.deleteNovel(widget.metadata.id);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  // ── 编辑封面 ───────────────────────────────────────────────────────────────

  Future<void> _pickAndSetCover(BuildContext ctx) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null) return;
    await widget.viewModel.updateNovelCover(widget.metadata.id, path);
  }

  // ── 书籍信息弹层 ───────────────────────────────────────────────────────────

  void _showInfoDialog(BuildContext ctx) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (dlgCtx) => LibraryBookInfoDialog(
        metadata: widget.metadata,
        viewModel: widget.viewModel,
      ),
    );
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    // 卡片所有动效都由 hover 驱动，属反馈类，只允许取 ≤160ms 那一档
    const dur = AppMotion.fast;
    const curve = AppMotion.decelerate;

    return AnimatedScale(
      scale: _hovering ? 1.03 : 1.0,
      duration: dur,
      curve: curve,
      child: Card(
        elevation: _hovering ? 4 : 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: appMetrics.radius8,
          side: widget.isSelected
              ? BorderSide(color: s.accent, width: 2)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: _onTap,
          onLongPress: _onLongPress,
          onSecondaryTapDown: (d) =>
              _showContextMenu(context, d.globalPosition),
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovering = true),
            onExit: (_) => setState(() => _hovering = false),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(color: s.hairline),
              child: Stack(
                children: [
                  // 封面作为整个卡片背景
                  if (widget.metadata.coverPath != null)
                    _buildCoverImage()
                  else
                    _buildDefaultCover(),

                  // 格式标签（右上角磨砂玻璃，hover 时缩放淡入）
                  if (!widget.isSelecting)
                    Positioned(
                      top: scaleW(8),
                      right: scaleW(8),
                      child: AnimatedOpacity(
                        opacity: _hovering ? 1.0 : 0.7,
                        duration: dur,
                        curve: curve,
                        child: AnimatedScale(
                          scale: _hovering ? 1.0 : 0.85,
                          duration: dur,
                          curve: curve,
                          child: _glass(
                            borderRadius: appMetrics.radius12,
                            child: Row(
                              spacing: appMetrics.kSpace2,
                              children: [
                                Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: scaleW(8),
                                    vertical: scaleW(4),
                                  ),
                                  color: _hovering
                                      ? s.scrim.withAlpha(120)
                                      : s.scrim.withAlpha(84),
                                  child: Text(
                                    formatFileSize(widget.metadata.fileSize),
                                    // 压在封面 art 上的白字，明暗两档都不反转
                                    style: AppTextStyles.role(
                                      context,
                                      fontSize: appMetrics.fontSize9,
                                      weight: FontWeight.bold,
                                      color: s.onMedia,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: scaleW(8),
                                    vertical: scaleW(4),
                                  ),
                                  color: _hovering
                                      ? s.scrim.withAlpha(120)
                                      : s.scrim.withAlpha(84),
                                  child: Text(
                                    widget.metadata.format.name.toUpperCase(),
                                    // 同为封面 art 上的恒白 chrome
                                    style: AppTextStyles.role(
                                      context,
                                      fontSize: appMetrics.fontSize9,
                                      weight: FontWeight.bold,
                                      color: s.onMedia,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // 收藏图标（左上角）
                  if (!widget.isSelecting)
                    Positioned(
                      top: scaleW(8),
                      left: scaleW(8),
                      child: AnimatedOpacity(
                        opacity: (_hovering || PlatformUtil.isMobile)
                            ? 1.0
                            : (widget.metadata.isFavorite ? 0.9 : 0.0),
                        duration: dur,
                        curve: curve,
                        child: AnimatedScale(
                          scale: (_hovering || PlatformUtil.isMobile)
                              ? 1.0
                              : 0.7,
                          duration: dur,
                          curve: curve,
                          child: GestureDetector(
                            onTap: () => widget.viewModel.toggleFavorite(
                              widget.metadata.id,
                            ),
                            child: _glass(
                              borderRadius: appMetrics.radius12,
                              sigma: AppGlass.blurFeather,
                              child: Container(
                                padding: EdgeInsets.all(scaleW(4)),
                                color: _hovering
                                    ? s.scrim.withAlpha(150)
                                    : Colors.transparent,
                                child: DrawIcon(
                                  widget.metadata.isFavorite
                                      ? StrokeIcons.star
                                      : StrokeIcons.starBorder,
                                  color: widget.metadata.isFavorite
                                      ? s.warning.color
                                      : s.onMediaSecondary,
                                  size: scaleW(16),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: AnimatedContainer(
                      duration: dur,
                      curve: curve,
                      height: _hovering ? scaleW(145) : scaleW(95),
                      clipBehavior: Clip.none,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // 标签展示（进度条上方，前5个）
                          Positioned(
                            top: 0,
                            left: scaleW(8),
                            right: scaleW(8),
                            child: Align(
                              alignment: Alignment.topRight,
                              child: _glass(
                                borderRadius: appMetrics.radius12,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: scaleW(6),
                                    vertical: scaleW(2),
                                  ),
                                  decoration: BoxDecoration(
                                    color: _hovering
                                        ? s.scrim.withAlpha(120)
                                        : s.scrim.withAlpha(89),
                                    borderRadius: appMetrics.radius12,
                                  ),
                                  child: Obx(() {
                                    final chapterCount = widget.viewModel
                                        .getNovelChapterCount(
                                          widget.metadata.id,
                                        );
                                    final displayTags = <String>[
                                      ...widget.metadata.tags.take(3),
                                      '章节 ${chapterCount ?? '--'}',
                                    ];

                                    return Wrap(
                                      spacing: scaleW(4),
                                      runSpacing: scaleW(2),
                                      alignment: WrapAlignment.end,
                                      children: displayTags
                                          .map(
                                            (tag) => GestureDetector(
                                              onTap: tag.startsWith('章节 ')
                                                  ? null
                                                  : () => _onTagTap(tag),
                                              child: Container(
                                                padding: EdgeInsets.symmetric(
                                                  horizontal: scaleW(5),
                                                  vertical: scaleW(1),
                                                ),
                                                decoration: BoxDecoration(
                                                  // 标签药丸底：封面上的白色水洗，alpha 沿用原值
                                                  color: s.onMedia.withAlpha(
                                                    40,
                                                  ),
                                                  borderRadius:
                                                      appMetrics.radius8,
                                                ),
                                                child: Text(
                                                  tag,
                                                  style: AppTextStyles.role(
                                                    context,
                                                    fontSize:
                                                        appMetrics.fontSize9,
                                                    weight: FontWeight.w500,
                                                    color: s.onMedia,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          )
                                          .toList(growable: false),
                                    );
                                  }),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 底部磨砂栏：hover 时通过高度动画展开 + 模糊渐清晰
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _glass(
                      borderRadius: BorderRadius.only(
                        bottomLeft: appMetrics.radius8.bottomLeft,
                        bottomRight: appMetrics.radius8.bottomRight,
                      ),
                      sigma: AppGlass.blurTrace,
                      child: AnimatedContainer(
                        duration: dur,
                        curve: curve,
                        height: _hovering ? scaleW(120) : scaleW(70),
                        color: _hovering
                            ? s.scrim.withAlpha(120)
                            : s.scrim.withAlpha(89),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            // 阅读进度条
                            if (widget.metadata.progress > 0)
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: SizedBox(
                                  height: scaleW(4),
                                  child: LinearProgressIndicator(
                                    value: widget.metadata.progress,
                                    backgroundColor: s.scrim.withAlpha(38),
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      s.success.color.withAlpha(180),
                                    ),
                                  ),
                                ),
                              ),

                            // 标题和作者
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: AnimatedSlide(
                                offset: _hovering
                                    ? Offset.zero
                                    : const Offset(0, 0.05),
                                duration: dur,
                                curve: curve,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: scaleW(8),
                                    vertical: scaleW(8),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      PrivateText(
                                        widget.metadata.title,
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: appMetrics.fontSize13,
                                          weight: FontWeight.bold,
                                          color: s.onMedia,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      SizedBox(height: scaleW(4)),
                                      PrivateText(
                                        widget.metadata.author ?? '',
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: appMetrics.fontSize11,
                                          color: s.onMediaSecondary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (widget.viewModel.isRemoteNovel(
                                        widget.metadata.id,
                                      )) ...[
                                        SizedBox(height: scaleW(4)),
                                        PrivateText(
                                          '节点: ${widget.viewModel.getNovelNodeName(widget.metadata.id) ?? '未知'}',
                                          // 远程节点属提示类，走 info 而不是随手挑一个浅蓝
                                          style: AppTextStyles.role(
                                            context,
                                            fontSize: appMetrics.fontSize9,
                                            color: s.info.color,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),

                            // 额外信息（进度/格式），hover 时淡入滑入
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: AnimatedOpacity(
                                opacity: _hovering ? 1.0 : 0.0,
                                duration: dur,
                                curve: curve,
                                child: AnimatedSlide(
                                  offset: _hovering
                                      ? Offset.zero
                                      : const Offset(0, 0.3),
                                  duration: dur,
                                  curve: curve,
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: scaleW(8),
                                      vertical: scaleW(4),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: scaleW(6),
                                            vertical: scaleW(2),
                                          ),
                                          decoration: BoxDecoration(
                                            // 同理：封面磨砂栏上的白色水洗小底
                                            color: s.onMedia.withAlpha(20),
                                            borderRadius: appMetrics.radius10,
                                          ),
                                          child: Text(
                                            widget.metadata.format.toString(),
                                            style: AppTextStyles.role(
                                              context,
                                              fontSize: appMetrics.fontSize11,
                                              color: s.onMediaSecondary,
                                            ),
                                          ),
                                        ),
                                        SizedBox(width: scaleW(8)),
                                        if (widget.metadata.progress > 0)
                                          Flexible(
                                            child: Text(
                                              '${(widget.metadata.progress * 100).toStringAsFixed(0)}% 阅读',
                                              style: AppTextStyles.role(
                                                context,
                                                fontSize: appMetrics.fontSize11,
                                                color: s.onMediaSecondary,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // 选中状态 overlay（右上角）
                            if (widget.isSelecting)
                              Positioned(
                                top: scaleW(6),
                                right: scaleW(6),
                                child: Container(
                                  width: scaleW(22),
                                  height: scaleW(22),
                                  decoration: BoxDecoration(
                                    color: widget.isSelected
                                        ? s.accentSolid
                                        : s.scrim.withAlpha(60),
                                    shape: BoxShape.circle,
                                    // 选中圆点压在封面 art 上，那圈白环不随主题反转
                                    border: Border.all(
                                      color: s.onMedia,
                                      width: AppTheme.metrics.strokeRegular,
                                    ),
                                  ),
                                  child: widget.isSelected
                                      ? DrawIcon(
                                          StrokeIcons.check,
                                          size: scaleW(13),
                                          color: s.accentOn,
                                        )
                                      : null,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 封面区：伪封面 > 隐私高斯模糊 > 真实封面
  ///
  /// 整块包在 Obx 里，隐私模式/伪封面任一开关一切换这里就重绘，不用等整个网格重建。
  Widget _buildCoverImage() => Obx(_coverImage);

  Widget _coverImage() {
    // 偏好项必须在任何提前 return 之前读一遍：Obx 本次构建没读到一个 Rx 会直接抛
    // "improper use of Obx"，丢失封面那条分支正好一个都不读。
    final prefs = getIt.isRegistered<MediaPrefsService>() ? getIt<MediaPrefsService>() : null;
    final fakeOn = prefs?.fakeCover.value ?? false;
    final privacyOn = prefs?.privacyMode.value ?? false;
    final blurSigma = prefs?.privacyBlurSigma.value ?? 15.0;
    // 预览宽度是解码上限，实际宽度再按卡片尺寸和 DPR 收敛。
    final previewWidth = prefs?.localPreviewWidth.value ?? 480;
    if (widget.isLost && widget.metadata.coverPath != null) {
      return Positioned.fill(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildDefaultCover(privacyOn: privacyOn),
            Positioned(
              left: AppTheme.metrics.kSpace8,
              top: AppTheme.metrics.kSpace8,
              child: LostBadge(),
            ),
          ],
        ),
      );
    }
    // 伪封面排在真实封面之前：直接换成那张无害图片，真实封面连解码都不参与
    if (fakeOn && widget.metadata.coverPath != null) {
      return Positioned.fill(child: const FakeCover());
    }
    // 隐私模式直接不构建真实图片：仅在视觉上模糊仍会发起网络/磁盘读取，
    // 且图片缓存、语义树和截图里可能留下原文。
    if (privacyOn) {
      return Positioned.fill(child: _buildDefaultCover(privacyOn: true));
    }
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cacheWidth = libraryCoverDecodeWidth(
            logicalWidth: constraints.maxWidth,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            previewWidth: previewWidth,
          );
          return _buildCoverContent(
            context,
            cacheWidth,
            privacyOn: privacyOn,
            blurSigma: blurSigma,
          );
        },
      ),
    );
  }

  Widget _buildCoverContent(
    BuildContext context,
    int? cacheWidth, {
    required bool privacyOn,
    required double blurSigma,
  }) {
    try {
      final coverPath = widget.metadata.coverPath;
      Widget coverWidget;
      if (coverPath != null && coverPath.startsWith('data:image/')) {
        final bytes = _decodeDataImage(coverPath);
        if (bytes != null) {
          coverWidget = ClipRect(
            child: AnimatedScale(
              scale: _hovering ? 1.08 : 1.0,
              duration: AppMotion.fast,
              curve: AppMotion.decelerate,
              child: Hero(
                tag: 'book_cover_${widget.metadata.id}',
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  cacheWidth: cacheWidth,
                ),
              ),
            ),
          );
        } else {
          coverWidget = _buildDefaultCover();
        }
      } else if (coverPath != null &&
          (coverPath.startsWith('http://') ||
              coverPath.startsWith('https://'))) {
        // 远程封面按需 URL（with_cover=false 后不再内嵌 base64）：
        // 流式加载，首见闪占位可接受；失败回退默认封面
        coverWidget = ClipRect(
          child: AnimatedScale(
            scale: _hovering ? 1.08 : 1.0,
            duration: AppMotion.fast,
            curve: AppMotion.decelerate,
            child: Hero(
              tag: 'book_cover_${widget.metadata.id}',
              child: Image.network(
                coverPath,
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                errorBuilder: (_, _, _) => _buildDefaultCover(),
              ),
            ),
          ),
        );
      } else if (widget.metadata.coverPath != null) {
        final file = File(widget.metadata.coverPath!);
        // 不再在 build 里同步 existsSync/stat：大目录滚动时每张卡每次重建都做
        // 一次文件系统调用，SMB/iCloud 路径上会直接卡住 UI 线程。
        // 缺失文件交给 errorBuilder 兜底。
        coverWidget = ClipRect(
          child: AnimatedScale(
            scale: _hovering ? 1.08 : 1.0,
            duration: AppMotion.fast,
            curve: AppMotion.decelerate,
            child: Hero(
              tag: 'book_cover_${widget.metadata.id}',
              child: Image.file(
                file,
                key: ValueKey(file.path),
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                errorBuilder: (_, _, _) => _buildDefaultCover(),
              ),
            ),
          ),
        );
      } else {
        coverWidget = _buildDefaultCover();
      }

      if (privacyOn && widget.metadata.coverPath != null) {
        return Stack(
          fit: StackFit.expand,
          children: [
            coverWidget,
            ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: Container(color: Colors.transparent),
              ),
            ),
            Center(
              child: Container(
                padding: EdgeInsets.all(AppTheme.metrics.kSpace6),
                decoration: BoxDecoration(
                  color: AppSemantic.of(context).scrim.withAlpha(120),
                  borderRadius: AppTheme.metrics.radius999,
                ),
                child: DrawIcon(
                  StrokeIcons.lockOutline,
                  size: AppTheme.metrics.iconSize16,
                  // 隐私锁徽标压在封面 blur 之上的深色圆底里，白字档同理不反转
                  color: AppSemantic.of(context).onMediaSecondary,
                ),
              ),
            ),
          ],
        );
      }
      return coverWidget;
    } catch (_) {}
    return _buildDefaultCover();
  }

  Widget _buildDefaultCover({bool privacyOn = false}) {
    return Hero(
      tag: 'book_cover_${widget.metadata.id}',
      child: NovelTextCover(
        title: privacyOn ? '' : widget.metadata.title,
        fontSize: scaleW(64),
      ),
    );
  }
}
