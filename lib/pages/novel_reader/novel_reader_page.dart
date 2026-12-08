import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_catalog_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_more_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_panel_host.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';

import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

const Loggers _logger = Loggers(name: '阅读器');

/// 书籍阅读器页面
class NovelReaderPage extends StatefulWidget {
  final NovelMetadata? novel;

  const NovelReaderPage({super.key, this.novel});

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  late final NovelMetadata novel;
  late final NovelReaderViewModel controller;
  late final NovelAnnotationController annotationController;
  final GlobalKey<ReaderContentState> _mobileReaderKey = GlobalKey();
  final GlobalKey<ReaderContentState> _desktopReaderKey = GlobalKey();
  final GlobalKey<ReaderPanelHostState> _readerPanelKey =
      GlobalKey<ReaderPanelHostState>();
  double _desktopProgress = 0;
  Timer? _immersiveTimer;
  // 阅读页正文背景色：由用户在阅读设置里选，属于内容主题而非界面语义色，不进 AppSemantic
  // 默认值与整排预设都收口在 AppReaderPaper（两处阅读器共用）
  Color _readerBgColor = AppReaderPaper.snow;

  /// 本地沉浸模式状态（替代全局 DesktopScreenProvider.mobileImmersiveMode）
  final RxBool _isImmersive = false.obs;
  int _pageIndex = 0;
  int _pageCount = 1;

  /// 进入阅读器前的外壳沉浸态。阅读页是 ShellRoute 内页，若不隐藏外壳，
  /// 会出现「书库顶栏 + 阅读器顶栏」两个 AppBar、两个标题、两个返回。
  bool? _previousDesktopImmersive;

  @override
  void initState() {
    super.initState();
    // 优先使用传入的 novel，如果没有则尝试从 Get.arguments 获取（兼容旧代码）
    novel = widget.novel ?? Get.arguments as NovelMetadata;
    _enterReaderImmersiveShell();
    controller = Get.put(NovelReaderViewModel(novel), tag: novel.id);
    annotationController = NovelAnnotationController(
      repository: LocalNovelAnnotationRepository(),
      novelId: novel.id,
    );
    unawaited(annotationController.load().catchError((Object _) {}));
    unawaited(_restoreReaderPaper());
    _logger.info('[阅读器] 初始化: ${novel.title} (ID: ${novel.id})');
  }

  @override
  void dispose() {
    _immersiveTimer?.cancel();
    _closeSidebarOnExit();
    _exitReaderImmersiveShell();
    _isImmersive.close();
    annotationController.onClose();
    try {
      Get.delete<NovelReaderViewModel>(tag: novel.id);
    } catch (_) {}
    super.dispose();
  }

  /// 隐藏书库外壳（侧栏 + 顶栏），只保留阅读器自己的 AppBar。
  void _enterReaderImmersiveShell() {
    if (!getIt.isRegistered<DesktopScreenProvider>()) return;
    final provider = getIt<DesktopScreenProvider>();
    if (provider.isMobile.value) return;
    _previousDesktopImmersive = provider.desktopImmersiveMode.value;
    provider.desktopImmersiveMode.value = true;
  }

  void _exitReaderImmersiveShell() {
    final previous = _previousDesktopImmersive;
    if (previous == null) return;
    _previousDesktopImmersive = null;
    if (!getIt.isRegistered<DesktopScreenProvider>()) return;
    getIt<DesktopScreenProvider>().desktopImmersiveMode.value = previous;
  }

  Future<void> _restoreReaderPaper() async {
    final preferences = await ReaderPreferences.load();
    if (!mounted) return;
    setState(() => _readerBgColor = preferences.paperColor);
  }

