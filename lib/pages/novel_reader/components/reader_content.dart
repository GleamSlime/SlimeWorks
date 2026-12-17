import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_load_timing.dart';
import 'package:slime_works/core/utils/reader_paginator.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_menu.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_page_view.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';
import 'package:slime_works/pages/novel_reader/components/reader_pagination_loading.dart';
import 'package:slime_works/pages/novel_reader/components/reader_translated_paragraph.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

final _logger = Loggers(name: '阅读器');

/// String扩展：统计子字符串出现次数
extension StringOccurrences on String {
  int allOccurrences(String substring) {
    int count = 0;
    int index = 0;
    while ((index = indexOf(substring, index)) != -1) {
      count++;
      index += substring.length;
    }
    return count;
  }
}

/// 是否把嵌入 HTML 的标签统计写进日志（默认关）。
///
/// 这类统计要在 build 里扫整章 HTML，release 版也没法省；平时零开销，
/// 只有正文换行/段落看着不对时临时改成 true 排查。
const bool _kLogHtmlDebugStats = false;

/// 阅读内容区域组件
class ReaderContent extends StatefulWidget {
  final NovelReaderViewModel controller;
  final EdgeInsets? contentPadding;
  final Color? backgroundColor;
  final ScrollController? scrollController;
  final VoidCallback? onSwipeToPreviousChapter;
  final VoidCallback? onSwipeToNextChapter;
  final NovelAnnotationController? annotationController;

  /// 当前章内的滚动比例，用于保存和恢复阅读位置
  final ValueChanged<double>? onProgressChanged;
  final bool paginated;

  /// 手机单页使用纸张卷曲；桌面双栏仍保留横向滑动。
  final bool curlPageTurn;
  final ValueChanged<int>? onPageChanged;
  final VoidCallback? onUserSwipe;
  final VoidCallback? onUserActivity;
  final ValueChanged<int>? onPageCountChanged;

  const ReaderContent({
    super.key,
    required this.controller,
    this.contentPadding,
    this.backgroundColor,
    this.scrollController,
    this.onSwipeToPreviousChapter,
    this.onSwipeToNextChapter,
    this.annotationController,
    this.onProgressChanged,
    this.paginated = false,
    this.curlPageTurn = true,
    this.onUserSwipe,
    this.onUserActivity,
    this.onPageChanged,
    this.onPageCountChanged,
  });

  @override
  State<ReaderContent> createState() => ReaderContentState();
}

class ReaderContentState extends State<ReaderContent> {
  int get pageCount => _screenCount;
  int get currentPage => _pageIndex;
  Offset? _pagePointerDown;
  final ReaderPageDragTracker _pageDrag = ReaderPageDragTracker();
  final Set<int> _annotationPointers = <int>{};
  double _pageDragStartPixels = 0;
  bool _pageDragStartedWithSelection = false;
  PointerDeviceKind? _pagePointerKind;

  /// 桌面滚轮翻页：PageView 是横向的，纵向滚轮不会被它消费，必须自己接管。
  late final ReaderWheelPageTurner _wheelPager = ReaderWheelPageTurner(
    turnPage: (direction) => turnPage(direction),
  );

  void _handlePagePointerDown(PointerDownEvent event) {
    widget.onUserActivity?.call();
    // onUserActivity 只重置空闲计时；点击是否退出沉浸仍由原有中央点击逻辑决定。
    if (_annotationPointers.contains(event.pointer)) return;
    _pagePointerDown = event.localPosition;
    _pagePointerKind = event.kind;
    _pageDragStartPixels = _pageController.hasClients
        ? _pageController.position.pixels
        : 0;
    _pageDragStartedWithSelection =
        widget.annotationController?.pendingSelection != null;
    _pageDrag.onPointerDown(event, hasSelection: _pageDragStartedWithSelection);
  }

  bool get _curlEnabled =>
      widget.curlPageTurn &&
      _columns <= 1 &&
      ReaderMobileLayout.supportsCurlPageTurn();

  void _handlePagePointerMove(PointerMoveEvent event) {
    if (_annotationPointers.contains(event.pointer)) return;
    if (_curlEnabled) return;
    if (!_paginationActive ||
        !widget.paginated ||
        !_pageDrag.onPointerMove(event) ||
        !_pageController.hasClients) {
      return;
    }
    final delta = _pageDrag.delta!;
    final position = _pageController.position;
    position.moveTo(
      (_pageDragStartPixels - delta.dx).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    widget.annotationController?.clearSelection();
  }

  void _handlePagePointerUp(PointerUpEvent event) {
    final down = _pagePointerDown;
    if (_annotationPointers.remove(event.pointer)) {
      _pagePointerDown = null;
      _pageDrag.reset();
      return;
    }
    final pageDragged = _paginationActive && _pageDrag.isActive;
    final pageDragDelta = _pageDrag.delta;
    _pagePointerDown = null;
    _pageDrag.reset();
    final hasActiveSelection =
        widget.annotationController?.pendingSelection != null ||
        _hasExpandedTextSelection();
    if (!hasActiveSelection &&
        (pageDragged ||
            (_pagePointerKind == PointerDeviceKind.touch &&
                !_pageDragStartedWithSelection)) &&
        pageDragDelta != null &&
        pageDragDelta.dx.abs() > MediaQuery.sizeOf(context).width * 0.15 &&
        pageDragDelta.dx.abs() > pageDragDelta.dy.abs()) {
      if (pageDragDelta.dx < 0 && _pageIndex >= _screenCount - 1) {
        widget.onSwipeToNextChapter?.call();
        return;
      }
      if (pageDragDelta.dx > 0 && _pageIndex == 0) {
        widget.onSwipeToPreviousChapter?.call();
        return;
      }
    }
    if (pageDragged) {
      if (_pageController.hasClients) {
        final target =
            (_pageController.position.pixels /
                    _pageController.position.viewportDimension)
                .round()
                .clamp(0, _screenCount - 1);
        _pageController.animateToPage(
          target,
          duration: AppMotion.base,
          curve: AppMotion.decelerate,
        );
      }
      return;
    }
    if (down == null || (event.localPosition - down).distance > 12) return;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    final hasSelection =
        widget.annotationController?.pendingSelection != null ||
        _hasExpandedTextSelection();
    final isDesktop = !ReaderMobileLayout.usesMobileLayout(
      MediaQuery.sizeOf(context).width,
    );
    if (down.dx < width / 3) {
      // 划词后点空白必须还能翻页：早退会让选区永远卡在屏幕上，
      // 用户只能退出阅读器重进才能恢复。
      if (hasSelection && !isDesktop) {
        _dismissSelection();
        return;
      }
      if (hasSelection) _dismissSelection();
      turnPage(-1);
    } else if (down.dx > width * 2 / 3) {
      if (hasSelection && !isDesktop) {
        _dismissSelection();
        return;
      }
      if (hasSelection) _dismissSelection();
      turnPage(1);
    } else if (hasSelection) {
      // 正文中间点按只收起选区气泡，不翻页
      _dismissSelection();
    }
  }

  bool _hasExpandedTextSelection() {
    var expanded = false;
    void visit(Element element) {
      if (expanded) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        final selection =
            (element.state as EditableTextState).textEditingValue.selection;
        if (selection.isValid && !selection.isCollapsed) expanded = true;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return expanded;
  }

  /// 收起选区：控制器里的待批注选区和 EditableText 的真实选区都要清掉。
  void _dismissSelection() {
    widget.annotationController?.clearSelection();
    clearReaderTextSelections(context);
  }

  void _handlePagePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !widget.paginated) return;
    widget.onUserActivity?.call();
    if (HardwareKeyboard.instance.isControlPressed) {
      if (event.scrollDelta.dy.abs() < 8) return;
      if (event.scrollDelta.dy < 0) {
        widget.controller.increaseFontSize();
      } else {
        widget.controller.decreaseFontSize();
      }
      _wheelPager.reset();
      return;
    }
    _wheelPager.handle(event);
  }

  void _handlePagePointerCancel(PointerCancelEvent event) {
    _annotationPointers.remove(event.pointer);
    _pagePointerDown = null;
    _pageDrag.reset();
  }

  bool _handleAnnotationPointer(
    ReaderAnnotationPointerNotification notification,
  ) {
    _annotationPointers.add(notification.pointer);
    return false;
  }

  void turnPage(int direction) {
    if (!_paginationActive ||
        !widget.paginated ||
        _pages.isEmpty ||
        !_pageController.hasClients) {
      return;
    }
    // 按钮/键盘/滚轮/点空白都要能翻出去：选区留着会让人以为翻页失效
    _dismissSelection();
    final target = _pageIndex + direction;
    if (target < 0) {
      widget.onSwipeToPreviousChapter?.call();
    } else if (target >= _screenCount) {
      widget.onSwipeToNextChapter?.call();
    } else if (_curlEnabled) {
      _curlPageKey.currentState?.turnPage(direction);
    } else {
      _pageController.animateToPage(
        target,
        duration: AppMotion.base,
        curve: AppMotion.decelerate,
      );
    }
  }

  /// 跳到本章首/末页（Home/End）。分页模式跳页，滚动模式兜底滚到两端。
  void jumpToEdge({required bool end}) {
    if (_paginationActive &&
        widget.paginated &&
        _pages.isNotEmpty &&
        _pageController.hasClients) {
      _pageController.jumpToPage(end ? _screenCount - 1 : 0);
      return;
    }
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    _scrollController.jumpTo(
      end ? position.maxScrollExtent : position.minScrollExtent,
    );
  }

  void _clearPagination() {
    _paginationGeneration++;
    _paginationInProgress = false;
    _paginationPendingKey = null;
    if (!_paginationActive && _pages.isEmpty) return;
    _paginationActive = false;
    _pages = const [];
    _pageIndex = 0;
    _columns = 1;
    _paginationKey = null;
    _paginationChapter = -1;
    _wheelPager.reset();
    widget.onPageCountChanged?.call(0);
  }

  static const double _kChapterSwipeTrigger = 72;

  late final ScrollController _scrollController;
  late final PageController _pageController;
  final GlobalKey<ReaderCurlPageViewState> _curlPageKey =
      GlobalKey<ReaderCurlPageViewState>();
  late final bool _ownsScrollController;
  List<({String text, int startOffset})> _pages = const [];
  Object? _paginationKey;
  int _paginationChapter = -1;
  bool _paginationActive = false;
  int _pageIndex = 0;

  /// 当前布局的栏数。分页结果始终按「单栏」产出，双栏时两栏共享一屏。
  int _columns = 1;

  int get _screenCount => _columns <= 1
      ? _pages.length
      : (_pages.length + _columns - 1) ~/ _columns;

  /// 大章节走异步分片分页，期间显示进度而不是同步卡死整帧
  bool _paginationInProgress = false;
  Object? _paginationPendingKey;
  int _paginationGeneration = 0;
  final ValueNotifier<double> _paginationProgress = ValueNotifier<double>(0);
  bool _showPlainTextMode = false;
  int _lastChapterIndex = -1;
  String? _lastProgressContent;
  final GlobalKey _searchTargetKey = GlobalKey();
  final GlobalKey _annotationTargetKey = GlobalKey();
  final Map<int, ScrollController> _htmlPageScrollControllers =
      <int, ScrollController>{};
  String? _pendingAnnotationAnchorId;
  double _leadingOverscroll = 0;
  double _trailingOverscroll = 0;
  bool _chapterSwipeLocked = false;

  // 虚拟滚动相关常量和变量
  static const int _virtualScrollThreshold =
      200000; // 200KB 触发虚拟滚动（提高阈值以支持base64图片）
  static const int _chunkSize = 15000; // 每块 15KB（增加块大小避免截断大图片）
  List<String> _contentChunks = [];

  /// _contentChunks 各块在全文中的起始偏移（末位为全文长度），避免每次渲染块都回溯求和
  List<int> _chunkOffsets = const [0];
  String _cachedContent = '';
  bool _useVirtualScroll = false;
  bool _hasImages = false;
  bool _containsHtmlTags = false;

  /// 上一帧产出的已处理 HTML（图片内联 + 段落化），按内容实例 + 章节复用
  String? _processedHtml;
  String? _processedHtmlSource;
  int _processedHtmlChapter = -1;

  /// 整章可见文本 ↔ 源码映射：虚拟滚动每块都要用它换算批注区间，
  /// 按内容实例缓存，避免每个可见块都重新解析整章 HTML。
  String _chapterTextMapHtml = '';
  ReaderHtmlTextMap? _chapterTextMap;

  /// 分页模式下整章可见文本的缓存（无图片 EPUB 需要整章转纯文本再切页）
  String _paginationSourceHtml = '';
  String _paginationSourceText = '';

  // ever() 返回的 Worker 必须显式释放，否则 State（含 MB 级分块缓存）会随监听器泄漏
  Worker? _searchScrollWorker;
  Worker? _selectedSearchWorker;
  Worker? _annotationWorker;
  Worker? _annotationJumpWorker;
  Worker? _annotationContentWorker;
  final SelectionListenerNotifier _htmlSelectionNotifier =
      SelectionListenerNotifier();
  final Map<int, SelectionListenerNotifier> _pagedHtmlSelectionNotifiers =
      <int, SelectionListenerNotifier>{};

  String _regionPlainText = '';
  List<int> _chunkVisibleOffsets = const [0];

