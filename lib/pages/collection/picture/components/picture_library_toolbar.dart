import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/window/desktop_head.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 图片库操作工具栏。
///
/// 在桌面端放置于 [ScreenChromeData.toolbar]（右侧），
/// 移动端同样放置于 [ScreenChromeData.toolbar]（AppBar 下方第二行）。
///
/// 当 [columnCount] 非 null 时表示处于移动端详情模式，
/// 工具栏会额外显示列数调节按钮和资源排序按钮。
/// 桌面端此二控件已由 `_buildActionBar` 的 `leading` 区域负责，
/// 因此传入 null 以避免重复。
class PictureLibraryToolbar extends StatelessWidget {
  const PictureLibraryToolbar({
    super.key,
    required this.viewModel,
    required this.onCreateFolder,
    required this.onScanFolder,
    required this.onImportFolder,
    required this.onRescanCollection,
    required this.onRescanCovers,
    required this.onRefresh,
    required this.onClearLibrary,
    required this.onCreateSmartFolder,
    this.columnCount,
    this.onColumnDecrement,
    this.onColumnIncrement,
    this.onUpload,
  });

  final MediaLibraryViewModel viewModel;
  final VoidCallback onCreateFolder;
  final VoidCallback onScanFolder;
  final VoidCallback onImportFolder;
  final VoidCallback onRescanCollection;
  /// [force] = true 表示覆盖模式（长按触发）：已有的封面也重新生成。
  final void Function({bool force}) onRescanCovers;
  final VoidCallback onRefresh;
  final VoidCallback onClearLibrary;
  final VoidCallback onCreateSmartFolder;

  /// 移动端详情模式当前列数；null 表示桌面模式（不显示列数控件）。
  final int? columnCount;

  /// 列数减少回调（移动端详情模式）。
  final VoidCallback? onColumnDecrement;

  /// 列数增加回调（移动端详情模式）。
  final VoidCallback? onColumnIncrement;

  /// 移动端远程集合详情模式：上传文件到当前集合。
  final VoidCallback? onUpload;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final s = AppSemantic.of(context);
      final isScanning = viewModel.isScanning.value;
      final statusText = viewModel.scanStatusText.value;
      final inDetail = viewModel.isInDetail;
      // 当前浏览/详情上下文所处的软链根文件夹 ID（不在软链内为 null）
      final linkRootId = viewModel.mediaLinkRootForContext;
      final thumbProgress = viewModel.thumbProgress.value;
      final remoteThumbProgress = viewModel.remoteThumbProgress.value;
      // columnCount 非 null 表示移动端，需要在 toolbar 中显示列数 + 排序
      final showMobileDetailControls = columnCount != null && inDetail;
      final showMobileBrowseSortControl = columnCount != null && !inDetail;