  void _scheduleImmersiveMode() {
    _immersiveTimer?.cancel();
    // 报错时正文没有可交互区域，再自动隐藏顶栏会让用户连返回都点不到。
    if (controller.errorMessage.value.isNotEmpty) return;
    // 空闲计时（非动画），时长不参与动效档位
    _immersiveTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || controller.errorMessage.value.isNotEmpty) return;
      _isImmersive.value = true;
    });
  }

  void _setMobileImmersive(bool value) {
    _isImmersive.value = value;
    if (!value) _scheduleImmersiveMode();
  }

  void _exitImmersiveMode() {
    _immersiveTimer?.cancel();
    if (!mounted || !_isImmersive.value) return;
    _isImmersive.value = false;
  }

  void _showAnnotationPanel() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.notes);

  void _showReaderSettingsSheet() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.settings);

  void _showBookInfoDialog() {
    final libraryVm = Get.find<NovelLibraryViewModel>();
    showDialog<void>(
      context: context,
      builder: (ctx) =>
          LibraryBookInfoDialog(metadata: novel, viewModel: libraryVm),
    );
  }

  void _showReaderMoreSheet() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.more);

  void _showCatalogPanel() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.catalog);

  void _showSearchPanel() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.search);

  Map<ReaderPanelKind, WidgetBuilder> _readerPanelBuilders() => {
    ReaderPanelKind.catalog: (context) => ReaderCatalogPanel.local(
      controller: controller,
      currentPage: () => _pageIndex + 1,
      pageCount: () => _pageCount,
      annotationController: annotationController,
      paperColor: _readerBgColor,
      onClose: () => _readerPanelKey.currentState?.close(),
      chapterTitle: (index) => index >= 0 && index < controller.chapters.length
          ? controller.chapters[index].title
          : '第 ${index + 1} 章',
      onAnnotationJump: (annotation) async =>
          annotationController.requestJump(annotation),
      onSearch: (keyword) async {
        final results = await controller.searchReader(keyword);
        if (results.isNotEmpty) await controller.completeReaderSearch(keyword);
        return results;
      },
      onSearchSelected: controller.selectReaderSearchResult,
    ),
    ReaderPanelKind.notes: (context) => ReaderAnnotationPanel(
      controller: annotationController,
      paperColor: _readerBgColor,
      onClose: () => _readerPanelKey.currentState?.close(),
      chapterTitle: (index) => index >= 0 && index < controller.chapters.length
          ? controller.chapters[index].title
          : '第 ${index + 1} 章',
      onJump: (annotation) async =>
          annotationController.requestJump(annotation),
    ),
    ReaderPanelKind.settings: (context) => ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: ColoredBox(
        color: _readerBgColor,
        child: ReaderSettingsSheet(
          fontSize: controller.fontSize.value,
          lineHeightPixels:
              controller.lineHeight.value * controller.fontSize.value,
          paperColor: _readerBgColor,
          onFontSizeChanged: controller.setFontSize,
          onLineHeightChanged: controller.setLineHeight,
          onPaperColorChanged: (color) {
            setState(() => _readerBgColor = color);
            unawaited(ReaderPreferences.savePaperColor(color));
          },
        ),
      ),
    ),
    ReaderPanelKind.more: (context) => ReaderMorePanel(
      title: novel.title,
      author: novel.author,
      coverPath: novel.coverPath,
      paperColor: _readerBgColor,
      onBookInfo: () {
        _readerPanelKey.currentState?.close();
        _showBookInfoDialog();
      },
      actions: [
        ReaderMoreAction(
          icon: const DrawIcon(StrokeIcons.list, size: 24),
          label: '章节列表',
          onTap: _showCatalogPanel,
        ),
        ReaderMoreAction(
          icon: const DrawIcon(StrokeIcons.search, size: 24),
          label: '搜索正文',
          onTap: _showSearchPanel,
        ),
        ReaderMoreAction(
          icon: Obx(
            () => Badge(
              isLabelVisible: annotationController.count > 0,
              label: Text('${annotationController.count}'),
              child: const DrawIcon(StrokeIcons.bookmark, size: 24),
            ),
          ),
          label: '书签与批注',
          onTap: _showAnnotationPanel,
        ),
      ],
    ),
    ReaderPanelKind.search: (context) => ReaderSearchPanel(
      initialQuery: controller.lastSearchQuery.value,
      history: controller.searchHistory.toList(),
      paperColor: _readerBgColor,
      onSearch: controller.searchReader,
      onSelected: (result) {
        _readerPanelKey.currentState?.close();
        unawaited(controller.selectReaderSearchResult(result));
      },
      onSearchCompleted: (keyword, _) =>
          unawaited(controller.completeReaderSearch(keyword)),
      onClose: () => _readerPanelKey.currentState?.close(),
    ),
  };

  EdgeInsets _mobileReaderImmersivePadding() {
    return EdgeInsets.only(
      top: AppTheme.metrics.kSpace16,
      bottom: AppTheme.metrics.kSpace24,
    );
  }

  double _mobileReaderBottomBarHeight() {
    return scaleW(60) + MediaQuery.paddingOf(context).bottom;
  }

  EdgeInsets _mobileReaderContentPadding(BuildContext context) {
    final mediaPadding = MediaQuery.paddingOf(context);
    final immersivePadding = _mobileReaderImmersivePadding();

    return EdgeInsets.fromLTRB(
      AppTheme.metrics.kSpace16,
      mediaPadding.top + immersivePadding.top + scaleW(44),
      AppTheme.metrics.kSpace16,
      mediaPadding.bottom +
          immersivePadding.bottom +
          _mobileReaderBottomBarHeight(),
    );
  }

  /// 桌面分页正文的上下留白。
  ///
  /// 顶栏/底栏是覆盖层不占布局，但排版必须预留它们和窗口安全区，否则首行
  /// 贴着窗口上沿、末行压住进度条。左右留白不在这里算：章节列表打开时可读区
  /// 并不等于整窗宽度，交给 ReaderContent 按真实约束居中。
  EdgeInsets _desktopReaderContentPadding(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(
      AppTheme.metrics.kSpace48,
      insets.top + scaleW(44) + AppTheme.metrics.kSpace24,
      AppTheme.metrics.kSpace48,
      insets.bottom + scaleW(60) + AppTheme.metrics.kSpace24,
    );
  }

  static const Duration _kOverlayAnim = Duration(milliseconds: 300);

  void _handleDesktopProgress(double fraction) {
    controller.updateChapterFraction(fraction);
    if (!mounted || (_desktopProgress - fraction).abs() < 0.002) return;
    setState(() => _desktopProgress = fraction);
  }

  void _turnDesktopPage(int direction) {
    if (controller.isLoading.value) return;
    _desktopReaderKey.currentState?.turnPage(direction);
  }

  void _scrollDesktopToEdge({required bool end}) {
    if (controller.isLoading.value) return;
    _desktopReaderKey.currentState?.jumpToEdge(end: end);
  }

  KeyEventResult _handleReaderKeyEvent(
    KeyEvent event, {
    required bool isNarrow,
  }) {
    if (isNarrow) return KeyEventResult.ignored;
    final action = readerKeyboardAction(
      event,
      controlPressed: HardwareKeyboard.instance.isControlPressed,
      shiftPressed: HardwareKeyboard.instance.isShiftPressed,
    );
    switch (action) {
      case ReaderKeyboardAction.previousPage:
        _turnDesktopPage(-1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.nextPage:
        _turnDesktopPage(1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.chapterStart:
        _scrollDesktopToEdge(end: false);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.chapterEnd:
        _scrollDesktopToEdge(end: true);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.search:
        _showSearchPanel();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.increaseFont:
        controller.increaseFontSize();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.decreaseFont:
        controller.decreaseFontSize();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.escape:
        if (_readerPanelKey.currentState?.isOpen ?? false) {
          _readerPanelKey.currentState?.close();
        } else if (controller.searchMatches.isNotEmpty) {
          controller.clearSearch();
        } else {
          _leaveReader(context);
        }
        return KeyEventResult.handled;
      case ReaderKeyboardAction.none:
        return KeyEventResult.ignored;
    }
  }

  /// 移动端点标题切换侧边栏；桌面端阅读器已经隐藏外壳侧栏，不响应。
  void _toggleSidebarFromTitle() {
    if (!Get.isRegistered<SidebarController>()) return;
    final sidebar = Get.find<SidebarController>();
    _isImmersive.value = false;
    // `/novel-reader` 是「默认隐藏侧栏」的页面，路由会先把 isHidden 置位；
    // 此时只翻 isExpanded 栏宽仍然是 0，看上去就是点了没反应。
    sidebar.initMobileMode();
    if (sidebar.isHidden.value) {
      sidebar.cycleVisibility();
    } else {
      sidebar.toggleSidebar();
    }
    _logger.info('[阅读器] 标题切换侧边栏: expanded=${sidebar.isExpanded.value}');
  }

  /// 阅读页自己的移动端侧栏浮层。
  ///
  /// `/novel-reader` 是顶层路由，外壳的 `DesktopLayout` 不在树上，光改
  /// `SidebarController` 没有任何组件会响应。这里在阅读页再挂一层同样的
  /// 浮动侧栏，展开状态仍由全局同一个控制器驱动，两边才是真正联动的。
  /// 收起时整层禁用手势：否则它自带的左缘拖拽条会抢走「左缘右滑返回书库」。
  Widget _buildMobileSidebarOverlay() {
    if (!Get.isRegistered<SidebarController>()) {
      return const SizedBox.shrink();
    }
    final sidebar = Get.find<SidebarController>();
    return Obx(() {
      return IgnorePointer(
        ignoring: !sidebar.isExpanded.value,
        child: CollapsibleSidebar(
          groups: DesktopLayout.getDefaultSidebarGroups(
            remoteMode: getIt<NodeSettingsService>().isRemoteMode,
          ),
        ),
      );
    });
  }

  /// 离开阅读页时收起侧栏：阅读页的浮层随页面销毁，展开态要是留着，
  /// 回到书库会看到侧栏自己弹出来。
  void _closeSidebarOnExit() {
    if (!Get.isRegistered<SidebarController>()) return;
    final sidebar = Get.find<SidebarController>();
    if (sidebar.isExpanded.value) sidebar.closeSidebar();
  }

  /// 退出阅读器：优先用所在 Navigator 出栈。
  ///
  /// 阅读器既可能由 GoRoute 打开，也可能被搜索页等手动 push 到根 Navigator 上；
  /// 只用 `context.pop()` 会在后一种情况下绕过手动路由。先问 Navigator 最稳。
  void _leaveReader(BuildContext ctx) {
    final navigator = Navigator.of(ctx);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    if (ctx.canPop()) {
      ctx.pop();
    } else {
      ctx.go('/collection/library');
    }
  }

  @override
  Widget build(BuildContext context) {
    // 注入 context 供 ViewModel 显示对话框（MaterialApp.router 不支持 Get.dialog）
    controller.setContext(context);
    final isNarrow = isPhoneWidth(MediaQuery.of(context).size.width);

    // 移动端默认收起章节列表
    if (isNarrow && controller.chapters.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.showChapterList.value) {
          controller.showChapterList.value = false;
        }
      });
    }

    final reader = ReaderPaperTheme(
      paperColor: _readerBgColor,
      child: Builder(
        builder: (context) => Focus(
          autofocus: true,
          onKeyEvent: (node, event) =>
              _handleReaderKeyEvent(event, isNarrow: isNarrow),
          child: _buildContent(context, isNarrow),
        ),
      ),
    );
    if (!isNarrow) return reader;
    // 移动端阅读页是顶层路由，外壳侧栏不在树上：标题点按后要能看到侧栏，
    // 就在页面最外层补一层浮动侧栏，盖在阅读器自己的 Scaffold 之上。
    return Stack(
      fit: StackFit.expand,
      children: [reader, _buildMobileSidebarOverlay()],
    );
  }

  Widget _buildContent(BuildContext context, bool isNarrow) {
    if (isNarrow) {
      // 移动端布局：Stack 覆盖层管理 AppBar / BottomBar，支持沉浸模式动画
      return Obx(() {
        return ReaderImmersiveSystemUi(
          immersive: _isImmersive.value,
          child: Scaffold(
            body: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _scheduleImmersiveMode,
              child: Stack(
                children: [
                  // ── 内容区 ──────────────────────────────────────────────────
                  AnimatedContainer(
                    duration: AppMotion.base,
                    color: _readerBgColor,
                    child: Column(
                      children: [
                        Expanded(
                          child: NotificationListener<UserScrollNotification>(
                            onNotification: (notification) {
                              if (notification.direction ==
                                  ScrollDirection.reverse) {
                                _scheduleImmersiveMode();
                              } else if (notification.direction ==
                                  ScrollDirection.forward) {
                                _exitImmersiveMode();
                              }
                              return false;
                            },
                            child: Obx(() {
                              if (controller.isLoading.value) {
                                return const Center(
                                  child: CircularProgressIndicator(),
                                );
                              }
                              if (controller.errorMessage.value.isNotEmpty) {
                                return _buildErrorView();
                              }
                              return ReaderCenterTapRegion(
                                onTap: () =>
                                    _setMobileImmersive(!_isImmersive.value),
                                child: ReaderContent(
                                  key: _mobileReaderKey,
                                  controller: controller,
                                  annotationController: annotationController,
                                  backgroundColor: _readerBgColor,
                                  contentPadding: _mobileReaderContentPadding(
                                    context,
                                  ),
                                  paginated: true,
                                  onPageCountChanged: (count) {
                                    if (_pageCount == count) return;
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          if (!mounted || _pageCount == count) {
                                            return;
                                          }
                                          setState(() => _pageCount = count);
                                        });
                                  },
                                  onPageChanged: (index) {
                                    _pageIndex = index;
                                    _scheduleImmersiveMode();
                                  },
                                  onProgressChanged:
                                      controller.updateChapterFraction,
                                  onSwipeToPreviousChapter:
                                      controller.hasPreviousChapter()
                                      ? () {
                                          _pageIndex = 0;
                                          controller.previousChapter(
                                            initialFraction: 1,
                                          );
                                        }
                                      : null,
                                  onSwipeToNextChapter:
                                      controller.hasNextChapter()
                                      ? () {
                                          _pageIndex = 0;
                                          controller.nextChapter();
                                        }
                                      : null,
                                ),
                              );
                            }),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // ── 左右边缘返回：左缘右滑 / 右缘左滑退出阅读 ───────────────
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: true,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: false,
                      onBack: () => _leaveReader(context),
                    ),
                  ),

                  // ── 顶部 AppBar 覆盖层（沉浸时上滑隐藏）─────────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Obx(() {
                      // 报错时强制显示顶栏，保证永远有返回入口
                      final isImmersive =
                          _isImmersive.value &&
                          controller.errorMessage.value.isEmpty;
                      return IgnorePointer(
                        ignoring: isImmersive,
                        child: AnimatedSlide(
                          duration: _kOverlayAnim,
                          curve: AppMotion.decelerate,
                          offset: isImmersive
                              ? const Offset(0, -1)
                              : Offset.zero,
                          child: SafeArea(
                            bottom: false,
                            child: Obx(() {
                              final libraryVm =
                                  Get.find<NovelLibraryViewModel>();
                              final isFavorite =
                                  libraryVm.novels
                                      .firstWhereOrNull(
                                        (item) => item.id == novel.id,
                                      )
                                      ?.isFavorite ??
                                  false;
                              return ReaderTopBar(
                                title: novel.title,
                                backgroundColor: _readerBgColor,
                                isBookmarked: isFavorite,
                                onTitlePressed: _toggleSidebarFromTitle,
                                onBackPressed: () => _leaveReader(context),
                                onBookmarkPressed: () =>
                                    libraryVm.toggleFavorite(novel.id),
                                onMorePressed: _showReaderMoreSheet,
                              );
                            }),
                          ),
                        ),
                      );
                    }),
                  ),

                  if (_pageCount > 0)
                    Positioned(
                      right: scaleW(16),
                      bottom: _mobileReaderBottomBarHeight() + scaleW(8),
                      child: Obx(
                        () => IgnorePointer(
                          ignoring:
                              _isImmersive.value &&
                              controller.errorMessage.value.isEmpty,
                          child: Material(
                            color: _readerBgColor.withAlpha(220),
                            borderRadius: BorderRadius.circular(scaleW(12)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '上一页',
                                  onPressed: () => _mobileReaderKey.currentState
                                      ?.turnPage(-1),
                                  icon: DrawIcon(StrokeIcons.chevronLeft),
                                ),
                                Text(
                                  '${_pageIndex + 1}/$_pageCount',
                                  key: const ValueKey<String>(
                                    'reader-page-indicator',
                                  ),
                                  style: AppTextStyles.caption(context),
                                ),
                                IconButton(
                                  tooltip: '下一页',
                                  onPressed: () => _mobileReaderKey.currentState
                                      ?.turnPage(1),
                                  icon: DrawIcon(StrokeIcons.chevronRight),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // ── 底部 BottomBar 覆盖层（沉浸时下滑隐藏）──────────────────
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Obx(() {
                      final isImmersive =
                          _isImmersive.value &&
                          controller.errorMessage.value.isEmpty;
                      return IgnorePointer(
                        ignoring: isImmersive,
                        child: AnimatedSlide(
                          duration: _kOverlayAnim,
                          curve: AppMotion.decelerate,
                          offset: isImmersive
                              ? const Offset(0, 1)
                              : Offset.zero,
                          child: ReaderBottomBar(
                            backgroundColor: _readerBgColor,
                            onCatalogPressed: () {
                              _exitImmersiveMode();
                              _showCatalogPanel();
                            },
                            onNotesPressed: _showAnnotationPanel,
                            onSettingsPressed: _showReaderSettingsSheet,
                          ),
                        ),
                      );
                    }),
                  ),
                  ReaderPanelHost(
                    panelKey: _readerPanelKey,
                    paperColor: _readerBgColor,
                    onOpenChanged: (open) {
                      if (open) {
                        _exitImmersiveMode();
                      } else {
                        _scheduleImmersiveMode();
                      }
                    },
                    builders: _readerPanelBuilders(),
                  ),
                ],
              ),
            ),
          ),
        );
      });
    }

    // 桌面端布局：底部导航「目录」已经能打开章节目录面板，
    // 不再额外占一条左侧栏，正文可以铺满整个内容区。
    return Scaffold(
      backgroundColor: _readerBgColor,
      body: Row(
        children: [
          Expanded(
            child: Obx(() {
              final immersive = _isImmersive.value;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: Container(
                      color: _readerBgColor,
                      child: NotificationListener<UserScrollNotification>(
                        onNotification: (notification) {
                          if (notification.direction ==
                              ScrollDirection.reverse) {
                            _isImmersive.value = true;
                          } else if (notification.direction ==
                              ScrollDirection.forward) {
                            _exitImmersiveMode();
                          }
                          return false;
                        },
                        child: ReaderCenterTapRegion(
                          onTap: () => _setMobileImmersive(!immersive),
                          child: Obx(() {
                            if (controller.isLoading.value) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            if (controller.errorMessage.value.isNotEmpty) {
                              return _buildErrorView();
                            }
                            return ReaderContent(
                              key: _desktopReaderKey,
                              controller: controller,
                              annotationController: annotationController,
                              backgroundColor: _readerBgColor,
                              contentPadding: _desktopReaderContentPadding(
                                context,
                              ),
                              // 桌面端与移动端统一走分页，上下滚动的自然流不再保留
                              paginated: true,
                              onPageCountChanged: (count) {
                                if (_pageCount == count) return;
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (!mounted || _pageCount == count) return;
                                  setState(() => _pageCount = count);
                                });
                              },
                              onPageChanged: (index) => _pageIndex = index,
                              onProgressChanged: _handleDesktopProgress,
                              onSwipeToPreviousChapter:
                                  controller.hasPreviousChapter()
                                  ? () {
                                      _pageIndex = 0;
                                      controller.previousChapter(
                                        initialFraction: 1,
                                      );
                                    }
                                  : null,
                              onSwipeToNextChapter: controller.hasNextChapter()
                                  ? () {
                                      _pageIndex = 0;
                                      controller.nextChapter();
                                    }
                                  : null,
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: true,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: false,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  ReaderImmersiveOverlay(
                    // 报错时保持顶栏/底栏可见，避免沉浸态下无返回按钮可点
                    visible:
                        !immersive || controller.errorMessage.value.isNotEmpty,
                    top: SafeArea(
                      bottom: false,
                      child: Obx(() {
                        final libraryVm = Get.find<NovelLibraryViewModel>();
                        final isFavorite =
                            libraryVm.novels
                                .firstWhereOrNull((item) => item.id == novel.id)
                                ?.isFavorite ??
                            false;
                        return ReaderTopBar(
                          title: novel.title,
                          backgroundColor: _readerBgColor,
                          isBookmarked: isFavorite,
                          onBackPressed: () => _leaveReader(context),
                          onBookmarkPressed: () =>
                              libraryVm.toggleFavorite(novel.id),
                          onMorePressed: _showReaderMoreSheet,
                        );
                      }),
                    ),
                    bottom: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Material(
                          color: _readerBgColor.withAlpha(230),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: AppTheme.metrics.kSpace16,
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: '上一页',
                                  onPressed: () => _turnDesktopPage(-1),
                                  icon: DrawIcon(StrokeIcons.chevronLeft),
                                ),
                                Expanded(
                                  child: LinearProgressIndicator(
                                    key: const ValueKey<String>(
                                      'reader-progress',
                                    ),
                                    value: controller.chapters.isEmpty
                                        ? 0
                                        : ((controller
                                                          .currentChapterIndex
                                                          .value +
                                                      _desktopProgress) /
                                                  controller.chapters.length)
                                              .clamp(0.0, 1.0),
                                    minHeight: scaleW(3),
                                  ),
                                ),
                                SizedBox(width: AppTheme.metrics.kSpace12),
                                Text(
                                  // 分页后优先显示页码；页码尚未就绪时退回章节内百分比
                                  _pageCount > 0
                                      ? '${_pageIndex + 1}/$_pageCount'
                                      : '${(_desktopProgress * 100).toStringAsFixed(0)}%',
                                  key: const ValueKey<String>(
                                    'reader-page-indicator',
                                  ),
                                  style: AppTextStyles.caption(context),
                                ),
                                SizedBox(width: AppTheme.metrics.kSpace12),
                                IconButton(
                                  tooltip: '下一页',
                                  onPressed: () => _turnDesktopPage(1),
                                  icon: DrawIcon(StrokeIcons.chevronRight),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ReaderBottomBar(
                          backgroundColor: _readerBgColor,
                          onCatalogPressed: _showCatalogPanel,
                          onNotesPressed: _showAnnotationPanel,
                          onSettingsPressed: _showReaderSettingsSheet,
                        ),
                      ],
                    ),
                  ),
                  ReaderPanelHost(
                    panelKey: _readerPanelKey,
                    paperColor: _readerBgColor,
                    onOpenChanged: (open) {
                      if (open) {
                        _exitImmersiveMode();
                      } else {
                        _scheduleImmersiveMode();
                      }
                    },
                    builders: _readerPanelBuilders(),
                  ),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView() {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.errorOutline,
            size: m.iconSize64,
            color: s.danger.color,
          ),
          SizedBox(height: m.kSpace16),
          Text(
            controller.errorMessage.value,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize15,
              color: s.danger.color,
            ),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: m.kSpace16),
          Wrap(
            spacing: m.kSpace12,
            runSpacing: m.kSpace8,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: () => controller.loadNovelContent(),
                icon: DrawIcon(StrokeIcons.refresh),
                label: const Text('重试'),
              ),
              // 报错页必须自带返回：沉浸层即使因为异常状态没恢复，
              // 用户也不至于只能强行关闭应用。
              OutlinedButton.icon(
                onPressed: () => _leaveReader(context),
                icon: DrawIcon(StrokeIcons.arrowBack),
                label: const Text('返回书库'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
