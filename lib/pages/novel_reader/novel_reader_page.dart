import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';

import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';
import 'package:slime_works/pages/novel_reader/components/chapter_list.dart';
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
  final ScrollController _desktopScrollController = ScrollController();
  final GlobalKey<ReaderContentState> _mobileReaderKey = GlobalKey();
  double _desktopProgress = 0;
  Timer? _immersiveTimer;
  // 阅读页正文背景色：由用户在阅读设置里选，属于内容主题而非界面语义色，不进 AppSemantic
  // 默认值与整排预设都收口在 AppReaderPaper（两处阅读器共用）
  Color _readerBgColor = AppReaderPaper.parchment;

  /// 本地沉浸模式状态（替代全局 DesktopScreenProvider.mobileImmersiveMode）
  final RxBool _isImmersive = false.obs;
  int _pageIndex = 0;
  int _pageCount = 1;

  @override
  void initState() {
    super.initState();
    // 优先使用传入的 novel，如果没有则尝试从 Get.arguments 获取（兼容旧代码）
    novel = widget.novel ?? Get.arguments as NovelMetadata;
    controller = Get.put(NovelReaderViewModel(novel), tag: novel.id);
    annotationController = NovelAnnotationController(
      repository: LocalNovelAnnotationRepository(),
      novelId: novel.id,
    );
    unawaited(annotationController.load().catchError((Object _) {}));
    _logger.info('[阅读器] 初始化: ${novel.title} (ID: ${novel.id})');
  }

  @override
  void dispose() {
    _immersiveTimer?.cancel();
    _desktopScrollController.dispose();
    _isImmersive.close();
    annotationController.onClose();
    try {
      Get.delete<NovelReaderViewModel>(tag: novel.id);
    } catch (_) {}
    super.dispose();
  }

  void _scheduleImmersiveMode() {
    _immersiveTimer?.cancel();
    // 空闲计时（非动画），时长不参与动效档位
    _immersiveTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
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

  void _showAnnotationPanel() {
    showReaderAnnotationPanel(
      context,
      controller: annotationController,
      chapterTitle: (index) => index >= 0 && index < controller.chapters.length
          ? controller.chapters[index].title
          : '第 ${index + 1} 章',
      onJump: (annotation) async =>
          annotationController.requestJump(annotation),
    );
  }

  void _showReaderSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final s = AppSemantic.of(context);
            final m = AppTheme.metrics;
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  m.kSpace16,
                  m.kSpace16,
                  m.kSpace16,
                  m.kSpace24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('阅读设置', style: AppTextStyles.sectionTitle(context)),
                    SizedBox(height: m.kSpace12),
                    Row(
                      children: [
                        const Text('字体大小'),
                        const Spacer(),
                        IconButton(
                          onPressed: () {
                            controller.decreaseFontSize();
                            setModalState(() {});
                          },
                          icon: DrawIcon(StrokeIcons.removeCircleOutline),
                        ),
                        Obx(
                          () => Text(
                            controller.fontSize.value.toStringAsFixed(0),
                          ),
                        ),
                        IconButton(
                          onPressed: () {
                            controller.increaseFontSize();
                            setModalState(() {});
                          },
                          icon: DrawIcon(StrokeIcons.addCircleOutline),
                        ),
                      ],
                    ),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    Row(
                      children: [
                        const Text('行间距'),
                        const Spacer(),
                        Obx(
                          () => Text(
                            controller.lineHeight.value.toStringAsFixed(1),
                          ),
                        ),
                      ],
                    ),
                    Obx(
                      () => Slider(
                        value: controller.lineHeight.value,
                        min: 1.2,
                        max: 2.6,
                        divisions: 7,
                        label: controller.lineHeight.value.toStringAsFixed(1),
                        onChanged: (value) {
                          controller.setLineHeight(value);
                          setModalState(() {});
                        },
                      ),
                    ),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    const Text('背景色'),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    Wrap(
                      spacing: m.kSpace10,
                      children: AppReaderPaper.presets
                          .map(
                            (color) => GestureDetector(
                              onTap: () {
                                setState(() => _readerBgColor = color);
                                setModalState(() {});
                              },
                              child: Container(
                                width: scaleW(30),
                                height: scaleW(30),
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _readerBgColor == color
                                        ? s.accent
                                        : s.border,
                                    // 选中环加粗一档，未选中保持 1 逻辑像素发丝描边
                                    width: _readerBgColor == color
                                        ? scaleW(2)
                                        : 1,
                                  ),
                                ),
                              ),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showBookInfoDialog() {
    final libraryVm = Get.find<NovelLibraryViewModel>();
    showDialog<void>(
      context: context,
      builder: (ctx) =>
          LibraryBookInfoDialog(metadata: novel, viewModel: libraryVm),
    );
  }

  void _showReaderMoreSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: DrawIcon(StrokeIcons.list),
              title: const Text('章节列表'),
              onTap: () {
                Navigator.pop(context);
                controller.toggleChapterList();
              },
            ),
            ListTile(
              leading: DrawIcon(StrokeIcons.search),
              title: const Text('搜索正文'),
              onTap: () {
                Navigator.pop(context);
                controller.showSearchDialog();
              },
            ),
            ListTile(
              leading: Badge(
                isLabelVisible: annotationController.count > 0,
                label: Text('${annotationController.count}'),
                child: DrawIcon(StrokeIcons.bookmark),
              ),
              title: const Text('书签与批注'),
              onTap: () {
                Navigator.pop(context);
                _showAnnotationPanel();
              },
            ),
            ListTile(
              leading: DrawIcon(StrokeIcons.infoOutline),
              title: const Text('书籍详情'),
              onTap: () {
                Navigator.pop(context);
                _showBookInfoDialog();
              },
            ),
          ],
        ),
      ),
    );
  }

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

  static const Duration _kOverlayAnim = Duration(milliseconds: 300);

  void _handleDesktopProgress(double fraction) {
    controller.updateChapterFraction(fraction);
    if (!mounted || (_desktopProgress - fraction).abs() < 0.002) return;
    setState(() => _desktopProgress = fraction);
  }

  void _turnDesktopPage(int direction) {
    if (!_desktopScrollController.hasClients || controller.isLoading.value) {
      return;
    }
    final position = _desktopScrollController.position;
    if (position.maxScrollExtent <= 1) {
      if (direction > 0) {
        controller.nextChapter();
      } else {
        controller.previousChapter();
      }
      return;
    }
    if (direction > 0 && position.pixels >= position.maxScrollExtent - 1) {
      controller.nextChapter();
      return;
    }
    if (direction < 0 && position.pixels <= position.minScrollExtent + 1) {
      controller.previousChapter();
      return;
    }
    final target =
        (position.pixels + direction * position.viewportDimension * 0.88).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
    _desktopScrollController.animateTo(
      target,
      duration: AppMotion.base,
      curve: AppMotion.decelerate,
    );
  }

  void _scrollDesktopToEdge({required bool end}) {
    if (!_desktopScrollController.hasClients) return;
    final position = _desktopScrollController.position;
    _desktopScrollController.animateTo(
      end ? position.maxScrollExtent : position.minScrollExtent,
      duration: AppMotion.slow,
      curve: AppMotion.decelerate,
    );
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
        controller.showSearchDialog();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.increaseFont:
        controller.increaseFontSize();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.decreaseFont:
        controller.decreaseFontSize();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.escape:
        if (controller.searchMatches.isNotEmpty) {
          controller.clearSearch();
        } else if (context.canPop()) {
          context.pop();
        } else {
          context.go('/collection/library');
        }
        return KeyEventResult.handled;
      case ReaderKeyboardAction.none:
        return KeyEventResult.ignored;
    }
  }

  Future<void> _shareCurrentChapter() async {
    final content = controller.currentContent.value;
    final isHtml = RegExp(
      r'<\s*(?:p|div|span|br|img)\b|</',
      caseSensitive: false,
    ).hasMatch(content.trim());
    final text = isHtml ? readerHtmlVisibleText(content) : content;
    final selection = annotationController.pendingSelection?.quote;
    await SharePlus.instance.share(
      ShareParams(
        title: novel.title,
        text: selection ?? text,
        subject: novel.title,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 注入 context 供 ViewModel 显示对话框（MaterialApp.router 不支持 Get.dialog）
    controller.setContext(context);
    final isNarrow = MediaQuery.of(context).size.width <= 600;

    // 移动端默认收起章节列表
    if (isNarrow && controller.chapters.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.showChapterList.value) {
          controller.showChapterList.value = false;
        }
      });
    }

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) =>
          _handleReaderKeyEvent(event, isNarrow: isNarrow),
      child: _buildContent(context, isNarrow),
    );
  }

  Widget _buildContent(BuildContext context, bool isNarrow) {
    final s = AppSemantic.of(context);
    if (isNarrow) {
      // 移动端布局：Stack 覆盖层管理 AppBar / BottomBar，支持沉浸模式动画
      return Obx(() {
        final showChapterList = controller.showChapterList.value;

        return Scaffold(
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
                                  if (_pageCount != count) {
                                    setState(() => _pageCount = count);
                                  }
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
                                        controller.previousChapter();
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

                // ── 顶部 AppBar 覆盖层（沉浸时上滑隐藏）─────────────────────
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Obx(() {
                    final isImmersive = _isImmersive.value;
                    return IgnorePointer(
                      ignoring: isImmersive,
                      child: AnimatedSlide(
                        duration: _kOverlayAnim,
                        curve: AppMotion.decelerate,
                        offset: isImmersive ? const Offset(0, -1) : Offset.zero,
                        child: SafeArea(
                          bottom: false,
                          child: Obx(() {
                            final libraryVm = Get.find<NovelLibraryViewModel>();
                            final isFavorite =
                                libraryVm.novels
                                    .firstWhereOrNull(
                                      (item) => item.id == novel.id,
                                    )
                                    ?.isFavorite ??
                                false;
                            return ReaderTopBar(
                              backgroundColor: _readerBgColor,
                              showShare: true,
                              onSharePressed: _shareCurrentChapter,
                              isBookmarked: isFavorite,
                              onBackPressed: () {
                                if (context.canPop()) {
                                  context.pop();
                                } else {
                                  context.go('/collection/library');
                                }
                              },
                              onBookmarkPressed: () =>
                                  libraryVm.toggleFavorite(novel.id),
                              onMorePressed: () => showModalBottomSheet<void>(
                                context: context,
                                builder: (context) => SafeArea(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ListTile(
                                        leading: DrawIcon(StrokeIcons.list),
                                        title: const Text('章节列表'),
                                        onTap: () {
                                          Navigator.pop(context);
                                          controller.toggleChapterList();
                                        },
                                      ),
                                      ListTile(
                                        leading: DrawIcon(StrokeIcons.search),
                                        title: const Text('搜索正文'),
                                        onTap: () {
                                          Navigator.pop(context);
                                          controller.showSearchDialog();
                                        },
                                      ),
                                      ListTile(
                                        leading: Badge(
                                          isLabelVisible:
                                              annotationController.count > 0,
                                          label: Text(
                                            '${annotationController.count}',
                                          ),
                                          child: DrawIcon(StrokeIcons.bookmark),
                                        ),
                                        title: const Text('书签与批注'),
                                        onTap: () {
                                          Navigator.pop(context);
                                          _showAnnotationPanel();
                                        },
                                      ),
                                      ListTile(
                                        leading: DrawIcon(
                                          StrokeIcons.infoOutline,
                                        ),
                                        title: const Text('书籍详情'),
                                        onTap: () {
                                          Navigator.pop(context);
                                          _showBookInfoDialog();
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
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
                        ignoring: _isImmersive.value,
                        child: Material(
                          color: _readerBgColor.withAlpha(220),
                          borderRadius: BorderRadius.circular(scaleW(12)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '上一页',
                                onPressed: () =>
                                    _mobileReaderKey.currentState?.turnPage(-1),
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
                                onPressed: () =>
                                    _mobileReaderKey.currentState?.turnPage(1),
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
                    final isImmersive = _isImmersive.value;
                    return IgnorePointer(
                      ignoring: isImmersive,
                      child: AnimatedSlide(
                        duration: _kOverlayAnim,
                        curve: AppMotion.decelerate,
                        offset: isImmersive ? const Offset(0, 1) : Offset.zero,
                        child: ReaderBottomBar(
                          backgroundColor: _readerBgColor,
                          onCatalogPressed: () {
                            _exitImmersiveMode();
                            controller.toggleChapterList();
                          },
                          onNotesPressed: _showAnnotationPanel,
                          onSettingsPressed: _showReaderSettingsSheet,
                        ),
                      ),
                    );
                  }),
                ),

                // ── 章节列表抽屉覆盖层 ────────────────────────────────────────
                if (showChapterList)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: () {
                        _exitImmersiveMode();
                        controller.toggleChapterList();
                      },
                      child: Container(
                        color: s.scrim,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: GestureDetector(
                            onTap: () {},
                            child: SizedBox(
                              width: MediaQuery.of(context).size.width * 0.75,
                              child: Material(
                                color: s.surface,
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: ChapterList(
                                        controller: controller,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      });
    }

    // 桌面端布局
    return Scaffold(
      backgroundColor: _readerBgColor,
      body: Row(
        children: [
          Obx(() {
            final showList = controller.showChapterList.value;
            final width = controller.chapterListWidth.value;
            return AnimatedContainer(
              duration: AppMotion.base,
              width: showList ? width : 0,
              child: showList
                  ? Row(
                      children: [
                        Expanded(child: ChapterList(controller: controller)),
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeColumn,
                          child: GestureDetector(
                            onHorizontalDragUpdate: (details) {
                              controller.chapterListWidth.value =
                                  (width + details.delta.dx).clamp(
                                    200.0,
                                    600.0,
                                  );
                            },
                            child: Container(
                              width: AppTheme.metrics.kSpace8,
                              color: Colors.transparent,
                              child: Center(
                                child: Container(
                                  width: scaleW(2),
                                  color: s.border,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : null,
            );
          }),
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
                              controller: controller,
                              annotationController: annotationController,
                              backgroundColor: _readerBgColor,
                              contentPadding: EdgeInsets.fromLTRB(
                                AppTheme.metrics.kSpace48,
                                scaleW(60),
                                AppTheme.metrics.kSpace48,
                                scaleW(112),
                              ),
                              scrollController: _desktopScrollController,
                              onProgressChanged: _handleDesktopProgress,
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                  ReaderImmersiveOverlay(
                    visible: !immersive,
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
                          showShare: true,
                          onSharePressed: _shareCurrentChapter,
                          isBookmarked: isFavorite,
                          onBackPressed: () {
                            if (context.canPop()) {
                              context.pop();
                            } else {
                              context.go('/collection/library');
                            }
                          },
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
                                  '${(_desktopProgress * 100).toStringAsFixed(0)}%',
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
                          onCatalogPressed: controller.toggleChapterList,
                          onNotesPressed: _showAnnotationPanel,
                          onSettingsPressed: _showReaderSettingsSheet,
                        ),
                      ],
                    ),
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
          ElevatedButton.icon(
            onPressed: () => controller.loadNovelContent(),
            icon: DrawIcon(StrokeIcons.refresh),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
