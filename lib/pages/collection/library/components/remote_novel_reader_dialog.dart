import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/core/services/reader_window_launcher.dart';
import 'package:slime_works/core/services/reader_search_history.dart';
import 'package:slime_works/core/services/screen_wake_lock.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_load_timing.dart';
import 'package:slime_works/core/utils/reader_pagination_coalescer.dart';
import 'package:slime_works/core/utils/reader_paginator.dart';
import 'package:slime_works/core/utils/reader_immersive_controller.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/pages/collection/library/components/remote_reader_chapter_body.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_panel_host.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_catalog_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_page_view.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';
import 'package:slime_works/pages/novel_reader/components/reader_pagination_loading.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';
import 'package:slime_works/pages/novel_reader/components/reader_more_panel.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_reader_reading_sync.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

bool _usesDesktopReaderLayout(BuildContext context) =>
    !ReaderMobileLayout.usesMobileLayout(MediaQuery.sizeOf(context).width);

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

  /// 最近一次「加载成功」的章节；进度只按它保存。
  /// 直接按 _selected 存会把「点开但加载失败」的那一章也记成已读。
  int _lastSuccessfulIndex = 0;

  /// 章节请求代际：快速切章时旧请求晚回来不能覆盖新章正文。
  int _chapterRequestId = 0;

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
    final requestId = ++_chapterRequestId;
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
      // 旧请求晚回来：丢掉，不能把新章正文覆盖成上一章。
      if (!mounted || requestId != _chapterRequestId) return;
      setState(() {
        _chapterText = _rewriteChapterImages(content);
        _chapterLoading = false;
      });
      _lastSuccessfulIndex = index;
      // 章节真正加载成功后才保存进度；失败只保留上一次成功位置。
      await _persistProgress();
    } catch (e) {
      if (!mounted || requestId != _chapterRequestId) return;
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
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0) return 0;
    // 保存侧是 (index + 1) / count（写成「读到第几章末」），
    // 恢复必须用 ceil(p*count)-1 才是它的逆运算。
    // 以前用 floor：10 章、progress=0.1 会落到第 2 章，每次都往后偏一章。
    final raw = (p * count).ceil() - 1;
    return raw.clamp(0, count - 1);
  }

  /// 把当前章节位置写回节点。
  ///
  /// 只在「章节真的切过」或关闭时保存——翻页（同一章内滚动）不必每次写节点。
  Future<void> _persistProgress() async {
    if (_chapters.isEmpty) return;
    final progress = (_lastSuccessfulIndex + 1) / _chapters.length;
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
    syncNovelReadingProgress(widget.metadata.id, progress.clamp(0.0, 1.0));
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

  /// 章节里的相对图片地址改走节点按需图片接口（新节点返回资源路径时生效）。
  String _rewriteChapterImages(String html) {
    final novelId = _rawNovelIdFor(widget.metadata.id);
    final version = int.tryParse('${widget.metadata.modifiedAt}');
    return rewriteRemoteChapterImageUrls(
      html,
      (src) =>
          _service.buildNodeNovelEpubImageUrl(
            nodeId: widget.nodeId,
            novelId: novelId,
            resource: src,
            cacheBuster: version,
          ) ??
          '',
    );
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
                                Divider(height: appMetrics.strokeHairline),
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
                                  // 保存进度由 _loadChapter 在成功后退完成，
                                  // 这里同步保存会在加载失败时把进度写错。
                                  _loadChapter(index);
                                },
                              );
                            },
                          ),
                        ),
                        VerticalDivider(width: appMetrics.strokeHairline),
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
  final bool floatingWindow;
  final VoidCallback? onCloseFloatingWindow;
  final VoidCallback? onEscapeFloatingWindow;

  /// 从书库全文搜索概览点入时的初始定位。
  final int? initialChapterIndex;
  final String? searchKeyword;
  final int? searchPosition;

  const RemoteNovelReaderPage({
    super.key,
    required this.metadata,
    required this.nodeId,
    required this.nodeName,
    this.onFavoriteChanged,
    this.floatingWindow = false,
    this.onCloseFloatingWindow,
    this.onEscapeFloatingWindow,
    this.initialChapterIndex,
    this.searchKeyword,
    this.searchPosition,
  });

  @override
  State<RemoteNovelReaderPage> createState() => _RemoteNovelReaderPageState();
}

class _RemoteNovelReaderPageState extends State<RemoteNovelReaderPage> {
  final GlobalKey<ReaderPanelHostState> _readerPanelKey =
      GlobalKey<ReaderPanelHostState>();
  ReaderPanelKind? _activePanel;
  final NodeSettingsService _service = getIt<NodeSettingsService>();
  late final NovelAnnotationController _annotationController;
  Worker? _annotationWorker;
  Worker? _annotationJumpWorker;
  final Map<int, SelectionListenerNotifier> _mobileSelectionNotifiers =
      <int, SelectionListenerNotifier>{};

  bool get _floatingWindowSupported =>
      !widget.floatingWindow && ReaderWindowLauncher.isSupported;

