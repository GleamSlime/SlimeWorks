import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/components/window/desktop_head.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/components/window/window_drag_region.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/pages/collection/library/components/library_book_append.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_works/pages/collection/library/components/library_clear_confirm_dialog.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:slime_works/pages/collection/library/components/library_home_view.dart';
import 'package:slime_works/pages/collection/library/components/library_root_tab_switcher.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/pages/collection/library/components/library_item.dart';
import 'package:slime_works/pages/collection/library/components/library_perf_monitor.dart';
import 'package:slime_works/pages/collection/library/components/library_async_states.dart';
import 'package:slime_works/pages/collection/library/components/library_reading_history.dart';
import 'package:slime_works/pages/collection/library/components/library_selection_painter.dart';
import 'package:slime_works/pages/collection/library/components/library_selection_bar.dart';
import 'package:slime_works/pages/collection/library/library_search_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/screen_chrome_title.dart';
import 'package:slime_works/core/widgets/horizontal_toolbar_fade.dart';

class CollectionLibraryScreen extends BasePage<NovelLibraryViewModel> {
  const CollectionLibraryScreen({super.key});

  @override
  State<CollectionLibraryScreen> createState() => _CollectionLibraryScreenState();
}

class _CollectionLibraryScreenState
    extends BasePageState<NovelLibraryViewModel, CollectionLibraryScreen> {
  /// 外部文件拖拽悬停状态
  bool _isExternalDropHovering = false;

  /// 后台初始化失败原因（不阻塞首屏，供顶部错误横幅展示）。
  Object? _backgroundInitError;

  @override
  Object? get initializationError =>
      _backgroundInitError ?? super.initializationError;

  /// 书库根页签：0 首页（默认），1 全部书籍
  int _libraryTabIndex = 0;

  /// 框选相关状态
  Offset? _selectionBoxStart;
  Offset? _selectionBoxEnd;
  final GlobalKey _gridKey = GlobalKey();

  /// 判断是否桌面端（桌面用 Draggable，移动用 LongPressDraggable）
  bool get _isDesktop => !Platform.isAndroid && !Platform.isIOS;

  bool _isBookLost(NovelMetadata meta) {
    // 存在性检查已移出 build：读 VM 的后台批量检查缓存，
    // 未检查过的先按「未丢失」展示，结果到货经 coverCheckEpoch 刷新
    return viewModel.isNovelCoverLost(meta);
  }

  bool _isFolderLost(NovelFolder folder) {
    return viewModel.isFolderCoverLost(folder.id);
  }

  /// 滚动控制器，用于保存和恢复滚动位置
  late final ScrollController _scrollController;

  /// 文件夹层级变化时重建 ScreenChrome，让返回键与当前层级同步。
  Worker? _folderNavigationWorker;
  final Map<String, GlobalKey> _libraryItemKeys = <String, GlobalKey>{};
  late final LibraryPerfMonitor _perfMonitor = LibraryPerfMonitor(
    totalItems: () =>
        viewModel.novels.length + viewModel.remoteNovels.length + viewModel.folders.length,
    displayedItems: () => viewModel.displayedItemCount.value,
  );

  @override
  void initState() {
    super.initState();
    _perfMonitor.start();

    // 如果有保存的滚动位置，预先加载更多项目以确保能滚动到该位置
    if (viewModel.savedScrollOffset.value > 0) {
      viewModel.displayedItemCount.value = 200; // 预加载足够的项目
    }

    _scrollController = ScrollController(initialScrollOffset: viewModel.savedScrollOffset.value);

    // 触底加载统一由 AppLoadMore 监听滚动通知。

    // currentFolderId 是 Rx，进入/退出文件夹不一定触发整页 GetBuilder。
    // 只在层级变化时重建顶栏配置，避免返回键停留在旧状态。
    var lastFolderId = viewModel.currentFolderId.value;
    _folderNavigationWorker = ever<String?>(viewModel.currentFolderId, (folderId) {
      if (!mounted || folderId == lastFolderId) return;
      lastFolderId = folderId;
      setState(() {});
    });
  }

  Widget _buildLibrarySearchToolbar() {
    return Tooltip(
      message: '搜索书籍',
      child: DesktopHeadToolsButton(
        icon: DrawIcon(StrokeIcons.search),
        size: AppTheme.metrics.kSpace40,
        onTap: _openLibrarySearchPage,
      ),
    );
  }

  /// 打开独立搜索页（书名/全文范围都在搜索页内切换）。
  Future<void> _openLibrarySearchPage() async {
    // 搜索页依赖 ScreenChrome 的全局顶栏：必须走外壳内路由，
    // 直接 push 到根 Navigator 会盖住 DesktopLayout，桌面端就看不到搜索框和返回键。
    final router = AppRoutes.router;
    if (router != null) {
      await router.push<void>('/collection/library/search');
      return;
    }
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(builder: (_) => const LibrarySearchScreen(), fullscreenDialog: false),
    );
  }

  Future<void> _openReadingHistory(List<NovelMetadata> history) async {
    final picked = await showDialog<NovelMetadata>(
      context: context,
      builder: (_) => LibraryReadingHistoryDialog(novels: history),
    );
    if (picked == null || !mounted) return;
    await openLibraryNovel(context, viewModel, picked);
  }

  /// 标题格：根目录显示「书库」；文件夹内只显示当前文件夹名。
  /// 返回统一由 [ScreenChromeData.leading] / 移动 AppBar 提供，避免双返回。
  Widget _buildLibraryTitleWidget(BuildContext context) {
    return Obx(() {
      final folderId = viewModel.currentFolderId.value;
      final title = folderId == null ? '书库' : viewModel.currentFolderName;
      // 根目录标题仍是纯文字：包一层拖拽区，Windows 上抓标题拖窗口照旧
      return WindowDragRegion(
        doubleTapToMaximize: true,
        child: ScreenChromeTitleText(title),
      );
    });
  }

  /// 阅读历史入口（搜索按钮左侧的图标）：有记录才带数量徽标，
  /// 没记录时点一下给提示，而不是让入口消失（用户先要的正是这个入口）。
  Widget _buildReadingHistoryButton() {
    return Obx(() {
      final history = viewModel.readingHistory;
      final s = AppSemantic.of(context);
      return Tooltip(
        message: '阅读历史',
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            DesktopHeadToolsButton(
              icon: DrawIcon(StrokeIcons.history),
              size: AppTheme.metrics.kSpace40,
              onTap: () {
                if (history.isEmpty) {
                  viewModel.showSnack('提示', '还没有阅读记录');
                  return;
                }
                _openReadingHistory(history);
              },
            ),
            if (history.isNotEmpty)
              Positioned(
                right: 0,
                top: 0,
                child: IgnorePointer(
                  child: Container(
                    padding: EdgeInsets.all(AppTheme.metrics.kSpace3),
                    decoration: BoxDecoration(
                      color: s.accentSolid,
                      borderRadius: AppTheme.metrics.radius10,
                    ),
                    constraints: BoxConstraints(
                      minWidth: AppTheme.metrics.kSpace16,
                      minHeight: AppTheme.metrics.kSpace16,
                    ),
                    child: Text(
                      '${history.length}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: AppTheme.metrics.fontSize10,
                        weight: FontWeight.bold,
                        color: s.accentOn,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }

  ScreenChromeData _buildScreenChromeData(BuildContext context) {
    final s = AppSemantic.of(context);
    final inFolder = viewModel.currentFolderId.value != null;
    return ScreenChromeData(
      title: '书库',
      mobileBodyHandlesInsets: true,
      leading: inFolder
          ? IconButton(
              key: const ValueKey('library-folder-back'),
              tooltip: '返回上一级',
              icon: DrawIcon(StrokeIcons.arrowBack),
              onPressed: viewModel.exitFolder,
            )
          : null,
      titleWidget: _buildLibraryTitleWidget(context),
      toolbarHeight: AppTheme.metrics.kSpace32,
      actions: [
        Obx(() {
          final currentBookCount = viewModel.filteredItems.whereType<LibraryBookItem>().length;
          return Text(
            '当前书籍：$currentBookCount 本',
            style: AppTextStyles.role(
              context,
              fontSize: appMetrics.fontSize12,
              color: s.textTertiary,
            ),
          );
        }),
        SizedBox(width: AppTheme.metrics.kSpace16),
      ],
      toolbar: Obx(() {
        final activeTagCount = viewModel.selectedFilterTags.length;
        final isFavoritesOnly = viewModel.showFavoritesOnly.value;
        return Align(
          alignment: Alignment.centerRight,
          child: HorizontalToolbarFade(
            builder: (context, scrollController) => SingleChildScrollView(
              controller: scrollController,
              padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace2),
              scrollDirection: Axis.horizontal,
              // reverse: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppTheme.metrics.kSpace8,
                children: [
                  _buildReadingHistoryButton(),
                  _buildLibrarySearchToolbar(),
                  DesktopHeadToolsButton(
                    key: const ValueKey('clear-library-button'),
                    icon: DrawIcon(StrokeIcons.deleteSweep),
                    tooltip: '清空书库',
                    size: AppTheme.metrics.kSpace40,
                    onTap: () => _confirmClearAll(context),
                  ),
                  DesktopHeadToolsButton(
                    icon: DrawIcon(StrokeIcons.createNewFolder),
                    size: AppTheme.metrics.kSpace40,
                    onTap: () => _showCreateFolderDialog(context),
                  ),
                  DesktopHeadToolsButton(
                    icon: DrawIcon(
                      isFavoritesOnly ? StrokeIcons.favorite : StrokeIcons.favoriteBorder,
                      // 收藏是"选中"状态，按口径走强调色而不是 danger 红（见 DESIGN §2.5）。
                      color: isFavoritesOnly ? s.accent : null,
                    ),
                    size: AppTheme.metrics.kSpace40,
                    onTap: () {
                      viewModel.showFavoritesOnly.value = !viewModel.showFavoritesOnly.value;
                    },
                  ),
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Builder(
                        builder: (tagBtnCtx) => DesktopHeadToolsButton(
                          icon: DrawIcon(
                            StrokeIcons.labelOutline,
                            color: activeTagCount > 0 ? s.accent : null,
                          ),
                          size: AppTheme.metrics.kSpace40,
                          onTap: () => _showTagFilterMenu(tagBtnCtx),
                        ),
                      ),
                      if (activeTagCount > 0)
                        Positioned(
                          right: 0,
                          top: 0,
                          child: IgnorePointer(
                            child: Container(
                              padding: EdgeInsets.all(AppTheme.metrics.kSpace3),
                              decoration: BoxDecoration(
                                color: s.accentSolid,
                                borderRadius: AppTheme.metrics.radius10,
                              ),
                              constraints: BoxConstraints(
                                minWidth: AppTheme.metrics.kSpace16,
                                minHeight: AppTheme.metrics.kSpace16,
                              ),
                              child: Text(
                                '$activeTagCount',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize10,
                                  weight: FontWeight.bold,
                                  color: s.accentOn,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Builder(
                    builder: (sortBtnCtx) => DesktopHeadToolsButton(
                      icon: DrawIcon(StrokeIcons.sort),
                      size: AppTheme.metrics.kSpace40,
                      onTap: () => _showSortMenu(sortBtnCtx),
                    ),
                  ),
                  DesktopHeadToolsButton(
                    icon: DrawIcon(StrokeIcons.autoAwesome),
                    size: AppTheme.metrics.kSpace40,
                    onTap: () => _showKeywordRulesDialog(),
                  ),
                  // 互传依赖本机设备与临时目录，远程节点模式没有对应实现；
                  // 隐藏入口，避免点击后被路由策略送回概览。
                  if (!viewModel.nodeSettingsService.isRemoteMode)
                    DesktopHeadToolsButton(
                      icon: DrawIcon(StrokeIcons.deviceHub),
                      size: AppTheme.metrics.kSpace40,
                      onTap: () => context.go('/lan-transfer'),
                    ),
                  DesktopHeadToolsButton(
                    icon: DrawIcon(StrokeIcons.cloudSync),
                    size: AppTheme.metrics.kSpace40,
                    onTap: () => viewModel.refreshRemoteNovels(),
                  ),
                  LibraryBookAppendButton(viewModel: viewModel),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  /// Tag 下拉多选（定位至按钞下方）
  void _showTagFilterMenu(BuildContext btnCtx) {
    final navigatorContext = navigatorKey.currentContext;
    if (navigatorContext == null) {
      return;
    }

    final RenderBox button = btnCtx.findRenderObject()! as RenderBox;
    final RenderBox overlay =
        Overlay.of(navigatorContext, rootOverlay: true).context.findRenderObject()! as RenderBox;

    final Offset overlayTopLeft = overlay.localToGlobal(Offset.zero);
    final Offset buttonTopLeft = button.localToGlobal(Offset.zero);
    final Offset buttonBottomRight = button.localToGlobal(button.size.bottomRight(Offset.zero));

    final Offset topLeft = buttonTopLeft - overlayTopLeft;
    final Offset bottomRight = buttonBottomRight - overlayTopLeft;

    final RelativeRect position = RelativeRect.fromLTRB(
      topLeft.dx,
      bottomRight.dy + 4,
      overlay.size.width - bottomRight.dx,
      0,
    );

    showMenu<void>(
      context: navigatorContext,
      useRootNavigator: true,
      position: position,
      // 标签筛选菜单的固有宽度区间：300 是浮层自身的布局约束，不是正文 maxWidth
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 300),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: StatefulBuilder(
            builder: (menuCtx, setMenuState) {
              final allTags = viewModel.allAvailableTags;
              final tagCounts = viewModel.allTagCounts;
              final m = AppTheme.metrics;
              final s = AppSemantic.of(context);
              return DefaultTextStyle(
                style: AppTextStyles.body(context),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '按标签筛选',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize13,
                                weight: FontWeight.w600,
                                height: 1.5,
                                color: s.textSecondary,
                              ),
                            ),
                          ),
                          if (viewModel.selectedFilterTags.isNotEmpty)
                            TextButton(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () {
                                viewModel.selectedFilterTags.clear();
                                setMenuState(() {});
                              },
                              child: Text(
                                '清除',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: m.fontSize12,
                                  weight: FontWeight.w500,
                                  height: 1.2,
                                  letterSpacing: 0.2,
                                  color: s.accentText,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (allTags.isEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Text('暂无标签，请先为书籍添加标签。'),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 320),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: allTags.map((tag) {
                              final isSelected = viewModel.selectedFilterTags.contains(tag);
                              final count = tagCounts[tag] ?? 0;
                              return CheckboxListTile(
                                value: isSelected,
                                dense: true,
                                title: Text('$tag ($count)', style: AppTextStyles.body(context)),
                                onChanged: (_) {
                                  if (isSelected) {
                                    viewModel.selectedFilterTags.remove(tag);
                                  } else {
                                    viewModel.selectedFilterTags.add(tag);
                                  }
                                  setMenuState(() {});
                                },
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    SizedBox(height: AppTheme.metrics.kSpace4),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 排序菜单
  void _showSortMenu(BuildContext btnCtx) {
    final navigatorContext = navigatorKey.currentContext;
    if (navigatorContext == null) {
      return;
    }

    final RenderBox button = btnCtx.findRenderObject()! as RenderBox;
    final RenderBox overlay =
        Overlay.of(navigatorContext, rootOverlay: true).context.findRenderObject()! as RenderBox;

    final Offset overlayTopLeft = overlay.localToGlobal(Offset.zero);
    final Offset buttonTopLeft = button.localToGlobal(Offset.zero);
    final Offset buttonBottomRight = button.localToGlobal(button.size.bottomRight(Offset.zero));

    final Offset topLeft = buttonTopLeft - overlayTopLeft;
    final Offset bottomRight = buttonBottomRight - overlayTopLeft;

    final RelativeRect position = RelativeRect.fromLTRB(
      topLeft.dx,
      bottomRight.dy + 4,
      overlay.size.width - bottomRight.dx,
      0,
    );

    final sortOptions = [
      {'field': 'addedAt', 'label': '添加时间'},
      {'field': 'title', 'label': '书籍名称'},
      {'field': 'fileSize', 'label': '文件大小'},
    ];

    showMenu<void>(
      context: navigatorContext,
      useRootNavigator: true,
      position: position,
      constraints: const BoxConstraints(minWidth: 200),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: Obx(() {
            final currentField = viewModel.sortField.value;
            final currentAscending = viewModel.sortAscending.value;
            final m = AppTheme.metrics;
            final s = AppSemantic.of(context);

            return DefaultTextStyle(
              style: AppTextStyles.body(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: Text(
                      '排序方式',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        weight: FontWeight.w600,
                        height: 1.5,
                        color: s.textSecondary,
                      ),
                    ),
                  ),
                  ...sortOptions.map((option) {
                    final field = option['field']!;
                    final label = option['label']!;
                    final isCurrentField = currentField == field;
                    final isAscendingActive = isCurrentField && currentAscending;
                    final isDescendingActive = isCurrentField && !currentAscending;

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 升序选项
                        ListTile(
                          dense: true,
                          leading: DrawIcon(
                            StrokeIcons.arrowUpward,
                            size: AppTheme.metrics.iconSize18,
                            color: isAscendingActive ? s.accent : null,
                          ),
                          title: Text(
                            '$label升序',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize13,
                              weight: isAscendingActive ? FontWeight.w600 : FontWeight.normal,
                              color: isAscendingActive ? s.accent : s.textPrimary,
                            ),
                          ),
                          trailing: isAscendingActive
                              ? DrawIcon(
                                  StrokeIcons.check,
                                  size: AppTheme.metrics.iconSize18,
                                  color: s.accent,
                                )
                              : null,
                          onTap: () {
                            viewModel.setSortOption(field, true);
                            Navigator.of(navigatorContext, rootNavigator: true).pop();
                          },
                        ),
                        // 降序选项
                        ListTile(
                          dense: true,
                          leading: DrawIcon(
                            StrokeIcons.arrowDownward,
                            size: AppTheme.metrics.iconSize18,
                            color: isDescendingActive ? s.accent : null,
                          ),
                          title: Text(
                            '$label降序',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize13,
                              weight: isDescendingActive ? FontWeight.w600 : FontWeight.normal,
                              color: isDescendingActive ? s.accent : s.textPrimary,
                            ),
                          ),
                          trailing: isDescendingActive
                              ? DrawIcon(
                                  StrokeIcons.check,
                                  size: AppTheme.metrics.iconSize18,
                                  color: s.accent,
                                )
                              : null,
                          onTap: () {
                            viewModel.setSortOption(field, false);
                            Navigator.of(navigatorContext, rootNavigator: true).pop();
                          },
                        ),
                        if (option != sortOptions.last) const Divider(height: 1),
                      ],
                    );
                  }),
                  SizedBox(height: AppTheme.metrics.kSpace4),
                ],
              ),
            );
          }),
        ),
      ],
    );
  }

  /// 关键词自动打标规则管理弹窗
  Future<void> _showKeywordRulesDialog() async {
    final keywordCtrl = TextEditingController();
    final tagCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (_, setModalState) {
          final rules = viewModel.keywordRules.toList();
          final m = AppTheme.metrics;
          final s = AppSemantic.of(context);
          return AlertDialog(
            title: const Text('关键词自动打标签'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '未选择大模型检测时，导入书籍会按关键词自动添加对应标签。',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textSecondary,
                    ),
                  ),
                  SizedBox(height: AppTheme.metrics.kSpace12),
                  if (rules.isNotEmpty)
                    LimitedBox(
                      maxHeight: 200,
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: rules.length,
                        itemBuilder: (_, i) {
                          final kw = rules[i]['keyword'] ?? '';
                          final tag = rules[i]['tag'] ?? '';
                          return ListTile(
                            dense: true,
                            title: Text('搜索 "$kw" → 添加标签 "$tag"'),
                            trailing: IconButton(
                              icon: DrawIcon(
                                StrokeIcons.deleteOutline,
                                size: AppTheme.metrics.iconSize18,
                              ),
                              onPressed: () async {
                                await viewModel.removeKeywordRule(i);
                                setModalState(() {});
                              },
                            ),
                          );
                        },
                      ),
                    )
                  else
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
                      child: Text(
                        '暂无规则',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize13,
                          color: s.textTertiary,
                        ),
                      ),
                    ),
                  const Divider(),
                  Row(
                    children: [
                      Expanded(
                        child: AppTextField(
                          controller: keywordCtrl,
                          decoration: const InputDecoration(
                            labelText: '关键词',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      SizedBox(width: AppTheme.metrics.kSpace8),
                      Expanded(
                        child: AppTextField(
                          controller: tagCtrl,
                          decoration: const InputDecoration(
                            labelText: '标签（留空同关键词）',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      SizedBox(width: AppTheme.metrics.kSpace8),
                      IconButton(
                        icon: DrawIcon(StrokeIcons.add),
                        onPressed: () async {
                          final kw = keywordCtrl.text.trim();
                          if (kw.isEmpty) return;
                          await viewModel.addKeywordRule(
                            kw,
                            tagCtrl.text.trim().isEmpty ? kw : tagCtrl.text.trim(),
                          );
                          // 等待期间弹窗可能已被关闭，Controller 也已 dispose。
                          if (!dlgCtx.mounted) return;
                          keywordCtrl.clear();
                          tagCtrl.clear();
                          setModalState(() {});
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              Obx(
                () => viewModel.isScanning.value
                    ? Padding(
                        padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace12),
                        child: SizedBox(
                          width: AppTheme.metrics.kSpace18,
                          height: AppTheme.metrics.kSpace18,
                          child: CircularProgressIndicator(
                            strokeWidth: AppTheme.metrics.strokeRegular,
                          ),
                        ),
                      )
                    : TextButton.icon(
                        icon: DrawIcon(StrokeIcons.autoAwesome, size: AppTheme.metrics.iconSize16),
                        label: const Text('应用到所有书籍'),
                        onPressed: () async {
                          final pendingKeyword = keywordCtrl.text.trim();
                          if (pendingKeyword.isNotEmpty) {
                            final pendingTag = tagCtrl.text.trim();
                            await viewModel.addKeywordRule(
                              pendingKeyword,
                              pendingTag.isEmpty ? pendingKeyword : pendingTag,
                            );
                            if (!dlgCtx.mounted) return;
                            keywordCtrl.clear();
                            tagCtrl.clear();
                          }
                          await viewModel.applyKeywordRulesToAll();
                          if (!dlgCtx.mounted) return;
                          Navigator.of(dlgCtx, rootNavigator: true).pop();
                        },
                      ),
              ),
              Obx(() {
                final total = viewModel.keywordApplyTotal.value;
                if (total <= 0) {
                  return const SizedBox.shrink();
                }
                final completed = viewModel.keywordApplyCompleted.value;
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace4),
                  child: Text(
                    '$completed/$total',
                    style: AppTextStyles.role(
                      context,
                      fontSize: AppTheme.metrics.fontSize12,
                      height: 1.6,
                      color: AppSemantic.of(context).textTertiary,
                    ),
                  ),
                );
              }),
              FilledButton(
                onPressed: () => Navigator.of(dlgCtx, rootNavigator: true).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    );
    // 弹窗关闭后再释放：否则每次打开都会泄漏两个 TextEditingController。
    keywordCtrl.dispose();
    tagCtrl.dispose();
  }

  /// Tag 多选筛选弹窗

  Future<void> _confirmClearAll(BuildContext ctx) async {
    final result = await showClearLibraryConfirmDialog(ctx);
    if (result == null) return;
    await viewModel.clearAllNovelsAction(clearAiCache: result.clearAiCache);
  }

  void _showCreateFolderDialog(BuildContext ctx) {
    final controller = TextEditingController();
    final inFolder = viewModel.currentFolderId.value != null;
    showDialog<void>(
      context: ctx,
      useRootNavigator: true,
      builder: (dlgCtx) => AlertDialog(
        title: Text(inFolder ? '新建子文件夹' : '新建文件夹'),
        content: AppTextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: inFolder ? '请输入子文件夹名' : '请输入文件夹名称',
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (v) {
            final name = v.trim();
            if (name.isNotEmpty) {
              Navigator.of(dlgCtx, rootNavigator: true).pop();
              viewModel.createFolderWithName(name);
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx, rootNavigator: true).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                Navigator.of(dlgCtx, rootNavigator: true).pop();
                viewModel.createFolderWithName(name);
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    // 保存当前滚动位置
    if (_scrollController.hasClients) {
      viewModel.savedScrollOffset.value = _scrollController.offset;
    }
    _scrollController.dispose();
    _folderNavigationWorker?.dispose();
    _folderNavigationWorker = null;
    _perfMonitor.stop();
    super.dispose();
  }

  // 已经注册过就复用，避免每次进页面都多造一份 ViewModel
  late final NovelLibraryViewModel _persistentViewModel = Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel(), permanent: true);

  @override
  NovelLibraryViewModel createViewModel() => _persistentViewModel;

  @override
  bool get keepContentOnInitError => true;

  @override
  bool get hasDisplayableContent => viewModel.hasLibraryData;

  @override
  Widget buildLoadingSkeleton(BuildContext context) {
    return const LibraryGridSkeleton();
  }

  Future<void> _refreshReadingStats() async {
    if (!GetIt.I.isRegistered<NovelReadingStatsService>()) return;
    await GetIt.I<NovelReadingStatsService>().refreshFromLibrary([
      ...viewModel.novels,
      ...viewModel.remoteNovels,
    ]);
  }

  Future<void> _refreshAll() async {
    if (_backgroundInitError != null && mounted) {
      setState(() => _backgroundInitError = null);
    }
    await viewModel.refreshLibrary();
    await _refreshReadingStats();
  }

  @override
  Future<void> onPageInit() async {
    await viewModel.prepareForPageShell();
    if (viewModel.isInitialized) return;
    unawaited(
      viewModel.onInitAsync().catchError((Object error, StackTrace stack) {
        if (mounted) {
          setState(() => _backgroundInitError = error);
        }
      }),
    );
  }

  @override
  Future<void> fetchData() => _refreshAll();

  @override
  Future<void> retryInitialization() async {
    // permanent VM 的初始化有幂等标记，失败页重试必须真正重拉数据。
    await _refreshAll();
    if (mounted) await super.retryInitialization();
  }

  @override
  Widget buildContent(BuildContext context) {
    final s = AppSemantic.of(context);
    final inFolder = viewModel.currentFolderId.value != null;
    return PopScope(
      canPop: !inFolder,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) viewModel.exitFolder();
      },
      child: ScreenChrome(
        data: _buildScreenChromeData(context),
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent) {
              if (event.logicalKey.keyLabel == 'Escape') {
                if (viewModel.isSelecting.value) {
                  viewModel.exitSelection();
                  return KeyEventResult.handled;
                }
                if (viewModel.currentFolderId.value != null) {
                  viewModel.exitFolder();
                  return KeyEventResult.handled;
                }
              } else if (event.logicalKey.keyLabel.toLowerCase() == 'f' &&
                  (HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isMetaPressed)) {
                unawaited(_openLibrarySearchPage());
                return KeyEventResult.handled;
              } else if (event.logicalKey.keyLabel == 'A' &&
                  (HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isMetaPressed)) {
                if (!viewModel.isSelecting.value) {
                  viewModel.isSelecting.value = true;
                }
                viewModel.toggleSelectAll();
                return KeyEventResult.handled;
              } else if (event.logicalKey.keyLabel == 'Delete') {
                if (viewModel.isSelecting.value && viewModel.selectedIds.isNotEmpty) {
                  _showDeleteNotImplemented(context);
                  return KeyEventResult.handled;
                }
              }
            }
            return KeyEventResult.ignored;
          },
          child: DropTarget(
            onDragDone: (details) {
              viewModel.addDroppedFiles(details.files.map((f) => f.path).toList());
              setState(() => _isExternalDropHovering = false);
            },
            onDragEntered: (_) => setState(() => _isExternalDropHovering = true),
            onDragExited: (_) => setState(() => _isExternalDropHovering = false),
            child: Stack(
              children: [
                Builder(
                  builder: (bodyContext) {
                    final topInset = mobileTopInset(bodyContext);
                    return Obx(() {
                      final isSelecting = viewModel.isSelecting.value;
                      final inFolder = viewModel.currentFolderId.value != null;
                      final showRootTabs = !inFolder;
                      final content = showRootTabs
                          ? LibraryRootTabSwitcher(
                              tabIndex: _libraryTabIndex,
                              home: LibraryHomeView(
                                viewModel: viewModel,
                                onBrowseAll: () =>
                                    setState(() => _libraryTabIndex = 1),
                                onRefresh: _refreshAll,
                              ),
                              grid: _buildGrid(isSelecting, inFolder),
                            )
                          : _buildGrid(isSelecting, inFolder);

                      if (showRootTabs) {
                        // 根页签悬浮在内容之上：不占布局高度，内容滚到页签后面；
                        // 内容自身 padding 只补一次页签高度，顶栏 inset 仍由外壳处理一次。
                        return Column(
                          children: [
                            Expanded(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  LibraryContentTopInset(
                                    value: LibraryRootTabs.preferredHeight(
                                      bodyContext,
                                    ),
                                    child: content,
                                  ),
                                  Positioned(
                                    top: topInset,
                                    left: 0,
                                    right: 0,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        LibraryLoadErrorBanner(
                                          viewModel: viewModel,
                                          initializationError:
                                              initializationError,
                                          onRetry: () =>
                                              unawaited(_refreshAll()),
                                          includeTopInset: false,
                                        ),
                                        LibraryRootTabs(
                                          index: _libraryTabIndex,
                                          onChanged: (index) {
                                            setState(
                                              () => _libraryTabIndex = index,
                                            );
                                            if (index == 0) {
                                              unawaited(
                                                _refreshReadingStats(),
                                              );
                                            }
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isSelecting)
                              LibrarySelectionBar(viewModel: viewModel),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          LibraryLoadErrorBanner(
                            viewModel: viewModel,
                            initializationError: initializationError,
                            onRetry: () => unawaited(_refreshAll()),
                          ),
                          // 文件夹内仍保留一条呼吸间距，顶栏返回键负责回到根目录
                          SizedBox(height: appMetrics.kSpace8),
                          Expanded(child: content),
                          if (isSelecting) LibrarySelectionBar(viewModel: viewModel),
                        ],
                      );
                    });
                  },
                ),
                if (_isExternalDropHovering)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        color: s.accent.withAlpha(30),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DrawIcon(StrokeIcons.fileDownload, size: scaleW(64), color: s.accent),
                              SizedBox(height: appMetrics.kSpace16),
                              Text(
                                '松开以导入书籍',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: appMetrics.fontSize18,
                                  weight: FontWeight.w600,
                                  color: s.accent,
                                ),
                              ),
                              SizedBox(height: appMetrics.kSpace8),
                              Text(
                                '支持 .txt / .epub / .docx / .pdf 格式',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: appMetrics.fontSize13,
                                  color: s.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// TODO(#45): 实现批量删除并明确书籍、文件夹及元数据的级联范围。
  Future<void> _showDeleteNotImplemented(BuildContext ctx) {
    return AppDialog.show<void>(
      ctx,
      title: '提示',
      message: '批量删除功能尚未实现，请单独删除书籍或文件夹。',
      actions: [
        Builder(
          builder: (dialogContext) => FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('确定'),
          ),
        ),
      ],
    );
  }

  Widget _buildGrid(bool isSelecting, bool inFolder) {
    // Builder 取到外壳写入的顶栏 MediaQuery 高度，网格首行避开模糊顶栏，滚动项
    // 再从顶栏下方经过。
    return Builder(
      builder: (context) => _buildGridContent(context, isSelecting, inFolder),
    );
  }

  Widget _buildGridContent(BuildContext context, bool isSelecting, bool inFolder) {
    return Obx(() {
      final s = AppSemantic.of(context);
      // 后台封面存在性检查完成的通知：丢失角标据此刷新（只在 Obx 内读）
      viewModel.coverCheckEpoch.value;
      // ignore: unused_local_variable
      final selectedCount = viewModel.selectedIds.length;
      // 一次性取全量列表，避免每个卡片各自再算一遍 filteredItems（旧实现
      // 在 DragTarget.builder 里逐个重算，书籍上千时是 O(n²)）。
      final allItems = viewModel.filteredItems;
      final maxCount = viewModel.displayedItemCount.value;
      final items = allItems.length <= maxCount ? allItems : allItems.sublist(0, maxCount);
      // 只给本次真正显示的条目建索引：全量数万条建 Map 每帧都在白做，
      // 而拖拽源/目标必然都在可见集合内（items 是 allItems 的前缀）。
      final itemIndexById = <String, int>{for (var i = 0; i < items.length; i++) items[i].id: i};

      if (items.isEmpty) {
        final error = viewModel.libraryLoadError;
        final remoteError = viewModel.remoteErrorMessage.value;
        if (viewModel.isLoadingRemoteNovels.value && !viewModel.hasLibraryData) {
          return buildLoadingSkeleton(context);
        }
        if (!viewModel.hasLibraryData && (error != null || remoteError.isNotEmpty)) {
          return LibraryInitialErrorView(
            error: error ?? StateError(remoteError),
            onRefresh: _refreshAll,
          );
        }
        return LibraryEmptyView(
          inFolder: inFolder,
          refreshable: !viewModel.hasLibraryData,
          onRefresh: viewModel.refreshLibrary,
        );
      }

      // 使用 GridView.custom 恢复之前的实现以改善滚动流畅度
      final gridView = GridView.custom(
        key: _gridKey,
        controller: _scrollController,
        padding: mobileContentPadding(
          context,
          EdgeInsets.fromLTRB(
            AppTheme.metrics.kSpace12,
            AppTheme.metrics.kSpace12 + LibraryContentTopInset.of(context),
            AppTheme.metrics.kSpace12,
            AppTheme.metrics.kSpace12,
          ),
        ),
        // cacheExtent 已迁移 scrollCacheExtent（Flutter 3.41 起废弃旧参数）
        scrollCacheExtent: const ScrollCacheExtent.pixels(500),
        physics: const BouncingScrollPhysics(),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: scaleW(200),
          childAspectRatio: 0.65,
          mainAxisSpacing: AppTheme.metrics.kSpace12,
          crossAxisSpacing: AppTheme.metrics.kSpace12,
        ),
        childrenDelegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          final isSelected = viewModel.selectedIds.contains(item.id);

          return _buildDraggableItem(
            context,
            index,
            item,
            isSelected,
            isSelecting,
            items,
            itemIndexById,
          );
        }, childCount: items.length),
      );

      final refreshableGrid = AppPullRefresh(
        onRefresh: viewModel.refreshLibrary,
        child: AppLoadMore(
          enabled: viewModel.canLoadMore,
          onLoadMore: () async => viewModel.loadMoreItems(),
          child: gridView,
        ),
      );

      if (!_isDesktop) {
        return refreshableGrid;
      }

      // 框选功能包装
      return GestureDetector(
        onPanStart: (details) {
          setState(() {
            _selectionBoxStart = details.localPosition;
            _selectionBoxEnd = details.localPosition;
          });
        },
        onPanUpdate: (details) {
          setState(() {
            _selectionBoxEnd = details.localPosition;
          });
          _updateSelectionByBox();
        },
        onPanEnd: (_) {
          setState(() {
            _selectionBoxStart = null;
            _selectionBoxEnd = null;
          });
        },
        child: Stack(
          children: [
            refreshableGrid,
            if (_selectionBoxStart != null && _selectionBoxEnd != null)
              Positioned.fill(
                child: CustomPaint(
                  painter: LibrarySelectionBoxPainter(
                    start: _selectionBoxStart!,
                    end: _selectionBoxEnd!,
                    color: s.accent.withAlpha(50),
                    borderColor: s.accent,
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }

  Widget _buildDraggableItem(
    BuildContext ctx,
    int itemIndex,
    LibraryItem item,
    bool isSelected,
    bool isSelecting,
    List<LibraryItem> visibleItems,
    Map<String, int> itemIndexById,
  ) {
    _perfMonitor.onItemBuild();
    final key = _libraryItemKeys.putIfAbsent(item.id, () => GlobalKey());
    return KeyedSubtree(
      key: key,
      child: _buildDraggableItemContent(
        ctx,
        itemIndex,
        item,
        isSelected,
        isSelecting,
        visibleItems,
        itemIndexById,
      ),
    );
  }

  Widget _buildDraggableItemContent(
    BuildContext ctx,
    int itemIndex,
    LibraryItem item,
    bool isSelected,
    bool isSelecting,
    List<LibraryItem> visibleItems,
    Map<String, int> itemIndexById,
  ) {
    Widget buildCard({bool isBookHover = false, bool isReorderTarget = false}) {
      // 只在需要时才应用边框装饰，避免不必要的 Container
      if (isReorderTarget) {
        return Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: AppSemantic.of(ctx).accent,
              width: AppTheme.metrics.strokeRegular,
            ),
            borderRadius: appMetrics.radius8,
          ),
          child: _buildItemCard(ctx, item, isSelected, isSelecting, isBookHover),
        );
      }
      return _buildItemCard(ctx, item, isSelected, isSelecting, isBookHover);
    }

    // 选择模式下禁用拖拽
    if (isSelecting) {
      return RepaintBoundary(key: ValueKey(item.id), child: buildCard());
    }

    if (!_isDesktop) {
      return RepaintBoundary(key: ValueKey(item.id), child: buildCard());
    }

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        final movedId = details.data;
        if (movedId == item.id) return false;
        final movedIndex = itemIndexById[movedId];
        if (movedIndex == null) return false;
        final draggedItem = visibleItems[movedIndex];
        // 书拖入文件夹：不显示 ghost，只显示文件夹高亮
        if (draggedItem is LibraryBookItem && item is LibraryFolderItem) {
          return true;
        }
        // 同类型排序
        if (draggedItem.runtimeType == item.runtimeType) return true;
        return false;
      },
      onAcceptWithDetails: (details) {
        final movedId = details.data;
        final movedIndex = itemIndexById[movedId];
        if (movedIndex == null) return;
        final draggedItem = visibleItems[movedIndex];
        if (draggedItem is LibraryBookItem && item is LibraryFolderItem) {
          viewModel.moveNovelToFolder(draggedItem.metadata.id, item.folder.id);
        } else {
          viewModel.reorderItemsById(movedId, item.id);
        }
      },
      builder: (ctx, candidateData, rejectedData) {
        final candidateId = candidateData.isNotEmpty ? candidateData.first : null;
        final candidateIndex = candidateId == null ? null : itemIndexById[candidateId];
        final isBookHover =
            candidateId != null &&
            item is LibraryFolderItem &&
            candidateIndex != null &&
            visibleItems[candidateIndex] is LibraryBookItem;
        // 同类型排序时用边框高亮目标，ghost 在被拖拽项原位
        final movedId = candidateData.isNotEmpty ? candidateData.first : null;
        final movedIndex = movedId == null ? null : itemIndexById[movedId];
        final movedItem = movedIndex == null ? null : visibleItems[movedIndex];
        final isReorderTarget = movedItem != null && movedItem.runtimeType == item.runtimeType;
        final child = buildCard(isBookHover: isBookHover, isReorderTarget: isReorderTarget);

        if (_isDesktop) {
          return RepaintBoundary(
            key: ValueKey(item.id),
            child: Draggable<String>(
              data: item.id,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              maxSimultaneousDrags: 1,
              feedback: _buildDragFeedback(context, item),
              childWhenDragging: Opacity(opacity: 0.3, child: child),
              child: child,
            ),
          );
        } else {
          // 移动端普通模式长按用于悬浮菜单；桌面长按和选择模式保留拖拽。
          final allowLongPressDrag = isSelecting || !mediaCardIsMobile;
          return RepaintBoundary(
            key: ValueKey(item.id),
            child: LongPressDraggable<String>(
              data: item.id,
              maxSimultaneousDrags: allowLongPressDrag ? null : 0,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              hapticFeedbackOnStart: true,
              onDragStarted: () {
                if (!isSelecting) viewModel.enterSelection(item.id);
              },
              feedback: _buildDragFeedback(context, item),
              childWhenDragging: Opacity(opacity: 0.3, child: child),
              child: child,
            ),
          );
        }
      },
    );
  }

  Widget _buildItemCard(
    BuildContext ctx,
    LibraryItem item,
    bool isSelected,
    bool isSelecting,
    bool isBookHover,
  ) {
    if (item is LibraryFolderItem) {
      return LibraryFolderCard(
        folder: item.folder,
        viewModel: viewModel,
        isSelected: isSelected,
        isSelecting: isSelecting,
        isBookHover: isBookHover,
        isLost: _isFolderLost(item.folder),
        onTap: () {
          if (isSelecting) {
            viewModel.toggleSelection(item.id);
          } else {
            viewModel.enterFolder(item.folder.id);
          }
        },
        onLongPress: () => viewModel.enterSelection(item.id),
        onDoubleTap: () {}, // 双击将在LibraryFolderCard内部处理为进入重命名模式
      );
    } else if (item is LibraryBookItem) {
      return LibraryBookCard(
        metadata: item.metadata,
        viewModel: viewModel,
        isSelected: isSelected,
        isSelecting: isSelecting,
        isLost: _isBookLost(item.metadata),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildDragFeedback(BuildContext context, LibraryItem item) {
    final s = AppSemantic.of(context);
    // 简化并明确括号/层级，减少语法错误风险
    if (item is LibraryBookItem) {
      final meta = item.metadata;
      final double w = scaleW(100);
      final double h = w / 0.65;

      Widget cover;
      final dragCoverPath = meta.coverPath;
      if (FakeCover.enabled && dragCoverPath != null) {
        // 伪封面：拖拽浮影是最容易被旁人看到的一处，同样不能带出真实封面
        cover = const FakeCover();
      } else if (dragCoverPath != null &&
          (dragCoverPath.startsWith('http://') || dragCoverPath.startsWith('https://'))) {
        // 远程封面按需 URL：浮影同样流式取，失败回退占位
        cover = Image.network(
          dragCoverPath,
          fit: BoxFit.cover,
          cacheWidth: 200,
          errorBuilder: (_, _, _) => Container(
            color: s.border,
            child: Center(
              child: DrawIcon(StrokeIcons.book, size: scaleW(28), color: s.onMediaSecondary),
            ),
          ),
        );
      } else if (dragCoverPath != null && File(dragCoverPath).existsSync()) {
        final privacyOn = getIt.isRegistered<MediaPrefsService>()
            ? getIt<MediaPrefsService>().privacyMode.value
            : false;
        final blurSigma = getIt.isRegistered<MediaPrefsService>()
            ? getIt<MediaPrefsService>().privacyBlurSigma.value
            : 15.0;
        // 拖拽反馈只有 100px 宽，按显示尺寸解码避免整张封面进内存
        final rawCover = Image.file(File(meta.coverPath!), fit: BoxFit.cover, cacheWidth: 200);
        cover = privacyOn
            ? ClipRRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    rawCover,
                    BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                      child: Container(color: Colors.transparent),
                    ),
                  ],
                ),
              )
            : rawCover;
      } else {
        // 占位封面要压得住它上面那枚白图标，所以底色走实心的 border 档
        cover = Container(
          color: s.border,
          child: Center(
            child: DrawIcon(StrokeIcons.book, size: scaleW(28), color: s.onMediaSecondary),
          ),
        );
      }

      return Transform.translate(
        offset: Offset(-w / 2, -h / 2),
        child: Opacity(
          opacity: 0.85,
          child: Material(
            // canvasColor 现为透明，拖拽浮影需要自己铺底
            color: s.surface,
            elevation: 12,
            borderRadius: AppTheme.metrics.radius8,
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover,
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: scaleW(4), vertical: scaleW(4)),
                      // 封面底图上的压暗层恒为深色，白字不随主题反转
                      color: s.scrim.withAlpha(140),
                      child: Text(
                        meta.title,
                        style: AppTextStyles.role(
                          context,
                          fontSize: AppTheme.metrics.fontSize9,
                          weight: FontWeight.w600,
                          color: s.onMedia,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (item is LibraryFolderItem) {
      final double w = scaleW(100);
      final double h = w;
      return Transform.translate(
        offset: Offset(-w / 2, -h / 2),
        child: Opacity(
          opacity: 0.85,
          child: Material(
            // canvasColor 现为透明，拖拽浮影需要自己铺底
            color: s.surface,
            elevation: 12,
            borderRadius: AppTheme.metrics.radius8,
            child: SizedBox(
              width: w,
              height: h,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: AppTheme.metrics.radius8,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    // 文件夹这一路的身份色统一走 info，浮影与卡片同档
                    colors: [s.info.color.withAlpha(60), s.info.color.withAlpha(30)],
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DrawIcon(
                      StrokeIcons.folder,
                      size: scaleW(36),
                      color: s.info.color.withAlpha(200),
                    ),
                    SizedBox(height: scaleW(3)),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: scaleW(6)),
                      child: Text(
                        item.folder.name,
                        style: AppTextStyles.role(
                          context,
                          fontSize: AppTheme.metrics.fontSize9,
                          weight: FontWeight.w600,
                          color: s.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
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

    return const SizedBox.shrink();
  }

  /// 根据框选框更新选中的items
  void _updateSelectionByBox() {
    if (_selectionBoxStart == null || _selectionBoxEnd == null) return;

    // 计算选择框的矩形区域
    final selectionRect = Rect.fromPoints(_selectionBoxStart!, _selectionBoxEnd!);

    // 获取GridView的RenderBox
    final gridRenderBox = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (gridRenderBox == null) return;

    // 遍历所有items,检查是否与选择框相交
    final items = viewModel.displayedItems;
    final newSelection = <String>{};

    // 基于GridView布局参数估算每个item的位置
    final maxCrossAxisExtent = scaleW(200);
    final mainAxisSpacing = AppTheme.metrics.kSpace12;
    final crossAxisSpacing = AppTheme.metrics.kSpace12;
    final padding = AppTheme.metrics.kSpace12;

    // 计算每行的列数
    final gridWidth = gridRenderBox.size.width - 2 * padding;
    final crossAxisCount = (gridWidth / (maxCrossAxisExtent + crossAxisSpacing)).floor();
    if (crossAxisCount <= 0) return;

    final itemWidth = (gridWidth - (crossAxisCount - 1) * crossAxisSpacing) / crossAxisCount;
    final itemHeight = itemWidth / 0.65; // childAspectRatio

    // 遍历items计算位置
    for (int i = 0; i < items.length; i++) {
      final row = i ~/ crossAxisCount;
      final col = i % crossAxisCount;

      final left = padding + col * (itemWidth + crossAxisSpacing);
      final top = padding + row * (itemHeight + mainAxisSpacing);
      final right = left + itemWidth;
      final bottom = top + itemHeight;

      final itemRect = Rect.fromLTRB(left, top, right, bottom);

      // 判断item是否与选择框相交
      if (selectionRect.overlaps(itemRect)) {
        newSelection.add(items[i].id);
      }
    }

    // 更新选中状态
    if (!viewModel.isSelecting.value && newSelection.isEmpty) {
      return;
    }

    viewModel.selectedIds.assignAll(newSelection);
    if (newSelection.isNotEmpty) {
      viewModel.isSelecting.value = true;
    } else {
      viewModel.exitSelection();
    }
  }
}
