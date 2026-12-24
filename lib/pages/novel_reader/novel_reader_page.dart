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
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/reader_immersive_controller.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/core/services/reader_window_launcher.dart';
import 'package:slime_works/core/services/screen_wake_lock.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_catalog_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';
import 'package:slime_works/pages/novel_reader/components/reader_more_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_panel_host.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';

import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/novel_reader_top_bar.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

part 'novel_reader_page_route_guard.dart';

const Loggers _logger = Loggers(name: '阅读器');

/// 书籍阅读器页面
class NovelReaderPage extends StatefulWidget {
  final NovelMetadata? novel;

  /// 第二引擎中的独立阅读窗：隐藏书库收藏/详情与外壳侧栏。
  final bool floatingWindow;
  final VoidCallback? onCloseFloatingWindow;

  /// 悬浮窗中按 Esc：隐藏整个应用，而不是只关闭当前阅读窗。
  final VoidCallback? onEscapeFloatingWindow;

  /// 从书库全文搜索概览点入时的初始定位。
  final int? initialChapterIndex;
  final String? searchKeyword;
  final int? searchPosition;

  const NovelReaderPage({
    super.key,
    this.novel,
    this.floatingWindow = false,
    this.onCloseFloatingWindow,
    this.onEscapeFloatingWindow,
    this.initialChapterIndex,
    this.searchKeyword,
    this.searchPosition,
  });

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
  ReaderPanelKind? _activePanel;
  double _desktopProgress = 0;
  late final ReaderImmersiveController _immersive;
  late final Worker _selectionWorker;
  // 阅读页正文背景色：由用户在阅读设置里选，属于内容主题而非界面语义色，不进 AppSemantic
  // 默认值与整排预设都收口在 AppReaderPaper（两处阅读器共用）
  Color _readerBgColor = AppReaderPaper.snow;
  bool _curlPageTurn = true;
  bool _allowPop = false;
  bool _leaveScheduled = false;

