import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_paginator.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_menu.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

bool _usesDesktopReaderLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width > 600 && !PlatformUtil.isMobile;

class _RemoteReaderChapter {
  const _RemoteReaderChapter({required this.index, required this.content});

  final int index;
  final String content;
}

class RemoteNovelReaderDialog extends StatefulWidget {
  final NovelMetadata metadata;
  final String nodeId;
  final String nodeName;

  const RemoteNovelReaderDialog({
    super.key,
    required this.metadata,
    required this.nodeId,
    required this.nodeName,
  });

  @override
  State<RemoteNovelReaderDialog> createState() =>
      _RemoteNovelReaderDialogState();
}

class _RemoteNovelReaderDialogState extends State<RemoteNovelReaderDialog> {
  final NodeSettingsService _service = getIt<NodeSettingsService>();

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _chapters = <Map<String, dynamic>>[];
  int _selected = 0;
  // 当前章节正文：必须单独向节点请求（EPUB 的 content 恒为 None）
  bool _chapterLoading = false;
  String? _chapterError;
  String _chapterText = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final chapters = await _service.fetchNodeNovelContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
      );
      if (!mounted) return;
      setState(() {
        _chapters = chapters;
        _loading = false;
        // 恢复到上次读到的章节。
        // metadata.progress 是 0~1 的归一化进度（节点侧持久化），
        // 之前远程阅读路径完全不用它，所以永远是第 1 章。
        _selected = _chapterIndexForProgress(
          chapters.length,
          widget.metadata.progress,
        );
      });
      // 列表到手后再取正文（EPUB 的 content 是延迟加载的）
      if (chapters.isNotEmpty) {
        await _loadChapter(_selected);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 加载指定章节的正文。
  ///
  /// 必须单独请求：EPUB 解析器把每章标成 `content: None`（延迟加载），
  /// 正文只能靠 `get_chapter_content` 按 index 取。桌面对话框此前直接用
  /// payload 里的 content，导致 **EPUB 书正文永远空白**（TXT 内联全文所以看不出来）。
  Future<void> _loadChapter(int index) async {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _selected = index;
      _chapterLoading = true;
      _chapterError = null;
    });
    try {
      final content = await _service.fetchNodeChapterContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
        chapterIndex: index,
      );
      if (!mounted) return;
      setState(() {
        _chapterText = content;
        _chapterLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _chapterText = '';
        _chapterError = e.toString();
        _chapterLoading = false;
      });
    }
  }

  /// 把 0~1 的进度换算成章节下标（夹在合法范围内）。
  int _chapterIndexForProgress(int count, double progress) {
    if (count <= 0) return 0;
    final raw = (progress.clamp(0.0, 1.0) * count).floor();
    return raw.clamp(0, count - 1);
  }

  /// 把当前章节位置写回节点。
  ///
  /// 只在「章节真的切过」或关闭时保存——翻页（同一章内滚动）不必每次写节点。
  Future<void> _persistProgress() async {
    if (_chapters.isEmpty) return;
    final progress = (_selected + 1) / _chapters.length;
    // ★ 必须用节点侧的原始 id。
    // `metadata.id` 是客户端合成的 `remote:<nodeId>:<rawId>`，直接发过去节点
    // 按 id 精确查库必然查不到 → require_changed 报错 → 被 catch 吞掉 →
    // **进度永远存不进去**，表现就是「退出后又是从头读」。
    final novelId = _rawNovelIdFor(widget.metadata.id);
    try {
      await _service.updateNodeNovelProgress(
        nodeId: widget.nodeId,
        novelId: novelId,
        progress: progress.clamp(0.0, 1.0),
      );
    } catch (e) {
      // 进度保存失败不该打断阅读，但要留痕（这是「下次打开还在原处」的保证）
      debugPrint('保存远程阅读进度失败: $e');
    }
  }

  /// 从合成 id 取节点侧原始 novel id：`remote:<nodeId>:<rawId>` → `<rawId>`。
  /// 不是合成格式时原样返回（兼容本机/旧数据）。
  String _rawNovelIdFor(String id) {
    const prefix = 'remote:';
    if (!id.startsWith(prefix)) return id;
    final rest = id.substring(prefix.length);
    final sep = rest.indexOf(':');
    return sep < 0 ? rest : rest.substring(sep + 1);
  }

  @override
  void dispose() {
    // 关闭对话框时补存一次：用户往往是读完直接关
    _persistProgress();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ★ 正文一律取 `_chapterText`，不要用 `_chapters[_selected]['content']`：
    // EPUB 解析器把每章标成 `content: None`（延迟加载，见 parser_epub.rs 里
    // `content: None, // 延迟加载，由 get_chapter_content 提供`）。
    // 用 payload 里的 content 会让 **EPUB 书正文永远空白**——TXT 因为内联了
    // 全文才看不出问题，所以这个 bug 只在 epub 上暴露。
    final chapterText = _chapterText;

    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: scaleW(960),
        height: scaleH(680),
        child: Column(
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: appMetrics.kSpace12,
                vertical: appMetrics.kSpace10,
              ),
              color: AppSemantic.of(context).surfaceRaised,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.metadata.title}  ·  ${widget.nodeName}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: appMetrics.fontSize14,
                        weight: FontWeight.w500,
                        color: AppSemantic.of(context).textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: DrawIcon(StrokeIcons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text('加载失败: $_error'))
                  : Row(
                      children: [
                        SizedBox(
                          width: scaleW(280),
                          child: ListView.separated(
                            itemCount: _chapters.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final title =
                                  (_chapters[index]['title'] ??
                                          '章节 ${index + 1}')
                                      .toString();
                              return ListTile(
                                selected: index == _selected,
                                title: Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () {
                                  // 必须走 _loadChapter：它负责取正文 + 置加载态。
                                  // 旧实现只 setState(_selected)，正文压根不跟着变
                                  // （EPUB 尤其明显：content 恒 null，永远是空白）
                                  _loadChapter(index);
                                  // 切章即保存：用户读完一章往往直接关掉，
                                  // 只在 dispose 存会让「读完没关」那一下丢失
                                  _persistProgress();
                                },
                              );
                            },
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.all(appMetrics.kSpace12),
                            child: _chapterLoading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : _chapterError != null
                                ? Center(child: Text('加载章节失败: $_chapterError'))
                                : _buildChapterContent(context, chapterText),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class RemoteNovelReaderPage extends StatefulWidget {
  final NovelMetadata metadata;
  final String nodeId;
  final String nodeName;
  final Future<void> Function()? onFavoriteChanged;

  const RemoteNovelReaderPage({
    super.key,
    required this.metadata,
    required this.nodeId,
    required this.nodeName,
    this.onFavoriteChanged,
  });

  @override
  State<RemoteNovelReaderPage> createState() => _RemoteNovelReaderPageState();
}

class _RemoteNovelReaderPageState extends State<RemoteNovelReaderPage> {
  final NodeSettingsService _service = getIt<NodeSettingsService>();
  late final NovelAnnotationController _annotationController;
  Worker? _annotationWorker;
  Worker? _annotationJumpWorker;
  final Map<int, SelectionListenerNotifier> _desktopSelectionNotifiers =
      <int, SelectionListenerNotifier>{};
  final Map<int, SelectionListenerNotifier> _mobileSelectionNotifiers =
      <int, SelectionListenerNotifier>{};

  bool _desktopLayout = false;
  double _readerLayoutWidth = 0;
  double _readerTextScale = 0;
  double _layoutChapterFraction = 0;
  bool _reloadChapterAfterLayoutChange = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = _usesDesktopReaderLayout(context);
    final width = MediaQuery.sizeOf(context).width;
    final textScale = MediaQuery.textScalerOf(context).scale(_readerFontSize);
    final layoutChanged = desktop != _desktopLayout;
    final reflowed =
        !layoutChanged &&
        desktop &&
        _desktopChapters.isNotEmpty &&
        (width != _readerLayoutWidth || textScale != _readerTextScale);
    if (layoutChanged) {
      _layoutChapterFraction = _desktopLayout
          ? _desktopChapterFraction
          : _pages.length <= 1
          ? 0
          : _pageIndex / (_pages.length - 1);
      ++_nextChapterRequestId;
      _loadingNextChapter = false;
      _nextChapterFailed = false;
      _nextChapterError = null;
      _desktopChapters.clear();
      _desktopChapterKeys.clear();
      _pendingDesktopFraction = null;
      _reloadChapterAfterLayoutChange = _chapterLoading;
      if (_chapterLoading) {
        ++_chapterRequestId;
        _chapterLoading = false;
        _chapterText = '';
      }
      if (desktop && _chapterText.isNotEmpty) {
        _desktopChapters.add(
          _RemoteReaderChapter(index: _selected, content: _chapterText),
        );
        _desktopChapterKeys[_selected] = GlobalKey();
        _pendingDesktopFraction = _layoutChapterFraction;
      } else if (!desktop && _chapterText.isNotEmpty) {
        _pendingPageFraction = _layoutChapterFraction;
      }
    } else if (reflowed) {
      _pendingDesktopFraction = _desktopChapterFraction;
    }
    _desktopLayout = desktop;
    _readerLayoutWidth = width;
    _readerTextScale = textScale;
    if (layoutChanged || reflowed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_reloadChapterAfterLayoutChange) {
          _reloadChapterAfterLayoutChange = false;
          unawaited(
            _loadChapter(_selected, pageFraction: _layoutChapterFraction),
          );
        } else if (_desktopLayout && _chapterText.isNotEmpty) {
          _scheduleDesktopRestore();
        }
      });
    }
  }

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final PageController _pageController = PageController();
  final TextEditingController _searchController = TextEditingController();
  final List<String> _searchHistory = <String>[];
  List<Map<String, dynamic>> _searchResults = <Map<String, dynamic>>[];
  int _activeSearchIndex = -1;
  String _searchQuery = '';
  int _searchRequestId = 0;
  final List<GlobalKey> _chapterKeys = <GlobalKey>[];

  bool _loading = true;
  bool _chapterLoading = false;
  String? _error;
  String? _chapterError;
  List<Map<String, dynamic>> _chapters = <Map<String, dynamic>>[];
  int _selected = 0;
  int _furthestChapterReached = 0;
  int _chapterRequestId = 0;
  String _chapterText = '';
  List<String> _pages = <String>[''];
  List<int> _pageOffsets = <int>[0];
  int _pageIndex = 0;
  int? _pendingPageTarget;
  double? _pendingPageFraction;
  Timer? _progressSaveTimer;
  Future<void> _progressWrites = Future<void>.value();
  Object? _paginationKey;
  bool _selectionActive = false;
  final ScrollController _imageScrollController = ScrollController();
  final ScrollController _desktopScrollController = ScrollController();
  final GlobalKey _desktopScrollKey = GlobalKey();
  final List<_RemoteReaderChapter> _desktopChapters = <_RemoteReaderChapter>[];
  final Map<int, GlobalKey> _desktopChapterKeys = <int, GlobalKey>{};
  bool _loadingNextChapter = false;
  bool _nextChapterFailed = false;
  String? _nextChapterError;
  int _nextChapterRequestId = 0;
  double _desktopChapterFraction = 0;
  double? _pendingDesktopFraction;
  bool _programmaticScroll = false;
  int? _pointerId;
  Offset? _pointerDown;
  Offset? _pointerLast;
  bool _pointerStartedWithSelection = false;
  double? _pageDragStartPixels;
  int? _pageDragStartPage;
  double _pageDragDelta = 0;
  bool _pageDragSuppressed = false;
  Color _readerBgColor = AppReaderPaper.parchment;
  double _readerFontSize = 16;
  double _readerLineHeight = 1.8;

  /// 本地沉浸模式状态。
  ///
  /// ★ 不要用全局 `DesktopScreenProvider.mobileImmersiveMode`：实测
  /// `ScreenChromeData.enableMobileImmersiveMode` 在 ScreenChrome 里**从未被消费**
  /// （是个死参数），所以走全局状态不会有任何视觉变化。
  /// 本地阅读器 `novel_reader_page.dart` 早就改成"自己画覆盖层 + AnimatedSlide"，
  /// 远程阅读页照同一套做，两边观感才一致。
  final RxBool _isImmersive = false.obs;

  /// 收藏状态：初值取列表传进来的 metadata，切换后本地先反馈再写节点。
  late bool _isFavorite = widget.metadata.isFavorite;
  final FocusNode _desktopReaderFocus = FocusNode();
  Timer? _immersiveTimer;
  static const Duration _kOverlayAnim = AppMotion.base;
  static const Curve _kOverlayCurve = Curves.easeOutCubic;

  String _chapterTitleAt(int index) {
    if (index < 0 || index >= _chapters.length) {
      return widget.metadata.title;
    }
    final title = (_chapters[index]['title'] ?? '').toString().trim();
    if (title.isEmpty) {
      return '章节 ${index + 1}';
    }
    return title;
  }

  double _mobileReaderBottomBarHeight() {
    return scaleW(64);
  }

  /// 正文区的内边距。
  ///
  /// 顶栏/底栏是覆盖层，不占布局空间，但这里仍按“常驻工具栏”预留固定区域：
  /// 沉浸切换只做覆盖层动画，绝不能让排版尺寸变化。否则每次点屏幕中央都会
  /// 重新分页、页码跳变，阅读位置也跟着漂。
  EdgeInsets _mobileReaderContentPadding(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(
      appMetrics.kSpace12, // 左右呼吸
      insets.top + AppTheme.metrics.kSpace48 + AppTheme.metrics.kSpace8,
      appMetrics.kSpace12,
      insets.bottom + _mobileReaderBottomBarHeight(),
    );
  }

  EdgeInsets _readerContentPadding(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    if (!_desktopLayout) {
      return _mobileReaderContentPadding(context);
    }
    const maxTextWidth = 820.0;
    final horizontal = math.max(
      AppTheme.metrics.kSpace32,
      (constraints.maxWidth - maxTextWidth) / 2,
    );
    return EdgeInsets.fromLTRB(
      horizontal,
      AppTheme.metrics.kSpace32,
      horizontal,
      MediaQuery.paddingOf(context).bottom +
          AppTheme.metrics.kSpace32 +
          _mobileReaderBottomBarHeight(),
    );
  }

  void _setImmersive(bool on) {
    if (!mounted) return;
    if (_isImmersive.value == on) return;
    _immersiveTimer?.cancel();
    _isImmersive.value = on;
    if (!on) _scheduleImmersiveIdle();
  }

  /// 停留一段时间无操作后自动进入沉浸（把屏幕还给文字）
  void _scheduleImmersiveIdle() {
    _immersiveTimer?.cancel();
    if (_isImmersive.value) return;
    _immersiveTimer = Timer(const Duration(seconds: 30), () {
      if (!mounted) return;
      _setImmersive(true);
    });
  }

  double _desktopChapterTop(int chapterIndex) {
    final key = _desktopChapterKeys[chapterIndex];
    final chapterBox = key?.currentContext?.findRenderObject();
    final viewportBox = _desktopScrollKey.currentContext?.findRenderObject();
    if (chapterBox is! RenderBox || viewportBox is! RenderBox) return 0;
    if (!_desktopScrollController.hasClients) return 0;
    return (chapterBox.localToGlobal(Offset.zero).dy -
            viewportBox.localToGlobal(Offset.zero).dy) +
        _desktopScrollController.position.pixels;
  }

  void _updateDesktopReadingPosition({bool allowAutoLoad = true}) {
    if (!_desktopLayout ||
        !_desktopScrollController.hasClients ||
        _desktopChapters.isEmpty) {
      return;
    }
    final position = _desktopScrollController.position;
    var active = _selected;
    for (final chapter in _desktopChapters) {
      if (_desktopChapterTop(chapter.index) <= position.pixels + 1) {
        active = chapter.index;
      } else {
        break;
      }
    }
    final activeTop = _desktopChapterTop(active);
    final next = _desktopChapters.where((chapter) => chapter.index > active);
    final nextTop = next.isEmpty
        ? position.maxScrollExtent
        : _desktopChapterTop(next.first.index);
    final span = math.max(1.0, nextTop - activeTop);
    final fraction = ((position.pixels - activeTop) / span).clamp(0.0, 1.0);
    final activeContent = _desktopChapters
        .firstWhere((chapter) => chapter.index == active)
        .content;
    final activeChanged = active != _selected;
    final fractionChanged = (fraction - _desktopChapterFraction).abs() > 0.002;
    _desktopChapterFraction = fraction;
    if (activeChanged || fractionChanged) {
      setState(() {
        _selected = active;
        _chapterText = activeContent;
        if (active > _furthestChapterReached) {
          _furthestChapterReached = active;
        }
      });
      _scheduleProgressSave();
    }
    if (allowAutoLoad &&
        !_programmaticScroll &&
        !_loadingNextChapter &&
        !_nextChapterFailed &&
        active < _chapters.length - 1 &&
        position.extentAfter <= position.viewportDimension * 0.75) {
      unawaited(_appendNextChapter());
    }
  }

  Future<void> _appendNextChapter() async {
    if (!_desktopLayout || _loadingNextChapter || _desktopChapters.isEmpty) {
      return;
    }
    final nextIndex = _desktopChapters.last.index + 1;
    if (nextIndex >= _chapters.length) return;
    final requestId = ++_nextChapterRequestId;
    final chapterGeneration = _chapterRequestId;
    final anchorPixels = _desktopScrollController.position.pixels;
    void restoreBottomAnchor() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            requestId != _nextChapterRequestId ||
            chapterGeneration != _chapterRequestId ||
            !_desktopScrollController.hasClients) {
          return;
        }
        final position = _desktopScrollController.position;
        if (position.extentAfter <= 1 && position.pixels != anchorPixels) {
          position.jumpTo(
            anchorPixels.clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
        }
      });
    }

    setState(() {
      _loadingNextChapter = true;
      _nextChapterFailed = false;
      _nextChapterError = null;
    });
    restoreBottomAnchor();
    try {
      final content = await _service.fetchNodeChapterContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
        chapterIndex: nextIndex,
      );
      if (!mounted ||
          requestId != _nextChapterRequestId ||
          chapterGeneration != _chapterRequestId ||
          _desktopChapters.last.index >= nextIndex) {
        return;
      }
      setState(() {
        _desktopChapters.add(
          _RemoteReaderChapter(index: nextIndex, content: content),
        );
        _desktopChapterKeys[nextIndex] = GlobalKey();
        _loadingNextChapter = false;
      });
      restoreBottomAnchor();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_desktopScrollController.hasClients) return;
        _updateDesktopReadingPosition();
      });
    } catch (e) {
      if (!mounted ||
          requestId != _nextChapterRequestId ||
          chapterGeneration != _chapterRequestId) {
        return;
      }
      setState(() {
        _loadingNextChapter = false;
        _nextChapterFailed = true;
        _nextChapterError = e.toString();
      });
      restoreBottomAnchor();
    }
  }

  void _retryNextChapter() {
    _nextChapterFailed = false;
    _nextChapterError = null;
    unawaited(_appendNextChapter());
  }

  void _scheduleDesktopRestore() {
    final fraction = _pendingDesktopFraction;
    if (fraction == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_desktopLayout || !_desktopScrollController.hasClients) {
        return;
      }
      final position = _desktopScrollController.position;
      final top = _desktopChapterTop(_selected);
      final next = _desktopChapters.where(
        (chapter) => chapter.index > _selected,
      );
      final end = next.isEmpty
          ? position.maxScrollExtent
          : _desktopChapterTop(next.first.index);
      final target = fraction <= 0.0
          ? position.minScrollExtent
          : fraction >= 1.0
          ? end
          : top + (end - top) * fraction.clamp(0.0, 1.0);
      _pendingDesktopFraction = null;
      _programmaticScroll = true;
      _desktopScrollController.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _programmaticScroll = false;
        _updateDesktopReadingPosition(allowAutoLoad: false);
      });
    });
  }

  void _setReaderFontSize(double value) {
    final next = value.clamp(12.0, 32.0);
    if (next == _readerFontSize) return;
    if (_desktopLayout) {
      _pendingDesktopFraction = _desktopChapterFraction;
    }
    setState(() => _readerFontSize = next);
    _scheduleDesktopRestore();
  }

  void _setReaderLineHeight(double value) {
    if (value == _readerLineHeight) return;
    if (_desktopLayout) {
      _pendingDesktopFraction = _desktopChapterFraction;
    }
    setState(() => _readerLineHeight = value);
    _scheduleDesktopRestore();
  }

  void _schedulePageJump(int page) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      if (page < 0 || page >= _pages.length) return;
      _pageController.jumpToPage(page);
    });
  }

  void _syncPagination(
    Object key,
    List<({String text, int startOffset})> nextPages,
  ) {
    if (_paginationKey == key) return;

    final hadLayout = _paginationKey != null;
    final nextTexts = nextPages.map((page) => page.text).toList();
    final pageCountChanged = _pages.length != nextTexts.length;
    var target = _pageIndex;
    if (_pendingPageTarget != null) {
      final pending = _pendingPageTarget!;
      target = pending < 0 ? nextTexts.length - 1 : pending;
      _pendingPageTarget = null;
    } else if (_pendingPageFraction != null) {
      final fraction = _pendingPageFraction!.clamp(0.0, 1.0);
      target = nextTexts.length <= 1
          ? 0
          : (fraction * (nextTexts.length - 1)).round();
      _pendingPageFraction = null;
    } else if (hadLayout && _pages.isNotEmpty) {
      final previousLength = _pages.fold<int>(
        0,
        (sum, page) => sum + page.length,
      );
      final consumed = _pages
          .take(_pageIndex.clamp(0, _pages.length - 1))
          .fold<int>(0, (sum, page) => sum + page.length);
      final fraction = previousLength == 0 ? 0.0 : consumed / previousLength;
      target = (fraction * nextTexts.length).floor();
    }
    target = target.clamp(0, nextTexts.length - 1);

    _paginationKey = key;
    _pages = nextTexts;
    _pageOffsets = nextPages.map((page) => page.startOffset).toList();
    if (target != _pageIndex) {
      _pageIndex = target;
      _schedulePageJump(target);
    }
    if (pageCountChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _onPageChanged(int index) {
    if (_pageIndex == index) return;
    setState(() => _pageIndex = index);
    _scheduleProgressSave();
    if (!_isImmersive.value) _scheduleImmersiveIdle();
  }

  void _scheduleProgressSave() {
    _progressSaveTimer?.cancel();
    _progressSaveTimer = Timer(const Duration(milliseconds: 350), () {
      _persistProgress();
    });
  }

  void _goToPage(int index, {bool immediate = false}) {
    if (index < 0 || index >= _pages.length || index == _pageIndex) return;
    if (_pageController.hasClients) {
      if (immediate) {
        _pageController.jumpToPage(index);
      } else {
        _pageController.animateToPage(
          index,
          duration: AppMotion.base,
          curve: AppMotion.decelerate,
        );
      }
    } else {
      setState(() => _pageIndex = index);
      _scheduleProgressSave();
    }
    if (!_isImmersive.value) _scheduleImmersiveIdle();
  }

  void _turnPage(int direction, {bool immediate = false}) {
    if (_chapterLoading || _selectionActive || _pages.isEmpty) return;
    if (!_desktopLayout) {
      HapticFeedback.selectionClick();
    }
    if (direction > 0) {
      if (_pageIndex < _pages.length - 1) {
        _goToPage(_pageIndex + 1, immediate: immediate);
      } else if (_selected < _chapters.length - 1) {
        _persistProgress();
        _loadChapter(_selected + 1, initialPage: 0);
      }
    } else {
      if (_pageIndex > 0) {
        _goToPage(_pageIndex - 1, immediate: immediate);
      } else if (_selected > 0) {
        _persistProgress();
        _loadChapter(_selected - 1, initialPage: -1);
      }
    }
  }

  void _handleReaderPointerDown(PointerDownEvent event) {
    if (_pointerId != null || event.buttons != kPrimaryButton) return;
    _pointerId = event.pointer;
    _pointerDown = event.localPosition;
    _pointerLast = event.localPosition;
    _pointerStartedWithSelection = _selectionActive;
  }

  void _handleReaderPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerLast = event.localPosition;
  }

  void _handleReaderPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointerId) return;
    final down = _pointerDown;
    final last = _pointerLast ?? event.localPosition;
    _pointerId = null;
    _pointerDown = null;
    _pointerLast = null;
    final startedWithSelection = _pointerStartedWithSelection;
    _pointerStartedWithSelection = false;
    if (_desktopLayout) return;
    if (down == null ||
        startedWithSelection ||
        _chapterLoading ||
        _selectionActive) {
      return;
    }

    // 横向拖动由浮层里的 GestureDetector 驱动，这里只处理点按。
    final delta = last - down;
    if (delta.distance > scaleW(12)) return;
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    if (down.dx < width / 3) {
      _turnPage(-1);
    } else if (down.dx > width * 2 / 3) {
      _turnPage(1);
    } else {
      _setImmersive(!_isImmersive.value);
    }
  }

  void _handleReaderPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) return;
    _pointerId = null;
    _pointerDown = null;
    _pointerLast = null;
    _pointerStartedWithSelection = false;
  }

  void _handleReaderPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_desktopLayout) {
      return;
    }
    if (HardwareKeyboard.instance.isControlPressed) {
      final delta = event.scrollDelta.dy;
      if (delta.abs() < 8) return;
      _setReaderFontSize(_readerFontSize + (delta < 0 ? 1 : -1));
      return;
    }
    if (_selectionActive) return;
    final delta = event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs()
        ? -event.scrollDelta.dx
        : event.scrollDelta.dy;
    // 纵向滚轮交给 SingleChildScrollView 原生处理；横向触控板增量补成连续纵向位移。
    if (event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs() &&
        delta != 0 &&
        _desktopScrollController.hasClients) {
      final position = _desktopScrollController.position;
      _desktopScrollController.jumpTo(
        (position.pixels + delta).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  void _animateDesktopScroll(double target, {Duration? duration}) {
    if (!_desktopScrollController.hasClients) return;
    final position = _desktopScrollController.position;
    _programmaticScroll = true;
    _desktopScrollController
        .animateTo(
          target.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: duration ?? AppMotion.base,
          curve: AppMotion.decelerate,
        )
        .whenComplete(() {
          _programmaticScroll = false;
          _updateDesktopReadingPosition();
        });
  }

  void _turnDesktopPage(int direction) {
    if (!_desktopScrollController.hasClients) return;
    final position = _desktopScrollController.position;
    if (direction > 0 && position.pixels >= position.maxScrollExtent - 1) {
      if (_loadingNextChapter || _nextChapterFailed) return;
      final next = _desktopChapters.where(
        (chapter) => chapter.index > _selected,
      );
      if (next.isNotEmpty) {
        _persistProgress();
        _animateDesktopScroll(_desktopChapterTop(next.first.index));
      } else if (_selected < _chapters.length - 1) {
        _persistProgress();
        _loadChapter(_selected + 1);
      }
      return;
    }
    if (direction < 0 && position.pixels <= position.minScrollExtent + 1) {
      if (_selected == 0) return;
      final previous = _desktopChapters.where(
        (chapter) => chapter.index < _selected,
      );
      if (previous.isNotEmpty) {
        _persistProgress();
        _animateDesktopScroll(_desktopChapterTop(_selected) - 1);
      } else {
        _persistProgress();
        _loadChapter(_selected - 1, pageFraction: 1.0);
      }
      return;
    }
    _animateDesktopScroll(
      position.pixels + direction * position.viewportDimension * 0.88,
    );
  }

  void _scrollDesktopToEdge({required bool end}) {
    if (!_desktopScrollController.hasClients) return;
    _animateDesktopScroll(
      end
          ? _desktopScrollController.position.maxScrollExtent
          : _desktopScrollController.position.minScrollExtent,
      duration: AppMotion.slow,
    );
  }

  KeyEventResult _handleDesktopKeyEvent(KeyEvent event) {
    if (!_desktopLayout) return KeyEventResult.ignored;
    final action = readerKeyboardAction(
      event,
      controlPressed: HardwareKeyboard.instance.isControlPressed,
      shiftPressed: HardwareKeyboard.instance.isShiftPressed,
      selectionActive: _selectionActive,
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
        _showInBookSearch();
        return KeyEventResult.handled;
      case ReaderKeyboardAction.increaseFont:
        _setReaderFontSize(_readerFontSize + 1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.decreaseFont:
        _setReaderFontSize(_readerFontSize - 1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.escape:
        if (_activeSearchIndex >= 0) {
          _clearSearchResults();
        } else if (!_selectionActive) {
          Navigator.of(context).maybePop();
        }
        return KeyEventResult.handled;
      case ReaderKeyboardAction.none:
        return KeyEventResult.ignored;
    }
  }

  void _clearSearchResults() {
    setState(() {
      _activeSearchIndex = -1;
      _searchResults = <Map<String, dynamic>>[];
      _searchQuery = '';
      _searchController.clear();
    });
  }

  void _handlePageDragStart(DragStartDetails details) {
    if (_chapterLoading || _selectionActive || !_pageController.hasClients) {
      _pageDragSuppressed = true;
      return;
    }
    _pageDragSuppressed = false;
    final position = _pageController.position;
    _pageDragStartPixels = position.pixels;
    _pageDragStartPage = _pageIndex;
    _pageDragDelta = 0;
    _immersiveTimer?.cancel();
  }

  void _handlePageDragUpdate(DragUpdateDetails details) {
    if (_pageDragSuppressed || _pageDragStartPixels == null) return;
    _pageDragDelta += details.primaryDelta ?? 0;
    final position = _pageController.position;
    final target = (_pageDragStartPixels! - _pageDragDelta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((position.pixels - target).abs() < 0.5) return;
    position.jumpTo(target);
  }

  void _handlePageDragEnd(DragEndDetails details) {
    _settlePageDrag(details.velocity.pixelsPerSecond.dx);
  }

  void _handlePageDragCancel() {
    _settlePageDrag(0);
  }

  /// 松手后按位移/速度吸附到目标页；在首末页继续外拖则切章。
  void _settlePageDrag(double velocity) {
    final suppressed = _pageDragSuppressed;
    final startPage = _pageDragStartPage;
    final delta = _pageDragDelta;
    _pageDragSuppressed = false;
    _pageDragStartPage = null;
    _pageDragStartPixels = null;
    _pageDragDelta = 0;
    if (suppressed || startPage == null || !_pageController.hasClients) return;

    final position = _pageController.position;
    final viewport = position.viewportDimension;
    if (viewport <= 0) return;
    final boundarySlop = math.max(scaleW(48), viewport * 0.18);
    if (startPage <= 0 &&
        _selected > 0 &&
        (delta > boundarySlop || velocity > 600)) {
      HapticFeedback.selectionClick();
      _loadChapter(_selected - 1, initialPage: -1);
      return;
    }
    if (startPage >= _pages.length - 1 &&
        _selected < _chapters.length - 1 &&
        (delta < -boundarySlop || velocity < -600)) {
      HapticFeedback.selectionClick();
      _loadChapter(_selected + 1, initialPage: 0);
      return;
    }

    final page = position.pixels / viewport;
    var target = page.round();
    if (velocity <= -300) {
      target = page.floor() + 1;
    } else if (velocity >= 300) {
      target = page.ceil() - 1;
    }
    target = target.clamp(0, _pages.length - 1);
    _pageController.animateToPage(
      target,
      duration: Duration(
        milliseconds: (170 + (target - page).abs() * 120).round().clamp(
          170,
          320,
        ),
      ),
      curve: Curves.easeOutCubic,
    );
  }

  void _handleReaderSelectionChanged(
    TextSelection selection,
    SelectionChangedCause? cause,
  ) {
    _handleReaderSelectionActiveChanged(!selection.isCollapsed);
  }

  String _chapterIdAt(int index) {
    if (index < 0 || index >= _chapters.length) return '';
    return (_chapters[index]['id'] ?? '').toString();
  }

  void _showAnnotationPanel() {
    _setImmersive(false);
    showReaderAnnotationPanel(
      context,
      controller: _annotationController,
      chapterTitle: _chapterTitleAt,
      onJump: (annotation) async =>
          _annotationController.requestJump(annotation),
    );
  }

  Future<void> _jumpToAnnotation(NovelAnnotation annotation) async {
    final chapterIndex = annotation.chapterIndex;
    if (chapterIndex < 0 || chapterIndex >= _chapters.length) return;
    _setImmersive(false);
    _annotationController.clearSelection();

    if (_desktopLayout) {
      final loaded = _desktopChapters.where(
        (chapter) => chapter.index == chapterIndex,
      );
      if (loaded.isNotEmpty && !_chapterLoading) {
        final content = loaded.first.content;
        setState(() {
          _selected = chapterIndex;
          _chapterText = content;
          _pendingDesktopFraction = _annotationFraction(annotation, content);
        });
        _scheduleDesktopRestore();
        _scheduleProgressSave();
        return;
      }
      final loadedChapter = await _loadChapter(chapterIndex);
      if (!mounted || !loadedChapter || _selected != chapterIndex) return;
      setState(() {
        _pendingDesktopFraction = _annotationFraction(annotation, _chapterText);
      });
      _scheduleDesktopRestore();
      _scheduleProgressSave();
      return;
    }

    if (!_chapterLoading && _selected == chapterIndex) {
      _restoreMobileAnnotationPosition(annotation);
      _scheduleProgressSave();
      return;
    }
    final loadedChapter = await _loadChapter(chapterIndex);
    if (!mounted || !loadedChapter || _selected != chapterIndex) return;
    final nextSource = _readerMobileSource(_chapterText);
    _pendingPageFraction = _annotationFraction(
      annotation,
      nextSource,
    ).clamp(0.0, 1.0);
    _scheduleProgressSave();
  }

  double _annotationFraction(NovelAnnotation annotation, String content) {
    final source = _desktopLayout
        ? _readerVisibleText(content)
        : _readerMobileSource(content);
    return annotation.start / math.max(1, source.length);
  }

  void _restoreMobileAnnotationPosition(NovelAnnotation annotation) {
    final fraction = _annotationFraction(
      annotation,
      _chapterText,
    ).clamp(0.0, 1.0);
    if (_pages.length <= 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_imageScrollController.hasClients) return;
        final position = _imageScrollController.position;
        _imageScrollController.jumpTo(
          (position.maxScrollExtent * fraction).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      });
      return;
    }
    var target = _pages.length - 1;
    for (var index = 0; index < _pageOffsets.length; index++) {
      if (_pageOffsets[index] <= annotation.start) target = index;
    }
    _goToPage(target, immediate: true);
  }

  Widget _buildAnnotationButton() {
    return Obx(() {
      final count = _annotationController.count;
      return IconButton(
        tooltip: '书签与批注',
        onPressed: _showAnnotationPanel,
        icon: Badge(
          isLabelVisible: count > 0,
          label: Text('$count'),
          child: DrawIcon(StrokeIcons.bookmark),
        ),
      );
    });
  }

  void _handleReaderSelectionActiveChanged(bool active) {
    if (_selectionActive == active) return;
    setState(() => _selectionActive = active);
  }

  void _openCatalog() {
    _setImmersive(false);
    _scaffoldKey.currentState?.openDrawer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selected < 0 || _selected >= _chapterKeys.length) return;
      final targetContext = _chapterKeys[_selected].currentContext;
      if (targetContext == null) return;
      Scrollable.ensureVisible(
        targetContext,
        alignment: 0.5,
        duration: AppMotion.base,
        curve: AppMotion.decelerate,
      );
    });
  }

  void _showBookInfoDialog() {
    final vm = Get.find<NovelLibraryViewModel>();
    showDialog<void>(
      context: context,
      builder: (ctx) =>
          LibraryBookInfoDialog(metadata: widget.metadata, viewModel: vm),
    );
  }

  /// 书中搜索：在本书全部章节里找关键词，点结果直接跳到那一章。
  ///
  /// 节点侧 `search_in_novel` 早就实现了，缺的一直是这个入口。
  void _showInBookSearch() {
    _setImmersive(false);
    _searchController.text = _searchQuery;
    var searching = false;
    String? err;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            Future<void> runSearch() async {
              final kw = _searchController.text.trim();
              if (kw.isEmpty) return;
              final requestId = ++_searchRequestId;
              setModal(() {
                searching = true;
                err = null;
              });
              try {
                final found = await _service.searchInNodeNovel(
                  nodeId: widget.nodeId,
                  filePath: widget.metadata.filePath,
                  keyword: kw,
                );
                if (!ctx.mounted || requestId != _searchRequestId) return;
                _searchResults = found;
                _searchQuery = kw;
                _activeSearchIndex = -1;
                searching = false;
                await _saveSearchHistory(kw);
                if (!ctx.mounted || requestId != _searchRequestId) return;
                setModal(() {});
              } catch (e) {
                if (!ctx.mounted || requestId != _searchRequestId) return;
                setModal(() {
                  err = e.toString();
                  searching = false;
                });
              }
            }

            return Padding(
              // 键盘弹起时把内容顶上去，否则输入框被遮住
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(ctx).height * 0.72,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          AppTheme.metrics.kSpace16,
                          0,
                          AppTheme.metrics.kSpace16,
                          AppTheme.metrics.kSpace8,
                        ),
                        child: Text(
                          '在本书中搜索',
                          style: AppTextStyles.sectionTitle(ctx),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppTheme.metrics.kSpace16,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                autofocus: true,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => runSearch(),
                                decoration: const InputDecoration(
                                  hintText: '输入关键词',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                            SizedBox(width: AppTheme.metrics.kSpace8),
                            FilledButton(
                              onPressed: searching ? null : runSearch,
                              child: searching
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('搜索'),
                            ),
                          ],
                        ),
                      ),
                      if (_searchHistory.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: AppTheme.metrics.kSpace16,
                          ),
                          child: Wrap(
                            spacing: AppTheme.metrics.kSpace8,
                            runSpacing: AppTheme.metrics.kSpace4,
                            children: [
                              for (final keyword in _searchHistory)
                                ActionChip(
                                  label: Text(keyword),
                                  onPressed: searching
                                      ? null
                                      : () {
                                          _searchController.text = keyword;
                                          runSearch();
                                        },
                                ),
                            ],
                          ),
                        ),
                      SizedBox(height: AppTheme.metrics.kSpace12),
                      Expanded(
                        child: err != null
                            ? Center(child: Text('搜索失败: $err'))
                            : _searchResults.isEmpty
                            ? Center(
                                child: Text(
                                  _searchQuery.isEmpty
                                      ? '输入关键词后点搜索'
                                      : '没有找到匹配内容',
                                ),
                              )
                            : ListView.separated(
                                itemCount: _searchResults.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final r = _searchResults[i];
                                  final idx =
                                      int.tryParse(
                                        '${r['chapter_index'] ?? 0}',
                                      ) ??
                                      0;
                                  return ListTile(
                                    title: Text(
                                      '${r['chapter_title'] ?? '第 ${idx + 1} 章'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${r['snippet'] ?? ''}'.trim(),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: i == _activeSearchIndex
                                        ? DrawIcon(
                                            StrokeIcons.chevronRight,
                                            color: AppSemantic.of(
                                              context,
                                            ).accent,
                                          )
                                        : null,
                                    onTap: () {
                                      Navigator.of(ctx).pop();
                                      _jumpToSearchResult(i);
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      if (mounted && _desktopLayout) {
        _desktopReaderFocus.requestFocus();
      }
    });
  }

  void _showReaderSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppTheme.metrics.kSpace16,
                  AppTheme.metrics.kSpace16,
                  AppTheme.metrics.kSpace16,
                  AppTheme.metrics.kSpace24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('阅读设置', style: AppTextStyles.sectionTitle(context)),
                    SizedBox(height: AppTheme.metrics.kSpace12),
                    Row(
                      children: [
                        const Text('字体大小'),
                        const Spacer(),
                        Text(_readerFontSize.toStringAsFixed(0)),
                      ],
                    ),
                    Slider(
                      value: _readerFontSize,
                      min: 12,
                      max: 32,
                      divisions: 10,
                      label: _readerFontSize.toStringAsFixed(0),
                      onChanged: (value) {
                        _setReaderFontSize(value);
                        setModalState(() {});
                      },
                    ),
                    Row(
                      children: [
                        const Text('行间距'),
                        const Spacer(),
                        Text(_readerLineHeight.toStringAsFixed(1)),
                      ],
                    ),
                    Slider(
                      value: _readerLineHeight,
                      min: 1.2,
                      max: 2.6,
                      divisions: 7,
                      label: _readerLineHeight.toStringAsFixed(1),
                      onChanged: (value) {
                        _setReaderLineHeight(value);
                        setModalState(() {});
                      },
                    ),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    const Text('背景色'),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    Wrap(
                      spacing: AppTheme.metrics.kSpace10,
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
                                    // 未选中的纸色样品只靠描边分层，选中才升到强调底
                                    color: _readerBgColor == color
                                        ? AppSemantic.of(context).accent
                                        : AppSemantic.of(context).borderStrong,
                                    width: _readerBgColor == color ? 2 : 1,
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

  @override
  void initState() {
    super.initState();
    _annotationController = NovelAnnotationController(
      repository: RemoteNovelAnnotationRepository(
        service: _service,
        nodeId: widget.nodeId,
      ),
      novelId: _rawNovelIdFor(widget.metadata.id),
    );
    _annotationWorker = ever(_annotationController.annotations, (_) {
      if (mounted) setState(() {});
    });
    _annotationJumpWorker = ever(_annotationController.jumpTarget, (target) {
      if (mounted && target != null) {
        _annotationController.jumpTarget.value = null;
        unawaited(_jumpToAnnotation(target));
      }
    });
    unawaited(_annotationController.load().catchError((Object _) {}));
    _desktopScrollController.addListener(_updateDesktopReadingPosition);
    _loadSearchHistory();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_desktopLayout) {
        _scheduleImmersiveIdle();
      }
    });
  }

  String get _searchHistoryKey =>
      'novel_search_history:${widget.nodeId}:${widget.metadata.filePath}';

  Future<void> _loadSearchHistory() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final saved = jsonDecode(prefs.getString(_searchHistoryKey) ?? '[]');
    if (saved is! List) return;
    setState(() {
      _searchHistory
        ..clear()
        ..addAll(saved.whereType<String>().take(20));
    });
  }

  Future<void> _saveSearchHistory(String keyword) async {
    _searchHistory
      ..remove(keyword)
      ..insert(0, keyword);
    if (_searchHistory.length > 20) {
      _searchHistory.removeRange(20, _searchHistory.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_searchHistoryKey, jsonEncode(_searchHistory));
  }

  Future<void> _jumpToSearchResult(int index) async {
    final result = _searchResults[index];
    final chapter = int.tryParse('${result['chapter_index'] ?? 0}') ?? 0;
    final position = int.tryParse('${result['position'] ?? 0}') ?? 0;
    setState(() => _activeSearchIndex = index);
    _setImmersive(false);
    if (_desktopLayout) {
      await _loadChapter(chapter);
      if (!mounted || _selected != chapter) return;
      final searchText = _readerSearchText(_chapterText);
      final fraction = searchText.isEmpty || position <= 0
          ? 0.0
          : position / searchText.runes.length;
      _pendingDesktopFraction = fraction.clamp(0.0, 1.0);
      _scheduleDesktopRestore();
      _scheduleProgressSave();
      return;
    }
    final loaded = await _loadChapter(chapter);
    if (!mounted || !loaded || _selected != chapter) return;
    final searchText = _readerSearchText(_chapterText);
    final fraction = searchText.isEmpty || position <= 0
        ? 0.0
        : position / searchText.runes.length;
    // 新正文尚未完成分页，必须等排版回调换算真实页码，不能沿用上一章页数。
    _pendingPageFraction = fraction.clamp(0.0, 1.0);
    _scheduleProgressSave();
  }

  /// 把 0~1 的进度换算成章节下标（夹在合法范围内）。
  int _chapterIndexForProgress(int count, double progress) {
    if (count <= 0) return 0;
    final raw = (progress.clamp(0.0, 1.0) * count).floor();
    return raw.clamp(0, count - 1);
  }

  /// 合成 id → 节点侧原始 id（`remote:<node>:<raw>` → `<raw>`）。
  String _rawNovelIdFor(String id) {
    const prefix = 'remote:';
    if (!id.startsWith(prefix)) return id;
    final rest = id.substring(prefix.length);
    final sep = rest.indexOf(':');
    return sep < 0 ? rest : rest.substring(sep + 1);
  }

  /// 切换收藏：先本地乐观更新（按钮立刻响应），再落节点。
  /// 失败则回滚并提示，避免"看起来收藏了其实没存"。
  Future<void> _toggleFavorite() async {
    final next = !_isFavorite;
    setState(() => _isFavorite = next);
    try {
      final raw = _rawNovelIdFor(widget.metadata.id);
      await _service.setNodeNovelFavorite(
        nodeId: widget.nodeId,
        novelId: raw,
        isFavorite: next,
      );
      await widget.onFavoriteChanged?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isFavorite = !next);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('收藏操作失败: $e')));
    }
  }

  /// 把当前章节位置写回节点（下次打开能续读）。
  Future<void> _persistProgress() {
    _progressSaveTimer?.cancel();
    if (_chapters.isEmpty || _chapterLoading) return Future<void>.value();
    final pageFraction = _desktopLayout
        ? _desktopChapterFraction
        : _pages.length <= 1
        ? 0.0
        : _pageIndex / (_pages.length - 1);
    final progress = ((_selected + pageFraction) / _chapters.length).clamp(
      0.0,
      1.0,
    );
    _progressWrites = _progressWrites.then((_) async {
      try {
        await _service.updateNodeNovelProgress(
          nodeId: widget.nodeId,
          novelId: _rawNovelIdFor(widget.metadata.id),
          progress: progress,
        );
      } catch (e) {
        debugPrint('保存远程阅读进度失败: $e');
      }
    });
    return _progressWrites;
  }

  @override
  void dispose() {
    // 关页补存一次：用户往往读完直接退
    _persistProgress();
    _progressSaveTimer?.cancel();
    _immersiveTimer?.cancel();
    _annotationWorker?.dispose();
    _annotationJumpWorker?.dispose();
    for (final notifier in _desktopSelectionNotifiers.values) {
      notifier.dispose();
    }
    for (final notifier in _mobileSelectionNotifiers.values) {
      notifier.dispose();
    }
    _annotationController.onClose();
    _desktopReaderFocus.dispose();
    _desktopScrollController
      ..removeListener(_updateDesktopReadingPosition)
      ..dispose();
    _imageScrollController.dispose();
    _pageController.dispose();
    _searchController.dispose();
    _isImmersive.close();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final chapters = await _service.fetchNodeNovelContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
      );
      if (!mounted) return;
      // 恢复到上次读到的章节。此前这里硬编码 _selected = 0，
      // 于是每次打开都从头开始（用户报的「没有阅读历史」）。
      final resume = _chapterIndexForProgress(
        chapters.length,
        widget.metadata.progress,
      );
      setState(() {
        _chapters = chapters;
        _chapterKeys
          ..clear()
          ..addAll(
            List<GlobalKey>.generate(chapters.length, (_) => GlobalKey()),
          );
        _loading = false;
        _selected = resume;
        _furthestChapterReached = resume;
      });
      if (chapters.isNotEmpty) {
        final rawPosition =
            widget.metadata.progress.clamp(0.0, 1.0) * chapters.length;
        final pageFraction =
            resume == chapters.length - 1 && rawPosition >= chapters.length
            ? 1.0
            : rawPosition - resume;
        await _loadChapter(resume, pageFraction: pageFraction.clamp(0.0, 1.0));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<bool> _loadChapter(
    int index, {
    int? initialPage,
    double? pageFraction,
  }) async {
    if (index < 0 || index >= _chapters.length) {
      return false;
    }

    final requestId = ++_chapterRequestId;
    ++_nextChapterRequestId;
    final desktop = _desktopLayout;
    _annotationController.clearSelection();
    setState(() {
      _selected = index;
      _furthestChapterReached = index > _furthestChapterReached
          ? index
          : _furthestChapterReached;
      _chapterLoading = true;
      _chapterError = null;
      _paginationKey = null;
      _pageIndex = 0;
      _selectionActive = false;
      _loadingNextChapter = false;
      _nextChapterFailed = false;
      _nextChapterError = null;
      _pendingPageTarget = initialPage;
      _pendingPageFraction = pageFraction;
      if (desktop) {
        _desktopChapters.clear();
        _desktopChapterKeys.clear();
        _desktopChapterFraction = 0;
        _pendingDesktopFraction = pageFraction;
      }
    });

    try {
      final content = await _service.fetchNodeChapterContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
        chapterIndex: index,
      );
      if (!mounted || requestId != _chapterRequestId) return false;
      setState(() {
        _chapterText = content;
        if (desktop) {
          _desktopChapters.add(
            _RemoteReaderChapter(index: index, content: content),
          );
          _desktopChapterKeys[index] = GlobalKey();
        }
        _chapterLoading = false;
      });
      if (desktop) _scheduleDesktopRestore();
      return true;
    } catch (e) {
      if (!mounted || requestId != _chapterRequestId) return false;
      setState(() {
        _chapterText = '';
        if (desktop) {
          _desktopChapters.clear();
          _desktopChapterKeys.clear();
          _pendingDesktopFraction = null;
        }
        _chapterError = e.toString();
        _chapterLoading = false;
      });
      return false;
    }
  }

  Widget _buildDesktopContinuousReader(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final contentPadding = _readerContentPadding(context, constraints);
    final textColor = AppReaderPaper.foregroundFor(_readerBgColor);
    return Listener(
      key: const ValueKey<String>('remote-reader-gestures'),
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleReaderPointerDown,
      onPointerMove: _handleReaderPointerMove,
      onPointerUp: _handleReaderPointerUp,
      onPointerCancel: _handleReaderPointerCancel,
      onPointerSignal: _handleReaderPointerSignal,
      child: Scrollbar(
        controller: _desktopScrollController,
        thumbVisibility: true,
        child: SingleChildScrollView(
          key: _desktopScrollKey,
          controller: _desktopScrollController,
          padding: contentPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final chapter in _desktopChapters) ...[
                Container(
                  key: _desktopChapterKeys[chapter.index],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          _chapterTitleAt(chapter.index),
                          style: AppTextStyles.sectionTitle(
                            context,
                          ).copyWith(color: textColor),
                        ),
                      ),
                      SizedBox(height: AppTheme.metrics.kSpace16),
                      _buildChapterBody(
                        context,
                        chapter.content,
                        fontSize: _readerFontSize,
                        lineHeight: _readerLineHeight,
                        textColor: textColor,
                        annotations: _annotationController.forChapter(
                          chapter.index,
                        ),
                        annotationController: _annotationController,
                        chapterIndex: chapter.index,
                        chapterId: _chapterIdAt(chapter.index),
                        selectionNotifier: _desktopSelectionNotifiers
                            .putIfAbsent(
                              chapter.index,
                              SelectionListenerNotifier.new,
                            ),
                        onSelectionChanged: _handleReaderSelectionChanged,
                        onSelectionActiveChanged:
                            _handleReaderSelectionActiveChanged,
                      ),
                    ],
                  ),
                ),
                if (chapter.index != _desktopChapters.last.index)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: AppTheme.metrics.kSpace32,
                    ),
                    child: Divider(color: textColor.withAlpha(40)),
                  ),
              ],
              if (_loadingNextChapter)
                Padding(
                  padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
                  child: Center(
                    child: SizedBox(
                      width: AppTheme.metrics.iconSize20,
                      height: AppTheme.metrics.iconSize20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
              if (_nextChapterFailed)
                Padding(
                  padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
                  child: Column(
                    children: [
                      Text(
                        '加载下一章失败: $_nextChapterError',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.role(
                          context,
                          fontSize: appMetrics.fontSize12,
                          color: AppSemantic.of(context).danger.color,
                        ),
                      ),
                      TextButton(
                        onPressed: _retryNextChapter,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              if (!_loadingNextChapter &&
                  !_nextChapterFailed &&
                  _desktopChapters.isNotEmpty &&
                  _desktopChapters.last.index == _chapters.length - 1)
                Padding(
                  padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
                  child: Text(
                    '已读完',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize12,
                      color: textColor.withAlpha(120),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPagedReader(BuildContext context, BoxConstraints constraints) {
    if (_desktopLayout) {
      return _buildDesktopContinuousReader(context, constraints);
    }
    final contentPadding = _readerContentPadding(context, constraints);
    final width = constraints.maxWidth - contentPadding.horizontal;
    final height = constraints.maxHeight - contentPadding.vertical;
    final viewport = Size(width > 0 ? width : 0, height > 0 ? height : 0);
    final textScaler = MediaQuery.textScalerOf(context);
    final textStyle = AppTextStyles.body(context).copyWith(
      fontSize: _readerFontSize,
      height: _readerLineHeight,
      color: AppReaderPaper.foregroundFor(_readerBgColor),
    );
    final trimmed = _chapterText.trim();
    final looksLikeHtml = _looksLikeReaderHtml(trimmed);
    final hasImages =
        looksLikeHtml &&
        RegExp(r'<img\b', caseSensitive: false).hasMatch(trimmed);
    final source = hasImages
        ? trimmed
        : looksLikeHtml
        ? _readerHtmlToPlainText(trimmed)
        : trimmed;
    final pages = hasImages
        ? <({String text, int startOffset})>[(text: trimmed, startOffset: 0)]
        : ReaderPaginator.paginateWithOffsets(
            text: source,
            size: viewport,
            style: textStyle,
            scaler: textScaler,
          );
    final paginationKey = (
      chapter: _selected,
      text: _chapterText,
      width: viewport.width,
      height: viewport.height,
      fontSize: _readerFontSize,
      lineHeight: _readerLineHeight,
      textScale: textScaler.scale(_readerFontSize),
      hasImages: hasImages,
    );
    _syncPagination(paginationKey, pages);

    return Listener(
      key: const ValueKey<String>('remote-reader-gestures'),
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleReaderPointerDown,
      onPointerMove: _handleReaderPointerMove,
      onPointerUp: _handleReaderPointerUp,
      onPointerCancel: _handleReaderPointerCancel,
      onPointerSignal: _handleReaderPointerSignal,
      child: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              key: const ValueKey<String>('remote-reader-pages'),
              controller: _pageController,
              // 翻页手势由上方浮层接管，避免 SelectableText 抢先吃掉横向拖动。
              physics: const NeverScrollableScrollPhysics(),
              allowImplicitScrolling: false,
              itemCount: _pages.length,
              onPageChanged: _onPageChanged,
              itemBuilder: (context, index) {
                final page = _pages[index];
                final baseOffset = _pageOffsets[index];
                if (hasImages) {
                  return _buildChapterContent(
                    context,
                    page,
                    contentPadding: contentPadding,
                    fontSize: _readerFontSize,
                    lineHeight: _readerLineHeight,
                    textColor: AppReaderPaper.foregroundFor(_readerBgColor),
                    scrollController: _imageScrollController,
                    annotations: _annotationController.forChapter(_selected),
                    annotationController: _annotationController,
                    chapterIndex: _selected,
                    chapterId: _chapterIdAt(_selected),
                    baseOffset: baseOffset,
                    selectionNotifier: _mobileSelectionNotifiers.putIfAbsent(
                      index,
                      SelectionListenerNotifier.new,
                    ),
                    onSelectionChanged: _handleReaderSelectionChanged,
                    onSelectionActiveChanged:
                        _handleReaderSelectionActiveChanged,
                  );
                }
                if (page.trim().isEmpty) {
                  return const Center(child: Text('正文为空'));
                }
                return _buildChapterBody(
                  context,
                  page,
                  fontSize: _readerFontSize,
                  lineHeight: _readerLineHeight,
                  textColor: AppReaderPaper.foregroundFor(_readerBgColor),
                  textScaler: textScaler,
                  contentPadding: contentPadding,
                  alignTopLeft: true,
                  preserveWhitespace: true,
                  annotations: _annotationController.forChapter(_selected),
                  annotationController: _annotationController,
                  chapterIndex: _selected,
                  chapterId: _chapterIdAt(_selected),
                  baseOffset: baseOffset,
                  onSelectionChanged: _handleReaderSelectionChanged,
                  onSelectionActiveChanged: _handleReaderSelectionActiveChanged,
                );
              },
            ),
          ),
          // 移动端翻页手势由透明浮层接管，避免 SelectableText 抢先吃掉横向拖动。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: _handlePageDragStart,
              onHorizontalDragUpdate: _handlePageDragUpdate,
              onHorizontalDragEnd: _handlePageDragEnd,
              onHorizontalDragCancel: _handlePageDragCancel,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchNavigator(AppSemantic s) {
    return Material(
      key: const ValueKey<String>('reader-search-navigator'),
      color: s.surface,
      elevation: 4,
      shadowColor: s.shadowKey,
      borderRadius: appMetrics.radius12,
      child: Column(
        children: [
          IconButton(
            tooltip: '上一个搜索结果',
            onPressed: _activeSearchIndex > 0
                ? () => _jumpToSearchResult(_activeSearchIndex - 1)
                : null,
            icon: DrawIcon(StrokeIcons.expandLess),
          ),
          Text(
            '${_activeSearchIndex + 1}/${_searchResults.length}',
            key: const ValueKey<String>('reader-search-position'),
            style: AppTextStyles.role(
              context,
              fontSize: appMetrics.fontSize11,
              color: s.textSecondary,
            ),
          ),
          IconButton(
            tooltip: '下一个搜索结果',
            onPressed: _activeSearchIndex < _searchResults.length - 1
                ? () => _jumpToSearchResult(_activeSearchIndex + 1)
                : null,
            icon: DrawIcon(StrokeIcons.expandMore),
          ),
          IconButton(
            tooltip: '关闭搜索结果',
            onPressed: _clearSearchResults,
            icon: DrawIcon(StrokeIcons.close),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopReader(BuildContext context, AppSemantic s) {
    return Focus(
      focusNode: _desktopReaderFocus,
      autofocus: true,
      onKeyEvent: (node, event) => _handleDesktopKeyEvent(event),
      child: Column(
        children: [
          Material(
            color: s.surface,
            child: Container(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: s.hairline)),
              ),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: AppTheme.metrics.kSpace48,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回',
                        icon: DrawIcon(StrokeIcons.arrowBack),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.metadata.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.role(
                                context,
                                fontSize: appMetrics.fontSize14,
                                weight: FontWeight.w600,
                                color: s.textPrimary,
                              ),
                            ),
                            Text(
                              _chapterTitleAt(_selected),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption(
                                context,
                              ).copyWith(color: s.textTertiary),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '章节列表',
                        icon: DrawIcon(StrokeIcons.list),
                        onPressed: _openCatalog,
                      ),
                      IconButton(
                        tooltip: '搜索',
                        icon: DrawIcon(StrokeIcons.search),
                        onPressed: _showInBookSearch,
                      ),
                      _buildAnnotationButton(),
                      IconButton(
                        tooltip: '设置',
                        icon: DrawIcon(StrokeIcons.settings),
                        onPressed: _showReaderSettingsSheet,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    color: _readerBgColor,
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(child: Text('加载失败: $_error'))
                        : _chapterLoading
                        ? const Center(child: CircularProgressIndicator())
                        : _chapterError != null
                        ? Center(child: Text('加载章节失败: $_chapterError'))
                        : LayoutBuilder(
                            builder: (context, constraints) =>
                                _buildPagedReader(context, constraints),
                          ),
                  ),
                ),
                if (_activeSearchIndex >= 0 && _searchResults.isNotEmpty)
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
                        child: _buildSearchNavigator(s),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: scaleW(64),
            child: _RemoteReaderBottomBar(
              canGoPrevious: _desktopScrollController.hasClients
                  ? _desktopScrollController.position.pixels >
                            _desktopScrollController.position.minScrollExtent +
                                1 ||
                        _selected > 0
                  : _selected > 0,
              canGoNext: _desktopScrollController.hasClients
                  ? _desktopScrollController.position.extentAfter > 1 ||
                        _selected < _chapters.length - 1
                  : _selected < _chapters.length - 1,
              onPrevious: () => _turnDesktopPage(-1),
              onNext: () => _turnDesktopPage(1),
              onOpenCatalog: _openCatalog,
              onShowBookInfo: _showBookInfoDialog,
              onShowReaderSettings: _showReaderSettingsSheet,
              currentIndex: _selected,
              totalChapters: _chapters.length,
              currentPage: 0,
              totalPages: 1,
              chapterFraction: _desktopChapterFraction,
              continuousScroll: true,
              isFavorite: _isFavorite,
              onToggleFavorite: _toggleFavorite,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ★ 本页自己画顶栏/底栏覆盖层，不走 ScreenChrome 的 appBar/bottomNavigationBar：
    // 沉浸模式需要"滑动隐藏 + 动画"，而 Scaffold 的 appBar/bottomNav 一旦换 widget
    // 高度就会跳变，做不出平滑滑动。本地阅读器 nl_reader_page 也是这么做的，
    // 两边观感才能一致。
    return ScreenChrome(
      data: ScreenChromeData.empty,
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: _readerBgColor,
        drawer: Drawer(
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    appMetrics.kSpace12,
                    appMetrics.kSpace12,
                    appMetrics.kSpace12,
                    appMetrics.kSpace8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.metadata.title,
                        style: AppTextStyles.role(
                          context,
                          fontSize: appMetrics.fontSize14,
                          weight: FontWeight.w500,
                          color: AppSemantic.of(context).textPrimary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: appMetrics.kSpace4),
                      Text(
                        widget.nodeName,
                        style: AppTextStyles.role(
                          context,
                          fontSize: appMetrics.fontSize12,
                          color: AppSemantic.of(context).textTertiary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: appMetrics.kSpace8),
                      Text(
                        _chapters.isEmpty
                            ? '暂无阅读进度'
                            : _desktopLayout
                            ? '正在阅读 · 第 ${_selected + 1}/${_chapters.length} 章 · '
                                  '连续阅读 ${(_desktopChapterFraction * 100).round()}%'
                            : '正在阅读 · 第 ${_selected + 1}/${_chapters.length} 章 · '
                                  '${_pageIndex + 1}/${_pages.length} 页',
                        key: const ValueKey<String>('reader-catalog-position'),
                        style: AppTextStyles.role(
                          context,
                          fontSize: appMetrics.fontSize12,
                          color: AppSemantic.of(context).accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.separated(
                          itemCount: _chapters.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final title = _chapterTitleAt(index);
                            final isCurrent = index == _selected;
                            final desktop = _desktopLayout;
                            final isRead =
                                index < _furthestChapterReached ||
                                (index == _furthestChapterReached &&
                                    (desktop
                                        ? _desktopChapterFraction >= 0.999
                                        : _pageIndex >= _pages.length - 1));
                            return ListTile(
                              key: _chapterKeys[index],
                              selected: isCurrent,
                              title: Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: isCurrent
                                  ? Text(
                                      desktop
                                          ? '正在阅读 · 连续阅读 ${(_desktopChapterFraction * 100).round()}%'
                                          : '正在阅读 · ${_pageIndex + 1}/${_pages.length} 页',
                                    )
                                  : isRead
                                  ? const Text('已读')
                                  : null,
                              trailing: isCurrent
                                  ? SizedBox(
                                      width: scaleW(52),
                                      child: Text(
                                        desktop
                                            ? '${(_desktopChapterFraction * 100).round()}%'
                                            : '${_pageIndex + 1}/${_pages.length}',
                                        textAlign: TextAlign.end,
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: appMetrics.fontSize12,
                                          color: AppSemantic.of(context).accent,
                                        ),
                                      ),
                                    )
                                  : isRead
                                  ? Icon(
                                      Icons.check,
                                      key: ValueKey<String>(
                                        'reader-catalog-read-$index',
                                      ),
                                      size: appMetrics.iconSize18,
                                      color: AppSemantic.of(
                                        context,
                                      ).textTertiary,
                                    )
                                  : null,
                              onTap: () {
                                if (!isCurrent) {
                                  _persistProgress();
                                  _loadChapter(index);
                                }
                                Navigator.of(context).maybePop();
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
        body: Obx(() {
          final isImmersive = _isImmersive.value;
          final s2 = AppSemantic.of(context);
          if (_desktopLayout) {
            return _buildDesktopReader(context, s2);
          }
          return LayoutBuilder(
            builder: (context, constraints) {
              return Stack(
                // ★ 必须 expand：Stack 默认 loose，会用「非 Positioned 子元素」定尺寸；
                // 一旦没有这样的子元素（本页全 Positioned），就会塌成 0 尺寸，
                // 表现为「文字在 widget 树里、但屏幕上一片空白」（实测正文宽度算成 0）。
                fit: StackFit.expand,
                children: [
                  // ── 正文（最底层）───────────────────────────────────────
                  Positioned.fill(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                        ? Center(child: Text('加载失败: $_error'))
                        : _chapterLoading
                        ? const Center(child: CircularProgressIndicator())
                        : _chapterError != null
                        ? Center(child: Text('加载章节失败: $_chapterError'))
                        : Container(
                            color: _readerBgColor,
                            child: _buildPagedReader(context, constraints),
                          ),
                  ),

                  // ── 顶部 AppBar 覆盖层（沉浸时上滑隐藏）─────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      ignoring: isImmersive,
                      child: AnimatedSlide(
                        duration: _kOverlayAnim,
                        curve: _kOverlayCurve,
                        offset: isImmersive ? const Offset(0, -1) : Offset.zero,
                        child: AnimatedOpacity(
                          opacity: isImmersive ? 0 : 1,
                          duration: _kOverlayAnim,
                          curve: _kOverlayCurve,
                          child: Material(
                            color: s2.surface,
                            elevation: 4,
                            child: SafeArea(
                              bottom: false,
                              child: SizedBox(
                                height: AppTheme.metrics.kSpace48,
                                child: Row(
                                  children: [
                                    IconButton(
                                      tooltip: '返回',
                                      icon: DrawIcon(StrokeIcons.arrowBack),
                                      onPressed: () =>
                                          Navigator.of(context).maybePop(),
                                    ),
                                    Expanded(
                                      child: Text(
                                        _chapterTitleAt(_selected),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: appMetrics.fontSize14,
                                          color: s2.textPrimary,
                                          weight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    // 与本地阅读器对齐：章节列表 / 书中搜索 / 设置
                                    IconButton(
                                      tooltip: '章节列表',
                                      icon: DrawIcon(StrokeIcons.list),
                                      onPressed: _openCatalog,
                                    ),
                                    IconButton(
                                      tooltip: '搜索',
                                      icon: DrawIcon(StrokeIcons.search),
                                      onPressed: _showInBookSearch,
                                    ),
                                    _buildAnnotationButton(),
                                    IconButton(
                                      tooltip: '设置',
                                      icon: DrawIcon(StrokeIcons.settings),
                                      onPressed: _showReaderSettingsSheet,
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

                  if (_activeSearchIndex >= 0 && _searchResults.isNotEmpty)
                    Positioned(
                      right: AppTheme.metrics.kSpace12,
                      top: MediaQuery.sizeOf(context).height * 0.42,
                      child: _buildSearchNavigator(s2),
                    ),

                  // ── 底部 BottomBar 覆盖层（沉浸时下滑隐藏）──────────────
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      ignoring: isImmersive,
                      child: AnimatedSlide(
                        duration: _kOverlayAnim,
                        curve: _kOverlayCurve,
                        offset: isImmersive ? const Offset(0, 1) : Offset.zero,
                        child: AnimatedOpacity(
                          opacity: isImmersive ? 0 : 1,
                          duration: _kOverlayAnim,
                          curve: _kOverlayCurve,
                          child: Material(
                            color: s2.surface.withAlpha(245),
                            elevation: 8,
                            child: SafeArea(
                              top: false,
                              child: SizedBox(
                                height: _mobileReaderBottomBarHeight(),
                                child: _RemoteReaderBottomBar(
                                  canGoPrevious:
                                      _pageIndex > 0 || _selected > 0,
                                  canGoNext:
                                      _pageIndex < _pages.length - 1 ||
                                      _selected < _chapters.length - 1,
                                  onPrevious: () => _turnPage(-1),
                                  onNext: () => _turnPage(1),
                                  onOpenCatalog: _openCatalog,
                                  onShowBookInfo: _showBookInfoDialog,
                                  onShowReaderSettings:
                                      _showReaderSettingsSheet,
                                  currentIndex: _selected,
                                  totalChapters: _chapters.length,
                                  currentPage: _pageIndex,
                                  totalPages: _pages.length,
                                  isFavorite: _isFavorite,
                                  onToggleFavorite: _toggleFavorite,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        }),
      ),
    );
  }
}

bool _looksLikeReaderHtml(String value) {
  return RegExp(
    r'<\s*(?:p|div|span|img|br)\b|</',
    caseSensitive: false,
  ).hasMatch(value);
}

String _readerHtmlToPlainText(String html) {
  var text = html.replaceAll(
    RegExp(
      r'<(script|style)\b[^>]*>.*?</\1>',
      caseSensitive: false,
      dotAll: true,
    ),
    '',
  );
  text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(
    RegExp(r'</(p|div|h[1-6]|li|blockquote)>', caseSensitive: false),
    '\n\n',
  );
  text = text.replaceAll(
    RegExp(r'<(p|div|h[1-6]|li|blockquote)\b[^>]*>', caseSensitive: false),
    '\n\n',
  );
  text = text.replaceAll(RegExp(r'<[^>]+>', dotAll: true), '');
  text = _readerDecodeEntities(text);
  text = text
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return text.trim();
}

String _readerSearchText(String html) {
  return _readerDecodeEntities(
    html.replaceAll(RegExp(r'<[^>]+>', dotAll: true), ''),
  );
}

String _readerVisibleText(String content) {
  final trimmed = content.trim();
  return _looksLikeReaderHtml(trimmed)
      ? readerHtmlVisibleText(trimmed)
      : trimmed;
}

String _readerMobileSource(String content) {
  final trimmed = content.trim();
  if (!_looksLikeReaderHtml(trimmed)) return trimmed;
  final hasImages = RegExp(r'<img\b', caseSensitive: false).hasMatch(trimmed);
  return hasImages ? trimmed : readerHtmlVisibleText(trimmed);
}

String _readerDecodeEntities(String text) {
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
    return _readerDecodeCodePoint(int.tryParse(match.group(1)!));
  });
  return text.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
    return _readerDecodeCodePoint(int.tryParse(match.group(1)!, radix: 16));
  });
}

String _readerDecodeCodePoint(int? code) {
  if (code == null ||
      code < 0 ||
      code > 0x10ffff ||
      (code >= 0xd800 && code <= 0xdfff)) {
    return '\ufffd';
  }
  return String.fromCharCodes(<int>[code]);
}

List<ContextMenuButtonItem> _readerMenuItems(
  List<ContextMenuButtonItem> items,
) {
  return items
      .where(
        (item) =>
            item.type == ContextMenuButtonType.copy ||
            item.type == ContextMenuButtonType.selectAll,
      )
      .toList(growable: false);
}

Widget _readerTextContextMenu(BuildContext context, EditableTextState state) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _readerMenuItems(state.contextMenuButtonItems),
    anchors: state.contextMenuAnchors,
  );
}

Widget _readerRegionContextMenu(
  BuildContext context,
  SelectableRegionState state,
) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _readerMenuItems(state.contextMenuButtonItems),
    anchors: state.contextMenuAnchors,
  );
}

void _updateReaderTextSelection(
  NovelAnnotationController controller,
  TextSelection selection, {
  required String source,
  required int chapterIndex,
  required String chapterId,
  required int baseOffset,
}) {
  if (!selection.isValid || selection.isCollapsed || chapterIndex < 0) {
    controller.clearSelection();
    return;
  }
  final start = selection.start.clamp(0, source.length);
  final end = selection.end.clamp(0, source.length);
  if (end <= start) {
    controller.clearSelection();
    return;
  }
  final selected = source.substring(start, end);
  final quote = selected.trim();
  if (quote.isEmpty) {
    controller.clearSelection();
    return;
  }
  final leading = selected.length - selected.trimLeft().length;
  final trailing = selected.length - selected.trimRight().length;
  controller.setSelection(
    ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: baseOffset + start + leading,
      end: baseOffset + end - trailing,
      quote: quote,
    ),
  );
}

void _updateReaderRegionSelection(
  NovelAnnotationController controller,
  SelectedContentRange? range, {
  required String quote,
  required String source,
  required int chapterIndex,
  required String chapterId,
  required int baseOffset,
}) {
  if (range == null ||
      range.endOffset <= range.startOffset ||
      chapterIndex < 0) {
    controller.clearSelection();
    return;
  }
  final start = range.startOffset.clamp(0, source.length);
  final end = range.endOffset.clamp(0, source.length);
  final selected = quote.trim();
  if (end <= start ||
      selected.isEmpty ||
      (range.startOffset >= 0 &&
          range.endOffset <= source.length &&
          source.substring(start, end).trim() != selected)) {
    controller.clearSelection();
    return;
  }
  final leading = quote.length - quote.trimLeft().length;
  final trailing = quote.length - quote.trimRight().length;
  controller.setSelection(
    ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: baseOffset + start + leading,
      end: baseOffset + end - trailing,
      quote: selected,
    ),
  );
}

class _AnnotatedHtmlBody extends StatefulWidget {
  final String html;
  final TextStyle textStyle;
  final double lineHeight;
  final NovelAnnotationController controller;
  final SelectionListenerNotifier notifier;
  final String visibleText;
  final int chapterIndex;
  final String chapterId;
  final int baseOffset;
  final ValueChanged<bool>? onSelectionActiveChanged;
  final GlobalKey selectionKey;
  final VoidCallback onSelectionActivity;

  const _AnnotatedHtmlBody({
    required this.html,
    required this.textStyle,
    required this.lineHeight,
    required this.controller,
    required this.notifier,
    required this.visibleText,
    required this.chapterIndex,
    required this.chapterId,
    required this.baseOffset,
    required this.onSelectionActiveChanged,
    required this.selectionKey,
    required this.onSelectionActivity,
  });

  @override
  State<_AnnotatedHtmlBody> createState() => _AnnotatedHtmlBodyState();
}

class _AnnotatedHtmlBodyState extends State<_AnnotatedHtmlBody> {
  String _selectedQuote = '';

  @override
  void initState() {
    super.initState();
    widget.notifier.addListener(_syncSelection);
  }

  @override
  void didUpdateWidget(covariant _AnnotatedHtmlBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notifier != widget.notifier) {
      oldWidget.notifier.removeListener(_syncSelection);
      widget.notifier.addListener(_syncSelection);
      _selectedQuote = '';
    }
    if (oldWidget.visibleText != widget.visibleText ||
        oldWidget.chapterIndex != widget.chapterIndex ||
        oldWidget.baseOffset != widget.baseOffset) {
      _selectedQuote = '';
      widget.controller.clearSelection();
    }
  }

  @override
  void dispose() {
    widget.notifier.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (!mounted || !widget.notifier.registered) return;
    _updateReaderRegionSelection(
      widget.controller,
      widget.notifier.selection.range,
      quote: _selectedQuote,
      source: widget.visibleText,
      chapterIndex: widget.chapterIndex,
      chapterId: widget.chapterId,
      baseOffset: widget.baseOffset,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      key: widget.selectionKey,
      contextMenuBuilder: (context, state) =>
          readerRegionContextMenu(context, state, widget.controller),
      onSelectionChanged: (selected) {
        _selectedQuote = selected?.plainText ?? '';
        widget.onSelectionActiveChanged?.call(_selectedQuote.isNotEmpty);
        _syncSelection();
        widget.onSelectionActivity();
      },
      child: SelectionListener(
        selectionNotifier: widget.notifier,
        child: HtmlWidget(
          widget.html,
          textStyle: widget.textStyle,
          customStylesBuilder: (element) {
            switch (element.localName) {
              case 'p':
              case 'div':
                return {
                  'display': 'block',
                  'line-height': widget.lineHeight.toStringAsFixed(2),
                  'margin-bottom': '16px',
                };
            }
            return null;
          },
        ),
      ),
    );
  }
}

Widget _buildChapterBody(
  BuildContext context,
  String content, {
  double fontSize = 16,
  double lineHeight = 1.8,
  Color? textColor,
  TextScaler? textScaler,
  EdgeInsets contentPadding = EdgeInsets.zero,
  bool alignTopLeft = false,
  bool preserveWhitespace = false,
  List<NovelAnnotation> annotations = const <NovelAnnotation>[],
  NovelAnnotationController? annotationController,
  int? chapterIndex,
  String chapterId = '',
  int baseOffset = 0,
  SelectionListenerNotifier? selectionNotifier,
  void Function(TextSelection, SelectionChangedCause?)? onSelectionChanged,
  ValueChanged<bool>? onSelectionActiveChanged,
}) {
  final source = preserveWhitespace ? content : content.trim();
  if (source.trim().isEmpty) {
    return const Center(child: Text('正文为空'));
  }
  final textStyle = AppTextStyles.body(
    context,
  ).copyWith(fontSize: fontSize, height: lineHeight, color: textColor);

  Widget buildBody(GlobalKey selectionKey, VoidCallback onActivity) {
    final Widget body;
    if (_looksLikeReaderHtml(source)) {
      final visibleText = readerHtmlVisibleText(source);
      final localAnnotations = annotations
          .where(
            (annotation) =>
                annotation.end > baseOffset &&
                annotation.start < baseOffset + visibleText.length,
          )
          .map(
            (annotation) => annotation.copyWith(
              start: (annotation.start - baseOffset).clamp(
                0,
                visibleText.length,
              ),
              end: (annotation.end - baseOffset).clamp(0, visibleText.length),
            ),
          )
          .toList();
      final annotatedHtml = applyReaderAnnotationsToHtml(
        source,
        localAnnotations,
      );
      if (annotationController != null && selectionNotifier != null) {
        body = _AnnotatedHtmlBody(
          html: annotatedHtml,
          textStyle: textStyle,
          lineHeight: lineHeight,
          controller: annotationController,
          notifier: selectionNotifier,
          visibleText: visibleText,
          chapterIndex: chapterIndex ?? -1,
          chapterId: chapterId,
          baseOffset: baseOffset,
          onSelectionActiveChanged: onSelectionActiveChanged,
          selectionKey: selectionKey,
          onSelectionActivity: onActivity,
        );
      } else {
        body = SelectionArea(
          key: selectionKey,
          contextMenuBuilder: annotationController == null
              ? _readerRegionContextMenu
              : (context, state) => readerRegionContextMenu(
                  context,
                  state,
                  annotationController,
                ),
          onSelectionChanged: onSelectionActiveChanged == null
              ? null
              : (selected) {
                  onSelectionActiveChanged.call(
                    selected?.plainText.isNotEmpty ?? false,
                  );
                  onActivity();
                },
          child: HtmlWidget(
            annotatedHtml,
            // 字号/行距由阅读设置面板的用户取值覆盖，字族仍要从角色层拿
            textStyle: textStyle,
            customStylesBuilder: (element) {
              switch (element.localName) {
                case 'p':
                case 'div':
                  return {
                    'display': 'block',
                    'line-height': lineHeight.toStringAsFixed(2),
                    'margin-bottom': '16px',
                  };
              }
              return null;
            },
          ),
        );
      }
    } else if (annotationController == null) {
      // 旧远程对话框不传批注参数，保持原来的 SelectableText 与复制/全选菜单。
      body = SelectableText(
        source,
        style: textStyle,
        textScaler: textScaler,
        contextMenuBuilder: _readerTextContextMenu,
        onSelectionChanged: onSelectionChanged,
      );
    } else {
      body = SelectableText.rich(
        key: selectionKey,
        TextSpan(
          children: decorateReaderTextSpans(
            <TextSpan>[TextSpan(text: source)],
            baseOffset: baseOffset,
            annotations: annotations,
          ),
        ),
        style: textStyle,
        textScaler: textScaler,
        contextMenuBuilder: (context, state) =>
            readerTextContextMenu(context, state, annotationController),
        onSelectionChanged: (selection, cause) {
          onSelectionChanged?.call(selection, cause);
          _updateReaderTextSelection(
            annotationController,
            selection,
            source: source,
            chapterIndex: chapterIndex ?? -1,
            chapterId: chapterId,
            baseOffset: baseOffset,
          );
          onActivity();
        },
      );
    }

    return body;
  }

  Widget paddedBody(GlobalKey selectionKey, VoidCallback onActivity) {
    return Padding(
      padding: contentPadding,
      child: alignTopLeft
          ? Align(
              alignment: Alignment.topLeft,
              child: buildBody(selectionKey, onActivity),
            )
          : buildBody(selectionKey, onActivity),
    );
  }

  if (annotationController == null) {
    return paddedBody(GlobalKey(), () {});
  }
  return ReaderAnnotationSelectionBubble(
    controller: annotationController,
    childBuilder: paddedBody,
  );
}

Widget _buildChapterContent(
  BuildContext context,
  String content, {
  EdgeInsets contentPadding = EdgeInsets.zero,
  double fontSize = 16,
  double lineHeight = 1.8,
  Color? textColor,
  TextScaler? textScaler,
  ScrollController? scrollController,
  bool preserveWhitespace = false,
  List<NovelAnnotation> annotations = const <NovelAnnotation>[],
  NovelAnnotationController? annotationController,
  int? chapterIndex,
  String chapterId = '',
  int baseOffset = 0,
  SelectionListenerNotifier? selectionNotifier,
  void Function(TextSelection, SelectionChangedCause?)? onSelectionChanged,
  ValueChanged<bool>? onSelectionActiveChanged,
}) {
  final trimmed = content.trim();
  if (trimmed.isEmpty) {
    return const Center(child: Text('正文为空'));
  }

  final scrollView = SingleChildScrollView(
    controller: scrollController,
    padding: contentPadding,
    child: _buildChapterBody(
      context,
      trimmed,
      fontSize: fontSize,
      lineHeight: lineHeight,
      textColor: textColor,
      textScaler: textScaler,
      preserveWhitespace: preserveWhitespace,
      annotations: annotations,
      annotationController: annotationController,
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      baseOffset: baseOffset,
      selectionNotifier: selectionNotifier,
      onSelectionChanged: onSelectionChanged,
      onSelectionActiveChanged: onSelectionActiveChanged,
    ),
  );
  if (scrollController == null || !_usesDesktopReaderLayout(context)) {
    return scrollView;
  }
  return Scrollbar(
    controller: scrollController,
    thumbVisibility: true,
    child: scrollView,
  );
}

class _RemoteReaderBottomBar extends StatelessWidget {
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onOpenCatalog;
  final VoidCallback onShowBookInfo;
  final VoidCallback onShowReaderSettings;

  /// 当前章节序号（0 起）与总章数：与本地阅读器一致显示「1/12」
  final int currentIndex;
  final int totalChapters;

  /// 当前页序号（0 起）与本章总页数：底栏显示真实页内进度
  final int currentPage;
  final int totalPages;
  final double chapterFraction;
  final bool continuousScroll;

  /// 收藏状态与切换（远程书收藏状态同样落节点）
  final bool isFavorite;
  final VoidCallback onToggleFavorite;

  const _RemoteReaderBottomBar({
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
    required this.onOpenCatalog,
    required this.onShowBookInfo,
    required this.onShowReaderSettings,
    required this.currentIndex,
    required this.totalChapters,
    required this.currentPage,
    required this.totalPages,
    this.chapterFraction = 0,
    this.continuousScroll = false,
    required this.isFavorite,
    required this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);

    final pageFraction = continuousScroll
        ? chapterFraction.clamp(0.0, 1.0)
        : totalPages <= 1
        ? 1.0
        : currentPage / (totalPages - 1);
    final progress = totalChapters <= 0
        ? 0.0
        : ((currentIndex + pageFraction) / totalChapters).clamp(0.0, 1.0);

    return Material(
      color: s.surface.withAlpha(245),
      elevation: 8,
      child: Column(
        children: [
          LinearProgressIndicator(
            key: const ValueKey<String>('reader-progress'),
            value: progress,
            minHeight: scaleW(2),
            backgroundColor: s.border,
            valueColor: AlwaysStoppedAnimation<Color>(s.accent),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace8,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '目录',
                    onPressed: onOpenCatalog,
                    icon: DrawIcon(StrokeIcons.menuBook),
                  ),
                  IconButton(
                    tooltip: '上一页',
                    onPressed: canGoPrevious ? onPrevious : null,
                    icon: DrawIcon(StrokeIcons.chevronLeft),
                  ),
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            totalChapters <= 0
                                ? '0/0'
                                : '${currentIndex + 1}/$totalChapters',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.role(
                              context,
                              fontSize: appMetrics.fontSize13,
                              weight: FontWeight.w500,
                              color: s.textPrimary,
                              height: 1.2,
                              letterSpacing: 0.2,
                            ),
                          ),
                          Text(
                            continuousScroll
                                ? '连续阅读 ${(chapterFraction * 100).round()}%'
                                : totalPages <= 0
                                ? '0/0 页'
                                : '${currentPage + 1}/$totalPages 页',
                            key: const ValueKey<String>(
                              'reader-page-indicator',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.role(
                              context,
                              fontSize: appMetrics.fontSize11,
                              color: s.textTertiary,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    onPressed: canGoNext ? onNext : null,
                    icon: DrawIcon(StrokeIcons.chevronRight),
                  ),
                  // 收藏：与本地阅读器对齐
                  IconButton(
                    tooltip: isFavorite ? '取消收藏' : '收藏',
                    onPressed: onToggleFavorite,
                    icon: AnimatedSwitcher(
                      duration: AppMotion.fast,
                      switchInCurve: AppMotion.decelerate,
                      switchOutCurve: AppMotion.accelerate,
                      transitionBuilder: (child, animation) =>
                          ScaleTransition(scale: animation, child: child),
                      child: DrawIcon(
                        isFavorite
                            ? StrokeIcons.favorite
                            : StrokeIcons.favoriteBorder,
                        key: ValueKey<bool>(isFavorite),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '书籍详情',
                    onPressed: onShowBookInfo,
                    icon: DrawIcon(StrokeIcons.infoOutline),
                  ),
                  IconButton(
                    tooltip: '阅读设置',
                    onPressed: onShowReaderSettings,
                    icon: DrawIcon(StrokeIcons.tune),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