  Future<void> _closeReader() async {
    if (widget.floatingWindow) {
      widget.onCloseFloatingWindow?.call();
      return;
    }
    // 先等阅读进度写入节点再返回，避免书库刷新最近阅读时拿到旧时间。
    await _persistProgress();
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _openFloatingWindow() async {
    final opened = await ReaderWindowLauncher.openRemote(
      widget.metadata,
      nodeId: widget.nodeId,
      nodeName: widget.nodeName,
    );
    if (!mounted || !opened) return;
    _closeReader();
  }

  bool _desktopLayout = false;

  bool get _curlEnabled =>
      _curlPageTurn &&
      _columns <= 1 &&
      ReaderMobileLayout.supportsCurlPageTurn();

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
        (width != _readerLayoutWidth || textScale != _readerTextScale);
    if (layoutChanged) {
      _layoutChapterFraction = _mobilePageFraction();
      _reloadChapterAfterLayoutChange = _chapterLoading;
      if (_chapterLoading) {
        ++_chapterRequestId;
        _chapterLoading = false;
        _chapterText = '';
      }
      if (_chapterText.isNotEmpty) {
        _pendingPageFraction = _layoutChapterFraction;
      }
    } else if (reflowed) {
      _pendingPageFraction = _mobilePageFraction();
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
        }
      });
    }
  }

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final PageController _pageController = PageController();
  final List<String> _searchHistory = <String>[];
  List<Map<String, dynamic>> _searchResults = <Map<String, dynamic>>[];
  int _activeSearchIndex = -1;
  String _searchQuery = '';
  int _searchGeneration = 0;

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
  bool _pagesContainHtml = false;
  int _pageIndex = 0;
  int _columns = 1;
  int get _screenCount => (_pages.length + _columns - 1) ~/ _columns;
  int get _firstColumn =>
      (_pageIndex * _columns).clamp(0, math.max(0, _pages.length - 1));
  int? _pendingPageTarget;
  double? _pendingPageFraction;
  Timer? _progressSaveTimer;
  Future<void> _progressWrites = Future<void>.value();
  ReaderPaginationLayout? _paginationKey;
  bool _paginationSettled = false;
  final ReaderPaginationCoalescer _paginationCoalesce =
      ReaderPaginationCoalescer();

  /// 移动端分页正文的预处理结果，按章节内容实例缓存。
  /// 旧实现每次 build 都对整章 trim + 正则 + 视觉文本解析，几 MB 的章节
  /// 每翻一页就要重做一遍，是远程阅读翻页卡顿的直接原因。
  String _mobileSourceChapter = '';
  String _mobileSourceContent = '';
  bool _mobileSourceHasImages = false;

  /// 整章 HTML → 可见文本映射，按章节内容实例缓存。
  /// 有批注时每页都要把页面内坐标换算回整章源码坐标，
  /// 不缓存就得逐页重建整章映射，几千页的章节翻一页卡一次。
  String _chapterMapSource = '';
  ReaderHtmlTextMap? _chapterMap;

  /// 大章节（无章节 TXT 整本即一章）分片分页时的进度状态
  bool _paginationInProgress = false;
  Object? _paginationPendingKey;
  int _paginationGeneration = 0;
  final ValueNotifier<double> _paginationProgress = ValueNotifier<double>(0);
  bool _selectionActive = false;
  // 含图 HTML 的每一页都可独立滚动，不能共用控制器继承上一页 offset。
  final Map<int, ScrollController> _imageScrollControllers =
      <int, ScrollController>{};
  final Map<int, double> _imagePageFractions = <int, double>{};
  int? _pointerId;
  PointerDeviceKind? _pointerKind;
  Offset? _pointerDown;
  Offset? _pointerLast;
  bool _pointerStartedWithSelection = false;
  final Set<int> _annotationPointers = <int>{};
  final ReaderPageDragTracker _pageDrag = ReaderPageDragTracker();
  double _readerGestureWidth = 0;
  late final ReaderWheelPageTurner _wheelPager = ReaderWheelPageTurner(
    turnPage: (direction) => _turnPage(direction),
  );
  double _pageDragStartPixels = 0;
  Color _readerBgColor = AppReaderPaper.snow;
  double _readerFontSize = ReaderPreferences.defaultFontSize;
  double _readerLineHeight = 1.4;
  bool _curlPageTurn = true;
  final GlobalKey<ReaderCurlPageViewState> _curlPageKey =
      GlobalKey<ReaderCurlPageViewState>();

  /// 本地沉浸模式状态。
  ///
  /// 顶栏/底栏的显隐由本页的 [_isImmersive] 与 AnimatedSlide 控制；
  /// `ScreenChromeData.enableMobileImmersiveMode` 只负责禁止移动外壳补 AppBar，
  /// 不负责这些覆盖层的动画。
  /// 本地阅读器 `novel_reader_page.dart` 早就改成"自己画覆盖层 + AnimatedSlide"，
  /// 远程阅读页照同一套做，两边观感才一致。
  final RxBool _isImmersive = false.obs;

  /// 收藏状态：初值取列表传进来的 metadata，切换后本地先反馈再写节点。
  late bool _isFavorite = widget.metadata.isFavorite;
  final FocusNode _desktopReaderFocus = FocusNode();
  late final ReaderImmersiveController _immersive;
  static const Duration _kOverlayAnim = AppMotion.base;
  static const Curve _kOverlayCurve = Curves.easeOutCubic;

  Future<void> _restoreReaderPreferences() async {
    final preferences = await ReaderPreferences.load();
    if (!mounted) return;
    setState(() {
      _readerBgColor = preferences.paperColor;
      _readerFontSize = preferences.fontSize;
      _readerLineHeight = preferences.lineHeight;
      _curlPageTurn = preferences.curlPageTurn;
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(_restoreReaderPreferences());
    _annotationController = NovelAnnotationController(
      repository: RemoteNovelAnnotationRepository(
        service: _service,
        nodeId: widget.nodeId,
      ),
      novelId: _rawNovelIdFor(widget.metadata.id),
    );
    _immersive = ReaderImmersiveController(
      onEnter: () => _isImmersive.value = true,
      onExit: () => _isImmersive.value = false,
      canEnter: () => _error == null && _chapterError == null,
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
    _loadSearchHistory();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleImmersiveIdle();
    });
  }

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

  /// 正文区的内边距。
  ///
  /// 顶栏/底栏是覆盖层，不占布局空间，但这里仍按“常驻工具栏”预留固定区域：
  /// 沉浸切换只做覆盖层动画，绝不能让排版尺寸变化。否则每次点屏幕中央都会
  /// 重新分页、页码跳变，阅读位置也跟着漂。
  EdgeInsets _readerContentPadding(
    BuildContext context,
    BoxConstraints constraints, {
    bool twoColumns = false,
  }) {
    if (!_desktopLayout) {
      return ReaderMobileLayout.mobileContentPadding(
        MediaQuery.of(context),
      );
    }
    final insets = MediaQuery.paddingOf(context);
    // 左右按可读区真实宽度居中，行宽随窗口铺开；上下预留顶栏/底栏与安全区，
    // 但绝不跟随沉浸状态变化，否则每次切沉浸都会重排、页码跳变。
    final horizontal = desktopReaderHorizontalPadding(
      constraints.maxWidth,
      twoColumns: twoColumns,
    );
    return EdgeInsets.fromLTRB(
      horizontal,
      insets.top +
          ReaderMobileLayout.topBarHeight +
          AppTheme.metrics.kSpace24,
      horizontal,
      // ReaderMobileLayout.bottomBarHeight 是底栏高度，安全区已由 insets.bottom 计入
      insets.bottom +
          ReaderMobileLayout.bottomBarHeight +
          AppTheme.metrics.kSpace24,
    );
  }

  void _setImmersive(bool on) {
    if (!mounted) return;
    if (on) {
      _immersive.enter();
    } else {
      _immersive.exit();
      _scheduleImmersiveIdle();
    }
  }

  bool get _hasReaderError => _error != null || _chapterError != null;

  /// 章节/书籍加载失败后重试：保留原章节定位，清掉错误并重新进入加载态。
  Future<void> _retryReaderLoad() async {
    if (_error != null) {
      setState(() {
        _error = null;
        _loading = true;
      });
      await _load();
      return;
    }
    if (_chapterError != null) {
      await _loadChapter(_selected);
    }
  }

  Widget _buildReaderErrorView(String message) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(m.kSpace24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(
              StrokeIcons.errorOutline,
              size: m.iconSize64,
              color: s.danger.color,
            ),
            SizedBox(height: m.kSpace16),
            Text(
              message,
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
                  key: const ValueKey('remote-reader-error-retry'),
                  onPressed: _retryReaderLoad,
                  icon: DrawIcon(StrokeIcons.refresh),
                  label: const Text('重试'),
                ),
                // 报错页必须自带返回：沉浸层异常时用户也不能被困在阅读页。
                OutlinedButton.icon(
                  key: const ValueKey('remote-reader-error-back'),
                  onPressed: _closeReader,
                  icon: DrawIcon(StrokeIcons.arrowBack),
                  label: const Text('返回书库'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 停留 30 秒无操作且没有选区/面板时自动进入沉浸。
  void _scheduleImmersiveIdle() => _immersive.scheduleIdle();

  void _setReaderFontSize(double value) {
    final next = ReaderPreferences.clampFontSize(value);
    if (next == _readerFontSize) return;
    _pendingPageFraction = _mobilePageFraction();
    setState(() => _readerFontSize = next);
    unawaited(ReaderPreferences.saveFontSize(next));
  }

  void _setReaderLineHeight(double value) {
    final next = value.clamp(0.7, 3.75);
    if (next == _readerLineHeight) return;
    _pendingPageFraction = _mobilePageFraction();
    setState(() => _readerLineHeight = next);
    unawaited(ReaderPreferences.saveLineHeight(next));
  }

  ScrollController _imageScrollControllerFor(int pageIndex) {
    final existing = _imageScrollControllers[pageIndex];
    if (existing != null) return existing;
    final controller = ScrollController();
    controller.addListener(() {
      if (!controller.hasClients) return;
      final position = controller.position;
      if (!position.hasContentDimensions || position.maxScrollExtent <= 0) {
        return;
      }
      final fraction = (position.pixels / position.maxScrollExtent).clamp(
        0.0,
        1.0,
      );
      final previous = _imagePageFractions[pageIndex];
      if (previous != null && (previous - fraction).abs() < 0.001) return;
      _imagePageFractions[pageIndex] = fraction;
      // 单页含图章没有页码可存，只能把章内滚动比例编码进现有远程进度。
      if (_pages.length == 1 && pageIndex == _firstColumn && !_chapterLoading) {
        _scheduleProgressSave();
      }
    });
    _imageScrollControllers[pageIndex] = controller;
    return controller;
  }

  void _scheduleImagePageRestore(int pageIndex, ScrollController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _imageScrollControllers[pageIndex] != controller ||
          !controller.hasClients) {
        return;
      }
      final position = controller.position;
      if (!position.hasContentDimensions) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _imageScrollControllers[pageIndex] == controller &&
              controller.hasClients) {
            _restoreImagePageFraction(pageIndex, controller);
          }
        });
        return;
      }
      _restoreImagePageFraction(pageIndex, controller);
    });
  }

  void _restoreImagePageFraction(int pageIndex, ScrollController controller) {
    if (_imageScrollControllers[pageIndex] != controller ||
        !controller.hasClients) {
      return;
    }
    final position = controller.position;
    if (!position.hasContentDimensions) return;
    final maxExtent = position.maxScrollExtent;
    final fraction = maxExtent <= 0
        ? 0.0
        : (_imagePageFractions[pageIndex] ?? 0).clamp(0.0, 1.0);
    _imagePageFractions[pageIndex] = fraction;
    final target = maxExtent * fraction;
    if ((position.pixels - target).abs() > 0.5) {
      controller.jumpTo(target);
    }
  }

  void _resetImagePagination() {
    for (final controller in _imageScrollControllers.values) {
      controller.dispose();
    }
    _imageScrollControllers.clear();
    _imagePageFractions.clear();
  }

  void _pruneImagePagination(int pageCount) {
    final removed = _imageScrollControllers.keys
        .where((index) => index >= pageCount)
        .toList(growable: false);
    for (final index in removed) {
      final controller = _imageScrollControllers.remove(index);
      _imagePageFractions.remove(index);
      if (controller != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.dispose();
        });
      }
    }
  }

  double _mobilePageFraction() {
    if (_pages.length <= 1) {
      return _imagePageFractions[_firstColumn] ?? 0;
    }
    if (_pagesContainHtml) {
      final localFraction = _imagePageFractions[_firstColumn] ?? 0;
      return ((_firstColumn + localFraction) / (_pages.length - 1)).clamp(
        0.0,
        1.0,
      );
    }
    return _firstColumn / (_pages.length - 1);
  }

  void _schedulePageJump(int page) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      if (page < 0 || page >= _screenCount) return;
      _pageController.jumpToPage(page);
    });
  }

  ({String source, bool hasImages}) _mobileSourceFor(String chapterText) {
    if (identical(chapterText, _mobileSourceChapter)) {
      return (source: _mobileSourceContent, hasImages: _mobileSourceHasImages);
    }
    final trimmed = chapterText.trim();
    final hasImages =
        _looksLikeReaderHtml(trimmed) &&
        RegExp(r'<img\b', caseSensitive: false).hasMatch(trimmed);
    final watch = Stopwatch()..start();
    final source = hasImages ? trimmed : _readerMobileSource(trimmed);
    if (!hasImages && _looksLikeReaderHtml(trimmed)) {
      ReaderLoadTiming.htmlText(
        chapter: _selected,
        inputChars: trimmed.length,
        outputChars: source.length,
        elapsed: watch.elapsed,
      );
    }
    _mobileSourceChapter = chapterText;
    _mobileSourceContent = source;
    _mobileSourceHasImages = hasImages;
    return (source: source, hasImages: hasImages);
  }

  ReaderHtmlTextMap _chapterMapFor(String chapterText) {
    final cached = _chapterMap;
    if (cached != null && identical(chapterText, _chapterMapSource)) {
      return cached;
    }
    final map = ReaderHtmlTextMap.fromHtml(chapterText);
    _chapterMap = map;
    _chapterMapSource = chapterText;
    return map;
  }

  void _startAsyncPagination(
    ReaderPaginationLayout key, {
    required String source,
    required bool hasImages,
    required int columns,
    required Size viewport,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    final generation = ++_paginationGeneration;
    _paginationPendingKey = key;
    _paginationInProgress = true;
    bool cancelled() => !mounted || generation != _paginationGeneration;
    void report(double value) {
      // 任务在 build 期间启动，进度必须挪到帧末推，避免 build 中 markNeedsBuild
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!cancelled()) _paginationProgress.value = value;
      });
    }

    report(0);
    final future =
        ReaderLoadTiming.measurePaginationAsync(
          chapter: _selected,
          sourceLength: source.length,
          html: hasImages,
          run: () => hasImages
              ? ReaderPaginator.paginateHtmlWithOffsetsAsync(
                  html: source,
                  size: viewport,
                  style: style,
                  scaler: scaler,
                  isCancelled: cancelled,
                  onProgress: report,
                )
              : ReaderPaginator.paginateWithOffsetsAsync(
                  text: source,
                  size: viewport,
                  style: style,
                  scaler: scaler,
                  isCancelled: cancelled,
                  onProgress: report,
                ),
        ).then((pages) {
          if (cancelled() || pages.isEmpty) return;
          setState(() {
            _syncPagination(
              key,
              pages,
              htmlPages: hasImages,
              columns: columns,
              async: true,
            );
          });
        });
    unawaited(future);
  }

  Widget _buildPaginationLoading(BuildContext context) => ReaderPaginationLoading(
    progress: _paginationProgress,
    fontSize: appMetrics.fontSize12,
  );

  void _syncPagination(
    ReaderPaginationLayout key,
    List<({String text, int startOffset})> nextPages, {
    required bool htmlPages,
    required int columns,
    required bool async,
  }) {
    if (_paginationKey == key) return;
    _paginationGeneration++;
    _paginationInProgress = false;
    _paginationPendingKey = null;

    final hadLayout = _paginationKey != null;
    final nextTexts = nextPages.map((page) => page.text).toList();
    final pageCountChanged = _pages.length != nextTexts.length;
    final reflowingHtml =
        hadLayout &&
        _pagesContainHtml &&
        htmlPages &&
        _pendingPageTarget == null &&
        _pendingPageFraction == null;
    final previousImageFractions = reflowingHtml
        ? Map<int, double>.from(_imagePageFractions)
        : <int, double>{};
    final previousActiveImageFraction = previousImageFractions[_firstColumn];
    final previousColumns = _columns;
    final nextScreenCount = (nextTexts.length + columns - 1) ~/ columns;
    var targetColumn = _firstColumn;
    double? restoredImageFraction;
    if (_pendingPageTarget != null) {
      final pending = _pendingPageTarget!;
      targetColumn = pending < 0 ? nextTexts.length - 1 : pending;
      _pendingPageTarget = null;
    } else if (_pendingPageFraction != null) {
      final fraction = _pendingPageFraction!.clamp(0.0, 1.0);
      if (htmlPages) {
        if (nextTexts.length <= 1) {
          targetColumn = 0;
          restoredImageFraction = fraction;
        } else {
          final pagePosition = fraction * (nextTexts.length - 1);
          targetColumn = pagePosition.floor();
          restoredImageFraction = fraction >= 1.0
              ? 1.0
              : pagePosition - targetColumn;
        }
      } else {
        targetColumn = nextTexts.length <= 1
            ? 0
            : (fraction * (nextTexts.length - 1)).round();
      }
      _pendingPageFraction = null;
    } else if (hadLayout && _pages.isNotEmpty) {
      int visibleLength(String page) =>
          _pagesContainHtml ? readerHtmlVisibleText(page).length : page.length;
      final previousLength = _pages.fold<int>(
        0,
        (sum, page) => sum + visibleLength(page),
      );
      final consumedColumns = (_pageIndex * previousColumns).clamp(
        0,
        _pages.length,
      );
      final consumed = _pages
          .take(consumedColumns)
          .fold<int>(0, (sum, page) => sum + visibleLength(page));
      final fraction = previousLength == 0 ? 0.0 : consumed / previousLength;
      targetColumn = (fraction * nextTexts.length).floor();
      if (reflowingHtml && previousActiveImageFraction != null) {
        restoredImageFraction = previousActiveImageFraction;
      }
    }
    targetColumn = targetColumn.clamp(0, nextTexts.length - 1);
    final targetScreen = columns <= 1
        ? targetColumn
        : (targetColumn ~/ columns).clamp(0, nextScreenCount - 1);

    _paginationKey = key;
    _pages = nextTexts;
    _columns = columns;
    _pageOffsets = nextPages.map((page) => page.startOffset).toList();
    _pagesContainHtml = htmlPages;
    if (htmlPages) {
      if (reflowingHtml) {
        _imagePageFractions
          ..clear()
          ..addAll(previousImageFractions);
      }
      if (restoredImageFraction != null) {
        _imagePageFractions[targetColumn] = restoredImageFraction.clamp(
          0.0,
          1.0,
        );
      }
      _pruneImagePagination(nextTexts.length);
    }
    _pageIndex = targetScreen;
    // 换章或重排后 PageView 可能恢复旧滚动位置，即使目标页等于 _pageIndex 也要同步一次。
    _schedulePageJump(targetScreen);
    final frameWatch = Stopwatch()..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _paginationKey != key) return;
        ReaderLoadTiming.firstFrame(
          chapter: _selected,
          pages: nextPages.length,
          pageIndex: targetColumn,
          async: async,
          elapsed: frameWatch.elapsed,
        );
      });
    });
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
  }

  void _scheduleProgressSave() {
    _progressSaveTimer?.cancel();
    _progressSaveTimer = Timer(const Duration(milliseconds: 350), () {
      _persistProgress();
    });
  }

  void _goToPage(int index, {bool immediate = false}) {
    if (index < 0 || index >= _screenCount || index == _pageIndex) return;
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
  }

  void _turnPage(int direction, {bool immediate = false}) {
    if (_chapterLoading || _pages.isEmpty) return;
    // 有选区时不能直接吞掉翻页：否则划词之后无论点空白、滚轮还是键盘都翻不动，
    // 只能退出阅读器重进才恢复。翻页本身就会清选区，这里先清再翻。
    if (_selectionActive) {
      _annotationController.clearSelection();
      clearReaderTextSelections(context);
      _handleReaderSelectionActiveChanged(false);
    }
    if (!_desktopLayout) {
      HapticFeedback.selectionClick();
    }
    if (_curlEnabled && !immediate) {
      _curlPageKey.currentState?.turnPage(direction);
      return;
    }
    if (direction > 0) {
      if (_pageIndex < _screenCount - 1) {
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
    _immersive.noteActivity();
    if (_pointerId != null || event.buttons != kPrimaryButton) return;
    _pointerId = event.pointer;
    _pointerKind = event.kind;
    _pointerDown = event.localPosition;
    _pointerLast = event.localPosition;
    _pointerStartedWithSelection = _selectionActive;
    _pageDragStartPixels = _pageController.hasClients
        ? _pageController.position.pixels
        : 0;
    _pageDrag.onPointerDown(event, hasSelection: _selectionActive);
  }

  void _handleReaderPointerMove(PointerMoveEvent event) {
    if (_annotationPointers.contains(event.pointer)) return;
    if (_curlEnabled) return;
    if (event.pointer != _pointerId) return;
    _pointerLast = event.localPosition;
    if (!_pageDrag.onPointerMove(event) || !_pageController.hasClients) return;
    final delta = _pageDrag.delta!;
    final position = _pageController.position;
    position.moveTo(
      (_pageDragStartPixels - delta.dx).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    _annotationController.clearSelection();
    _handleReaderSelectionActiveChanged(false);
  }

  void _handleReaderPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointerId) return;
    if (_annotationPointers.remove(event.pointer)) {
      _pointerId = null;
      _pointerDown = null;
      _pointerLast = null;
      _pointerStartedWithSelection = false;
      _pageDrag.reset();
      return;
    }
    final down = _pointerDown;
    final last = _pointerLast ?? event.localPosition;
    _pointerId = null;
    _pointerDown = null;
    _pointerLast = null;
    final startedWithSelection = _pointerStartedWithSelection;
    final selectionPointer = _annotationPointers.contains(event.pointer);
    final pageDragged = _pageDrag.isActive;
    final pageDragDelta = _pageDrag.delta;
    _pageDrag.reset();
    _pointerStartedWithSelection = false;
    // iOS 的普通横滑由 PageView 接管，tracker 不会进入 active；但末页/首页
    // 没有下一页可滑，必须在抬手时根据同一段水平位移补跨章判断。
    if (!selectionPointer &&
        !_selectionActive &&
        (pageDragged ||
            (_pointerKind == PointerDeviceKind.touch &&
                !startedWithSelection)) &&
        pageDragDelta != null &&
        pageDragDelta.dx.abs() > scaleW(60) &&
        pageDragDelta.dx.abs() > (pageDragDelta.dy).abs()) {
      if (pageDragDelta.dx < 0 && _pageIndex >= _screenCount - 1) {
        _turnPage(1);
        return;
      }
      if (pageDragDelta.dx > 0 && _pageIndex == 0) {
        _turnPage(-1);
        return;
      }
    }
    if (pageDragged) {
      if (_pageController.hasClients) {
        final position = _pageController.position;
        final target = (position.pixels / position.viewportDimension)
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
    if (down == null || _chapterLoading) return;

    // 横向拖动由浮层里的 GestureDetector 驱动，这里只处理点按。
    final delta = last - down;
    if (delta.distance > scaleW(12)) return;
    // 点按分区要按手势层自身宽度，窗口比阅读器宽（对话框/分栏）时不能用整屏宽度
    final width = _readerGestureWidth > 0
        ? _readerGestureWidth
        : MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    final hadSelection = startedWithSelection || _selectionActive;
    void dismissSelection() {
      if (!hadSelection) return;
      _annotationController.clearSelection();
      clearReaderTextSelections(context);
      _handleReaderSelectionActiveChanged(false);
    }

    if (down.dx < width / 3) {
      // 桌面端划词后仍要能翻页，否则选区会把交互卡死到重进阅读器；
      // 移动端保留「先收选区」的手感，避免误翻。
      if (hadSelection && !_desktopLayout) {
        dismissSelection();
        return;
      }
      dismissSelection();
      _turnPage(-1);
    } else if (down.dx > width * 2 / 3) {
      if (hadSelection && !_desktopLayout) {
        dismissSelection();
        return;
      }
      dismissSelection();
      _turnPage(1);
    } else if (hadSelection) {
      // 正文中间点按只收起选区气泡
      dismissSelection();
    } else if (!_desktopLayout) {
      // 桌面端中央点按由外层 ReaderCenterTapRegion 负责，避免两次切换抵消
      _setImmersive(!_isImmersive.value);
    }
  }

  void _handleReaderPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointerId) return;
    _annotationPointers.remove(event.pointer);
    _pointerId = null;
    _pointerDown = null;
    _pointerLast = null;
    _pointerStartedWithSelection = false;
    _pageDrag.reset();
  }

  bool _handleAnnotationPointer(
    ReaderAnnotationPointerNotification notification,
  ) {
    _annotationPointers.add(notification.pointer);
    return false;
  }

  void _handleReaderPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_desktopLayout) {
      return;
    }
    _immersive.noteActivity();
    // Ctrl+滚轮调字号，普通滚轮翻页：PageView 是横向的，不会消费纵向滚轮增量，
    // 之前把翻页全交给「原生指针滚动」等于桌面端滚轮没有任何反应。
    if (HardwareKeyboard.instance.isControlPressed) {
      final delta = event.scrollDelta.dy;
      if (delta.abs() < 8) return;
      _setReaderFontSize(_readerFontSize + (delta < 0 ? 1 : -1));
      _wheelPager.reset();
      return;
    }
    _wheelPager.handle(event);
  }

  KeyEventResult _handleDesktopKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      _immersive.noteActivity();
    }
    final action = readerKeyboardAction(
      event,
      controlPressed: HardwareKeyboard.instance.isControlPressed,
      shiftPressed: HardwareKeyboard.instance.isShiftPressed,
      selectionActive: _selectionActive,
    );
    // 窄窗口保留原有移动端按键行为，但 Esc 必须能关闭搜索或隐藏悬浮窗。
    if (!_desktopLayout && action != ReaderKeyboardAction.escape) {
      return KeyEventResult.ignored;
    }
    switch (action) {
      case ReaderKeyboardAction.previousPage:
        _turnPage(-1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.nextPage:
        _turnPage(1);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.chapterStart:
        _goToPage(0, immediate: true);
        return KeyEventResult.handled;
      case ReaderKeyboardAction.chapterEnd:
        _goToPage(_screenCount - 1, immediate: true);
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
          if (widget.floatingWindow && widget.onEscapeFloatingWindow != null) {
            widget.onEscapeFloatingWindow!();
          } else {
          _closeReader();
        }
        }
        return KeyEventResult.handled;
      case ReaderKeyboardAction.none:
        return KeyEventResult.ignored;
    }
  }

  void _clearSearchResults() {
    _searchGeneration++;
    setState(() {
      _activeSearchIndex = -1;
      _searchResults = <Map<String, dynamic>>[];
      _searchQuery = '';
    });
  }

  void _handleReaderSelectionChanged(
    TextSelection selection,
    SelectionChangedCause? cause,
  ) {
    if (_pageDrag.isActive) {
      _annotationController.clearSelection();
      _handleReaderSelectionActiveChanged(false);
      return;
    }
    _handleReaderSelectionActiveChanged(!selection.isCollapsed);
  }

  String _chapterIdAt(int index) {
    if (index < 0 || index >= _chapters.length) return '';
    return (_chapters[index]['id'] ?? '').toString();
  }

  void _handlePanelChanged(ReaderPanelKind? panel) {
    if (mounted && _activePanel != panel) {
      setState(() => _activePanel = panel);
    }
  }

  void _showAnnotationPanel() =>
      _readerPanelKey.currentState?.open(ReaderPanelKind.notes);

  Future<List<ReaderSearchResult>> _searchBody(String keyword) async {
    final generation = ++_searchGeneration;
    final found = await _service.searchInNodeNovel(
      nodeId: widget.nodeId,
      filePath: widget.metadata.filePath,
      keyword: keyword,
    );
    if (!mounted || generation != _searchGeneration) return const [];
    final results = <Map<String, dynamic>>[];
    final mapped = found.asMap().entries.map((entry) {
      final index = entry.key;
      final result = entry.value;
      results.add(<String, dynamic>{
        'chapter_index': int.tryParse('${result['chapter_index'] ?? 0}') ?? 0,
        'chapter_title': '${result['chapter_title'] ?? ''}',
        'snippet': '${result['snippet'] ?? ''}'.trim(),
        'position': int.tryParse('${result['position'] ?? -1}') ?? -1,
        'result_index': index,
      });
      return ReaderSearchResult(
        chapterIndex: int.tryParse('${result['chapter_index'] ?? 0}') ?? 0,
        chapterTitle: '${result['chapter_title'] ?? ''}',
        snippet: '${result['snippet'] ?? ''}'.trim(),
        position: int.tryParse('${result['position'] ?? -1}') ?? -1,
        resultIndex: index,
      );
    }).toList();
    setState(() {
      _searchResults = results;
      _searchQuery = keyword;
      _activeSearchIndex = -1;
    });
    await _saveSearchHistory(keyword);
    return mapped;
  }

  void _selectSearchResult(ReaderSearchResult selected) {
    final index =
        selected.resultIndex >= 0 &&
            selected.resultIndex < _searchResults.length
        ? selected.resultIndex
        : _searchResults.indexWhere(
            (result) =>
                (int.tryParse('${result['chapter_index'] ?? 0}') ?? 0) ==
                    selected.chapterIndex &&
                (int.tryParse('${result['position'] ?? -1}') ?? -1) ==
                    selected.position &&
                '${result['snippet'] ?? ''}'.trim() == selected.snippet,
          );
    if (index >= 0) unawaited(_jumpToSearchResult(index));
  }

  Future<void> _jumpToAnnotation(NovelAnnotation annotation) async {
    final chapterIndex = annotation.chapterIndex;
    if (chapterIndex < 0 || chapterIndex >= _chapters.length) return;
    _setImmersive(false);
    _annotationController.clearSelection();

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
    final source = _readerMobileSource(content);
    return annotation.start / math.max(1, source.length);
  }

  void _restoreMobileAnnotationPosition(NovelAnnotation annotation) {
    final fraction = _annotationFraction(
      annotation,
      _chapterText,
    ).clamp(0.0, 1.0);
    if (_pages.length <= 1) {
      final controller = _imageScrollControllers[_firstColumn];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || controller == null || !controller.hasClients) return;
        final position = controller.position;
        controller.jumpTo(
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
    _goToPage(target ~/ _columns, immediate: true);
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
    _immersive.setSelectionActive(active);
  }

  void _openCatalog() =>
      _readerPanelKey.currentState?.open(ReaderPanelKind.catalog);

  void _showBookInfoDialog() {
    final vm = Get.find<NovelLibraryViewModel>();
    showDialog<void>(
      context: context,
      builder: (ctx) =>
          LibraryBookInfoDialog(metadata: widget.metadata, viewModel: vm),
    );
  }

  void _showReaderSettingsSheet() =>
      _readerPanelKey.currentState?.open(ReaderPanelKind.settings);

  void _showInBookSearch() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.search);

  Map<ReaderPanelKind, WidgetBuilder> _readerPanelBuilders() => {
    ReaderPanelKind.catalog: (context) => ReaderCatalogPanel(
      chapterTitles: () =>
          List.generate(_chapters.length, (index) => _chapterTitleAt(index)),
      currentChapterIndex: () => _selected,
      currentPage: () => _pageIndex + 1,
      pageCount: () => _screenCount,
      onChapterTap: (index) {
        if (index == _selected) return;
        _persistProgress();
        unawaited(_loadChapter(index));
      },
      annotationController: _annotationController,
      chapterTitle: _chapterTitleAt,
      paperColor: _readerBgColor,
      onClose: () => _readerPanelKey.currentState?.close(),
      onAnnotationJump: (annotation) async =>
          _annotationController.requestJump(annotation),
      onSearch: _searchBody,
      onSearchSelected: _selectSearchResult,
    ),
    ReaderPanelKind.notes: (context) => ReaderAnnotationPanel(
      controller: _annotationController,
      paperColor: _readerBgColor,
      onClose: () => _readerPanelKey.currentState?.close(),
      chapterTitle: _chapterTitleAt,
      onJump: (annotation) async =>
          _annotationController.requestJump(annotation),
    ),
    ReaderPanelKind.settings: (context) => ColoredBox(
      color: _readerBgColor,
      child: ReaderSettingsSheet(
        fontSize: _readerFontSize,
        lineHeightPixels: _readerLineHeight * _readerFontSize,
        paperColor: _readerBgColor,
        onFontSizeChanged: _setReaderFontSize,
        onLineHeightChanged: _setReaderLineHeight,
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
      title: widget.metadata.title,
      author: widget.metadata.author,
      coverPath: widget.metadata.coverPath,
      coverFromFile: false,
      paperColor: _readerBgColor,
      onBookInfo: () {
        _readerPanelKey.currentState?.close();
        _showBookInfoDialog();
      },
      actions: [
        ReaderMoreAction(
          icon: DrawIcon(StrokeIcons.list, size: appMetrics.iconSize24),
          label: '章节列表',
          onTap: _openCatalog,
        ),
        ReaderMoreAction(
          icon: DrawIcon(StrokeIcons.search, size: appMetrics.iconSize24),
          label: '搜索正文',
          onTap: _showInBookSearch,
        ),
        ReaderMoreAction(
          icon: _buildAnnotationButton(),
          label: '书签与批注',
          onTap: _showAnnotationPanel,
        ),
      ],
    ),
    ReaderPanelKind.search: (context) => ReaderSearchPanel(
      initialQuery: _searchQuery,
      history: _searchHistory,
      paperColor: _readerBgColor,
      onSearch: _searchBody,
      onSelected: (result) {
        _readerPanelKey.currentState?.close();
        _selectSearchResult(result);
      },
    ),
  };

  Future<void> _loadSearchHistory() async {
    final history = await ReaderSearchHistory.load(
      legacyKey:
          'novel_search_history:${widget.nodeId}:${widget.metadata.filePath}',
    );
    if (!mounted) return;
    setState(() {
      _searchHistory
        ..clear()
        ..addAll(history);
    });
  }

  Future<void> _saveSearchHistory(String keyword) async {
    final history = await ReaderSearchHistory.saveAndReturn([
      keyword,
      ..._searchHistory,
    ]);
    if (!mounted) return;
    setState(() {
      _searchHistory
        ..clear()
        ..addAll(history);
    });
  }

  Future<void> _jumpToSearchResult(int index) async {
    final result = _searchResults[index];
    final chapter = int.tryParse('${result['chapter_index'] ?? 0}') ?? 0;
    final position = int.tryParse('${result['position'] ?? 0}') ?? 0;
    setState(() => _activeSearchIndex = index);
    _setImmersive(false);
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

  /// 章节里的相对图片地址改走节点按需图片接口（新节点返回资源路径时生效）。
  String _rewriteChapterImages(String html) {
    final novelId = _rawNovelIdFor(widget.metadata.id);
    final version = int.tryParse('${widget.metadata.modifiedAt}');
    return rewriteRemoteChapterImageUrls(
      html,
      (src) =>
          _service.buildNodeNovelEpubImageUrl(
            nodeId: widget.nodeId,
            novelId: novelId,
            resource: src,
            cacheBuster: version,
          ) ??
          '',
    );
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
      AppFeedback.error('收藏操作失败: $e');
    }
  }

  /// 把当前章节位置写回节点（下次打开能续读）。
  Future<void> _persistProgress() {
    _progressSaveTimer?.cancel();
    if (_chapters.isEmpty || _chapterLoading) return Future<void>.value();
    final pageFraction = _mobilePageFraction();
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
      syncNovelReadingProgress(widget.metadata.id, progress);
    });
    return _progressWrites;
  }

  @override
  void dispose() {
    // 关页补存一次：用户往往读完直接退
    _persistProgress();
    _progressSaveTimer?.cancel();
    _paginationCoalesce.dispose();
    _immersive.dispose();
    _annotationWorker?.dispose();
    _annotationJumpWorker?.dispose();
    for (final notifier in _mobileSelectionNotifiers.values) {
      notifier.dispose();
    }
    _annotationController.onClose();
    _desktopReaderFocus.dispose();
    _resetImagePagination();
    _paginationGeneration++;
    _paginationProgress.dispose();
    _pageController.dispose();
    _wheelPager.reset();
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
      // 恢复到上次读到的章节；从全文搜索概览点入则直达命中章节。
      // 此前这里硬编码 _selected = 0，于是每次打开都从头开始（用户报的「没有阅读历史」）。
      final initialChapter = widget.initialChapterIndex;
      final resume = initialChapter == null
          ? _chapterIndexForProgress(chapters.length, widget.metadata.progress)
          : initialChapter.clamp(0, chapters.length - 1);
      setState(() {
        _chapters = chapters;
        _loading = false;
        _selected = resume;
        _furthestChapterReached = resume;
      });
      if (chapters.isNotEmpty) {
        final rawPosition =
            widget.metadata.progress.clamp(0.0, 1.0) * chapters.length;
        final pageFraction = initialChapter != null
            ? 0.0
            : resume == chapters.length - 1 && rawPosition >= chapters.length
            ? 1.0
            : rawPosition - resume;
        await _loadChapter(resume, pageFraction: pageFraction.clamp(0.0, 1.0));
        await _applyInitialSearchJump(resume);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
      // 打开书籍/章节目录失败时退出沉浸，防止停在无返回入口的错误页。
      _setImmersive(false);
    }
  }

  /// 从书库全文搜索概览点入：记录单条命中并滚动到对应位置。
  Future<void> _applyInitialSearchJump(int chapterIndex) async {
    if (!mounted || chapterIndex < 0 || chapterIndex >= _chapters.length) {
      return;
    }
    final keyword = widget.searchKeyword?.trim() ?? '';
    if (keyword.isEmpty) return;
    final position = widget.searchPosition ?? 0;
    final title = '${_chapters[chapterIndex]['title'] ?? ''}'.trim();
    setState(() {
      _searchQuery = keyword;
      _searchResults = [
        <String, dynamic>{
          'chapter_index': chapterIndex,
          'chapter_title': title,
          'snippet': '',
          'position': position,
          'result_index': 0,
        },
      ];
      _activeSearchIndex = 0;
    });
    if (position <= 0 || _selected != chapterIndex) return;
    final searchText = _readerSearchText(_chapterText);
    if (searchText.isEmpty) return;
    _pendingPageFraction = (position / searchText.runes.length).clamp(0.0, 1.0);
    _scheduleProgressSave();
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
    _annotationController.clearSelection();
    _resetImagePagination();
    setState(() {
      _selected = index;
      _furthestChapterReached = index > _furthestChapterReached
          ? index
          : _furthestChapterReached;
      _chapterLoading = true;
      _chapterError = null;
      _paginationKey = null;
      _paginationGeneration++;
      _paginationInProgress = false;
      _paginationPendingKey = null;
      _pageIndex = 0;
      _selectionActive = false;
      _pendingPageTarget = initialPage;
      _pendingPageFraction = pageFraction;
    });

    try {
      final content = await _service.fetchNodeChapterContent(
        nodeId: widget.nodeId,
        filePath: widget.metadata.filePath,
        chapterIndex: index,
      );
      if (!mounted || requestId != _chapterRequestId) return false;
      setState(() {
        _chapterText = _rewriteChapterImages(content);
        _chapterLoading = false;
      });
      return true;
    } catch (e) {
      if (!mounted || requestId != _chapterRequestId) return false;
      setState(() {
        _chapterText = '';
        _chapterError = e.toString();
        _chapterLoading = false;
      });
      // 报错时强制退出沉浸，否则移动端顶栏被隐藏、无法返回书库列表页。
      _setImmersive(false);
      return false;
    }
  }

  Widget _buildPagedReader(BuildContext context, BoxConstraints constraints) {
    final columns = ReaderMobileLayout.resolveColumns(
      isDesktop: _desktopLayout,
      width: constraints.maxWidth,
    );
    final contentPadding = _readerContentPadding(
      context,
      constraints,
      twoColumns: columns > 1,
    );
    if (constraints.hasBoundedWidth) {
      // 点按分区要以手势层实际宽度为准（对话框居中时窄于整窗）
      _readerGestureWidth = constraints.maxWidth;
    }
    final mobileSource = _mobileSourceFor(_chapterText);
    final hasImages = mobileSource.hasImages;
    const columnSpacing = 32.0;
    final width = constraints.maxWidth - contentPadding.horizontal;
    final height = constraints.maxHeight - contentPadding.vertical;
    final columnWidth = columns > 1
        ? (width - columnSpacing * (columns - 1)) / columns
        : width;
    final viewport = Size(
      columnWidth > 0 ? columnWidth : 0,
      height > 0 ? height : 0,
    );
    final textScaler = MediaQuery.textScalerOf(context);
    final textStyle = AppTextStyles.body(context).copyWith(
      fontSize: _readerFontSize,
      height: _readerLineHeight,
      color: AppReaderPaper.foregroundFor(_readerBgColor),
    );
    final source = mobileSource.source;
    final paginationKey = ReaderPaginationLayout(
      chapter: _selected,
      text: _chapterText,
      columns: columns,
      width: viewport.width,
      height: viewport.height,
      fontSize: _readerFontSize,
      lineHeight: _readerLineHeight,
      textScale: textScaler.scale(_readerFontSize),
      hasImages: hasImages,
    );
    final previousKey = _paginationKey;
    // 分页只在排版真正变化时做：旧实现在每次 build 都重排整章，
    // 于是「翻一页」= 重新切 2600 页，翻页卡顿就是这么来的。
    if (previousKey != paginationKey) {
      // 只有视口尺寸在连续变化（窗口拖动/贴靠动画等）时先不重排，
      // 等布局稳定后再统一算一次，避免每帧重复分页刷屏。
      final deferred = previousKey != null &&
          previousKey.sameLayoutAs(paginationKey) &&
          !_paginationInProgress &&
          !_paginationSettled;
      if (deferred) {
        _paginationCoalesce.schedule(() {
          _paginationSettled = true;
          if (mounted) setState(() {});
        });
      } else {
        _paginationSettled = false;
        if (source.length > ReaderPaginator.asyncPaginationThreshold) {
          if (_paginationPendingKey != paginationKey) {
            _startAsyncPagination(
              paginationKey,
              source: source,
              hasImages: hasImages,
              columns: columns,
              viewport: viewport,
              style: textStyle,
              scaler: textScaler,
            );
          }
          return _buildPaginationLoading(context);
        }
        final pages = ReaderLoadTiming.measurePagination(
          chapter: _selected,
          sourceLength: source.length,
          html: hasImages,
          async: false,
          run: () => hasImages
              ? ReaderPaginator.paginateHtmlWithOffsets(
                  html: source,
                  size: viewport,
                  style: textStyle,
                  scaler: textScaler,
                )
              : ReaderPaginator.paginateWithOffsets(
                  text: source,
                  size: viewport,
                  style: textStyle,
                  scaler: textScaler,
                ),
        );
        _syncPagination(
          paginationKey,
          pages,
          htmlPages: hasImages,
          columns: columns,
          async: false,
        );
      }
    } else if (_paginationInProgress) {
      return _buildPaginationLoading(context);
    }

    return NotificationListener<ReaderAnnotationPointerNotification>(
      onNotification: _handleAnnotationPointer,
      child: Listener(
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
              child: ReaderCurlPageView(
                key: _curlPageKey,
                controller: _pageController,
                enabled: _curlEnabled,
                pageColor: _readerBgColor,
                pageViewKey: const ValueKey<String>('remote-reader-pages'),
                physics: const ClampingScrollPhysics(),
                itemCount: _screenCount,
                onTurnStart: () {
                  _annotationController.clearSelection();
                  _handleReaderSelectionActiveChanged(false);
                },
                onUserSwipe: _immersive.pageTurned,
                canStartDrag: (pointer) =>
                    !_annotationPointers.contains(pointer) &&
                    !_pageDrag.selectionGesture &&
                    !_selectionActive,
                onPreviousChapter: _selected > 0
                    ? () {
                        _persistProgress();
                        _loadChapter(_selected - 1, initialPage: -1);
                      }
                    : null,
                onNextChapter: _selected < _chapters.length - 1
                    ? () {
                        _persistProgress();
                        _loadChapter(_selected + 1, initialPage: 0);
                      }
                    : null,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, screen) {
                  Widget buildColumn(int index) {
                    if (index < 0 || index >= _pages.length) {
                      return const SizedBox.shrink();
                    }
                    final page = _pages[index];
                    final baseOffset = _pageOffsets[index];
                    final columnPadding = columns > 1
                        ? EdgeInsets.only(
                            top: contentPadding.top,
                            bottom: contentPadding.bottom,
                          )
                        : contentPadding;
                    if (hasImages) {
                      final imageScrollController = _imageScrollControllerFor(
                        index,
                      );
                      _scheduleImagePageRestore(index, imageScrollController);
                      return KeyedSubtree(
                        key: ValueKey<String>(
                          'remote-reader-image-page-$index',
                        ),
                        child: _buildChapterContent(
                          context,
                          page,
                          contentPadding: columnPadding,
                          fontSize: _readerFontSize,
                          lineHeight: _readerLineHeight,
                          textColor: AppReaderPaper.foregroundFor(
                            _readerBgColor,
                          ),
                          scrollController: imageScrollController,
                          preserveWhitespace: true,
                          fullContent: _chapterText,
                          fullContentMap: () => _chapterMapFor(_chapterText),
                          annotations: _annotationController.forChapter(
                            _selected,
                          ),
                          annotationController: _annotationController,
                          chapterIndex: _selected,
                          chapterId: _chapterIdAt(_selected),
                          baseOffset: baseOffset,
                          selectionNotifier: _mobileSelectionNotifiers
                              .putIfAbsent(
                                index,
                                SelectionListenerNotifier.new,
                              ),
                          onSelectionChanged: _handleReaderSelectionChanged,
                          onSelectionActiveChanged:
                              _handleReaderSelectionActiveChanged,
                        ),
                      );
                    }
                    if (page.trim().isEmpty) {
                      return const Center(child: Text('正文为空'));
                    }
                    return buildRemoteChapterBody(
                      context,
                      page,
                      fontSize: _readerFontSize,
                      lineHeight: _readerLineHeight,
                      textColor: AppReaderPaper.foregroundFor(_readerBgColor),
                      textScaler: textScaler,
                      contentPadding: columnPadding,
                      alignTopLeft: true,
                      preserveWhitespace: true,
                      fullContent: _chapterText,
                      fullContentMap: () => _chapterMapFor(_chapterText),
                      annotations: _annotationController.forChapter(_selected),
                      annotationController: _annotationController,
                      chapterIndex: _selected,
                      chapterId: _chapterIdAt(_selected),
                      baseOffset: baseOffset,
                      onSelectionChanged: _handleReaderSelectionChanged,
                      onSelectionActiveChanged:
                          _handleReaderSelectionActiveChanged,
                    );
                  }

                  if (columns <= 1) return buildColumn(screen);
                  final first = screen * columns;
                  return Padding(
                    padding: EdgeInsets.only(
                      left: contentPadding.left,
                      right: contentPadding.right,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var column = 0; column < columns; column++) ...[
                          if (column > 0) const SizedBox(width: columnSpacing),
                          Expanded(child: buildColumn(first + column)),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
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

  void _showReaderMoreSheet() =>
      _readerPanelKey.currentState?.show(ReaderPanelKind.more);

  Widget _buildDesktopReader(BuildContext context, AppSemantic s) {
    return Obx(() {
      final immersive = _isImmersive.value && !_hasReaderError;
      return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: Container(
                color: _readerBgColor,
                child: ReaderCenterTapRegion(
                  onTap: () {
                    if (!_hasReaderError) _setImmersive(!immersive);
                  },
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : _error != null
                            ? _buildReaderErrorView('加载失败: $_error')
                            : _chapterLoading
                            ? const Center(child: CircularProgressIndicator())
                            : _chapterError != null
                            ? _buildReaderErrorView('加载章节失败: $_chapterError')
                            : LayoutBuilder(
                                builder: (context, constraints) =>
                                    _buildPagedReader(context, constraints),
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
              ),
            ),
            ReaderImmersiveOverlay(
              visible: !immersive,
              top: SafeArea(
                bottom: false,
                child: ReaderTopBar(
                  title: widget.metadata.title,
                  backgroundColor: _readerBgColor,
                  isBookmarked: _isFavorite,
                onBackPressed: _closeReader,
                hideFavorite: widget.floatingWindow,
                  onBookmarkPressed: _toggleFavorite,
                onFloatWindowPressed: _floatingWindowSupported
                    ? _openFloatingWindow
                    : null,
                  onMorePressed: _showReaderMoreSheet,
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
                            onPressed: () => _turnPage(-1),
                            icon: DrawIcon(StrokeIcons.chevronLeft),
                          ),
                          Expanded(
                            child: LinearProgressIndicator(
                              key: const ValueKey<String>('reader-progress'),
                              value: _chapters.isEmpty
                                  ? 0
                                  : ((_selected + _mobilePageFraction()) /
                                            _chapters.length)
                                        .clamp(0.0, 1.0),
                              minHeight: scaleW(3),
                            ),
                          ),
                          SizedBox(width: AppTheme.metrics.kSpace12),
                          Text(
                            '${_pageIndex + 1}/$_screenCount',
                          key: const ValueKey<String>('reader-page-indicator'),
                            style: AppTextStyles.caption(context),
                          ),
                          SizedBox(width: AppTheme.metrics.kSpace12),
                          IconButton(
                            tooltip: '下一页',
                            onPressed: () => _turnPage(1),
                            icon: DrawIcon(StrokeIcons.chevronRight),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ReaderBottomBar(
                    backgroundColor: _readerBgColor,
                    selectedIndex: ReaderPanelHost.selectedIndexFor(
                      _activePanel,
                    ),
                    onCatalogPressed: _openCatalog,
                    onNotesPressed: _showAnnotationPanel,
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
    });
  }

  @override
  Widget build(BuildContext context) =>
      ScreenWakeLockScope(child: _buildReader(context));

  Widget _buildReader(BuildContext context) {
    // ★ 本页自己画顶栏/底栏覆盖层，不走 ScreenChrome 的 appBar/bottomNavigationBar：
    // 沉浸模式需要"滑动隐藏 + 动画"，而 Scaffold 的 appBar/bottomNav 一旦换 widget
    // 高度就会跳变，做不出平滑滑动。本地阅读器 nl_reader_page 也是这么做的，
    // 两边观感才能一致。
    return ReaderPaperTheme(
      paperColor: _readerBgColor,
      child: Focus(
        focusNode: _desktopReaderFocus,
        autofocus: true,
        onKeyEvent: (node, event) => _handleDesktopKeyEvent(event),
      child: Builder(
        builder: (context) => Obx(
          () => ReaderImmersiveSystemUi(
            immersive: _isImmersive.value && !_hasReaderError,
            child: ScreenChrome(
              data: const ScreenChromeData(enableMobileImmersiveMode: true),
              child: Scaffold(
                key: _scaffoldKey,
                backgroundColor: _readerBgColor,
                body: Obx(() {
                  final isImmersive = _isImmersive.value && !_hasReaderError;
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
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : _error != null
                                ? _buildReaderErrorView('加载失败: $_error')
                                : _chapterLoading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : _chapterError != null
                                ? _buildReaderErrorView(
                                    '加载章节失败: $_chapterError',
                                  )
                                : Container(
                                    color: _readerBgColor,
                                    child: _buildPagedReader(
                                      context,
                                      constraints,
                                    ),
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
                                offset: isImmersive
                                    ? const Offset(0, -1)
                                    : Offset.zero,
                                child: AnimatedOpacity(
                                  opacity: isImmersive ? 0 : 1,
                                  duration: _kOverlayAnim,
                                  curve: _kOverlayCurve,
                                  child: SafeArea(
                                    bottom: false,
                                    child: ReaderTopBar(
                                      backgroundColor: _readerBgColor,
                                      isBookmarked: _isFavorite,
                                        onBackPressed: _closeReader,
                                        hideFavorite: widget.floatingWindow,
                                      onBookmarkPressed: _toggleFavorite,
                                        onFloatWindowPressed:
                                            _floatingWindowSupported
                                            ? _openFloatingWindow
                                            : null,
                                      onMorePressed: _showReaderMoreSheet,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),

                          if (_activeSearchIndex >= 0 &&
                              _searchResults.isNotEmpty)
                            Positioned(
                              right: AppTheme.metrics.kSpace12,
                              top: MediaQuery.sizeOf(context).height * 0.42,
                              child: _buildSearchNavigator(s2),
                            ),

                          if (_pages.isNotEmpty && isImmersive)
                            ReaderPageIndicator(
                              page: _pageIndex + 1,
                              pageCount: _screenCount,
                              safeBottom: MediaQuery.paddingOf(context).bottom,
                              safeLeft: MediaQuery.paddingOf(context).left,
                              fontSize: appMetrics.fontSize12,
                              color: AppReaderPaper.foregroundFor(
                                _readerBgColor,
                              ),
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
                                offset: isImmersive
                                    ? const Offset(0, 1)
                                    : Offset.zero,
                                child: AnimatedOpacity(
                                  opacity: isImmersive ? 0 : 1,
                                  duration: _kOverlayAnim,
                                  curve: _kOverlayCurve,
                                  child: ReaderBottomBar(
                                    backgroundColor: _readerBgColor,
                                    selectedIndex:
                                        ReaderPanelHost.selectedIndexFor(
                                          _activePanel,
                                        ),
                                    onCatalogPressed: _openCatalog,
                                    onNotesPressed: _showAnnotationPanel,
                                    onSettingsPressed:
                                        _showReaderSettingsSheet,
                                  ),
                                ),
                              ),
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
                    },
                  );
                }),
              ),
            ),
          ),
        ),
      ),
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

String _readerSearchText(String html) {
  return _readerDecodeEntities(
    html.replaceAll(RegExp(r'<[^>]+>', dotAll: true), ''),
  );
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
  String? fullContent,
  ReaderHtmlTextMap Function()? fullContentMap,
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

  final scrollView = SingleChildScrollView(
    controller: scrollController,
    padding: contentPadding,
    child: buildRemoteChapterBody(
      context,
      source,
      fontSize: fontSize,
      lineHeight: lineHeight,
      textColor: textColor,
      textScaler: textScaler,
      preserveWhitespace: preserveWhitespace,
      fullContent: fullContent,
      fullContentMap: fullContentMap,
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