      return Align(
        alignment: Alignment.centerRight,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AppTheme.metrics.kSpace8,
              children: [
                // 扫描进度（opacity 不增删节点，避免 AX tree 闪烁）
                if (statusText.isNotEmpty)
                  AnimatedOpacity(
                    opacity: isScanning ? 1.0 : 0.0,
                    duration: AppMotion.fast,
                    child: IgnorePointer(
                      ignoring: !isScanning,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: AppTheme.metrics.kSpace8,
                        children: [
                          SizedBox(
                            width: AppTheme.metrics.kSpace20,
                            height: AppTheme.metrics.kSpace20,
                            child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
                          ),
                          Text(
                            statusText.isNotEmpty ? statusText : ' ',
                            style: AppTextStyles.role(
                              context,
                              fontSize: AppTheme.metrics.fontSize12,
                              color: s.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // 缩略图生成进度：悬停时显示取消按钮；暂停后显示恢复入口
                if (thumbProgress != null)
                  _ThumbProgressIndicator(
                    progress: thumbProgress,
                    onCancel: viewModel.cancelThumbGeneration,
                  )
                // 远程节点缩略图生成进度：任务在节点端执行，客户端仅展示进度
                else if (remoteThumbProgress != null)
                  _ThumbProgressIndicator(progress: remoteThumbProgress)
                else if (viewModel.thumbGenerationPaused.value)
                  _ThumbPausedIndicator(onResume: viewModel.resumeThumbGeneration),
                // 搜索：浏览模式深度搜索当前层级；详情模式按文件名过滤资源列表
                _LibrarySearchField(
                  viewModel: viewModel,
                  hintText: inDetail ? '搜索资源文件名' : '搜索文件夹/集合/资源',
                ),
                // 标签候选来自整张标签表；浏览层筛集合与递归文件夹，详情层筛媒体。
                _LibraryTagFilter(viewModel: viewModel),
                // 「原路径软链」文件夹：顶栏增量重扫当前所在的软链根（磁盘 ↔ 库同步 + 封面重生成）
                if (!isScanning && linkRootId != null)
                  Tooltip(
                    message: '重新扫描软链源目录（增量同步新增/删除的文件与文件夹）',
                    child: DesktopHeadToolsButton(
                      icon: DrawIcon(StrokeIcons.link),
                      size: AppTheme.metrics.kSpace40,
                      onTap: () => viewModel.rescanMediaLinkFolder(linkRootId),
                    ),
                  ),
                // 浏览模式：图书馆操作按钮
                if (!isScanning && !inDetail)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppTheme.metrics.kSpace8,
                    children: [
                      Tooltip(
                        message: '新建文件夹',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.createNewFolder),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onCreateFolder,
                        ),
                      ),
                      Tooltip(
                        message: '重新扫描封面（长按 = 覆盖重生成）',
                        child: GestureDetector(
                          // 长按 = 覆盖模式；两者重复触发由 screen 侧按时间戳去抖，
                          // 这里不需要自己维护状态（本组件是 Stateless）
                          onLongPress: () => onRescanCovers(force: true),
                          child: DesktopHeadToolsButton(
                            icon: DrawIcon(StrokeIcons.autorenew),
                            size: AppTheme.metrics.kSpace40,
                            onTap: () => onRescanCovers(force: false),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: '扫描文件夹',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.travelExplore),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onScanFolder,
                        ),
                      ),
                      Tooltip(
                        message: '导入文件夹',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.folderOpen),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onImportFolder,
                        ),
                      ),
                      Tooltip(
                        message: inDetail
                            ? '重新扫描当前集合目录（增量同步新增/删除文件）'
                            : '重新扫描选中集合目录（长按选中，增量同步新增/删除文件）',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.folderZip),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onRescanCollection,
                        ),
                      ),
                      Tooltip(
                        message: '清空媒体库',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.deleteSweep),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onClearLibrary,
                        ),
                      ),
                      Tooltip(
                        message: '新建智能文件夹',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(StrokeIcons.autoAwesome),
                          size: AppTheme.metrics.kSpace40,
                          onTap: onCreateSmartFolder,
                        ),
                      ),
                      Tooltip(
                        message: viewModel.showFavoritesOnly.value ? '显示全部' : '只显示收藏',
                        child: DesktopHeadToolsButton(
                          icon: DrawIcon(
                            viewModel.showFavoritesOnly.value
                                ? StrokeIcons.favorite
                                : StrokeIcons.favoriteBorder,
                            // 收藏是"选中"状态不是危险态，按语义口径走强调色
                            color: viewModel.showFavoritesOnly.value ? s.accent : null,
                          ),
                          size: AppTheme.metrics.kSpace40,
                          onTap: () => viewModel.showFavoritesOnly.value =
                              !viewModel.showFavoritesOnly.value,
                        ),
                      ),
                    ],
                  ),
                // 移动端浏览模式：集合排序按钮（桌面端此按钮在 leading 区域）
                if (showMobileBrowseSortControl)
                  AppPopupMenuButton<CollectionSortOrder>(
                    tooltip: '集合排序',
                    icon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DrawIcon(StrokeIcons.sort, size: scaleW(18)),
                        SizedBox(width: AppTheme.metrics.kSpace4),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: scaleW(72)),
                          child: Text(
                            viewModel.collectionSortOrder.value.label,
                            style: AppTextStyles.role(
                              context,
                              fontSize: AppTheme.metrics.fontSize12,
                              color: s.textTertiary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    onSelected: (v) => viewModel.collectionSortOrder.value = v,
                    itemBuilder: (_) => CollectionSortOrder.values
                        .map(
                          (o) => GlassMenuItem<CollectionSortOrder>(
                            value: o,
                            label: o.label,
                            selected: viewModel.collectionSortOrder.value == o,
                          ),
                        )
                        .toList(),
                  ),
                if (inDetail)
                  Tooltip(
                    message: viewModel.showMediaOverlay.value ? '隐藏叠加信息' : '显示叠加信息',
                    child: DesktopHeadToolsButton(
                      icon: DrawIcon(
                        viewModel.showMediaOverlay.value
                            ? StrokeIcons.layers
                            : StrokeIcons.layersClear,
                        color: viewModel.showMediaOverlay.value
                            ? s.accent
                            : null,
                      ),
                      size: AppTheme.metrics.kSpace40,
                      onTap: () =>
                          viewModel.showMediaOverlay.value = !viewModel.showMediaOverlay.value,
                    ),
                  ),
                // 移动端详情模式：列数调节 + 资源排序 + 上传（桌面端此控件在 leading 区域）
                if (showMobileDetailControls) ...[
                  if (onUpload != null)
                    Tooltip(
                      message: '上传文件到当前集合',
                      child: IconButton(
                        icon: DrawIcon(StrokeIcons.upload),
                        iconSize: scaleW(18),
                        padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                        constraints: BoxConstraints(minWidth: scaleW(28), minHeight: scaleW(28)),
                        onPressed: onUpload,
                      ),
                    ),
                  DrawIcon(
                    StrokeIcons.gridView,
                    size: scaleW(16),
                    color: s.textTertiary,
                  ),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.remove),
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                    constraints: BoxConstraints(minWidth: scaleW(28), minHeight: scaleW(28)),
                    tooltip: '减少列数',
                    onPressed: (columnCount! > 1) ? onColumnDecrement : null,
                  ),
                  Text('$columnCount 列', style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize12,
                    color: s.textTertiary,
                  )),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.add),
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                    constraints: BoxConstraints(minWidth: scaleW(28), minHeight: scaleW(28)),
                    tooltip: '增加列数',
                    onPressed: (columnCount! < 10) ? onColumnIncrement : null,
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace4),
                  AppPopupMenuButton<MediaItemSortOrder>(
                    tooltip: '排序',
                    icon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [DrawIcon(StrokeIcons.sort, size: scaleW(18))],
                    ),
                    onSelected: (v) => viewModel.itemSortOrder.value = v,
                    itemBuilder: (_) => MediaItemSortOrder.values
                        .map(
                          (o) => GlassMenuItem<MediaItemSortOrder>(
                            value: o,
                            label: o.label,
                            selected: viewModel.itemSortOrder.value == o,
                          ),
                        )
                        .toList(),
                  ),
                ],
                // 桌面端/移动端详情模式：瀑布流布局切换
                if (inDetail)
                  Tooltip(
                    message: viewModel.useMasonryGrid.value ? '切换为网格布局' : '切换为瀑布流布局',
                    child: DesktopHeadToolsButton(
                      icon: DrawIcon(
                        viewModel.useMasonryGrid.value
                            ? StrokeIcons.viewComfy
                            : StrokeIcons.gridView,
                        color: viewModel.useMasonryGrid.value
                            ? s.accent
                            : null,
                      ),
                      size: AppTheme.metrics.kSpace40,
                      onTap: () => viewModel.useMasonryGrid.value = !viewModel.useMasonryGrid.value,
                    ),
                  ),
                // 刷新/同步按钮（始终显示）
                // 补 Tooltip 与同排其它按钮保持一致：这个按钮此前是整排里
                // 唯一没有提示的，鼠标悬停时用户得不到「这是刷新」的确认
                // （真机验收时正因为找不到 tooltip 才暴露出这处不一致）。
                Tooltip(
                  message: '刷新媒体库',
                  child: DesktopHeadToolsButton(
                    icon: DrawIcon(StrokeIcons.refresh),
                    size: AppTheme.metrics.kSpace40,
                    onTap: onRefresh,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// 库内搜索框：点击图标展开输入，输入即过滤；
/// 清除按钮清空关键词并收起，过滤立即解除。
class _LibrarySearchField extends StatefulWidget {
  const _LibrarySearchField({required this.viewModel, required this.hintText});

  final MediaLibraryViewModel viewModel;

  /// 输入框占位文案（浏览/详情两种模式）。
  final String hintText;

  @override
  State<_LibrarySearchField> createState() => _LibrarySearchFieldState();
}

class _LibrarySearchFieldState extends State<_LibrarySearchField> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  /// 搜索词也会被导航改动（进集合收起、退出集合恢复），VM 一变就回灌输入框。
  Worker? _searchQueryWorker;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.viewModel.searchQuery.value);
    _searchQueryWorker = ever<String>(widget.viewModel.searchQuery, (value) {
      if (!mounted || _controller.text == value) return;
      _controller.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    });
  }

  @override
  void dispose() {
    _searchQueryWorker?.dispose();
    _searchQueryWorker = null;
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final active = widget.viewModel.isSearchActive.value;
      if (!active) {
        return Tooltip(
          message: '搜索',
          child: DesktopHeadToolsButton(
            icon: DrawIcon(StrokeIcons.search),
            size: AppTheme.metrics.kSpace40,
            onTap: () {
              widget.viewModel.isSearchActive.value = true;
              _focusNode.requestFocus();
            },
          ),
        );
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppTheme.metrics.kSpace4,
        children: [
          SizedBox(
            width: scaleW(150),
            child: AppTextField(
              controller: _controller,
              focusNode: _focusNode,
              // 输入过程只更新关键词，实际筛选由 VM 防抖后再跑（深度搜索很重）
              onChanged: (value) => widget.viewModel.searchQuery.value = value,
              onSubmitted: (_) => widget.viewModel.applySearchQueryNow(),
              // 尺寸与描边全部交给主题基准：这一档框高正好与旁边的
              // DesktopHeadToolsButton（kSpace40）同高，不再自己凑数字。
              decoration: InputDecoration(hintText: widget.hintText),
              // 搜索词可能直接包含文件夹或资源名；隐私态下以圆点显示，
              // 但不改变实际查询，避免为了遮蔽而牺牲搜索能力。
              obscureText: privacyModeEnabled(),
            ),
          ),
          Tooltip(
            message: '清除搜索',
            child: DesktopHeadToolsButton(
              icon: DrawIcon(StrokeIcons.close),
              size: AppTheme.metrics.kSpace40,
              onTap: () {
                _controller.clear();
                widget.viewModel.clearSearch();
                widget.viewModel.isSearchActive.value = false;
              },
            ),
          ),
        ],
      );
    });
  }
}