  /// 远程书籍的离线缓存副本不在本机书库数据库中，批注读写会报书籍不存在；
  /// 离线阅读时整组批注入口（笔记/书签/划线/写想法）一律隐藏。
  bool get _annotationsEnabled => parseRemoteNovelId(novel.id) == null;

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
    controller = Get.put(
      NovelReaderViewModel(
        novel,
        initialChapterIndex: widget.initialChapterIndex,
        initialSearchKeyword: widget.searchKeyword,
        initialSearchPosition: widget.searchPosition,
      ),
      tag: novel.id,
    );
    annotationController = NovelAnnotationController(
      repository: LocalNovelAnnotationRepository(),
      novelId: novel.id,
    );
    _immersive = ReaderImmersiveController(
      onEnter: () => _isImmersive.value = true,
      onExit: () => _isImmersive.value = false,
      canEnter: () => controller.errorMessage.value.isEmpty,
    );
    _selectionWorker = ever(
      annotationController.selectionActive,
      _immersive.setSelectionActive,
    );
    _immersive.scheduleIdle();
    if (_annotationsEnabled) {
      unawaited(annotationController.load().catchError((Object _) {}));
    }
    unawaited(_restoreReaderPaper());
    _logger.info('[阅读器] 初始化: ${novel.title} (ID: ${novel.id})');
  }

  @override
  void dispose() {
    _selectionWorker.dispose();
    _immersive.dispose();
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
    if (widget.floatingWindow) return;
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
    setState(() {
      _readerBgColor = preferences.paperColor;
      _curlPageTurn = preferences.curlPageTurn;
    });
  }

  void _scheduleImmersiveMode() => _immersive.userActivity();

  void _toggleImmersive() => _immersive.toggle();

  void _exitImmersiveMode() => _immersive.exit();

  bool _handleReaderScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null &&
        notification.metrics.axis == Axis.horizontal) {
      _immersive.pageTurned();
    } else if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.forward) {
      _exitImmersiveMode();
      _immersive.scheduleIdle();
    }
    return false;
  }

  void _handlePanelChanged(ReaderPanelKind? panel) {
    if (mounted && _activePanel != panel) {
      setState(() => _activePanel = panel);
    }
  }

  void _showAnnotationPanel() {
    if (!_annotationsEnabled) return;
    _readerPanelKey.currentState?.open(ReaderPanelKind.notes);
  }

  int _bottomBarSelectedIndex() {
    if (_annotationsEnabled) {
      return ReaderPanelHost.selectedIndexFor(_activePanel);
    }
    return switch (_activePanel) {
      ReaderPanelKind.catalog => 0,
      ReaderPanelKind.settings => 1,
      _ => -1,
    };
  }

  void _showReaderSettingsSheet() =>
      _readerPanelKey.currentState?.open(ReaderPanelKind.settings);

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

  Future<void> _openFloatingWindow() async {
    final opened = await ReaderWindowLauncher.openLocal(novel);
    if (!mounted || !opened) return;
    // 原窗口退出阅读并保存进度；后续只有第二窗口写同一本书的进度。
    _leaveReader(context);
  }

  void _showCatalogPanel() =>
      _readerPanelKey.currentState?.open(ReaderPanelKind.catalog);

  void _showSearchPanel() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.search);

  Map<ReaderPanelKind, WidgetBuilder> _readerPanelBuilders() => {
    ReaderPanelKind.catalog: (context) => ReaderCatalogPanel.local(
      controller: controller,
      currentPage: () => _pageIndex + 1,
      pageCount: () => _pageCount,
      annotationController: _annotationsEnabled ? annotationController : null,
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
    if (_annotationsEnabled)
      ReaderPanelKind.notes: (context) => ReaderAnnotationPanel(
        controller: annotationController,
        paperColor: _readerBgColor,
        onClose: () => _readerPanelKey.currentState?.close(),
        chapterTitle: (index) =>
            index >= 0 && index < controller.chapters.length
            ? controller.chapters[index].title
            : '第 ${index + 1} 章',
        onJump: (annotation) async =>
            annotationController.requestJump(annotation),
      ),
    ReaderPanelKind.settings: (context) => ColoredBox(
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
        curlPageTurn: _curlPageTurn,
        onCurlPageTurnChanged: (value) {
          setState(() => _curlPageTurn = value);
          unawaited(ReaderPreferences.saveCurlPageTurn(value));
        },
      ),
    ),
    ReaderPanelKind.more: (context) => ReaderMorePanel(
      title: novel.title,
      author: novel.author,
      coverPath: novel.coverPath,
      paperColor: _readerBgColor,
      onBookInfo: widget.floatingWindow
          ? null
          : () {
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
        if (_annotationsEnabled)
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

  /// 桌面分页正文的上下留白。
  ///
  /// 顶栏/底栏是覆盖层不占布局，但排版必须预留它们和窗口安全区，否则首行
  /// 贴着窗口上沿、末行压住进度条。左右留白不在这里算：章节列表打开时可读区
  /// 并不等于整窗宽度，交给 ReaderContent 按真实约束居中。
  EdgeInsets _desktopReaderContentPadding(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(
      AppTheme.metrics.kSpace48,
      insets.top +
          ReaderMobileLayout.topBarHeight +
          AppTheme.metrics.kSpace24,
      AppTheme.metrics.kSpace48,
      insets.bottom +
          ReaderMobileLayout.bottomBarHeight +
          AppTheme.metrics.kSpace24,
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
    final action = readerKeyboardAction(
      event,
      controlPressed: HardwareKeyboard.instance.isControlPressed,
      shiftPressed: HardwareKeyboard.instance.isShiftPressed,
    );
    // 窄窗口保留原有移动端按键行为，但 Esc 必须能关闭面板或隐藏悬浮窗。
    if (isNarrow && action != ReaderKeyboardAction.escape) {
      return KeyEventResult.ignored;
    }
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
        } else if (widget.floatingWindow &&
            widget.onEscapeFloatingWindow != null) {
          widget.onEscapeFloatingWindow!();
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
    _immersive.exit();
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

  void _allowReaderPop() => setState(() => _allowPop = true);

  @override
  Widget build(BuildContext context) =>
      ScreenWakeLockScope(child: _buildReader(context));

  Widget _buildReader(BuildContext context) {
    // 注入 context 供 ViewModel 显示对话框（MaterialApp.router 不支持 Get.dialog）
    controller.setContext(context);
    final isNarrow = ReaderMobileLayout.usesMobileLayout(
      MediaQuery.sizeOf(context).width,
    );

    // 移动端默认收起章节列表
    if (isNarrow && controller.chapters.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.showChapterList.value) {
          controller.showChapterList.value = false;
        }
      });
    }

    final curlActive = _isCurlPageTurnActive(context);
    final reader = ReaderPaperTheme(
      paperColor: _readerBgColor,
      child: Builder(
        builder: (context) => Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent || event is KeyRepeatEvent) {
              _immersive.noteActivity();
            }
            return _handleReaderKeyEvent(event, isNarrow: isNarrow);
          },
          child: _buildContent(context, isNarrow, curlActive),
        ),
      ),
    );
    final body = !isNarrow
        ? reader
        : Stack(
            fit: StackFit.expand,
            children: [reader, _buildMobileSidebarOverlay()],
          );
    return _wrapCurlPopScope(context, body, curlActive);
  }
  Widget _buildContent(BuildContext context, bool isNarrow, bool curlActive) {
    if (isNarrow) {
      // 移动端布局：Stack 覆盖层管理 AppBar / BottomBar，支持沉浸模式动画
      return Obx(() {
        return ReaderImmersiveSystemUi(
          immersive: _isImmersive.value,
          child: Scaffold(
            resizeToAvoidBottomInset: false, // 写想法等弹层弹出键盘时不压缩正文高度，避免重新分页导致页码跳动。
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
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _handleReaderScroll,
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
                                onTap: _toggleImmersive,
                                child: ReaderContent(
                                  key: _mobileReaderKey,
                                  controller: controller,
                                  annotationController: _annotationsEnabled
                                      ? annotationController
                                      : null,
                                  backgroundColor: _readerBgColor,
                                  contentPadding:
                                      ReaderMobileLayout.mobileContentPadding(
                                        MediaQuery.of(context),
                                      ),
                                  paginated: true,
                                  curlPageTurn: _curlPageTurn,
                                  onUserSwipe: _immersive.pageTurned,
                                  onUserActivity: _immersive.noteActivity,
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
                                    if (_pageIndex == index) return;
                                    setState(() => _pageIndex = index);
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
                      enabled: !curlActive,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: false,
                      enabled: !curlActive,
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
                            child: NovelReaderTopBar(
                              novel: novel,
                              backgroundColor: _readerBgColor,
                              onBack: () => _leaveReader(context),
                              onMore: _showReaderMoreSheet,
                              floatingWindow: widget.floatingWindow,
                              mobile: true,
                              onTitlePressed: _toggleSidebarFromTitle,
                              onOpenFloatingWindow: _openFloatingWindow,
                            ),
                          ),
                        ),
                      );
                    }),
                  ),

                  if (_isImmersive.value &&
                      controller.errorMessage.value.isEmpty &&
                      _pageCount > 0)
                    ReaderPageIndicator(
                      page: _pageIndex + 1,
                      pageCount: _pageCount,
                      safeBottom: MediaQuery.paddingOf(context).bottom,
                      safeLeft: MediaQuery.paddingOf(context).left,
                      fontSize: AppTheme.metrics.fontSize12,
                      color: AppReaderPaper.foregroundFor(_readerBgColor),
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
                            selectedIndex: _bottomBarSelectedIndex(),
                            onCatalogPressed: () {
                              _exitImmersiveMode();
                              _showCatalogPanel();
                            },
                            onNotesPressed: _annotationsEnabled
                                ? _showAnnotationPanel
                                : null,
                            onSettingsPressed: _showReaderSettingsSheet,
                          ),
                        ),
                      );
                    }),
                  ),
                  ReaderPanelHost(
                    panelKey: _readerPanelKey,
                    paperColor: _readerBgColor,
                    onOpenChanged: _immersive.setPanelOpen,
                    onPanelChanged: _handlePanelChanged,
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
      resizeToAvoidBottomInset: false,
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
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _handleReaderScroll,
                        child: ReaderCenterTapRegion(
                          onTap: _toggleImmersive,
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
                              annotationController: _annotationsEnabled
                                  ? annotationController
                                  : null,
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
                              onPageChanged: (index) {
                                if (_pageIndex == index) return;
                                _pageIndex = index;
                              },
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
                      enabled: !curlActive,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    child: ReaderEdgeBackGesture(
                      fromLeft: false,
                      enabled: !curlActive,
                      onBack: () => _leaveReader(context),
                    ),
                  ),
                  ReaderImmersiveOverlay(
                    // 报错时保持顶栏/底栏可见，避免沉浸态下无返回按钮可点
                    visible:
                        !immersive || controller.errorMessage.value.isNotEmpty,
                    top: SafeArea(
                      bottom: false,
                      child: NovelReaderTopBar(
                        novel: novel,
                        backgroundColor: _readerBgColor,
                        onBack: () => _leaveReader(context),
                        onMore: _showReaderMoreSheet,
                        floatingWindow: widget.floatingWindow,
                        onOpenFloatingWindow: _openFloatingWindow,
                      ),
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
                          selectedIndex: _bottomBarSelectedIndex(),
                          onCatalogPressed: _showCatalogPanel,
                          onNotesPressed: _annotationsEnabled
                              ? _showAnnotationPanel
                              : null,
                          onSettingsPressed: _showReaderSettingsSheet,
                        ),
                      ],
                    ),
                  ),
                  ReaderPanelHost(
                    panelKey: _readerPanelKey,
                    paperColor: _readerBgColor,
                    onOpenChanged: _immersive.setPanelOpen,
                    onPanelChanged: _handlePanelChanged,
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
