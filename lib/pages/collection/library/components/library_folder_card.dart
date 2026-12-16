import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/pages/collection/picture/components/lost_badge.dart';
import 'package:slime_works/pages/collection/library/components/library_cover_decode_width.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_context_menu.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';

class LibraryFolderCard extends StatefulWidget {
  final NovelFolder folder;
  final NovelLibraryViewModel viewModel;
  final bool isSelected;
  final bool isSelecting;
  final VoidCallback onDoubleTap;
  final VoidCallback onLongPress;
  final VoidCallback onTap;

  /// 当前有书籍被拖拽悬停在此文件夹上
  final bool isBookHover;
  final bool isLost;

  const LibraryFolderCard({
    super.key,
    required this.folder,
    required this.viewModel,
    required this.isSelected,
    required this.isSelecting,
    required this.onDoubleTap,
    required this.onLongPress,
    required this.onTap,
    this.isBookHover = false,
    this.isLost = false,
  });

  @override
  State<LibraryFolderCard> createState() => _LibraryFolderCardState();
}

class _LibraryFolderCardState extends State<LibraryFolderCard> {
  bool _hovering = false;
  bool _isEditing = false;
  final GlobalKey<MediaCardContextMenuState> _menuKey =
      GlobalKey<MediaCardContextMenuState>();
  late TextEditingController _editController;
  late FocusNode _editFocusNode;

  /// data:image 解码缓存：悬停/父级重建时同一张内嵌封面不必反复 base64 解码；
  /// 复用同一份字节也让 Flutter 图片缓存命中（不再每次换新 key 重新解码）。
  String? _dataImagePath;
  Uint8List? _dataImageBytes;