  /// 内容是否含 HTML 标签：整段正文只会检查一次，正则提前编译避免每次构建都重建
  static final RegExp _htmlTagPattern = RegExp(
    r'<\s*(p|br|div|span|img|style|h[1-6])\b',
    caseSensitive: false,
  );
  static final RegExp _imgTagPattern = RegExp(
    r'<img[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _closeTagPattern = RegExp(
    r'</p>|</div>|<br/>|<br>',
    caseSensitive: false,
  );
  static final RegExp _paragraphTagPattern = RegExp(
    r'<\s*(p|br|div)\b',
    caseSensitive: false,
  );

  @override
  void initState() {
    super.initState();
    _ownsScrollController = widget.scrollController == null;
    _scrollController = widget.scrollController ?? ScrollController();
    _pageController = PageController();
    // (调试临时代码已移除) 保持默认不强制纯文本，允许 HTML 渲染分支输出调试信息

    // 监听搜索结果滚动触发
    _searchScrollWorker = ever(widget.controller.searchScrollTrigger, (_) {
      _scrollToCurrentSearchResult();
    });

    // 当选中搜索索引变化时强制重建以确保高亮更新（某些 .isNotEmpty 访问可能未触发 Obx 重建）
    _selectedSearchWorker = ever(widget.controller.selectedSearchIndex, (_) {
      if (mounted) setState(() {});
    });
    final annotationController = widget.annotationController;
    if (annotationController != null) {
      _annotationWorker = ever(annotationController.annotations, (_) {
        if (mounted) setState(() {});
      });
      _annotationJumpWorker = ever(annotationController.jumpTarget, (_) {
        if (mounted) _scrollToAnnotation(annotationController.jumpTarget.value);
      });
      _annotationContentWorker = ever(widget.controller.currentContent, (_) {
        final target = annotationController.jumpTarget.value;
        if (mounted && target != null) _scrollToAnnotation(target);
      });
      _htmlSelectionNotifier.addListener(
        () => _handleRegionSelection(_htmlSelectionNotifier),
      );
    }
  }

  @override
  void dispose() {
    _paginationGeneration++;
    _searchScrollWorker?.dispose();
    _selectedSearchWorker?.dispose();
    _annotationWorker?.dispose();
    _annotationJumpWorker?.dispose();
    _annotationContentWorker?.dispose();
    _htmlSelectionNotifier.dispose();
    for (final notifier in _pagedHtmlSelectionNotifiers.values) {
      notifier.dispose();
    }
    for (final scrollController in _htmlPageScrollControllers.values) {
      scrollController.dispose();
    }
    _pageController.dispose();
    _paginationProgress.dispose();
    if (_ownsScrollController) _scrollController.dispose();
    super.dispose();
  }

  /// 将长文本内容分块，每块约 _chunkSize 字符
  /// 保留完整的HTML标签，避免在标签中间切断
  /// 如果启用搜索，先对整个内容进行高亮处理，然后再分块
  List<String> _splitContentIntoChunks(
    String content, {
    bool shouldHighlight = false,
    String keyword = '',
    int? selectedOccurrence,
  }) {
    // 如果需要搜索高亮，先处理整个内容
    String processedContent = content;
    if (shouldHighlight && keyword.isNotEmpty) {
      // 判断是HTML还是纯文本
      final isHtml = _htmlTagPattern.hasMatch(content);
      if (isHtml) {
        processedContent = _highlightHtml(
          content,
          keyword,
          selectedOccurrence: selectedOccurrence,
        );
        // 嵌入本地图片
        processedContent = _embedLocalImages(processedContent);
      }
    }

    final chunks = <String>[];
    if (processedContent.length <= _chunkSize) {
      return [processedContent];
    }

    int start = 0;
    while (start < processedContent.length) {
      int end = (start + _chunkSize).clamp(0, processedContent.length);

      // 如果不是最后一块，尝试在合适的位置分割（避免切断HTML标签）
      if (end < processedContent.length) {
        // 检查是否在img标签内部（特别是base64图片）
        // 用 start 偏移在原串上查找，避免每块都 substring 复制剩余全文（否则整体退化为 O(n²)）
        RegExpMatch? imgMatch;
        for (final match in _imgTagPattern.allMatches(
          processedContent,
          start,
        )) {
          imgMatch = match;
          break;
        }

        if (imgMatch != null && imgMatch.start < end && imgMatch.end > end) {
          // 当前分割点在img标签内部，移动到img标签结束后
          final adjustedEnd = imgMatch.end;
          if (adjustedEnd < processedContent.length) {
            end = adjustedEnd;
            _logger.info(
              '[VirtualScroll] Adjusted split to avoid breaking img tag at position $end',
            );
          }
        } else {
          // 优先在段落结束标签后分割（取本块后半段内最靠后的闭合标签）
          int minDistance = _chunkSize ~/ 2; // 在后半部分寻找分割点
          int bestSplit = -1;
          for (final match in _closeTagPattern.allMatches(
            processedContent,
            start + minDistance,
          )) {
            if (match.end > end) break;
            bestSplit = match.end;
          }

          // 如果找到合适的标签分割点，使用它
          if (bestSplit != -1) {
            end = bestSplit;
          } else {
            // 否则在空白字符处分割，避免切断单词
            for (
              int i = end;
              i > start + minDistance && i < processedContent.length;
              i--
            ) {
              if (processedContent[i] == ' ' || processedContent[i] == '\n') {
                end = i;
                break;
              }
            }
          }
        }
      }

      final chunk = processedContent.substring(start, end);
      chunks.add(chunk);
      start = end;
    }

    _logger.info(
      '[VirtualScroll] Split content into ${chunks.length} chunks, total length: ${processedContent.length}',
    );
    return chunks;
  }

  /// 记录分块结果并同步前缀偏移表，供高亮定位按块序号 O(1) 取起始位置
  void _setContentChunks(List<String> chunks) {
    _contentChunks = chunks;
    _chunkOffsets = List<int>.filled(chunks.length + 1, 0);
    for (int i = 0; i < chunks.length; i++) {
      _chunkOffsets[i + 1] = _chunkOffsets[i] + chunks[i].length;
    }
  }

  List<String> _chunkVisibleOffsetChunks = const [];
  bool? _chunkVisibleOffsetIsHtml;

  void _refreshVisibleChunkOffsets(bool isHtml) {
    // 分块列表没变就不用重算：逐块解析 HTML 取可见长度，在长章节里是每帧开销
    if (_chunkVisibleOffsetIsHtml == isHtml &&
        identical(_contentChunks, _chunkVisibleOffsetChunks)) {
      return;
    }
    _chunkVisibleOffsets = List<int>.filled(_contentChunks.length + 1, 0);
    for (int i = 0; i < _contentChunks.length; i++) {
      final int length = isHtml
          ? readerHtmlVisibleText(_contentChunks[i]).length
          : _contentChunks[i].length;
      _chunkVisibleOffsets[i + 1] = _chunkVisibleOffsets[i] + length;
    }
    _chunkVisibleOffsetChunks = _contentChunks;
    _chunkVisibleOffsetIsHtml = isHtml;
  }

  ReaderHtmlTextMap _chapterTextMapFor(String html) {
    if (!identical(html, _chapterTextMapHtml) && html != _chapterTextMapHtml) {
      _chapterTextMap = ReaderHtmlTextMap.fromHtml(html);
      _chapterTextMapHtml = html;
    }
    return _chapterTextMap!;
  }

  List<NovelAnnotation> _currentAnnotations() {
    final controller = widget.annotationController;
    if (controller == null) return const [];
    return controller.forChapter(widget.controller.currentChapterIndex.value);
  }