/// 当前集合的标签筛选入口与多选面板。
///
/// 面板直接读写 ViewModel 的 Rx 状态，筛选立即作用于资源网格；
/// 不在这里加载标签或调用 FFI，本地 / 远程共用同一份 itemTags 缓存。
class _LibraryTagFilter extends StatelessWidget {
  const _LibraryTagFilter({required this.viewModel});

  final MediaLibraryViewModel viewModel;

  Future<void> _showPanel(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Obx(() {
          final tags = viewModel.availableItemTags;
          final selected = viewModel.selectedTagFilters;
          final mode = viewModel.tagFilterMode.value;
          return AlertDialog(
            title: Row(
              children: [
                const Expanded(child: Text('按标签筛选')),
                IconButton(
                  key: const ValueKey('media-tag-filter-close'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '关闭',
                ),
              ],
            ),
            content: SizedBox(
              width: scaleW(360),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (tags.isEmpty)
                      Text(
                        '当前条目暂无可筛选标签',
                        style: AppTextStyles.caption(context),
                      )
                    else
                      Wrap(
                        spacing: appMetrics.kSpace8,
                        runSpacing: appMetrics.kSpace8,
                        children: [
                          for (final tag in tags)
                            FilterChip(
                              label: Text(tag),
                              selected: selected.contains(tag),
                              onSelected: (_) => viewModel.toggleTagFilter(tag),
                            ),
                        ],
                      ),
                    if (tags.isNotEmpty) ...[
                      SizedBox(height: appMetrics.kSpace16),
                      Text('匹配方式', style: AppTextStyles.caption(context)),
                      SizedBox(height: appMetrics.kSpace8),
                      Row(
                        children: [
                          FilterChip(
                            label: const Text('或'),
                            selected: mode == MediaTagFilterMode.any,
                            onSelected: (_) => viewModel.tagFilterMode.value =
                                MediaTagFilterMode.any,
                          ),
                          SizedBox(width: appMetrics.kSpace8),
                          FilterChip(
                            label: const Text('和'),
                            selected: mode == MediaTagFilterMode.all,
                            onSelected: (_) => viewModel.tagFilterMode.value =
                                MediaTagFilterMode.all,
                          ),
                          const Spacer(),
                          TextButton(
                            key: const ValueKey('media-tag-filter-clear'),
                            onPressed: selected.isEmpty
                                ? null
                                : viewModel.clearTagFilters,
                            child: const Text('清空'),
                          ),
                        ],
                      ),
                      SizedBox(height: appMetrics.kSpace8),
                      Text(
                        selected.isEmpty
                            ? '未选择标签，显示全部条目'
                            : '已选 ${selected.length} 个标签 · 当前 ${viewModel.sortedCurrentItems.length} 项',
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              AnimatedButton(
                onTap: () => Navigator.of(dialogContext).pop(),
                label: '完成',
              ),
            ],
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final active = viewModel.selectedTagFilters.isNotEmpty;
      final s = AppSemantic.of(context);
      return Tooltip(
        message: active ? '标签筛选（已选 ${viewModel.selectedTagFilters.length} 个）' : '标签筛选',
        child: DesktopHeadToolsButton(
          key: const ValueKey('media-tag-filter-button'),
          icon: DrawIcon(
            StrokeIcons.label,
            color: active ? s.accent : null,
          ),
          size: AppTheme.metrics.kSpace40,
          onTap: () => _showPanel(context),
        ),
      );
    });
  }
}

/// 封面生成进度指示器：默认显示进度环 + 百分比，
/// 鼠标悬停时额外显示取消按钮（暂停封面生成）。
/// [onCancel] 为 null 时表示远程节点任务，仅展示进度不可取消。
class _ThumbProgressIndicator extends StatefulWidget {
  const _ThumbProgressIndicator({required this.progress, this.onCancel});

  final (int, int) progress;
  final VoidCallback? onCancel;

  @override
  State<_ThumbProgressIndicator> createState() => _ThumbProgressIndicatorState();
}

class _ThumbProgressIndicatorState extends State<_ThumbProgressIndicator> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final completed = widget.progress.$1;
    final total = widget.progress.$2;
    final isRemote = widget.onCancel == null;
    final label = isRemote ? '节点封面生成中' : '封面生成中';
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Tooltip(
        message: isRemote ? '$label $completed/$total（远程节点任务）' : '$label $completed/$total（悬停可取消）',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AppTheme.metrics.kSpace4,
          children: [
            SizedBox(
              width: AppTheme.metrics.kSpace18,
              height: AppTheme.metrics.kSpace18,
              child: CircularProgressIndicator(
                value: total > 0 ? completed / total : 0,
                strokeWidth: AppTheme.metrics.strokeRegular,
              ),
            ),
            Text(
              '$label $completed/$total',
              style: AppTextStyles.caption(context),
            ),
            // 悬停时显示取消按钮（仅本地任务）
            if (_hovering && !isRemote)
              Tooltip(
                message: '暂停封面生成',
                child: InkWell(
                  onTap: widget.onCancel,
                  borderRadius: AppTheme.metrics.radius999,
                  child: Padding(
                    padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                    child: DrawIcon(
                      StrokeIcons.cancel,
                      size: AppTheme.metrics.iconSize16,
                      color: AppSemantic.of(context).danger.color,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 封面生成已暂停指示器：提供恢复按钮继续生成。
class _ThumbPausedIndicator extends StatelessWidget {
  const _ThumbPausedIndicator({required this.onResume});

  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '封面生成已暂停',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppTheme.metrics.kSpace4,
        children: [
          Text('封面生成已暂停', style: AppTextStyles.caption(context)),
          Tooltip(
            message: '继续生成封面',
            child: InkWell(
              onTap: onResume,
              borderRadius: AppTheme.metrics.radius999,
              child: Padding(
                padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                child: DrawIcon(
                  StrokeIcons.playCircleOutline,
                  size: AppTheme.metrics.iconSize16,
                  color: AppSemantic.of(context).accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