  /// 九宫格单格封面：支持本地文件 / data URI / 远程按需 URL 三种来源。
  ///
  /// 存在性过滤已在 VM 的派生缓存层完成（后台批量检查），这里不再 existsSync；
  /// 解码/加载失败回退 null（该格显示空位底色）。每格只有几十像素宽，
  /// [cacheWidth] 按实际显示像素宽传入，不再写死 200。
  Widget? _buildGridCellCover(String path, int? cacheWidth) {
    try {
      if (path.startsWith('http://') || path.startsWith('https://')) {
        // 远程封面按需 URL：首见闪占位可接受，失败由 errorBuilder 回退空位
        return Image.network(
          path,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
      if (path.startsWith('data:image/')) {
        // 旧节点内嵌 base64（with_cover 缺省路径），保持离线可显示
        final bytes = _decodeDataImage(path);
        if (bytes == null) return null;
        return Image.memory(bytes, fit: BoxFit.cover, cacheWidth: cacheWidth);
      }
      return Image.file(File(path), fit: BoxFit.cover, cacheWidth: cacheWidth);
    } catch (_) {
      return null;
    }
  }

  /// 文件夹合成封面：本地缓存文件 / 远程节点缓存 URL；加载失败退回六宫格。
  Widget _buildCachedFolderCover(
    String path,
    int? cacheWidth,
    Widget fallback,
  ) {
    try {
      if (path.startsWith('http://') || path.startsWith('https://')) {
        return Image.network(
          path,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          errorBuilder: (_, _, _) => fallback,
        );
      }
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => fallback,
      );
    } catch (_) {
      return fallback;
    }
  }

  /// 解码并缓存 data:image 的字节（解析失败返回 null）。
  Uint8List? _decodeDataImage(String path) {
    if (_dataImagePath == path) return _dataImageBytes;
    final commaIndex = path.indexOf(',');
    if (commaIndex <= 0 || commaIndex >= path.length - 1) return null;
    try {
      final bytes = base64Decode(path.substring(commaIndex + 1));
      _dataImagePath = path;
      _dataImageBytes = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// 九宫格单格的解码宽度：按实际显示像素宽（逻辑宽 × DPR）计算，
  /// 再受用户配置的预览宽度上限约束（<=0 表示不限制）。
  int? _gridCellCacheWidth(
    BuildContext context,
    double cellLogicalWidth,
    num previewWidth,
  ) {
    return libraryCoverDecodeWidth(
      logicalWidth: cellLogicalWidth,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      previewWidth: previewWidth > 0 ? previewWidth : null,
      fallbackWidth: 200,
    );
  }

  @override
  void initState() {
    super.initState();
    _editController = TextEditingController();
    _editFocusNode = FocusNode();
    _editFocusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _editFocusNode.removeListener(_onFocusChange);
    _editController.dispose();
    _editFocusNode.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!_editFocusNode.hasFocus && _isEditing) {
      _saveRename();
    }
  }

  void _startEditing() {
    if (widget.isSelecting) return;
    setState(() {
      _isEditing = true;
      _editController.text = widget.folder.name;
    });
    // 延迟聚焦以确保TextField已构建
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editFocusNode.requestFocus();
      _editController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _editController.text.length,
      );
    });
  }

  void _saveRename() {
    final newName = _editController.text.trim();
    setState(() => _isEditing = false);
    if (newName.isNotEmpty && newName != widget.folder.name) {
      widget.viewModel.renameFolder(widget.folder.id, newName);
    }
  }

  void _onMenuAction(LibraryFolderMenuAction action) {
    switch (action) {
      case LibraryFolderMenuAction.rename:
        _afterMenuCloses(_showRenameDialog);
      case LibraryFolderMenuAction.select:
        widget.onLongPress();
      case LibraryFolderMenuAction.delete:
        _afterMenuCloses(_confirmDelete);
    }
  }

  void _afterMenuCloses(void Function(BuildContext) action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action(context);
    });
  }

  void _showRenameDialog(BuildContext ctx) {
    if (!ensurePrivateNameEditingAllowed(ctx)) return;
    final controller = TextEditingController(text: widget.folder.name);
    showDialog(
      context: ctx,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('重命名文件夹'),
        content: AppTextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '请输入文件夹名称',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => _doRename(dlgCtx, controller.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlgCtx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => _doRename(dlgCtx, controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  void _doRename(BuildContext dlgCtx, String name) {
    if (name.isEmpty) return;
    Navigator.pop(dlgCtx);
    widget.viewModel.renameFolder(widget.folder.id, name);
  }

  Future<void> _confirmDelete(BuildContext ctx) async {
    // null（X、Esc、遮罩、取消）与 false（仅删除文件夹）必须区分。
    final deleteWithNovels = await AppDialog.confirmDestructiveChoice(
      ctx,
      title: '删除文件夹',
      message: '是否同时删除文件夹内的所有书籍？删除后不可恢复。',
      secondaryLabel: '仅删除文件夹',
      destructiveLabel: '删除文件夹及书籍',
    );
    if (!ctx.mounted || deleteWithNovels == null) return;
    if (deleteWithNovels) {
      widget.viewModel.deleteFolderWithNovels(widget.folder.id);
    } else {
      widget.viewModel.deleteFolder(widget.folder.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final accent = s.accent;
    // 拖放目标/文件夹身份统一走 info 这一族，和拖拽浮影、幽灵占位同色
    final dropTint = s.info.color;
    final folderBookCount = widget.viewModel.getFolderNovelCount(
      widget.folder.id,
    );
    // 父级网格已经订阅了 coverCheckEpoch，会在后台检查完成后整体重建；
    // 这里只算一次封面列表，避免背景层/前景层各遍历一遍子树。
    final coverPaths = widget.viewModel.getFolderCovers(widget.folder.id);
    final cachedCoverPath = widget.viewModel.getFolderCoverCachePath(
      widget.folder.id,
    );
    final hasCover =
        !widget.isBookHover &&
        (cachedCoverPath != null || coverPaths.isNotEmpty);

    final card = GestureDetector(
      onTap: widget.isSelecting || _isEditing ? null : widget.onTap,
      // 移动端普通模式长按交给悬浮菜单；桌面与选择模式保留原多选手势。
      onLongPress: !_isEditing &&
              (widget.isSelecting || !mediaCardIsMobile)
          ? widget.onLongPress
          : null,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: appMetrics.radius8,
            side: widget.isSelected
                ? BorderSide(
                    color: accent,
                    width: AppTheme.metrics.strokeRegular,
                  )
                : widget.isBookHover
                ? BorderSide(
                    color: dropTint,
                    width: AppTheme.metrics.strokeRegular,
                  )
                : BorderSide.none,
          ),
          child: Stack(
            children: [
              // 背景渐变或封面图片
              Container(
                width: double.infinity,
                height: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: widget.isBookHover
                        ? [dropTint.withAlpha(60), dropTint.withAlpha(30)]
                        : [accent.withAlpha(40), accent.withAlpha(20)],
                  ),
                ),
                // Obx 只订阅隐私/伪封面开关；封面列表已在 build 顶层算好
                child: Obx(() {
                  // 保持对 epoch 的订阅：prefs 未注册时也要有依赖，避免空 Obx 抛错
                  widget.viewModel.coverCheckEpoch.value;
                  final prefs = getIt.isRegistered<MediaPrefsService>() ? getIt<MediaPrefsService>() : null;
                  final fakeOn = prefs?.fakeCover.value ?? false;
                  final privacyOn = prefs?.privacyMode.value ?? false;
                  final blurSigma = prefs?.privacyBlurSigma.value ?? 15.0;
                  final previewWidth = prefs?.localPreviewWidth.value ?? 480;
                  // 九宫格每格只有卡片宽度的 1/3：固定 200 会让每格多解码
                  // 2~4 倍像素，展开多个目录后显存占用与解码排队直接顶满帧预算。
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final cacheWidth = _gridCellCacheWidth(
                        context,
                        constraints.hasBoundedWidth
                            ? constraints.maxWidth / 3
                            : 0,
                        previewWidth,
                      );
                      final cachedCover =
                          widget.viewModel.getFolderCoverCachePath(
                        widget.folder.id,
                      );
                      if (hasCover || cachedCover != null) {
                        final cardCacheWidth = libraryCoverDecodeWidth(
                          logicalWidth: constraints.hasBoundedWidth
                              ? constraints.maxWidth
                              : 0,
                          devicePixelRatio: MediaQuery.devicePixelRatioOf(
                            context,
                          ),
                          previewWidth: previewWidth > 0 ? previewWidth : null,
                          fallbackWidth: 520,
                        );
                        final gridColumn = Column(
                          children: [
                            Expanded(
                              child: Row(
                                children: List.generate(3, (col) {
                                  final idx = col;
                                  if (idx < coverPaths.length) {
                                    final cell = _buildGridCellCover(
                                      coverPaths[idx],
                                      cacheWidth,
                                    );
                                    if (cell != null) {
                                      return Expanded(child: cell);
                                    }
                                  }
                                  return Expanded(
                                    child: Container(
                                      // 空位格用封面 chrome 的白洗在强调底上做混合
                                      color: Color.alphaBlend(
                                        s.onMedia.withAlpha(200),
                                        accent,
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                            Expanded(
                              child: Row(
                                children: List.generate(3, (col) {
                                  final idx = 3 + col;
                                  if (idx < coverPaths.length) {
                                    final cell = _buildGridCellCover(
                                      coverPaths[idx],
                                      cacheWidth,
                                    );
                                    if (cell != null) {
                                      return Expanded(child: cell);
                                    }
                                  }
                                  return Expanded(
                                    child: Container(
                                      // 空位格用封面 chrome 的白洗在强调底上做混合
                                      color: Color.alphaBlend(
                                        s.onMedia.withAlpha(200),
                                        accent,
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ],
                        );
                        final grid = Stack(
                          fit: StackFit.expand,
                          children: [
                            if (cachedCover != null)
                              _buildCachedFolderCover(
                                cachedCover,
                                cardCacheWidth,
                                gridColumn,
                              )
                            else
                              gridColumn,
                            Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  // 走 scrim 的色底，两个 alpha 只是这条渐变的起收
                                  colors: [
                                    s.scrim.withAlpha(100),
                                    s.scrim.withAlpha(180),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                        if (widget.isLost) {
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              grid,
                              Positioned(
                                left: AppTheme.metrics.kSpace8,
                                top: AppTheme.metrics.kSpace8,
                                child: LostBadge(),
                              ),
                            ],
                          );
                        }
                        // 伪封面：整块九宫格换成那张无害图片，真实封面连解码都不参与
                        if (fakeOn) return const FakeCover();
                        if (privacyOn) {
                          return ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                grid,
                                BackdropFilter(
                                  filter: ImageFilter.blur(
                                    sigmaX: blurSigma,
                                    sigmaY: blurSigma,
                                  ),
                                  child: Container(color: Colors.transparent),
                                ),
                                Center(
                                  child: Container(
                                    padding: EdgeInsets.all(
                                      AppTheme.metrics.kSpace6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: s.scrim.withAlpha(120),
                                      borderRadius: AppTheme.metrics.radius999,
                                    ),
                                    child: DrawIcon(
                                      StrokeIcons.lockOutline,
                                      size: AppTheme.metrics.iconSize16,
                                      // 锁徽标压在封面 blur 上的深色圆底里，白档不随主题反转
                                      color: s.onMediaSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return grid;
                      }
                      // Obx 的构建器必须返回 Widget，原来 IIFE 返回 null 的位置换成空占位
                      return const SizedBox.shrink();
                    },
                  );
                }),
              ),

              // 文件夹内容（图标+名称），使用Column居中
              Positioned.fill(
                child: Builder(
                  builder: (context) {
                    final foreground = widget.isBookHover
                        ? s.info.onContainer
                        : hasCover
                        ? s.onMedia
                        : s.textPrimary;
                    final secondaryForeground = widget.isBookHover
                        ? s.info.onContainer
                        : hasCover
                        ? s.onMediaSecondary
                        : s.textSecondary;
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // 文件夹图标：封面九宫格压在深色 scrim 上，无封面时跟随主题前景
                        DrawIcon(
                          StrokeIcons.folder,
                          size: scaleW(56),
                          color: foreground.withAlpha(220),
                        ),
                        SizedBox(height: appMetrics.kSpace8),
                        // 文件夹名称 / 拖放提示
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: appMetrics.kSpace8,
                          ),
                          child: _isEditing
                              ? AppTextField(
                                  controller: _editController,
                                  focusNode: _editFocusNode,
                                  textAlign: TextAlign.center,
                                  style: AppTextStyles.role(
                                    context,
                                    fontSize: appMetrics.fontSize11,
                                    weight: FontWeight.w600,
                                    // 底恒白，字就必须恒深：吃主题字色会在暗档变成白字白底
                                    color: s.onMediaInk,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    // 就地改名框恒为白底（压在封面上），不随主题反转
                                    fillColor: s.onMedia,
                                    border: OutlineInputBorder(
                                      borderRadius: appMetrics.radius4,
                                      borderSide: BorderSide.none,
                                    ),
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: appMetrics.kSpace4,
                                      vertical: appMetrics.kSpace4,
                                    ),
                                  ),
                                  onSubmitted: (_) => _saveRename(),
                                )
                              : GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.isSelecting || widget.isBookHover ? null : () {}, // 空handler阻止事件冒泡到外层
                                  onDoubleTap: widget.isSelecting || widget.isBookHover || privacyModeEnabled()
                                      ? null
                                      : _startEditing,
                                  child: PrivateText(
                                    widget.isBookHover ? '放入此文件夹' : widget.folder.name,
                                    style: AppTextStyles.role(
                                      context,
                                      fontSize: appMetrics.fontSize11,
                                      weight: FontWeight.w600,
                                      color: foreground,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                        ),
                        if (!_isEditing && !widget.isBookHover) ...[
                          SizedBox(height: appMetrics.kSpace4),
                          Text(
                            '$folderBookCount 本',
                            style: AppTextStyles.role(
                              context,
                              fontSize: appMetrics.fontSize9,
                              color: secondaryForeground.withAlpha(220),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),

              // Hover 右上角操作按钮（非选择模式）
              if (_hovering && !widget.isSelecting && !widget.isBookHover)
                Positioned(
                  top: appMetrics.kSpace4,
                  right: appMetrics.kSpace4,
                  child: Listener(
                    // 用 Listener 而非 GestureDetector，绕过 Draggable 的手势竞争
                    onPointerDown: (_) => _menuKey.currentState?.open(),
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: EdgeInsets.all(appMetrics.kSpace4),
                      decoration: BoxDecoration(
                        color: s.scrim.withAlpha(60),
                        shape: BoxShape.circle,
                      ),
                      child: DrawIcon(
                        StrokeIcons.moreVert,
                        // 圆盒是宽度族固定尺寸，符号也跟着走宽度族，否则字号滑杆一拉就顶出去
                        size: scaleW(13),
                        // 按钮底是封面之上的深色磨砂圈，图标走恒白 chrome
                        color: s.onMedia,
                      ),
                    ),
                  ),
                ),

              // 选中状态 overlay（右上角）
              if (widget.isSelecting)
                Positioned(
                  top: appMetrics.kSpace4 + scaleW(2),
                  right: appMetrics.kSpace4 + scaleW(2),
                  child: Container(
                    width: scaleW(22),
                    height: scaleW(22),
                    decoration: BoxDecoration(
                      color: widget.isSelected
                          ? s.accentSolid
                          : s.scrim.withAlpha(60),
                      shape: BoxShape.circle,
                      // 选中环压在封面 art 上，白环不随主题反转
                      border: Border.all(
                        color: s.onMedia,
                        width: AppTheme.metrics.strokeRegular,
                      ),
                    ),
                    child: widget.isSelected
                        // 勾压在强调底上，明暗两档要跟着反相
                        ? DrawIcon(
                            StrokeIcons.check,
                            size: scaleW(13),
                            color: s.accentOn,
                          )
                        : null,
                  ),
                ),

              // Hover 遮罩（封面图上的白色水洗提亮，不随主题反转）
              if (_hovering && !widget.isSelecting && !widget.isBookHover)
                Container(
                  decoration: BoxDecoration(color: s.onMedia.withAlpha(10)),
                ),

              // 拖放入文件夹时的半透明高亮遮罩
              if (widget.isBookHover)
                Container(
                  decoration: BoxDecoration(color: dropTint.withAlpha(20)),
                ),
            ],
          ),
        ),
      ),
    );
    return LibraryFolderContextMenu(
      menuKey: _menuKey,
      enabled: !widget.isSelecting && !_isEditing,
      onPreviewTap: widget.onTap,
      onAction: _onMenuAction,
      child: card,
    );
  }
}