  ReaderAnnotationSelection? _selectionFromText(
    TextSelection selection, {
    String? source,
    int baseOffset = 0,
  }) {
    if (!selection.isValid || selection.isCollapsed) return null;
    final start = selection.start;
    final end = selection.end;
    if (start < 0 || end <= start) return null;
    final chapterIndex = widget.controller.currentChapterIndex.value;
    if (chapterIndex < 0 || chapterIndex >= widget.controller.chapters.length) {
      return null;
    }
    final text = source ?? widget.controller.currentContent.value;
    return ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: widget.controller.chapters[chapterIndex].id,
      start: baseOffset + start,
      end: baseOffset + end,
      quote: text.substring(
        start.clamp(0, text.length),
        end.clamp(0, text.length),
      ),
    ).trimmed();
  }

  ReaderAnnotationSelection? _selectionFromRegion(
    SelectedContentRange? range, {
    String? plainText,
    int baseOffset = 0,
    String? html,
  }) {
    if (range == null ||
        range.startOffset < 0 ||
        range.endOffset <= range.startOffset) {
      return null;
    }
    final controller = widget.controller;
    if (controller.currentChapterIndex.value < 0 ||
        controller.currentChapterIndex.value >= controller.chapters.length) {
      return null;
    }
    final text = controller.currentContent.value;
    final isHtml = _htmlTagPattern.hasMatch(text.trim());
    final source = isHtml ? readerHtmlVisibleText(text) : text;
    if (isHtml) {
      final mapped = readerHtmlRangeOffsets(range, html ?? text);
      if (mapped == null) return null;
      return ReaderAnnotationSelection(
        chapterIndex: controller.currentChapterIndex.value,
        chapterId: controller.chapters[controller.currentChapterIndex.value].id,
        start: baseOffset + mapped.start,
        end: baseOffset + mapped.end,
        quote: mapped.quote,
      );
    }
    final start = (baseOffset + range.startOffset).clamp(0, source.length);
    final end = (baseOffset + range.endOffset).clamp(0, source.length);
    if (end <= start) return null;
    return ReaderAnnotationSelection(
      chapterIndex: controller.currentChapterIndex.value,
      chapterId: controller.chapters[controller.currentChapterIndex.value].id,
      start: start,
      end: end,
      quote: source.substring(start, end),
    ).trimmed();
  }

  void _updateSelection(ReaderAnnotationSelection? selection) {
    if (_pageDrag.isActive) return;
    final controller = widget.annotationController;
    if (controller != null) controller.setSelection(selection);
  }

  Widget _textContextMenu(BuildContext context, EditableTextState state) {
    final controller = widget.annotationController;
    return controller == null
        ? AdaptiveTextSelectionToolbar.editableText(editableTextState: state)
        : readerTextContextMenu(context, state, controller);
  }

  Widget _regionContextMenu(BuildContext context, SelectableRegionState state) {
    final controller = widget.annotationController;
    return controller == null
        ? AdaptiveTextSelectionToolbar.selectableRegion(
            selectableRegionState: state,
          )
        : readerRegionContextMenu(context, state, controller);
  }

  SelectedContentRange? _notifierRange(SelectionListenerNotifier notifier) {
    return notifier.registered ? notifier.selection.range : null;
  }

  void _handleRegionSelection(SelectionListenerNotifier notifier) {
    _updateSelection(
      _selectionFromRegion(
        _notifierRange(notifier),
        plainText: _regionPlainText,
      ),
    );
  }

  void _scrollToAnnotation(NovelAnnotation? annotation) {
    if (annotation == null) return;
    if (annotation.chapterIndex !=
        widget.controller.currentChapterIndex.value) {
      widget.controller.goToChapter(annotation.chapterIndex);
      return;
    }
    if (widget.paginated && _pages.isNotEmpty) {
      var targetColumn = 0;
      for (var index = 0; index < _pages.length; index++) {
        if (_pages[index].startOffset <= annotation.start) targetColumn = index;
      }
      final targetScreen = targetColumn ~/ _columns;
      _pageController.jumpToPage(targetScreen);
      _pageIndex = targetScreen;
      widget.onProgressChanged?.call(
        _pages.length <= 1 ? 0.0 : targetColumn / (_pages.length - 1),
      );
    } else {
      setState(() => _pendingAnnotationAnchorId = annotation.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final anchor = _annotationTargetKey.currentContext;
        if (anchor == null) {
          _scrollToSearchResultFallback(annotation.start);
        } else {
          Scrollable.ensureVisible(
            anchor,
            alignment: 0.2,
            duration: AppMotion.base,
            curve: Curves.easeOutCubic,
          );
        }
        _pendingAnnotationAnchorId = null;
      });
    }
    widget.annotationController?.jumpTarget.value = null;
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients && mounted) {
          _scrollController.jumpTo(0);
        }
      });
    }
  }

  /// 桌面宽屏双栏：每栏至少要有 ~440px 的阅读宽度，留出栏距后低于 1000px
  /// 就退回单栏；窗口再窄到手机比例时由外层切移动布局（isNarrow）。
  int _resolveColumnCount(bool isNarrow, double availableWidth) {
    return ReaderMobileLayout.resolveColumns(
      isDesktop: !isNarrow,
      width: availableWidth,
    );
  }

  EdgeInsets _resolvedContentPadding(
    bool isNarrow,
    double availableWidth, {
    int columns = 1,
  }) {
    final m = AppTheme.metrics;
    final provided = widget.contentPadding;
    if (isNarrow) {
      final base = provided ?? EdgeInsets.all(m.kSpace16);
      final media = MediaQuery.paddingOf(context);
      return EdgeInsets.fromLTRB(
        math.max(base.left, media.left),
        base.top,
        math.max(base.right, media.right),
        base.bottom,
      );
    }
    final horizontal = desktopReaderHorizontalPadding(
      availableWidth,
      twoColumns: columns > 1,
    );
    // 左右留白按可读区真实宽度算（章节列表会占掉窗口一侧），上下由页面
    // 依据顶栏/底栏与安全区给出。
    if (provided != null) {
      return EdgeInsets.fromLTRB(
        horizontal,
        provided.top,
        horizontal,
        provided.bottom,
      );
    }
    return EdgeInsets.symmetric(horizontal: horizontal, vertical: m.kSpace32);
  }

  Color _readerForeground(BuildContext context) {
    final background = widget.backgroundColor;
    if (background != null) {
      return AppReaderPaper.foregroundFor(background);
    }
    return AppSemantic.of(context).textPrimary;
  }

  /// 正文样式：字号与行高由用户的阅读设置驱动，颜色跟随纸张底色
  TextStyle _bodyStyle(
    BuildContext context,
    double fontSize,
    double lineHeight,
  ) => AppTextStyles.role(
    context,
    fontSize: fontSize,
    color: _readerForeground(context),
    height: lineHeight,
    letterSpacing: 0.5,
  );

  /// 搜索命中词的标注色板：选中态压得更实，未选中态只铺一层淡底
  Color _markBg(Color base, {required bool selected}) =>
      base.withAlpha(selected ? 128 : 77);

  /// 纯文本模式下命中词的样式，与 [_markCss] 同源，切换渲染模式不会变色
  TextStyle _markStyle(
    BuildContext context,
    double fontSize,
    double lineHeight, {
    required bool selected,
  }) {
    final s = AppSemantic.of(context);
    return AppTextStyles.role(
      context,
      fontSize: fontSize,
      color: s.warning.onContainer,
      weight: selected ? FontWeight.bold : FontWeight.w600,
      height: lineHeight,
      letterSpacing: 0.5,
    ).copyWith(backgroundColor: _markBg(s.warning.color, selected: selected));
  }

  /// HTML 渲染模式下的 mark 样式：与 [_markBg] 同源，保证切到纯文本模式高亮不变色
  Map<String, String> _markCss(AppSemantic s, {required bool selected}) => {
    'background-color': _cssColor(_markBg(s.warning.color, selected: selected)),
    'color': _cssColor(s.warning.onContainer),
    'font-weight': 'bold',
  };

  /// 语义色转 CSS 颜色字面量
  String _cssColor(Color c) =>
      'rgba(${c.r.round()}, ${c.g.round()}, ${c.b.round()}, ${c.a.toStringAsFixed(2)})';

  void _resetChapterSwipe() {
    _leadingOverscroll = 0;
    _trailingOverscroll = 0;
    _chapterSwipeLocked = false;
  }

  /// 记录滚动越界量并在越过阈值时换章（一次手势只触发一次）。
  ///
  /// 两种物理要一起覆盖：Clamping 会把越界量放在 OverscrollNotification 里、
  /// pixels 停在边界；Bouncing（iOS/macOS 默认）不会发 OverscrollNotification，
  /// 越界直接体现在 pixels 超出 min/maxScrollExtent。老实现只看前者，
  /// 于是系统默认物理下正文首/尾怎么拉都切不了章。
  void _trackEdgeOverscroll(ScrollMetrics metrics) {
    if (metrics.maxScrollExtent <= 0) return;
    if (metrics.pixels > metrics.maxScrollExtent + 0.5) {
      _trailingOverscroll = math.max(
        _trailingOverscroll,
        metrics.pixels - metrics.maxScrollExtent,
      );
      _leadingOverscroll = 0;
      _maybeSwitchChapter();
    } else if (metrics.pixels < metrics.minScrollExtent - 0.5) {
      _leadingOverscroll = math.max(
        _leadingOverscroll,
        metrics.minScrollExtent - metrics.pixels,
      );
      _trailingOverscroll = 0;
      _maybeSwitchChapter();
    } else {
      _leadingOverscroll = 0;
      _trailingOverscroll = 0;
    }
  }

  void _maybeSwitchChapter() {
    if (_chapterSwipeLocked) return;
    if (_trailingOverscroll >= _kChapterSwipeTrigger &&
        widget.onSwipeToNextChapter != null) {
      _chapterSwipeLocked = true;
      HapticFeedback.selectionClick();
      widget.onSwipeToNextChapter!.call();
      return;
    }
    if (_leadingOverscroll >= _kChapterSwipeTrigger &&
        widget.onSwipeToPreviousChapter != null) {
      _chapterSwipeLocked = true;
      HapticFeedback.selectionClick();
      widget.onSwipeToPreviousChapter!.call();
    }
  }

  void _accumulateOverscrollNotification(OverscrollNotification notification) {
    final metrics = notification.metrics;
    if (notification.overscroll > 0 &&
        metrics.pixels >= metrics.maxScrollExtent - 0.5) {
      _trailingOverscroll += notification.overscroll;
      _leadingOverscroll = 0;
    } else if (notification.overscroll < 0 &&
        metrics.pixels <= metrics.minScrollExtent + 0.5) {
      _leadingOverscroll += -notification.overscroll;
      _trailingOverscroll = 0;
    } else {
      return;
    }
    _maybeSwitchChapter();
  }

  bool _handleChapterSwipeNotification(ScrollNotification notification) {
    if ((notification is ScrollEndNotification ||
            notification is UserScrollNotification &&
                notification.direction == ScrollDirection.idle) &&
        notification.depth == 0 &&
        !widget.controller.isLoading.value &&
        notification.metrics.maxScrollExtent > 0) {
      widget.onProgressChanged?.call(
        (notification.metrics.pixels / notification.metrics.maxScrollExtent)
            .clamp(0.0, 1.0),
      );
    }
    if (widget.onSwipeToPreviousChapter == null &&
        widget.onSwipeToNextChapter == null) {
      return false;
    }

    if (notification is ScrollStartNotification) {
      _resetChapterSwipe();
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      _trackEdgeOverscroll(notification.metrics);
      return false;
    }

    if (notification is OverscrollNotification) {
      _accumulateOverscrollNotification(notification);
      return false;
    }

    if (notification is ScrollEndNotification ||
        notification is UserScrollNotification &&
            notification.direction == ScrollDirection.idle) {
      _resetChapterSwipe();
    }

    return false;
  }

  /// 分页模式的越界换章：PageView 同样要覆盖 bouncing/clamping 两种物理。
  bool _handlePagedChapterSwipeNotification(ScrollNotification notification) {
    if (widget.onSwipeToPreviousChapter == null &&
        widget.onSwipeToNextChapter == null) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      _resetChapterSwipe();
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      _trackEdgeOverscroll(notification.metrics);
      return false;
    }
    if (notification is OverscrollNotification) {
      _accumulateOverscrollNotification(notification);
      return false;
    }
    if (notification is ScrollEndNotification ||
        notification is UserScrollNotification &&
            notification.direction == ScrollDirection.idle) {
      _resetChapterSwipe();
    }
    return false;
  }

  // 滚动到搜索结果位置
  void _scrollToSearchResult(int position) {
    _logger.info(
      '[Reader] _scrollToSearchResult: position=$position, using ensureVisible',
    );

    // 使用 GlobalKey + ensureVisible，避免手动计算offset
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        final context = _searchTargetKey.currentContext;
        if (context != null) {
          Scrollable.ensureVisible(
            context,
            duration: AppMotion.slow,
            curve: AppMotion.decelerate,
            alignment: 0.25, // 将目标显示在屏幕上方25%的位置
          );
          _logger.info(
            '[Reader] Scrolled to search target using ensureVisible',
          );
        } else {
          _logger.info(
            '[Reader] Search target key context is null, falling back to estimation',
          );
          // 如果Key找不到context，回退到简单估算
          _scrollToSearchResultFallback(position);
        }
      } catch (e) {
        _logger.error(
          '[Reader] ensureVisible error: $e, fallback to estimation',
        );
        _scrollToSearchResultFallback(position);
      }
    });
  }

  // 备用滚动方法：简单估算
  void _scrollToSearchResultFallback(int position) {
    if (!mounted || !_scrollController.hasClients) return;

    final controller = widget.controller;
    final fontSize = controller.fontSize.value;
    final lineHeight = fontSize * controller.lineHeight.value;
    final charsPerLine = (MediaQuery.of(context).size.width - 96) / fontSize;
    final estimatedLine = position / charsPerLine;
    final estimatedOffset = estimatedLine * lineHeight;
    final targetOffset = (estimatedOffset - lineHeight * 2).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _scrollController.animateTo(
      targetOffset,
      duration: AppMotion.slow,
      curve: AppMotion.standard,
    );
  }

  // 滚动到当前选中的搜索结果
  void _scrollToCurrentSearchResult() {
    final controller = widget.controller;
    if (controller.searchMatches.isEmpty ||
        controller.selectedSearchIndex.value < 0) {
      return;
    }

    final selectedMatch =
        controller.searchMatches[controller.selectedSearchIndex.value];
    final currentChapterIndex = controller.currentChapterIndex.value;

    // 只有当搜索结果在当前章节时才滚动
    if (selectedMatch.chapterIndex.toInt() == currentChapterIndex) {
      _scrollToSearchResult(selectedMatch.position.toInt());
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => _buildReader(context, constraints),
    );
  }

  Widget _buildReader(BuildContext context, BoxConstraints constraints) {
    final controller = widget.controller;
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final isNarrow = ReaderMobileLayout.usesMobileLayout(
      MediaQuery.sizeOf(context).width,
    );
    // 双栏只作用于分页正文；自然滚动模式仍保持单栏行宽。
    final columns = widget.paginated
        ? _resolveColumnCount(isNarrow, constraints.maxWidth)
        : 1;
    final contentPadding = _resolvedContentPadding(
      isNarrow,
      constraints.maxWidth,
      columns: columns,
    );
    final readerForeground = _readerForeground(context);

    return Obx(() {
      final currentContent = controller.currentContent.value;
      final resolvedLineHeight = controller.lineHeight.value;

      if (currentContent.isEmpty) {
        return Center(
          child: Text(
            '暂无内容',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: s.textTertiary,
            ),
          ),
        );
      }

      // 内容变化时才重新判定渲染方式与分块：这些都是对全文的扫描，放进每次 build 会随
      // 窗口宽度/行高/主题等无关重建反复执行
      if (currentContent != _cachedContent) {
        _cachedContent = currentContent;
        _hasImages = currentContent.contains('<img');
        _containsHtmlTags = _htmlTagPattern.hasMatch(currentContent);
        _useVirtualScroll = currentContent.length > _virtualScrollThreshold;
        if (_useVirtualScroll) {
          // 检查是否有搜索高亮需求
          final hasSearch = controller.searchMatches.isNotEmpty;
          final keyword = controller.lastSearchQuery.value;
          final selectedIndex = controller.selectedSearchIndex.value;

          // 计算选中的搜索结果在当前章节中的序号
          int? selectedOccurrence;
          if (hasSearch &&
              selectedIndex >= 0 &&
              selectedIndex < controller.searchMatches.length) {
            final selectedMatch = controller.searchMatches[selectedIndex];
            final currentChapterIdx = controller.currentChapterIndex.value;
            if (selectedMatch.chapterIndex.toInt() == currentChapterIdx) {
              final chapterMatches = controller.searchMatches
                  .where((m) => m.chapterIndex.toInt() == currentChapterIdx)
                  .toList();
              selectedOccurrence = chapterMatches.indexWhere(
                (m) => m.position == selectedMatch.position,
              );
            }
          }

          // 分块时如果有搜索，先进行高亮处理
          _setContentChunks(
            _splitContentIntoChunks(
              currentContent,
              shouldHighlight: hasSearch,
              keyword: keyword,
              selectedOccurrence: selectedOccurrence,
            ),
          );
          _logger.info(
            '[VirtualScroll] Enabled for content size: ${currentContent.length} chars',
          );
        } else {
          _setContentChunks(const []);
          _logger.info('[VirtualScroll] Disabled, using standard rendering');
        }
      }

      // 是否包含 HTML 标签或图片（用于决定默认使用 HTML 渲染或允许切换为纯文本）
      final shouldRenderHtml = _containsHtmlTags || _hasImages;
      final hasImages = _hasImages;
      _refreshVisibleChunkOffsets(shouldRenderHtml);

      // 章节索引会先于正文更新，需等对应正文完成布局后再恢复位置
      final currentIndex = controller.currentChapterIndex.value;
      if (currentIndex != _lastChapterIndex ||
          currentContent != _lastProgressContent) {
        final fraction = controller.currentChapterFraction;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              controller.currentChapterIndex.value != currentIndex ||
              controller.currentContent.value != currentContent) {
            return;
          }
          if (_scrollController.hasClients &&
              _scrollController.position.maxScrollExtent > 0 &&
              fraction > 0) {
            _scrollController.jumpTo(
              _scrollController.position.maxScrollExtent * fraction,
            );
          } else {
            _scrollToTop();
          }
        });
        if (currentIndex != _lastChapterIndex) _resetChapterSwipe();
        _lastChapterIndex = currentIndex;
        _lastProgressContent = currentContent;
      }

      // 章节交互统一为翻页：桌面端不再走自然滚动，和移动端同一套分页。
      if (widget.paginated) {
        _paginationActive = true;
        return _buildPagedReader(
          context,
          constraints,
          currentContent,
          contentPadding,
          resolvedLineHeight,
          shouldRenderHtml,
          columns: columns,
        );
      }
      _clearPagination();

      // 根据内容大小选择渲染策略
      if (_useVirtualScroll) {
        return _buildVirtualScrollView(
          context,
          controller,
          currentContent,
          isNarrow,
          contentPadding,
          resolvedLineHeight,
          shouldRenderHtml,
          hasImages,
        );
      }

      return Container(
        color: widget.backgroundColor ?? s.canvas,
        child: _withDesktopScrollbar(
          NotificationListener<ScrollNotification>(
            onNotification: _handleChapterSwipeNotification,
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: contentPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 章节标题
                  if (controller.chapters.isNotEmpty && !isNarrow)
                    Container(
                      padding: EdgeInsets.only(bottom: m.kSpace24),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: s.hairline)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            controller
                                .chapters[controller.currentChapterIndex.value]
                                .title,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize16,
                              color: readerForeground,
                              weight: FontWeight.bold,
                              height: 1.5,
                            ),
                          ),
                          SizedBox(height: m.kSpace8),
                          Row(
                            children: [
                              Text(
                                '第 ${controller.currentChapterIndex.value + 1} / ${controller.chapters.length} 章',
                                style: AppTextStyles.caption(context).copyWith(
                                  color: readerForeground.withAlpha(180),
                                ),
                              ),
                              SizedBox(width: m.kSpace16),
                              Text(
                                '本章 ${currentContent.length} 字',
                                style: AppTextStyles.caption(context).copyWith(
                                  color: readerForeground.withAlpha(180),
                                ),
                              ),
                              SizedBox(width: m.kSpace16),
                              Text(
                                '进度 ${((controller.currentChapterIndex.value + 1) * 100 / controller.chapters.length).toStringAsFixed(1)}%',
                                style: AppTextStyles.caption(context).copyWith(
                                  color: readerForeground.withAlpha(180),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                  SizedBox(height: isNarrow ? 0 : m.kSpace24),

                  // 如果内容包含 HTML 图片，允许切换为纯文本模式以便选择复制文本
                  if (hasImages)
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            setState(() {
                              _showPlainTextMode = !_showPlainTextMode;
                            });
                          },
                          icon: DrawIcon(
                            _showPlainTextMode
                                ? StrokeIcons.visibility
                                : StrokeIcons.code,
                          ),
                          label: Text(
                            _showPlainTextMode ? '显示 HTML 视图' : '显示纯文本（可选择）',
                          ),
                        ),
                        if (kDebugMode)
                          SizedBox(width: AppTheme.metrics.kSpace8),
                        if (kDebugMode)
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _showPlainTextMode = true;
                              });
                              _logger.info(
                                '[Reader][PlainDebug] forced plain mode by debug button',
                              );
                            },
                            icon: DrawIcon(StrokeIcons.bugReport),
                            label: const Text('强制纯文本'),
                          ),
                      ],
                    ),

                  // 正文内容（支持搜索高亮）
                  Builder(
                    builder: (context) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        // 如果有选中的搜索结果，滚动到该位置
                        if (controller.selectedSearchIndex.value >= 0 &&
                            controller.searchMatches.isNotEmpty) {
                          final match =
                              controller.searchMatches[controller
                                  .selectedSearchIndex
                                  .value];
                          if (match.chapterIndex.toInt() ==
                              controller.currentChapterIndex.value) {
                            _scrollToSearchResult(match.position.toInt());
                          }
                        }
                      });

                      // 检查是否有搜索关键词需要高亮
                      final hasSearch = controller.searchMatches.isNotEmpty;

                      // 检查是否包含图片标签（epub内容）
                      // final hasImages 已在外部计算

                      // 如果内容包含 HTML（或图片），使用 HTML 渲染（优先级最高）
                      if (shouldRenderHtml) {
                        final currentChapterIdx =
                            controller.currentChapterIndex.value;
                        String? cachedHtml = controller.getCachedHtml(
                          currentChapterIdx,
                        );
                        String embeddedHtml;

                        // 先算出本章节实际生效的高亮参数，它同时作为渲染缓存键的一部分
                        String highlightKeyword = '';
                        int? highlightOccurrence;
                        if (hasSearch) {
                          final chapterMatches = controller.searchMatches
                              .where(
                                (m) =>
                                    m.chapterIndex.toInt() == currentChapterIdx,
                              )
                              .toList();
                          if (chapterMatches.isNotEmpty) {
                            final selectedIndex =
                                controller.selectedSearchIndex.value;
                            if (selectedIndex >= 0 &&
                                selectedIndex <
                                    controller.searchMatches.length &&
                                controller
                                        .searchMatches[selectedIndex]
                                        .chapterIndex
                                        .toInt() ==
                                    currentChapterIdx) {
                              // 计算选中的是本章节的第几个匹配（从0开始）
                              int occurrenceInChapter = 0;
                              for (int i = 0; i < selectedIndex; i++) {
                                if (controller.searchMatches[i].chapterIndex
                                        .toInt() ==
                                    currentChapterIdx) {
                                  occurrenceInChapter++;
                                }
                              }
                              highlightOccurrence = occurrenceInChapter;
                            }
                            // 优先使用用户原始搜索词，若为空则回退到 snippet
                            final query = controller.lastSearchQuery.value
                                .trim();
                            highlightKeyword = query.isNotEmpty
                                ? query
                                : chapterMatches.first.snippet.trim();
                          }
                        }

                        if (cachedHtml != null && highlightKeyword.isEmpty) {
                          // 无搜索时使用 ViewModel 层的已处理 HTML 缓存
                          embeddedHtml = cachedHtml;
                          _logger.info(
                            '[Reader] Using cached HTML for chapter $currentChapterIdx',
                          );
                        } else if (highlightKeyword.isEmpty &&
                            _processedHtml != null &&
                            identical(_processedHtmlSource, currentContent) &&
                            _processedHtmlChapter == currentChapterIdx) {
                          // 命中上一帧结果：行高/主题/窗口尺寸等无关重建不再重跑正则与图片内联
                          embeddedHtml = _processedHtml!;
                        } else {
                          // 处理HTML
                          String htmlData = currentContent;
                          if (highlightKeyword.isNotEmpty) {
                            htmlData = _highlightHtml(
                              htmlData,
                              highlightKeyword,
                              selectedOccurrence: highlightOccurrence,
                            );
                          }
                          // 将本地 file:// 图片替换为 base64 data URL，以避免依赖不同版本的自定义图片 API
                          embeddedHtml = _embedLocalImages(htmlData);

                          // 如果 HTML 中没有段落/换行/div 标签，说明内容可能是带换行的纯文本。
                          // 把连续空行转换为段落 (<p>..</p>)，并把单个换行转换为 <br/> ，以便正确渲染段落。
                          if (!_paragraphTagPattern.hasMatch(embeddedHtml)) {
                            try {
                              String t = embeddedHtml.trim();
                              // 将多个连续空行作为段落分隔
                              t = t.replaceAll(
                                RegExp(r'\r?\n\s*\r?\n+'),
                                '</p><p>',
                              );
                              // 将剩余单个换行转为 <br/>
                              t = t.replaceAll(RegExp(r'\r?\n'), '<br/>');
                              embeddedHtml = '<p>$t</p>';
                            } catch (e) {
                              _logger.error(
                                '[Reader][HTMLTransform] failed: $e',
                              );
                            }
                          }

                          // 仅在无高亮时留存结果，高亮版本随选中项变化不适合复用
                          if (highlightKeyword.isEmpty) {
                            _processedHtmlSource = currentContent;
                            _processedHtmlChapter = currentChapterIdx;
                            _processedHtml = embeddedHtml;
                            controller.cacheHtml(
                              currentChapterIdx,
                              embeddedHtml,
                            );
                          }
                        }

                        // 提供“纯文本模式”切换：如果用户需要选择/复制文本，可切换为纯文本视图（丢失部分 HTML 格式）
                        if (_showPlainTextMode) {
                          String plain = embeddedHtml;

                          // 将常见的块级或换行标签替换为换行符，保留段落分隔
                          plain = plain.replaceAll(
                            RegExp(
                              r'</p>|<br\s*/?>|</div>|</h[1-6]>',
                              caseSensitive: false,
                            ),
                            '\n\n',
                          );
                          plain = plain.replaceAll(
                            RegExp(
                              r'<p[^>]*>|<div[^>]*>|<h[1-6][^>]*>',
                              caseSensitive: false,
                            ),
                            '\n\n',
                          );

                          // 移除剩余的 HTML 标签
                          plain = plain.replaceAll(RegExp(r'<[^>]+>'), '');

                          // 解码常见 HTML 实体（简单实现）
                          plain = plain.replaceAll('&nbsp;', ' ');
                          plain = plain.replaceAll('&amp;', '&');
                          plain = plain.replaceAll('&lt;', '<');
                          plain = plain.replaceAll('&gt;', '>');
                          plain = plain.replaceAll('&quot;', '"');
                          plain = plain.replaceAll('&apos;', "'");

                          // 解码数字实体，如 &#1234; 或 &#x1F60A;
                          plain = plain.replaceAllMapped(RegExp(r'&#(\d+);'), (
                            m,
                          ) {
                            try {
                              final code = int.parse(m[1]!);
                              return String.fromCharCode(code);
                            } catch (_) {
                              return '';
                            }
                          });
                          plain = plain.replaceAllMapped(
                            RegExp(r'&#x([0-9a-fA-F]+);'),
                            (m) {
                              try {
                                final code = int.parse(m[1]!, radix: 16);
                                return String.fromCharCode(code);
                              } catch (_) {
                                return '';
                              }
                            },
                          );

                          // 合并连续的空白行并修剪首尾
                          plain = plain
                              .replaceAll(RegExp(r'\n{3,}'), '\n\n')
                              .trim();

                          // 调试输出：记录纯文本长度、是否包含换行，以及前 400 字符样例
                          try {
                            _logger.info(
                              '[Reader][PlainDebug] length=${plain.length} containsNewline=${plain.contains('\n')}',
                            );
                            _logger.info(
                              '[Reader][PlainDebug] sample=${plain.substring(0, plain.length.clamp(0, 400))}',
                            );
                          } catch (e) {
                            _logger.error(
                              '[Reader][PlainDebug] debug print failed: $e',
                            );
                          }

                          // 在纯文本模式下复用高亮构建逻辑
                          return _buildHighlightedText(plain, context);
                        }

                        // 段落/换行标签统计原先在 build 里无条件跑：4 条正则每条都要扫
                        // 整章 HTML，release 版本同样付费。改成默认关闭的调试开关，
                        // 只有排查「为什么没有换行」时才打开，日常渲染零开销。
                        if (kDebugMode && _kLogHtmlDebugStats) {
                          _logHtmlDebugStats(embeddedHtml);
                        }

                        final annotatedHtml = applyReaderAnnotationsToHtml(
                          embeddedHtml,
                          _currentAnnotations(),
                        );
                        return _withSelectionBubble(
                          (selectionKey, onActivity) => SelectionArea(
                            key: selectionKey,
                            contextMenuBuilder: _regionContextMenu,
                            onSelectionChanged:
                                widget.annotationController == null
                                ? null
                                : (content) {
                                    _regionPlainText = content?.plainText ?? '';
                                    _updateSelection(
                                      _selectionFromRegion(
                                        _notifierRange(_htmlSelectionNotifier),
                                        plainText: _regionPlainText,
                                      ),
                                    );
                                    onActivity();
                                  },
                            child: SelectionListener(
                              selectionNotifier: _htmlSelectionNotifier,
                              child: HtmlWidget(
                                annotatedHtml,
                                key: ValueKey<String?>(
                                  'reader-html-$_pendingAnnotationAnchorId',
                                ),
                                onTapUrl: (url) {
                                  try {
                                    final uri = Uri.tryParse(url);
                                    final path = uri?.path ?? url;
                                    final basename =
                                        path
                                            .split('/')
                                            .where((s) => s.isNotEmpty)
                                            .toList()
                                            .isNotEmpty
                                        ? path.split('/').last
                                        : path;
                                    final target = controller.chapters
                                        .indexWhere(
                                          (c) =>
                                              c.id.endsWith(basename) ||
                                              c.id.contains(basename) ||
                                              c.title.contains(basename),
                                        );
                                    if (target != -1) {
                                      if (target ==
                                          controller
                                              .currentChapterIndex
                                              .value) {
                                        _logger.info(
                                          '[Reader] Link tapped points to current chapter: $basename',
                                        );
                                      } else {
                                        _logger.info(
                                          '[Reader] Link tapped, navigating to chapter index $target (basename=$basename)',
                                        );
                                        controller.goToChapter(target);
                                      }
                                    } else {
                                      // URL 可能包含路径、查询参数或凭据，不写入会进入通知历史的正文。
                                      AppFeedback.warning(
                                        '提示',
                                        body: '未找到目标章节',
                                      );
                                    }
                                  } catch (e) {
                                    _logger.error(
                                      '[Reader] onTapUrl error: $e',
                                    );
                                  }
                                  return true;
                                },
                                textStyle: _bodyStyle(
                                  context,
                                  controller.fontSize.value,
                                  resolvedLineHeight,
                                ),
                                customStylesBuilder: (element) {
                                  final blockStyle = readerHtmlBlockStyles(
                                    element,
                                    lineHeight: resolvedLineHeight,
                                    fontSize: controller.fontSize.value,
                                  );
                                  if (blockStyle != null) return blockStyle;
                                  switch (element.localName) {
                                    case 'mark':
                                      return _markCss(s, selected: false);
                                    case 'mark_selected':
                                      return _markCss(s, selected: true);
                                  }
                                  return null;
                                },
                                customWidgetBuilder: (element) {
                                  final annotationId = element
                                      .attributes['data-reader-annotation'];
                                  if (annotationId != null &&
                                      widget.annotationController != null) {
                                    final annotation = _currentAnnotations()
                                        .where(
                                          (item) => item.id == annotationId,
                                        )
                                        .firstOrNull;
                                    if (annotation != null) {
                                      return InlineCustomWidget(
                                        child: ReaderAnnotationMark(
                                          key:
                                              _pendingAnnotationAnchorId ==
                                                  annotation.id
                                              ? _annotationTargetKey
                                              : null,
                                          annotation: annotation,
                                          text: element.text,
                                          onTap: () => widget
                                              .annotationController!
                                              .activateAnnotation(annotation),
                                        ),
                                      );
                                    }
                                  }
                                  // 处理翻译后的段落（带重试按钮）
                                  if (element.attributes['data-translated'] ==
                                      'true') {
                                    final originalText = element
                                        .attributes['data-original-text'];
                                    if (originalText != null) {
                                      return ReaderTranslatedParagraph(
                                        element: element,
                                        originalText: originalText,
                                        fontSize: controller.fontSize.value,
                                        lineHeight: resolvedLineHeight,
                                        onRetry: () {
                                          controller.handleRetryFromHtml(
                                            originalText,
                                          );
                                        },
                                      );
                                    }
                                  }

                                  // 处理选中的搜索结果高亮
                                  if (element.localName == 'mark_selected') {
                                    return Container(
                                      key: _searchTargetKey,
                                      decoration: BoxDecoration(
                                        color: _markBg(
                                          s.warning.color,
                                          selected: true,
                                        ),
                                        borderRadius: m.radius2,
                                      ),
                                      padding: EdgeInsets.symmetric(
                                        horizontal: m.kSpace2,
                                      ),
                                      child: Text(
                                        element.text,
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: controller.fontSize.value,
                                          color: s.warning.onContainer,
                                          weight: FontWeight.bold,
                                        ),
                                      ),
                                    );
                                  }
                                  // 优化图片渲染（epub常见场景）
                                  if (element.localName == 'img') {
                                    final src = element.attributes['src'];
                                    if (src != null &&
                                        src.startsWith('data:image')) {
                                      // 对于内嵌的base64图片，直接渲染
                                      return null; // 让默认处理器处理
                                    }
                                  }
                                  return null;
                                },
                                renderMode: RenderMode.column,
                                enableCaching: true,
                              ),
                            ),
                          ),
                        );
                      }

                      // 如果有搜索结果，显示高亮
                      if (hasSearch) {
                        return _buildHighlightedText(currentContent, context);
                      }

                      // 默认使用可选择文本
                      return _buildSelectableText(currentContent, context);
                    },
                  ),

                  SizedBox(height: AppTheme.metrics.kSpace48),

                  // 底部导航提示
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (controller.hasPreviousChapter())
                        TextButton.icon(
                          onPressed: controller.previousChapter,
                          icon: DrawIcon(StrokeIcons.chevronLeft),
                          label: const Text('上一章'),
                        ),
                      if (controller.hasPreviousChapter() &&
                          controller.hasNextChapter())
                        SizedBox(width: AppTheme.metrics.kSpace16),
                      if (controller.hasNextChapter())
                        TextButton.icon(
                          onPressed: controller.nextChapter,
                          icon: DrawIcon(StrokeIcons.chevronRight),
                          label: const Text('下一章'),
                        ),
                    ],
                  ),

                  SizedBox(height: AppTheme.metrics.kSpace24),
                ],
              ),
            ),
          ),
          isNarrow,
        ),
      );
    });
  }

  Widget _buildPagedReader(
    BuildContext context,
    BoxConstraints constraints,
    String content,
    EdgeInsets padding,
    double lineHeight,
    bool shouldRenderHtml, {
    int columns = 1,
  }) {
    final paginateHtml = shouldRenderHtml && _hasImages;
    final chapterIndex = widget.controller.currentChapterIndex.value;
    final m = AppTheme.metrics;
    final gutter = m.kSpace40;
    final String source;
    if (shouldRenderHtml && !paginateHtml) {
      // 整章转纯文本只随正文变化重算：分页子树会被滚动/批注等状态反复重建
      if (!identical(content, _paginationSourceHtml) &&
          content != _paginationSourceHtml) {
        final watch = Stopwatch()..start();
        _paginationSourceText = readerHtmlVisibleText(content);
        ReaderLoadTiming.htmlText(
          chapter: chapterIndex,
          inputChars: content.length,
          outputChars: _paginationSourceText.length,
          elapsed: watch.elapsed,
        );
        _paginationSourceHtml = content;
      }
      source = _paginationSourceText;
    } else {
      source = content;
    }
    final style = _bodyStyle(
      context,
      widget.controller.fontSize.value,
      lineHeight,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final contentWidth = constraints.maxWidth - padding.horizontal;
    final columnWidth = columns > 1
        ? (contentWidth - gutter * (columns - 1)) / columns
        : contentWidth;
    final pageSize = Size(
      columnWidth,
      constraints.maxHeight - padding.vertical,
    );
    final key = (
      chapter: chapterIndex,
      content,
      constraints.maxWidth,
      constraints.maxHeight,
      padding,
      style,
      scaler.scale(style.fontSize ?? 16),
      columns,
    );
    if (_paginationKey != key) {
      // 分页本身要跑一遍文本测量，只在布局真正变化时做，不做每帧重排。
      // 无章节 TXT 的「一章」可能就是整本书（百万字符、几千页），
      // 同步跑完会卡住整帧，所以大章节改成分片分页 + 进度提示。
      if (source.length > ReaderPaginator.asyncPaginationThreshold) {
        if (!_paginationInProgress || _paginationPendingKey != key) {
          _startAsyncPagination(
            key,
            source: source,
            paginateHtml: paginateHtml,
            pageSize: pageSize,
            style: style,
            scaler: scaler,
            chapterIndex: chapterIndex,
            columns: columns,
          );
        }
        return _buildPaginationLoading(context);
      }
      final pages = ReaderLoadTiming.measurePagination(
        chapter: chapterIndex,
        sourceLength: source.length,
        html: paginateHtml,
        async: false,
        run: () => paginateHtml
            ? ReaderPaginator.paginateHtmlWithOffsets(
                html: source,
                size: pageSize,
                style: style,
                scaler: scaler,
              )
            : ReaderPaginator.paginateWithOffsets(
                text: source,
                size: pageSize,
                style: style,
                scaler: scaler,
              ),
      );
      _applyPagination(
        key,
        pages,
        paginateHtml: paginateHtml,
        chapterIndex: chapterIndex,
        columns: columns,
        async: false,
      );
    }
    return NotificationListener<ReaderAnnotationPointerNotification>(
      onNotification: _handleAnnotationPointer,
      child: Listener(
        // translucent：空白边距下没有子级命中，点按/滚轮也得落到翻页层
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePagePointerDown,
        onPointerMove: _handlePagePointerMove,
        onPointerUp: _handlePagePointerUp,
        onPointerCancel: _handlePagePointerCancel,
        onPointerSignal: _handlePagePointerSignal,
        child: NotificationListener<ScrollNotification>(
          onNotification: _handlePagedChapterSwipeNotification,
          child: ReaderCurlPageView(
            key: _curlPageKey,
            controller: _pageController,
            enabled: _curlEnabled,
            pageViewKey: const ValueKey<String>('local-reader-pages'),
            itemCount: _screenCount,
            onTurnStart: _dismissSelection,
            onUserSwipe: widget.onUserSwipe,
            canStartDrag: (pointer) =>
                !_annotationPointers.contains(pointer) &&
                !_pageDrag.selectionGesture &&
                widget.annotationController?.pendingSelection == null &&
                !_hasExpandedTextSelection(),
            onPreviousChapter: widget.onSwipeToPreviousChapter,
            onNextChapter: widget.onSwipeToNextChapter,
            onPageChanged: (index) {
              _pageIndex = index;
              widget.annotationController?.clearSelection();
              final double fraction;
              if (_screenCount <= 1) {
                fraction = 0.0;
              } else if (index >= _screenCount - 1) {
                fraction = 1.0;
              } else {
                fraction = (index * columns) / (_pages.length - 1);
              }
              widget.onProgressChanged?.call(fraction.clamp(0.0, 1.0));
              widget.onPageChanged?.call(index);
            },
            itemBuilder: (context, index) {
              Widget buildColumn(int pageIndex) {
                if (pageIndex < 0 || pageIndex >= _pages.length) {
                  return const SizedBox.shrink();
                }
                final page = _pages[pageIndex];
                if (paginateHtml) {
                  return _buildPagedHtml(
                    page.text,
                    baseOffset: page.startOffset,
                    lineHeight: lineHeight,
                    columnWidth: columnWidth,
                    pageIndex: pageIndex,
                    scrollController: _htmlPageScrollControllers.putIfAbsent(
                      pageIndex,
                      ScrollController.new,
                    ),
                  );
                }
                return _buildAnnotatedRichText(
                  <TextSpan>[TextSpan(text: page.text)],
                  page.text,
                  baseOffset: page.startOffset,
                );
              }

              if (columns <= 1) {
                return Padding(padding: padding, child: buildColumn(index));
              }
              final first = index * columns;
              return Padding(
                padding: padding,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) SizedBox(width: gutter),
                      Expanded(child: buildColumn(first + c)),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _applyPagination(
    Object key,
    List<({String text, int startOffset})> pages, {
    required bool paginateHtml,
    required int chapterIndex,
    required int columns,
    required bool async,
  }) {
    _paginationGeneration++;
    _paginationInProgress = false;
    _paginationPendingKey = null;
    _pageHtmlAnalysis.clear();
    for (final scrollController in _htmlPageScrollControllers.values) {
      scrollController.dispose();
    }
    _htmlPageScrollControllers.clear();
    final chapterChanged = _paginationChapter != chapterIndex;
    final previousTexts = _pages.map((page) => page.text).toList();
    int visibleLength(String text) =>
        paginateHtml ? readerHtmlVisibleText(text).length : text.length;
    // 旧布局每屏可能有 2 栏：先换算成「已消费的列数」，再按字符数取比例。
    final previousColumns = _columns;
    final consumedColumns = (_pageIndex * previousColumns).clamp(
      0,
      previousTexts.length,
    );
    final consumed = previousTexts
        .take(consumedColumns)
        .fold<int>(0, (sum, text) => sum + visibleLength(text));
    final total = previousTexts.fold<int>(
      0,
      (sum, text) => sum + visibleLength(text),
    );
    final fraction = chapterChanged
        ? widget.controller.currentChapterFraction.clamp(0.0, 1.0)
        : total == 0
        ? 0.0
        : consumed / total;
    _pages = pages;
    _columns = columns;
    final screenCount = _screenCount;
    _pageIndex = previousTexts.isEmpty && !chapterChanged
        ? 0
        : (fraction * (screenCount - 1)).round().clamp(0, screenCount - 1);
    _paginationKey = key;
    _paginationChapter = chapterIndex;
    widget.onPageCountChanged?.call(screenCount);
    if (screenCount == 1) widget.onProgressChanged?.call(0.0);
    final firstPageIndex = _pageIndex;
    final frameWatch = Stopwatch()..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(_pageIndex);
      }
      // 再等一帧，确保 jumpToPage 后的首屏正文也完成构建。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _paginationKey != key) return;
        ReaderLoadTiming.firstFrame(
          chapter: chapterIndex,
          pages: pages.length,
          pageIndex: firstPageIndex,
          async: async,
          elapsed: frameWatch.elapsed,
        );
      });
    });
  }

  void _startAsyncPagination(
    Object key, {
    required String source,
    required bool paginateHtml,
    required Size pageSize,
    required TextStyle style,
    required TextScaler scaler,
    required int chapterIndex,
    required int columns,
  }) {
    final generation = ++_paginationGeneration;
    _paginationPendingKey = key;
    _paginationInProgress = true;
    bool cancelled() => !mounted || generation != _paginationGeneration;
    void report(double value) {
      // 异步任务是在 build 期间启动的，首轮进度同步写 ValueNotifier 会
      // 触发「build 期间 markNeedsBuild」；统一放到帧末再推。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!cancelled()) _paginationProgress.value = value;
      });
    }

    report(0);

    final future =
        ReaderLoadTiming.measurePaginationAsync(
          chapter: chapterIndex,
          sourceLength: source.length,
          html: paginateHtml,
          run: () => paginateHtml
              ? ReaderPaginator.paginateHtmlWithOffsetsAsync(
                  html: source,
                  size: pageSize,
                  style: style,
                  scaler: scaler,
                  isCancelled: cancelled,
                  onProgress: report,
                )
              : ReaderPaginator.paginateWithOffsetsAsync(
                  text: source,
                  size: pageSize,
                  style: style,
                  scaler: scaler,
                  isCancelled: cancelled,
                  onProgress: report,
                ),
        ).then((pages) {
          if (cancelled() || pages.isEmpty) return;
          setState(() {
            _applyPagination(
              key,
              pages,
              paginateHtml: paginateHtml,
              chapterIndex: chapterIndex,
              columns: columns,
              async: true,
            );
          });
        });
    // 分页进程由 generation 控制生命周期，不需要外部等待
    unawaited(future);
  }

  Widget _buildPaginationLoading(BuildContext context) =>
      ReaderPaginationLoading(progress: _paginationProgress, fontSize: 13);

  Widget _buildPagedHtml(
    String html, {
    required int baseOffset,
    required double lineHeight,
    required double columnWidth,
    required int pageIndex,
    required ScrollController scrollController,
  }) {
    final controller = widget.controller;
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    html = prepareReaderHtmlForWidth(html, maxWidth: columnWidth);
    // 一次解析拿到「原始可见文本」与「折叠空白映射」，翻页时不重复解析同一页
    final pageText = _pageHtmlAnalysisFor(html);
    final visible = pageText.visibleText;
    final visibleLength = pageText.map.text.length;
    final localAnnotations = _currentAnnotations()
        .where(
          (annotation) =>
              annotation.end > baseOffset &&
              annotation.start < baseOffset + visibleLength,
        )
        .map(
          (annotation) => annotation.copyWith(
            start: (annotation.start - baseOffset).clamp(0, visibleLength),
            end: (annotation.end - baseOffset).clamp(0, visibleLength),
          ),
        )
        .toList();
    final annotations = localAnnotations.isEmpty
        ? const <NovelAnnotation>[]
        : readerHtmlSourceAnnotations(
                html: controller.currentContent.value,
                textMap: _chapterTextMapFor(controller.currentContent.value),
                annotations: localAnnotations,
                visibleBaseOffset: baseOffset,
              )
              .map(
                (annotation) => annotation.copyWith(
                  start: annotation.start.clamp(0, visible.length),
                  end: annotation.end.clamp(0, visible.length),
                ),
              )
              .toList();
    final notifier = _pagedHtmlSelectionNotifiers.putIfAbsent(
      pageIndex,
      SelectionListenerNotifier.new,
    );
    return _withSelectionBubble(
      (selectionKey, onActivity) => SelectionArea(
        key: selectionKey,
        contextMenuBuilder: _regionContextMenu,
        onSelectionChanged: widget.annotationController == null
            ? null
            : (content) {
                _updateSelection(
                  _selectionFromRegion(
                    _notifierRange(notifier),
                    plainText: content?.plainText,
                    baseOffset: baseOffset,
                    html: html,
                  ),
                );
                onActivity();
              },
        child: SelectionListener(
          selectionNotifier: notifier,
          child: SingleChildScrollView(
            controller: scrollController,
            physics: const ClampingScrollPhysics(),
            child: HtmlWidget(
              applyReaderAnnotationsToHtml(html, annotations),
              textStyle: _bodyStyle(
                context,
                controller.fontSize.value,
                lineHeight,
              ),
              onTapUrl: (url) {
                final uri = Uri.tryParse(url);
                final basename = (uri?.path ?? url).split('/').last;
                final target = controller.chapters.indexWhere(
                  (chapter) =>
                      chapter.id.endsWith(basename) ||
                      chapter.id.contains(basename) ||
                      chapter.title.contains(basename),
                );
                if (target >= 0 &&
                    target != controller.currentChapterIndex.value) {
                  controller.goToChapter(target);
                } else if (target < 0) {
                  // URL 可能包含路径、查询参数或凭据，不写入会进入通知历史的正文。
                  AppFeedback.warning('提示', body: '未找到目标章节');
                }
                return true;
              },
              customStylesBuilder: (element) {
                final blockStyle = readerHtmlBlockStyles(
                  element,
                  lineHeight: lineHeight,
                  fontSize: controller.fontSize.value,
                );
                if (blockStyle != null) return blockStyle;
                switch (element.localName) {
                  case 'mark':
                    return _markCss(semantic, selected: false);
                  case 'mark_selected':
                    return _markCss(semantic, selected: true);
                }
                return null;
              },
              customWidgetBuilder: (element) {
                final annotationId =
                    element.attributes['data-reader-annotation'];
                if (annotationId != null &&
                    widget.annotationController != null) {
                  final annotation = _currentAnnotations()
                      .where((item) => item.id == annotationId)
                      .firstOrNull;
                  if (annotation != null) {
                    return InlineCustomWidget(
                      child: ReaderAnnotationMark(
                        key: _pendingAnnotationAnchorId == annotation.id
                            ? _annotationTargetKey
                            : null,
                        annotation: annotation,
                        text: element.text,
                        onTap: () => widget.annotationController!
                            .activateAnnotation(annotation),
                      ),
                    );
                  }
                }
                if (element.localName == 'mark_selected') {
                  return Container(
                    key: _searchTargetKey,
                    decoration: BoxDecoration(
                      color: _markBg(semantic.warning.color, selected: true),
                      borderRadius: metrics.radius2,
                    ),
                    padding: EdgeInsets.symmetric(horizontal: metrics.kSpace2),
                    child: Text(
                      element.text,
                      style: AppTextStyles.role(
                        context,
                        fontSize: controller.fontSize.value,
                        color: semantic.warning.onContainer,
                        weight: FontWeight.bold,
                      ),
                    ),
                  );
                }
                return null;
              },
              renderMode: RenderMode.column,
              enableCaching: true,
            ),
          ),
        ),
      ),
      ownsAnnotation: (annotation) =>
          annotation.end > baseOffset &&
          annotation.start < baseOffset + visible.length,
    );
  }

  /// 分页 HTML 页的解析结果缓存：PageView 会反复重建相邻页，
  /// 每帧重新解析同一段 html 是翻页掉帧的主要来源。
  final Map<String, ({String visibleText, ReaderHtmlTextMap map})>
  _pageHtmlAnalysis = <String, ({String visibleText, ReaderHtmlTextMap map})>{};

  ({String visibleText, ReaderHtmlTextMap map}) _pageHtmlAnalysisFor(
    String html,
  ) {
    final cached = _pageHtmlAnalysis.remove(html);
    if (cached != null) {
      // 重新插入到末尾，保证淘汰的是最久没用到的页
      _pageHtmlAnalysis[html] = cached;
      return cached;
    }
    final analyzed = analyzeReaderHtml(html);
    _pageHtmlAnalysis[html] = analyzed;
    while (_pageHtmlAnalysis.length > 4) {
      _pageHtmlAnalysis.remove(_pageHtmlAnalysis.keys.first);
    }
    return analyzed;
  }

  Widget _withDesktopScrollbar(Widget child, bool isNarrow) {
    if (isNarrow) return child;
    return Scrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      child: child,
    );
  }

  Widget _withSelectionBubble(
    Widget Function(GlobalKey selectionKey, VoidCallback onActivity) builder, {
    bool Function(NovelAnnotation annotation)? ownsAnnotation,
  }) {
    final controller = widget.annotationController;
    if (controller == null) return builder(GlobalKey(), () {});
    return ReaderAnnotationSelectionBubble(
      controller: controller,
      childBuilder: builder,
      ownsAnnotation: ownsAnnotation,
    );
  }

  Widget _buildSelectableText(
    String text,
    BuildContext context, {
    int baseOffset = 0,
    bool enableBubble = true,
    VoidCallback? onSelectionActivity,
  }) {
    final controller = widget.controller;
    return _buildAnnotatedRichText(
      <TextSpan>[
        TextSpan(
          text: text,
          style: _bodyStyle(
            context,
            controller.fontSize.value,
            controller.lineHeight.value,
          ),
        ),
      ],
      text,
      baseOffset: baseOffset,
      enableBubble: enableBubble,
      onSelectionActivity: onSelectionActivity,
    );
  }

  /// 构建虚拟滚动视图，只渲染可见的内容块
  Widget _buildVirtualScrollView(
    BuildContext context,
    NovelReaderViewModel controller,
    String currentContent,
    bool isNarrow,
    EdgeInsets contentPadding,
    double lineHeight,
    bool shouldRenderHtml,
    bool hasImages,
  ) {
    final currentChapterIndex = controller.currentChapterIndex.value;
    final hasSearch = controller.searchMatches.isNotEmpty;
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final isMobile = isPhoneWidth(MediaQuery.of(context).size.width);
    final readerForeground = _readerForeground(context);

    return Container(
      color: widget.backgroundColor ?? s.canvas,
      child: _withDesktopScrollbar(
        _virtualSelectionArea(
          (onSelectionActivity) => NotificationListener<ScrollNotification>(
            onNotification: _handleChapterSwipeNotification,
            child: CustomScrollView(
              controller: _scrollController,
              slivers: [
                // 顶部间距
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    contentPadding.left,
                    contentPadding.top,
                    contentPadding.right,
                    0,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      // 章节标题
                      if (controller.chapters.isNotEmpty && !isMobile)
                        Container(
                          padding: EdgeInsets.only(bottom: m.kSpace24),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: s.hairline),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                controller.chapters[currentChapterIndex].title,
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: m.fontSize16,
                                  color: readerForeground,
                                  weight: FontWeight.bold,
                                  height: 1.5,
                                ),
                              ),
                              SizedBox(height: m.kSpace8),
                              Row(
                                children: [
                                  Text(
                                    '第 ${currentChapterIndex + 1} / ${controller.chapters.length} 章',
                                    style: AppTextStyles.caption(context)
                                        .copyWith(
                                          color: readerForeground.withAlpha(
                                            180,
                                          ),
                                        ),
                                  ),
                                  SizedBox(width: m.kSpace16),
                                  Text(
                                    '本章 ${currentContent.length} 字',
                                    style: AppTextStyles.caption(context)
                                        .copyWith(
                                          color: readerForeground.withAlpha(
                                            180,
                                          ),
                                        ),
                                  ),
                                  SizedBox(width: m.kSpace16),
                                  Text(
                                    '进度 ${((currentChapterIndex + 1) * 100 / controller.chapters.length).toStringAsFixed(1)}%',
                                    style: AppTextStyles.caption(context)
                                        .copyWith(
                                          color: readerForeground.withAlpha(
                                            180,
                                          ),
                                        ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      SizedBox(height: isMobile ? 0 : m.kSpace24),

                      // 如果内容包含 HTML 图片，允许切换为纯文本模式
                      if (hasImages)
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _showPlainTextMode = !_showPlainTextMode;
                                });
                              },
                              icon: DrawIcon(
                                _showPlainTextMode
                                    ? StrokeIcons.visibility
                                    : StrokeIcons.code,
                              ),
                              label: Text(
                                _showPlainTextMode
                                    ? '显示 HTML 视图'
                                    : '显示纯文本（可选择）',
                              ),
                            ),
                          ],
                        ),
                    ]),
                  ),
                ),

                // 虚拟滚动的内容块
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    contentPadding.left,
                    0,
                    contentPadding.right,
                    0,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final chunk = _contentChunks[index];
                      // 根据格式决定渲染方式
                      if (shouldRenderHtml && !_showPlainTextMode) {
                        return _buildHtmlChunk(
                          chunk,
                          controller,
                          hasSearch,
                          context,
                          lineHeight,
                          index,
                        );
                      } else {
                        // 纯文本模式或TXT格式
                        String textChunk = chunk;
                        if (_showPlainTextMode || !shouldRenderHtml) {
                          textChunk = _convertHtmlToPlainText(chunk);
                        }
                        return _buildTextChunk(
                          textChunk,
                          controller,
                          hasSearch,
                          context,
                          lineHeight,
                          index,
                          onSelectionActivity,
                        );
                      }
                    }, childCount: _contentChunks.length),
                  ),
                ),

                // 底部导航和间距
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    contentPadding.left,
                    AppTheme.metrics.kSpace24,
                    contentPadding.right,
                    contentPadding.bottom,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      SizedBox(height: AppTheme.metrics.kSpace24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (controller.hasPreviousChapter())
                            TextButton.icon(
                              onPressed: controller.previousChapter,
                              icon: DrawIcon(StrokeIcons.chevronLeft),
                              label: const Text('上一章'),
                            ),
                          if (controller.hasPreviousChapter() &&
                              controller.hasNextChapter())
                            SizedBox(width: AppTheme.metrics.kSpace16),
                          if (controller.hasNextChapter())
                            TextButton.icon(
                              onPressed: controller.nextChapter,
                              icon: DrawIcon(StrokeIcons.chevronRight),
                              label: const Text('下一章'),
                            ),
                        ],
                      ),
                      SizedBox(height: AppTheme.metrics.kSpace24),
                    ]),
                  ),
                ),
              ],
            ),
          ),
          enabled: widget.annotationController != null,
        ),
        isNarrow,
      ),
    );
  }

  Widget _virtualSelectionArea(
    Widget Function(VoidCallback onActivity) builder, {
    required bool enabled,
  }) {
    if (!enabled || widget.annotationController == null) return builder(() {});
    return _withSelectionBubble(
      (selectionKey, onActivity) => SelectionArea(
        key: selectionKey,
        contextMenuBuilder: _regionContextMenu,
        onSelectionChanged: (content) {
          _regionPlainText = content?.plainText ?? '';
          _updateSelection(
            _selectionFromRegion(
              _notifierRange(_htmlSelectionNotifier),
              plainText: _regionPlainText,
            ),
          );
          onActivity();
        },
        child: SelectionListener(
          selectionNotifier: _htmlSelectionNotifier,
          child: builder(onActivity),
        ),
      ),
    );
  }

  /// 构建HTML格式的内容块
  Widget _buildHtmlChunk(
    String htmlChunk,
    NovelReaderViewModel controller,
    bool hasSearch,
    BuildContext context,
    double lineHeight,
    int chunkIndex,
  ) {
    final base = _chunkVisibleOffsets[chunkIndex];
    final end = _chunkVisibleOffsets[chunkIndex + 1];
    final annotations = _currentAnnotations()
        .where((annotation) => annotation.start < end && annotation.end > base)
        .map(
          (annotation) => annotation.copyWith(
            start: (annotation.start - base).clamp(0, end - base).toInt(),
            end: (annotation.end - base).clamp(0, end - base).toInt(),
          ),
        )
        .toList();
    final annotatedHtml = annotations.isEmpty
        ? htmlChunk
        : applyReaderAnnotationsToHtml(
            htmlChunk,
            readerHtmlSourceAnnotations(
              html: controller.currentContent.value,
              textMap: _chapterTextMapFor(controller.currentContent.value),
              annotations: annotations,
              visibleBaseOffset: base,
            ),
          );
    // HTML块已经在分块前完成了高亮和图片嵌入处理
    // 这里直接渲染即可
    return HtmlWidget(
      annotatedHtml,
      onTapUrl: (url) {
        try {
          final uri = Uri.tryParse(url);
          final path = uri?.path ?? url;
          final basename =
              path.split('/').where((s) => s.isNotEmpty).toList().isNotEmpty
              ? path.split('/').last
              : path;
          final target = controller.chapters.indexWhere(
            (c) =>
                c.id.endsWith(basename) ||
                c.id.contains(basename) ||
                c.title.contains(basename),
          );
          if (target != -1 && target != controller.currentChapterIndex.value) {
            controller.goToChapter(target);
          }
        } catch (e) {
          _logger.error('[Reader] onTapUrl error: $e');
        }
        return true;
      },
      textStyle: _bodyStyle(context, controller.fontSize.value, lineHeight),
      customStylesBuilder: (element) {
        final s = AppSemantic.of(context);
        final blockStyle = readerHtmlBlockStyles(
          element,
          lineHeight: lineHeight,
          fontSize: controller.fontSize.value,
        );
        if (blockStyle != null) return blockStyle;
        switch (element.localName) {
          case 'mark':
            return _markCss(s, selected: false);
          case 'mark_selected':
            return _markCss(s, selected: true);
        }
        return null;
      },
      customWidgetBuilder: (element) {
        final annotationId = element.attributes['data-reader-annotation'];
        if (annotationId != null && widget.annotationController != null) {
          final annotation = _currentAnnotations()
              .where((item) => item.id == annotationId)
              .firstOrNull;
          if (annotation != null) {
            return InlineCustomWidget(
              child: ReaderAnnotationMark(
                key: _pendingAnnotationAnchorId == annotation.id
                    ? _annotationTargetKey
                    : null,
                annotation: annotation,
                text: element.text,
                onTap: () =>
                    widget.annotationController!.activateAnnotation(annotation),
              ),
            );
          }
        }
        final s = AppSemantic.of(context);
        final m = AppTheme.metrics;
        // 处理选中的搜索结果高亮
        if (element.localName == 'mark_selected') {
          return Container(
            key: _searchTargetKey,
            decoration: BoxDecoration(
              color: _markBg(s.warning.color, selected: true),
              borderRadius: m.radius2,
            ),
            padding: EdgeInsets.symmetric(horizontal: m.kSpace2),
            child: Text(
              element.text,
              style: AppTextStyles.role(
                context,
                fontSize: controller.fontSize.value,
                color: s.warning.onContainer,
                weight: FontWeight.bold,
              ),
            ),
          );
        }
        // 优化图片渲染（epub常见场景）
        if (element.localName == 'img') {
          final src = element.attributes['src'];
          if (src != null && src.startsWith('data:image')) {
            // 对于内嵌的base64图片，直接渲染
            return null; // 让默认处理器处理
          }
        }
        return null;
      },
      renderMode: RenderMode.column,
      enableCaching: true,
    );
  }

  /// 构建纯文本格式的内容块
  Widget _buildTextChunk(
    String textChunk,
    NovelReaderViewModel controller,
    bool hasSearch,
    BuildContext context,
    double lineHeight,
    int chunkIndex,
    VoidCallback onSelectionActivity,
  ) {
    // 在虚拟滚动模式下，我们需要基于块的内容构建高亮
    // 由于搜索位置是基于整个文本的，我们需要计算当前块在整个文本中的偏移
    if (hasSearch && controller.searchMatches.isNotEmpty) {
      // 前缀偏移表在分块时一次性算好，这里 O(1) 取值
      final chunkStartPos = _chunkOffsets[chunkIndex];
      final chunkEndPos = _chunkOffsets[chunkIndex + 1];

      // 获取当前章节的搜索匹配
      final currentChapterIndex = controller.currentChapterIndex.value;
      final chapterMatches = controller.searchMatches
          .where((m) => m.chapterIndex.toInt() == currentChapterIndex)
          .toList();

      // 过滤出在当前块范围内的匹配
      final chunkMatches = chapterMatches.where((m) {
        final pos = m.position.toInt();
        return pos >= chunkStartPos && pos < chunkEndPos;
      }).toList();

      // 如果当前块有匹配结果，使用高亮显示
      if (chunkMatches.isNotEmpty) {
        return _buildHighlightedTextForChunk(
          textChunk,
          chunkStartPos,
          chunkMatches,
          controller,
          context,
          lineHeight,
          _chunkVisibleOffsets[chunkIndex],
          onSelectionActivity,
        );
      }
    }

    // 否则使用普通的可选择文本
    return _buildSelectableText(
      textChunk,
      context,
      baseOffset: _chunkVisibleOffsets[chunkIndex],
      enableBubble: false,
      onSelectionActivity: onSelectionActivity,
    );
  }

  Widget _buildAnnotatedRichText(
    List<TextSpan> spans,
    String source, {
    required int baseOffset,
    bool enableBubble = true,
    VoidCallback? onSelectionActivity,
  }) {
    final end = baseOffset + source.length;
    final originalAnnotations = _currentAnnotations()
        .where(
          (annotation) => annotation.start < end && annotation.end > baseOffset,
        )
        .toList();
    final annotations = originalAnnotations
        .map(
          (annotation) => annotation.copyWith(
            start: (annotation.start - baseOffset)
                .clamp(0, source.length)
                .toInt(),
            end: (annotation.end - baseOffset).clamp(0, source.length).toInt(),
          ),
        )
        .toList();
    Widget buildText(GlobalKey selectionKey, VoidCallback onActivity) {
      return ReaderAnnotatedSelectableText(
        key: selectionKey,
        spans: spans,
        annotations: annotations,
        onAnnotationTap: (local) =>
            widget.annotationController?.activateAnnotation(
              originalAnnotations.firstWhere(
                (annotation) => annotation.id == local.id,
              ),
            ),
        style: _bodyStyle(
          context,
          widget.controller.fontSize.value,
          widget.controller.lineHeight.value,
        ),
        textAlign: TextAlign.justify,
        textScaler: MediaQuery.textScalerOf(context),
        onSelectionChanged: widget.annotationController == null
            ? null
            : (selection, _) {
                _updateSelection(
                  _selectionFromText(
                    selection,
                    source: source,
                    baseOffset: baseOffset,
                  ),
                );
                (onSelectionActivity ?? onActivity)();
              },
        contextMenuBuilder: widget.annotationController == null
            ? null
            : _textContextMenu,
      );
    }

    return enableBubble
        ? _withSelectionBubble(
            buildText,
            ownsAnnotation: (annotation) =>
                annotation.chapterIndex ==
                    widget.controller.currentChapterIndex.value &&
                annotation.start < end &&
                annotation.end > baseOffset,
          )
        : buildText(GlobalKey(), () {});
  }

  /// 为特定内容块构建带高亮的文本
  Widget _buildHighlightedTextForChunk(
    String chunkContent,
    int chunkStartPos,
    List<dynamic> chunkMatches,
    NovelReaderViewModel controller,
    BuildContext context,
    double lineHeight,
    int annotationBaseOffset,
    VoidCallback onSelectionActivity,
  ) {
    final spans = <TextSpan>[];
    int lastEnd = 0;
    final selectedIndex = controller.selectedSearchIndex.value;

    // 按位置排序匹配结果
    chunkMatches.sort((a, b) => a.position.compareTo(b.position));

    for (int i = 0; i < chunkMatches.length; i++) {
      final match = chunkMatches[i];
      // 将全局位置转换为块内位置
      int matchStart = match.position.toInt() - chunkStartPos;

      // 获取搜索关键词
      String searchKeyword = controller.lastSearchQuery.value.trim();
      if (searchKeyword.isEmpty && match.snippet.isNotEmpty) {
        final snippetLines = match.snippet.split(RegExp(r'[\n\r]'));
        if (snippetLines.isNotEmpty) {
          final firstLine = snippetLines.first;
          final tokenMatch = RegExp(r'\\S+').firstMatch(firstLine);
          searchKeyword = tokenMatch != null
              ? tokenMatch.group(0)!.trim()
              : firstLine.trim();
        }
      }

      // 估算关键词长度
      int keywordLength = searchKeyword.length;
      if (matchStart >= 0 && matchStart < chunkContent.length) {
        final remainingContent = chunkContent.substring(matchStart);
        final keywordMatch = RegExp.escape(searchKeyword);
        final regex = RegExp(keywordMatch, caseSensitive: false);
        final actualMatch = regex.firstMatch(remainingContent);
        if (actualMatch != null) {
          keywordLength = actualMatch.group(0)?.length ?? keywordLength;
        }
      }

      int matchEnd = (matchStart + keywordLength).clamp(0, chunkContent.length);

      // 确保匹配位置有效
      if (matchStart < 0 ||
          matchEnd <= matchStart ||
          matchStart >= chunkContent.length) {
        continue;
      }

      // 添加普通文本
      if (matchStart > lastEnd) {
        spans.add(
          TextSpan(
            text: chunkContent.substring(lastEnd, matchStart),
            style: _bodyStyle(context, controller.fontSize.value, lineHeight),
          ),
        );
      }

      // 判断是否是选中的匹配
      final isSelected =
          selectedIndex >= 0 &&
          selectedIndex < controller.searchMatches.length &&
          controller.searchMatches[selectedIndex].position == match.position;

      // 添加高亮文本
      spans.add(
        TextSpan(
          text: chunkContent.substring(matchStart, matchEnd),
          style: _markStyle(
            context,
            controller.fontSize.value,
            lineHeight,
            selected: isSelected,
          ),
        ),
      );

      lastEnd = matchEnd;
    }

    // 添加剩余文本
    if (lastEnd < chunkContent.length) {
      spans.add(
        TextSpan(
          text: chunkContent.substring(lastEnd),
          style: _bodyStyle(context, controller.fontSize.value, lineHeight),
        ),
      );
    }

    return _buildAnnotatedRichText(
      spans,
      chunkContent,
      baseOffset: annotationBaseOffset,
      enableBubble: false,
      onSelectionActivity: onSelectionActivity,
    );
  }

  /// 将HTML转换为纯文本（用于纯文本模式）
  String _convertHtmlToPlainText(String html) {
    String plain = html;

    // 将常见的块级或换行标签替换为换行符，保留段落分隔
    plain = plain.replaceAll(
      RegExp(r'</p>|<br\s*/?>|</div>|</h[1-6]>', caseSensitive: false),
      '\n\n',
    );
    plain = plain.replaceAll(
      RegExp(r'<p[^>]*>|<div[^>]*>|<h[1-6][^>]*>', caseSensitive: false),
      '\n\n',
    );

    // 移除剩余的 HTML 标签
    plain = plain.replaceAll(RegExp(r'<[^>]+>'), '');

    // 解码常见 HTML 实体
    plain = plain.replaceAll('&nbsp;', ' ');
    plain = plain.replaceAll('&amp;', '&');
    plain = plain.replaceAll('&lt;', '<');
    plain = plain.replaceAll('&gt;', '>');
    plain = plain.replaceAll('&quot;', '"');
    plain = plain.replaceAll('&apos;', "'");

    // 解码数字实体
    plain = plain.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      try {
        final code = int.parse(m[1]!);
        return String.fromCharCode(code);
      } catch (_) {
        return '';
      }
    });
    plain = plain.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      try {
        final code = int.parse(m[1]!, radix: 16);
        return String.fromCharCode(code);
      } catch (_) {
        return '';
      }
    });

    // 合并连续的空白行并修剪首尾
    plain = plain.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();

    return plain;
  }

  /// 嵌入 HTML 的段落/换行标签统计（仅在 [_kLogHtmlDebugStats] 打开时调用）。
  /// 四条正则各自整章扫描，所以必须由调用方先过开关，不能自己判断。
  void _logHtmlDebugStats(String html) {
    try {
      final pOpen = RegExp(
        r'<p\b',
        caseSensitive: false,
      ).allMatches(html).length;
      final pClose = RegExp(
        r'</p>',
        caseSensitive: false,
      ).allMatches(html).length;
      final brs = RegExp(
        r'<br\b',
        caseSensitive: false,
      ).allMatches(html).length;
      final divs = RegExp(
        r'<div\b',
        caseSensitive: false,
      ).allMatches(html).length;
      _logger.info(
        '[Reader][HTMLDebug] tags: pOpen=$pOpen pClose=$pClose brs=$brs divs=$divs',
      );
      _logger.info(
        '[Reader][HTMLDebug] sample=${html.substring(0, html.length.clamp(0, 800))}',
      );
    } catch (e) {
      _logger.error('[Reader][HTMLDebug] failed to analyze embeddedHtml: $e');
    }
  }

  // 构建带高亮的文本
  Widget _buildHighlightedText(String content, BuildContext context) {
    final controller = widget.controller;
    final currentChapterIndex = controller.currentChapterIndex.value;

    // 获取当前章节的搜索匹配
    final chapterMatches = controller.searchMatches
        .where((m) => m.chapterIndex.toInt() == currentChapterIndex)
        .toList();

    if (chapterMatches.isEmpty) {
      return _buildSelectableText(content, context);
    }

    // 构建高亮文本片段
    final spans = <TextSpan>[];
    int lastEnd = 0;
    final selectedIndex = controller.selectedSearchIndex.value;

    // 按位置排序匹配结果
    chapterMatches.sort((a, b) => a.position.compareTo(b.position));

    // 获取当前选中匹配在章节匹配列表中的索引
    int? currentSelectedInChapter;
    if (selectedIndex >= 0 && selectedIndex < controller.searchMatches.length) {
      final selectedMatch = controller.searchMatches[selectedIndex];
      currentSelectedInChapter = chapterMatches.indexWhere(
        (m) => m.position == selectedMatch.position,
      );
    }

    // 优先使用用户原始搜索词（若存在），否则从snippet中提取首个非空 token 作为回退
    final queryKeyword = controller.lastSearchQuery.value.trim();

    for (int i = 0; i < chapterMatches.length; i++) {
      final match = chapterMatches[i];
      int matchStart = match.position.toInt();

      String searchKeyword = queryKeyword;
      if (searchKeyword.isEmpty) {
        final snippetLines = match.snippet.split(RegExp(r'[\n\r]'));
        if (snippetLines.isNotEmpty) {
          final firstLine = snippetLines.first;
          final tokenMatch = RegExp(r'\S+').firstMatch(firstLine);
          searchKeyword = tokenMatch != null
              ? tokenMatch.group(0)!.trim()
              : firstLine.trim();
        }
      }

      // 估算关键词长度
      int keywordLength = searchKeyword.length;
      if (matchStart < content.length) {
        final remainingContent = content.substring(matchStart);
        final keywordMatch = RegExp.escape(searchKeyword);
        final regex = RegExp(keywordMatch, caseSensitive: false);
        final actualMatch = regex.firstMatch(remainingContent);
        if (actualMatch != null) {
          keywordLength = actualMatch.group(0)?.length ?? keywordLength;
        }
      }

      int matchEnd = (matchStart + keywordLength).clamp(0, content.length);

      // 如果计算得到的高亮长度为 0（或 end<=start），尝试通过多种回退方式定位实际文本：
      // 1) 在整个正文中查找关键词（不区分大小写）；
      // 2) 在剩余内容中查找第一个非空 token；
      // 若都失败，则跳过该匹配的高亮（避免产生 start==end 的空 span）。
      if (matchEnd <= matchStart) {
        bool resolved = false;
        if (searchKeyword.isNotEmpty) {
          final lowerContent = content.toLowerCase();
          final lowerKey = searchKeyword.toLowerCase();
          final idx = lowerContent.indexOf(lowerKey, matchStart);
          if (idx >= 0) {
            matchStart = idx;
            matchEnd = (idx + searchKeyword.length).clamp(0, content.length);
            resolved = true;
          }
        }

        if (!resolved) {
          // 使用之前计算的 remainingContent（从原始 matchStart 开始）查找第一个非空 token
          if (matchStart < content.length) {
            final remainingContent = content.substring(matchStart);
            final tokenMatch = RegExp(r'\S+').firstMatch(remainingContent);
            if (tokenMatch != null) {
              final realStart = matchStart + tokenMatch.start;
              matchStart = realStart;
              matchEnd = (realStart + tokenMatch.group(0)!.length).clamp(
                0,
                content.length,
              );
              resolved = true;
            }
          }
        }

        if (!resolved) {
          _logger.info(
            '[Reader] Warning: could not resolve non-empty highlight for match at pos=${match.position}. Skipping highlight.',
          );
          continue;
        }
      }

      // 添加普通文本
      if (matchStart > lastEnd) {
        spans.add(
          TextSpan(
            text: content.substring(lastEnd, matchStart),
            style: _bodyStyle(
              context,
              controller.fontSize.value,
              controller.lineHeight.value,
            ),
          ),
        );
      }

      // 添加高亮文本（黄色文字+淡黄色背景）
      final isSelected = i == currentSelectedInChapter;
      _logger.info(
        '[Reader] building span for match[$i]: start=$matchStart end=$matchEnd isSelected=$isSelected',
      );
      spans.add(
        TextSpan(
          text: content.substring(matchStart, matchEnd),
          style: _markStyle(
            context,
            controller.fontSize.value,
            controller.lineHeight.value,
            selected: isSelected,
          ),
        ),
      );

      lastEnd = matchEnd;
    }

    // 添加剩余文本
    if (lastEnd < content.length) {
      spans.add(
        TextSpan(
          text: content.substring(lastEnd),
          style: _bodyStyle(
            context,
            controller.fontSize.value,
            controller.lineHeight.value,
          ),
        ),
      );
    }

    _logger.info(
      '[Reader] built spans count=${spans.length} lastEnd=$lastEnd contentLength=${content.length} currentSelectedInChapter=$currentSelectedInChapter',
    );
    return _buildAnnotatedRichText(spans, content, baseOffset: 0);
  }

  // 对HTML内容做关键词高亮（插入<mark>标签）
  // 将 HTML 中的关键词替换为 <mark>，并可选将某一选中匹配项替换为 <mark_selected>
  String _highlightHtml(
    String html,
    String keyword, {
    int? selectedOccurrence,
  }) {
    if (keyword.isEmpty) return html;
    final escaped = RegExp.escape(keyword);

    try {
      _logger.info(
        '[Reader] _highlightHtml start: keyword="$keyword" selectedOccurrence=$selectedOccurrence',
      );

      // 构建纯文本到 HTML 索引的映射：plainIndex -> htmlIndex
      final plainBuffer = StringBuffer();
      final List<int> plainToHtml = [];
      final src = html;
      int i = 0;
      while (i < src.length) {
        final ch = src[i];
        if (ch == '<') {
          // 跳过标签
          final endTag = src.indexOf('>', i);
          if (endTag == -1) break;
          i = endTag + 1;
          continue;
        }

        if (ch == '&') {
          // HTML 实体，尽可能把整个实体作为一个字符处理
          final endEnt = src.indexOf(';', i);
          final entEnd = endEnt == -1 ? i : endEnt;
          // 将实体当作单个字符
          plainToHtml.add(i);
          plainBuffer.write(src.substring(i, entEnd + 1));
          i = entEnd + 1;
          continue;
        }

        // 普通字符
        plainToHtml.add(i);
        plainBuffer.write(ch);
        i++;
      }

      final plain = plainBuffer.toString();

      // 在纯文本中查找所有匹配
      final allMatches = RegExp(
        '($escaped)',
        caseSensitive: false,
      ).allMatches(plain).toList();

      // 使用传入的选中序号
      final selectedOccurrenceIndex = selectedOccurrence;

      _logger.info(
        '[Reader] _highlightHtml: plainLen=${plain.length} matches=${allMatches.length} selectedOcc=$selectedOccurrenceIndex',
      );

      // 将纯文本匹配映射回 HTML 索引区间
      final List<Map<String, dynamic>> intervals = [];
      for (int idx = 0; idx < allMatches.length; idx++) {
        final m = allMatches[idx];
        final pStart = m.start;
        final pEnd = m.end; // exclusive
        if (pStart < 0 || pEnd <= pStart || pEnd - 1 >= plainToHtml.length) {
          continue;
        }
        final htmlStart = plainToHtml[pStart];
        final htmlEndIndex = plainToHtml[pEnd - 1];
        final htmlEnd = htmlEndIndex + 1; // exclusive
        intervals.add({
          'start': htmlStart,
          'end': htmlEnd,
          'selected': selectedOccurrenceIndex == idx,
          'occurrence': idx,
        });
      }

      if (intervals.isEmpty) return html;

      // 合并并按顺序处理 intervals（防止重叠）
      intervals.sort(
        (a, b) => (a['start'] as int).compareTo(b['start'] as int),
      );

      final sb = StringBuffer();
      int pos = 0;
      for (final it in intervals) {
        final s = it['start'] as int;
        final e = it['end'] as int;
        if (s >= e || s < 0 || e > src.length) continue;
        if (s > pos) sb.write(src.substring(pos, s));
        final bool isSel = it['selected'] as bool;
        final occ = it['occurrence'] as int;
        if (isSel) {
          // 将选中标记加上特殊的ID，用于后续定位
          sb.write('<mark_selected id="search-target" data-occur="$occ">');
        } else {
          sb.write('<mark>');
        }
        sb.write(src.substring(s, e));
        if (isSel) {
          sb.write('</mark_selected>');
        } else {
          sb.write('</mark>');
        }
        pos = e;
      }
      if (pos < src.length) sb.write(src.substring(pos));

      final result = sb.toString();
      _logger.info(
        '[Reader] _highlightHtml done: produced length=${result.length}',
      );
      return result;
    } catch (e) {
      _logger.error('[Reader] _highlightHtml error: $e');
      // 兜底：回退到简单替换
      return html.replaceAllMapped(
        RegExp('($escaped)', caseSensitive: false),
        (m) => '<mark>${m[0]}</mark>',
      );
    }
  }

  // 将本地 file:// 或 file:/// 路径的图片内嵌为 base64 data URL
  // 单趟扫描 + StringBuffer 写出：旧实现对每个 <img> 都全文 toLowerCase() 并整体重建字符串，
  // 图片数量一多就退化成 O(图片数 × 全文长度)
  String _embedLocalImages(String html) {
    try {
      final lower = html.toLowerCase();
      final out = StringBuffer();
      int cursor = 0; // out 中已写出的 html 位置
      int idx = 0;
      while (true) {
        final imgIdx = lower.indexOf('<img', idx);
        if (imgIdx == -1) break;

        const srcKey = 'src=';
        final srcPos = lower.indexOf(srcKey, imgIdx);
        if (srcPos == -1) {
          idx = imgIdx + 4;
          continue;
        }

        int q = srcPos + srcKey.length;
        while (q < html.length &&
            (html[q] == ' ' ||
                html[q] == '\t' ||
                html[q] == '\n' ||
                html[q] == '\r')) {
          q++;
        }
        if (q >= html.length) break;
        final quote = html[q];
        if (quote != '"' && quote != "'") {
          idx = srcPos + srcKey.length;
          continue;
        }
        final endQuote = html.indexOf(quote, q + 1);
        if (endQuote == -1) break;

        final src = html.substring(q + 1, endQuote);
        idx = endQuote + 1;
        if (src.isEmpty) continue;

        final dataUrl = _localImageDataUrl(src);
        if (dataUrl == null) continue;

        out.write(html.substring(cursor, q + 1));
        out.write(dataUrl);
        cursor = endQuote;
      }
      out.write(html.substring(cursor));
      return out.toString();
    } catch (e) {
      _logger.error('[Reader] _embedLocalImages error: $e');
      return html;
    }
  }

  /// 解析本地图片 src 并返回 base64 data URL；远端/data 协议或文件缺失时返回 null
  String? _localImageDataUrl(String src) {
    try {
      final lower = src.toLowerCase();
      if (lower.startsWith('data:') ||
          lower.startsWith('http:') ||
          lower.startsWith('https:')) {
        return null;
      }

      String path = '';
      if (lower.startsWith('file:')) {
        try {
          final uri = Uri.parse(src);
          path = uri.toFilePath(windows: Platform.isWindows);
        } catch (_) {
          path = src.replaceFirst(RegExp(r'^file:///?'), '');
          if (Platform.isWindows && path.startsWith('/')) {
            path = path.substring(1);
          }
        }
      } else {
        path = src.replaceAll('\\', '/');
        if (!File(path).existsSync()) {
          final cwdPath = '${Directory.current.path}/$path';
          if (File(cwdPath).existsSync()) path = cwdPath;
        }
      }

      File file = File(path);
      if (!file.existsSync()) {
        // 尝试在同一 epub_images/<id> 目录下按文件名搜索（处理内部存在额外目录如 OPS 的情况）
        final baseLower = path.toLowerCase();
        final marker =
            '${Platform.pathSeparator}epub_images${Platform.pathSeparator}';
        final markerIdx = baseLower.indexOf(marker);
        if (markerIdx >= 0) {
          final after = path.substring(markerIdx + marker.length);
          final parts = after.split(Platform.pathSeparator);
          if (parts.isNotEmpty) {
            final novelId = parts[0];
            final baseDir = Directory(
              '${path.substring(0, markerIdx + marker.length)}$novelId',
            );
            if (baseDir.existsSync()) {
              final basename = path.split(Platform.pathSeparator).last;
              try {
                final found = baseDir
                    .listSync(recursive: true)
                    .whereType<File>()
                    .firstWhere(
                      (f) =>
                          f.path.split(Platform.pathSeparator).last == basename,
                      orElse: () => File(''),
                    );
                if (found.path.isNotEmpty && found.existsSync()) {
                  file = found;
                  path = file.path;
                }
              } catch (_) {}
            }
          }
        }
      }
      if (!file.existsSync()) {
        _logger.error('[Reader] Image file not found: $path');
        return null;
      }

      final bytes = file.readAsBytesSync();
      final b64 = base64Encode(bytes);
      final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
      final mime =
          {
            'png': 'image/png',
            'jpg': 'image/jpeg',
            'jpeg': 'image/jpeg',
            'gif': 'image/gif',
            'webp': 'image/webp',
            'svg': 'image/svg+xml',
          }[ext] ??
          'application/octet-stream';
      return 'data:$mime;base64,$b64';
    } catch (e) {
      _logger.error('[Reader] Failed to embed image src="$src": $e');
      return null;
    }
  }
}
