library;

/// Manga 漫画阅读器页面
///
/// 支持纵向滚动阅读，图片逐张加载
/// 桌面宽屏的顶部栏由外壳统一渲染；移动端/窄窗由页面内部 Stack 覆盖层自绘顶底栏，
/// 支持沉浸模式（点击切换）

import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/dialogs/node_directory_picker.dart';
import 'package:slime_works/components/dialogs/node_media_folder_picker.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/manga_download_service.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/manga/components/image_viewer/manga_image_viewer_page.dart';
import 'package:slime_works/pages/manga/components/manga_image_view.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/view_models/manga_reader_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/pages/manga/reader/manga_reader_skeleton.dart';

part 'manga_reader_widgets.dart';

/// 阅读器顶底栏深色背景色（与漫画黑色背景协调）
// 已改为使用主题色，去除硬编码暗色

class MangaReaderScreen extends BasePage<MangaReaderViewModel> {
  const MangaReaderScreen({
    super.key,
    required this.comicId,
    required this.epsOrder,
    this.epsTitle = '',
  });

  final String comicId;
  final int epsOrder;
  final String epsTitle;

  @override
  State<MangaReaderScreen> createState() => _MangaReaderScreenState();
}

class _MangaReaderScreenState
    extends BasePageState<MangaReaderViewModel, MangaReaderScreen> {
  final ScrollController _scrollController = ScrollController();

  /// 本地沉浸模式状态（替代全局 DesktopScreenProvider.mobileImmersiveMode）
  final RxBool _isImmersive = false.obs;

  /// 自动沉浸定时 Timer（定时进入）
  Timer? _autoImmersiveTimer;

  /// 防止底部弹层重复弹出
  bool _isBottomSheetOpen = false;

  /// 记录上次 scroll 位置，用于计算偏移距离
  double _lastScrollPixels = 0;

  /// 向下累计滚动距离（进入沉浸）
  double _scrollDownAccum = 0;

  /// 向上累计滚动距离（退出沉浸）
  double _scrollUpAccum = 0;

  /// 历导当前章节已加载图片的高度缓存，防止 ListView 回收 Widget 后高度抖动
  final Map<int, double> _pageHeights = {};

  /// 章节加载失败的轻提示监听
  ///
  /// 阅读器故意不走 BasePage 的 errorMessage 通道（见 MangaReaderViewModel.readerError），
  /// 免得一报错就被基类清掉状态，所以 toast 也得自己接。
  Worker? _errorToastWorker;

  /// 桌面宽屏沉浸时同步隐藏外壳顶栏/侧栏，退出或离开页面时恢复
  Worker? _shellImmersiveWorker;
  bool? _previousDesktopImmersive;
  bool _shellImmersiveApplied = false;

  static const double _kImmersiveScrollThreshold = 100;
  static const double _kExitImmersiveScrollUp = 60;

  /// 顶底覆盖层进出场时长：走反馈档，点击后必须跟手
  static const Duration _kOverlayAnim = AppMotion.fast;

  @override
  void initState() {
    super.initState();
    _shellImmersiveWorker = ever<bool>(_isImmersive, _applyShellImmersive);
  }

  void _handleBack() {
    _isImmersive.value = false;
    if (context.canPop()) {
      context.pop();
      return;
    }
    MangaComicDetailRoute(comicId: widget.comicId).go(context);
  }

  /// 桌面宽屏的顶栏由外壳统一渲染；进入沉浸时同步隐藏外壳顶栏/侧栏，
  /// 避免页面自己的顶栏移除后顶栏无法隐藏。
  void _applyShellImmersive(bool immersive) {
    if (useLocalScreenChrome()) return;
    if (!getIt.isRegistered<DesktopScreenProvider>()) return;
    final provider = getIt<DesktopScreenProvider>();
    if (!immersive) {
      _restoreShellImmersive();
      return;
    }
    if (_shellImmersiveApplied) return;
    _previousDesktopImmersive = provider.desktopImmersiveMode.value;
    _shellImmersiveApplied = true;
    provider.desktopImmersiveMode.value = true;
  }

  void _restoreShellImmersive() {
    if (!_shellImmersiveApplied) return;
    _shellImmersiveApplied = false;
    final previous = _previousDesktopImmersive ?? false;
    _previousDesktopImmersive = null;
    if (!getIt.isRegistered<DesktopScreenProvider>()) return;
    getIt<DesktopScreenProvider>().desktopImmersiveMode.value = previous;
  }

  @override
  MangaReaderViewModel createViewModel() => MangaReaderViewModel();

  @override
  bool get showAppBar => false;

  @override
  Future<void> onPageInit() async {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    // 先挂监听再加载：首话就失败也要有提示，不能等加载回来才接上
    _errorToastWorker = ever<String?>(viewModel.readerError, (message) {
      if (message != null && mounted) AppFeedback.error(message);
    });
    await viewModel.loadPages(widget.comicId, widget.epsOrder);
    _scrollController.addListener(_onScroll);
    _scheduleAutoImmersive();
  }

  /// 根据设置启动自动沉浸定时器
  void _scheduleAutoImmersive() {
    _autoImmersiveTimer?.cancel();
    final secs = viewModel.autoImmersiveSeconds.value;
    if (secs <= 0) return;
    _autoImmersiveTimer = Timer(Duration(seconds: secs), () {
      if (mounted && !_isImmersive.value) {
        _isImmersive.value = true;
      }
    });
  }

  @override
  void dispose() {
    _shellImmersiveWorker?.dispose();
    _restoreShellImmersive();
    _isImmersive.close();
    _errorToastWorker?.dispose();
    _autoImmersiveTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollController.dispose();
    super.dispose();
  }

  /// 滚动到底部附近时触发加载更多
  void _onScroll() {
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      viewModel.loadMore();
    }
    final firstVisible = (pos.pixels / 600).floor();
    viewModel.prefetchAhead(firstVisible + 1);

    // 向下累积 100px → 进入沉浸；向上累积 60px → 退出沉浸
    if (viewModel.autoImmersiveOnScrollDown.value) {
      final delta = pos.pixels - _lastScrollPixels;
      if (delta > 0) {
        // 向下
        _scrollUpAccum = 0;
        _scrollDownAccum += delta;
        if (_scrollDownAccum >= _kImmersiveScrollThreshold &&
            !_isImmersive.value) {
          _scrollDownAccum = 0;
          _isImmersive.value = true;
        }
      } else if (delta < 0) {
        // 向上
        _scrollDownAccum = 0;
        _scrollUpAccum += (-delta);
        if (_scrollUpAccum >= _kExitImmersiveScrollUp && _isImmersive.value) {
          _scrollUpAccum = 0;
          _isImmersive.value = false;
        }
      }
    }
    _lastScrollPixels = pos.pixels;
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) => MangaReaderSkeleton(
    epsTitle: widget.epsTitle.isNotEmpty
        ? widget.epsTitle
        : '第 ${widget.epsOrder} 话',
  );

  @override
  Widget buildContent(BuildContext context) {
    final String epsTitle = widget.epsTitle.isNotEmpty
        ? widget.epsTitle
        : '第 ${widget.epsOrder} 话';
    // 阅读舞台与顶底栏是恒深/恒白的媒体 chrome，不随明暗反转
    final s = AppSemantic.of(context);
    final useLocalChrome = useLocalScreenChrome();

    return ScreenChrome(
      // 桌面宽屏把章节标题/返回/更多交给全局顶栏，避免与页面自绘顶栏叠成两层；
      // 移动端/窄窗由页面自己绘制可跟随沉浸模式滑动的顶栏，外壳不再补 AppBar。
      data: ScreenChromeData(
        title: epsTitle,
        leading: IconButton(
          key: const ValueKey('manga-reader-back'),
          tooltip: '返回',
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: _handleBack,
        ),
        actions: [
          IconButton(
            key: const ValueKey('manga-reader-more'),
            tooltip: '更多',
            icon: DrawIcon(StrokeIcons.moreHoriz),
            onPressed: () => _showMoreMenu(context),
          ),
        ],
        enableMobileImmersiveMode: true,
      ),
      child: ColoredBox(
        color: s.mediaStage,
        child: Stack(
          children: [
            // 内容区：点击切换沉浸模式
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _isImmersive.value = !_isImmersive.value,
              child: Obx(() {
                if (viewModel.readerError.value != null) return _buildErrorView(context);
                return _buildReaderView(context);
              }),
            ),

            // 顶部 AppBar 覆盖层（仅移动端/窄窗：返回 + 章节标题 + 更多）
            if (useLocalChrome) _buildLocalTopBar(context, epsTitle, s),

            // 底部 BottomBar 覆盖层（章节导航）
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Obx(() {
                final isImmersive = _isImmersive.value;
                if (viewModel.epsList.isEmpty) return const SizedBox.shrink();
                return IgnorePointer(
                  ignoring: isImmersive,
                  child: AnimatedSlide(
                    duration: _kOverlayAnim,
                    curve: AppMotion.decelerate,
                    offset: isImmersive ? const Offset(0, 1) : Offset.zero,
                    child: ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: AppGlass.blurMedium,
                          sigmaY: AppGlass.blurMedium,
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            // 覆盖层压在漫画画面之上：白色磨砂 + 深色字是固定搭配，
                            // 跟着主题翻转会在浅色档糊成一片，所以这里不取语义色。
                            color: s.onMedia.withValues(alpha: 0.62),
                            border: Border(
                              top: BorderSide(
                                color: s.onMedia.withValues(alpha: 0.4),
                                width: scaleW(0.5),
                              ),
                            ),
                          ),
                          child: SafeArea(
                            top: false,
                            child: Obx(
                              () => _ReaderBottomBar(
                                currentEps: viewModel.currentEpsOrder,
                                totalEps: viewModel.epsList.length,
                                onEpsTap: () => _showEpsSheet(context),
                                onSettingsTap: () => _showSettingsSheet(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  /// 移动端/窄窗自绘顶栏：返回 + 章节标题 + 更多，跟随沉浸模式上滑隐藏
  Widget _buildLocalTopBar(BuildContext context, String epsTitle, AppSemantic s) {
    return Positioned(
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
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: AppGlass.blurMedium,
                  sigmaY: AppGlass.blurMedium,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    // 覆盖层压在漫画画面之上：白色磨砂 + 深色字是固定搭配，
                    // 跟着主题翻转会在浅色档糊成一片，所以这里不取语义色。
                    color: s.onMedia.withValues(alpha: 0.62),
                    border: Border(
                      bottom: BorderSide(
                        color: s.onMedia.withValues(alpha: 0.4),
                        width: scaleW(0.5),
                      ),
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                      height: AppTheme.metrics.kSpace48,
                      child: AppBar(
                        primary: false,
                        toolbarHeight: AppTheme.metrics.kSpace48,
                        backgroundColor: Colors.transparent,
                        elevation: 0,
                        foregroundColor: s.onMediaInk.withValues(alpha: .87),
                        leading: IconButton(
                          key: const ValueKey('manga-reader-local-back'),
                          tooltip: '返回',
                          icon: DrawIcon(StrokeIcons.arrowBackIosNew,
                            size: AppTheme.metrics.iconSize20,
                          ),
                          onPressed: _handleBack,
                          color: s.onMediaInk.withValues(alpha: .87),
                        ),
                        centerTitle: true,
                        title: Text(
                          epsTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // 标题深色字固定配白色磨砂底，只补字族与字号档
                          style: AppTextStyles.role(
                            context,
                            fontSize: AppTheme.metrics.fontSize15,
                            color: s.onMediaInk.withValues(alpha: .87),
                            weight: FontWeight.w600,
                          ),
                        ),
                        actions: [
                          IconButton(
                            key: const ValueKey('manga-reader-local-more'),
                            tooltip: '更多',
                            icon: DrawIcon(StrokeIcons.moreHoriz,
                              size: AppTheme.metrics.iconSize22,
                            ),
                            onPressed: () => _showMoreMenu(context),
                            color: s.onMediaInk.withValues(alpha: .87),
                          ),
                        ],
                        actionsPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  void _showMoreMenu(BuildContext context) {
    if (_isBottomSheetOpen) return;
    _isBottomSheetOpen = true;
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: AppTheme.metrics.radius16.topLeft,
        ),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: DrawIcon(StrokeIcons.download),
              title: const Text('下载'),
              subtitle: Text(
                '选择章节下载',
                style: AppTextStyles.caption(ctx),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                // 释放菜单弹层占用的标志位，否则下载弹层会被同一把锁拦住
                _isBottomSheetOpen = false;
                _showDownloadSheet(context);
              },
            ),
            if (PlatformUtil.isDesktop)
              ListTile(
                leading: DrawIcon(StrokeIcons.saveAlt),
                title: const Text('离线保存到媒体库'),
                subtitle: Text(
                  '保存所有已加载图片',
                  style: AppTextStyles.caption(ctx),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  AppFeedback.info('待实现：保存到媒体库');
                },
              ),
            SizedBox(height: AppTheme.metrics.kSpace8),
          ],
        ),
      ),
    ).whenComplete(() => _isBottomSheetOpen = false);
  }

  void _showDownloadSheet(BuildContext context) {
    if (_isBottomSheetOpen) return;
    _isBottomSheetOpen = true;
    if (viewModel.epsList.isEmpty) {
      _isBottomSheetOpen = false;
      return;
    }

    // 如果 comic 还没拉到就先等待，或用空对象占位（id/title/thumb 从 service 缓存取）
    Future<MangaComic?> getComic() async {
      if (viewModel.comic != null) return viewModel.comic;
      try {
        final c = await getIt<MangaService>().getComicDetail(widget.comicId);
        viewModel.comic = c;
        return c;
      } catch (_) {
        return null;
      }
    }

    // 提前捕获 context 相关对象，避免跨异步间隙使用 BuildContext
    final ctx = context;

    getComic().then((comic) {
      if (!mounted) {
        _isBottomSheetOpen = false;
        return;
      }
      if (comic == null) {
        _isBottomSheetOpen = false;
        AppFeedback.error('获取漫画信息失败，请重试');
        return;
      }
      final dl = getIt<MangaDownloadService>();
      final selected = <int>{};

      // 下载目标：local（本机）/ node（推送到节点媒体库）
      String destMode = 'local';
      NodeEndpoint? pickedNode;
      String? nodeTargetDir;
      String? nodeBaseFolderId;
      String? nodeFolderLabel;

      // ignore: use_build_context_synchronously
      showModalBottomSheet(
        // ignore: use_build_context_synchronously
        context: ctx,
        useRootNavigator: true,
        isScrollControlled: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: AppTheme.metrics.radius16.topLeft,
          ),
        ),
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx2, setSheetState) {
              final s = AppSemantic.of(ctx2);
              final m = AppTheme.metrics;
              // 选择节点：列出已启用节点，选中后清空目录选择
              Future<void> pickNode() async {
                final nodes = getIt<NodeSettingsService>();
                final node = await showModalBottomSheet<NodeEndpoint>(
                  context: ctx2,
                  useRootNavigator: true,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (sheetCtx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            m.kSpace16,
                            m.kSpace4,
                            m.kSpace16,
                            m.kSpace8,
                          ),
                          child: Text(
                            '选择节点',
                            style: AppTextStyles.sectionTitle(sheetCtx),
                          ),
                        ),
                        if (nodes.enabledRemoteNodes.isEmpty)
                          const ListTile(title: Text('暂无已启用的节点'))
                        else
                          // 节点多时内部滚动，避免超出弹层高度溢出
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.of(sheetCtx).size.height * 0.6,
                            ),
                            child: ListView(
                              shrinkWrap: true,
                              children: [
                                ...nodes.enabledRemoteNodes.map(
                                  (n) => ListTile(
                                    leading: DrawIcon(StrokeIcons.deviceHub),
                                    title: Text(
                                      n.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      n.effectiveApiBaseUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption(sheetCtx),
                                    ),
                                    trailing: n.id == pickedNode?.id
                                        ? DrawIcon(
                                            StrokeIcons.check,
                                            size: m.iconSize18,
                                            color: s.accent,
                                          )
                                        : null,
                                    onTap: () =>
                                        Navigator.of(sheetCtx).pop(n),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        SizedBox(height: AppTheme.metrics.kSpace8),
                      ],
                    ),
                  ),
                );
                if (node != null) {
                  setSheetState(() {
                    pickedNode = node;
                    nodeTargetDir = null;
                    nodeBaseFolderId = null;
                    nodeFolderLabel = null;
                  });
                }
              }

              // 选择节点目录：复用媒体库导入的目录浏览器，逐层进入后确认目标目录
              Future<void> pickFolder() async {
                if (pickedNode == null) return;
                final nodes = getIt<NodeSettingsService>();
                final node = pickedNode!;
                // 尽量从媒体库根目录开始浏览，解析失败则从节点根开始
                String initial = '/';
                try {
                  final root = await nodes.resolveNodeUploadTarget(
                    nodeId: node.id,
                    folderId: '',
                  );
                  if (root.targetDir.isNotEmpty) {
                    initial = root.targetDir;
                  } else if (root.candidates.isNotEmpty) {
                    initial = root.candidates.first;
                  }
                } catch (_) {
                  // 拿不到库根就从节点根目录开始浏览
                }
                final dir = await showDialog<String>(
                  // ignore: use_build_context_synchronously
                  context: ctx2,
                  builder: (_) => NodeDirectoryPicker(
                    nodeId: node.id,
                    nodeSettingsService: nodes,
                    initialPath: initial,
                  ),
                );
                if (dir == null || dir.isEmpty) return;
                setSheetState(() {
                  nodeTargetDir = dir;
                });
              }

              // 选择导入归位的媒体库文件夹（可选）：逐层浏览节点媒体库文件夹树
              Future<void> pickMediaFolder() async {
                if (pickedNode == null) return;
                final nodes = getIt<NodeSettingsService>();
                // ignore: use_build_context_synchronously
                final folder = await showDialog<(String, String)>(
                  context: ctx2,
                  builder: (_) => NodeMediaFolderPicker(
                    nodeId: pickedNode!.id,
                    nodeSettingsService: nodes,
                  ),
                );
                if (folder == null) return;
                setSheetState(() {
                  nodeBaseFolderId = folder.$1.isEmpty ? null : folder.$1;
                  nodeFolderLabel = folder.$2;
                });
              }

            return DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.6,
                maxChildSize: 0.9,
                builder: (_, controller) {
                  return Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          m.kSpace16,
                          m.kSpace12,
                          m.kSpace16,
                          0,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '选择下载章节',
                              style: AppTextStyles.sectionTitle(ctx2),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () {
                                setSheetState(() {
                                  if (selected.length ==
                                      viewModel.epsList.length) {
                                    selected.clear();
                                  } else {
                                    selected.addAll(
                                      viewModel.epsList.map((e) => e.order),
                                    );
                                  }
                                });
                              },
                              child: Text(
                                selected.length == viewModel.epsList.length
                                    ? '取消全选'
                                    : '全选',
                              ),
                            ),
                          ],
                        ),
                      ),
                      // 下载目标：本机 / 节点
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          m.kSpace16,
                          m.kSpace8,
                          m.kSpace16,
                          0,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '下载到',
                              style: AppTextStyles.role(
                                ctx2,
                                fontSize: m.fontSize12,
                                color: s.textSecondary,
                              ),
                            ),
                            SizedBox(width: m.kSpace12),
                            ChoiceChip(
                              label: const Text('本机'),
                              visualDensity: VisualDensity.compact,
                              selected: destMode == 'local',
                              onSelected: (_) =>
                                  setSheetState(() => destMode = 'local'),
                            ),
                            SizedBox(width: m.kSpace8),
                            ChoiceChip(
                              label: const Text('节点'),
                              visualDensity: VisualDensity.compact,
                              selected: destMode == 'node',
                              onSelected: (_) =>
                                  setSheetState(() => destMode = 'node'),
                            ),
                          ],
                        ),
                      ),
                      if (destMode == 'node') ...[
                        // 节点选择行
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            m.kSpace16,
                            m.kSpace8,
                            m.kSpace16,
                            0,
                          ),
                          child: InkWell(
                            borderRadius: m.radius8,
                            onTap: pickNode,
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: m.kSpace12,
                                vertical: m.kSpace8,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '节点',
                                    style: AppTextStyles.role(
                                      ctx2,
                                      fontSize: m.fontSize12,
                                      color: s.textSecondary,
                                    ),
                                  ),
                                  SizedBox(width: m.kSpace12),
                                  Expanded(
                                    child: Text(
                                      pickedNode?.name ?? '选择节点',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.role(
                                        ctx2,
                                        fontSize: m.fontSize13,
                                        color: pickedNode == null
                                            ? s.accentText
                                            : s.textPrimary,
                                      ),
                                    ),
                                  ),
                                  DrawIcon(
                                    StrokeIcons.chevronRight,
                                    size: m.iconSize16,
                                    color: s.textTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // 目标目录行
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            m.kSpace16,
                            m.kSpace4,
                            m.kSpace16,
                            0,
                          ),
                          child: InkWell(
                            borderRadius: m.radius8,
                            onTap: pickFolder,
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: m.kSpace12,
                                vertical: m.kSpace8,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '目标目录',
                                    style: AppTextStyles.role(
                                      ctx2,
                                      fontSize: m.fontSize12,
                                      color: s.textSecondary,
                                    ),
                                  ),
                                  SizedBox(width: m.kSpace12),
                                  Expanded(
                                    child: Text(
                                      nodeTargetDir ?? '选择目录',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.role(
                                        ctx2,
                                        fontSize: m.fontSize13,
                                        color: nodeTargetDir == null
                                            ? s.accentText
                                            : s.textPrimary,
                                      ),
                                    ),
                                  ),
                                  DrawIcon(
                                    StrokeIcons.chevronRight,
                                    size: m.iconSize16,
                                    color: s.textTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // 归入的媒体库文件夹行（可选）
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            m.kSpace16,
                            m.kSpace4,
                            m.kSpace16,
                            0,
                          ),
                          child: InkWell(
                            borderRadius: m.radius8,
                            onTap: pickMediaFolder,
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: m.kSpace12,
                                vertical: m.kSpace8,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '归入文件夹',
                                    style: AppTextStyles.role(
                                      ctx2,
                                      fontSize: m.fontSize12,
                                      color: s.textSecondary,
                                    ),
                                  ),
                                  SizedBox(width: m.kSpace12),
                                  Expanded(
                                    child: Text(
                                      nodeFolderLabel ?? '媒体库根目录（可选）',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.role(
                                        ctx2,
                                        fontSize: m.fontSize13,
                                        color: nodeFolderLabel == null
                                            ? s.accentText
                                            : s.textPrimary,
                                      ),
                                    ),
                                  ),
                                  DrawIcon(
                                    StrokeIcons.chevronRight,
                                    size: m.iconSize16,
                                    color: s.textTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                      Expanded(
                        child: GridView.builder(
                          controller: controller,
                          padding: EdgeInsets.all(m.kSpace12),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 4,
                                mainAxisSpacing: m.kSpace8,
                                crossAxisSpacing: m.kSpace8,
                                childAspectRatio: 2.5,
                              ),
                          itemCount: viewModel.epsList.length,
                          itemBuilder: (_, i) {
                            final ep = viewModel.epsList[i];
                            final info =
                                dl.entries[comic.id]?.episodes[ep.order];
                            final isDownloaded = info?.isCompleted == true;
                            final isSelected = selected.contains(ep.order);
                            return GestureDetector(
                              onTap: () => setSheetState(() {
                                if (isDownloaded) return;
                                if (isSelected) {
                                  selected.remove(ep.order);
                                } else {
                                  selected.add(ep.order);
                                }
                              }),
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isDownloaded
                                      ? s.success.container
                                      : isSelected
                                      ? s.accentContainer
                                      : s.surfaceSunken,
                                  borderRadius: m.radius6,
                                  border: isSelected
                                      ? Border.all(
                                          color: s.accent,
                                          width: scaleW(1.5),
                                        )
                                      : null,
                                ),
                                // 格子高宽比固定，字号滑杆拉高时靠 scaleDown 收进去，
                                // 不让章节号顶破这一格。
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${ep.order}',
                                    maxLines: 1,
                                    style: AppTextStyles.role(
                                      ctx2,
                                      fontSize: m.fontSize11,
                                      color: isDownloaded
                                          ? s.success.color
                                          : s.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          m.kSpace16,
                          m.kSpace8,
                          m.kSpace16,
                          m.kSpace16,
                        ),
                        child: SafeArea(
                          top: false,
                          child: SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed:
                                  selected.isEmpty ||
                                      (destMode == 'node' &&
                                          (pickedNode == null ||
                                              nodeTargetDir == null))
                                  ? null
                                  : () {
                                      Navigator.of(ctx).pop();
                                      final eps = viewModel.epsList
                                          .where(
                                            (e) => selected.contains(e.order),
                                          )
                                          .toList();
                                      if (destMode == 'node') {
                                        _startNodePush(
                                          context,
                                          dl,
                                          comic,
                                          eps,
                                          pickedNode!.id,
                                          nodeTargetDir!,
                                          nodeBaseFolderId,
                                        );
                                      } else {
                                        dl.downloadEpsMultiple(comic, eps);
                                      }
                                    },
                              child: Text(
                                destMode == 'node'
                                    ? '下载并推送 ${selected.isEmpty ? '' : selected.length} 章'
                                    : '下载 ${selected.isEmpty ? '' : selected.length} 章',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      ).whenComplete(() => _isBottomSheetOpen = false);
    });
  }

  /// 下载章节并推送到节点：先弹常驻进度对话框，推送完成后关闭并汇总结果。
  void _startNodePush(
    BuildContext screenContext,
    MangaDownloadService dl,
    MangaComic comic,
    List<MangaEps> eps,
    String nodeId,
    String targetDir,
    String? baseFolderId,
  ) {
    final navigator = Navigator.of(screenContext, rootNavigator: true);
    showDialog(
      context: screenContext,
      barrierDismissible: false,
      builder: (dialogCtx) => Obx(() {
        final s = AppSemantic.of(dialogCtx);
        final m = AppTheme.metrics;
        return AlertDialog(
          title: const Text('下载并推送到节点'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dl.nodePushStage.value.isEmpty
                    ? '准备中...'
                    : dl.nodePushStage.value,
                style: AppTextStyles.body(dialogCtx),
              ),
              SizedBox(height: m.kSpace12),
              LinearProgressIndicator(
                value: dl.nodePushTotal.value > 0
                    ? (dl.nodePushDone.value / dl.nodePushTotal.value)
                        .clamp(0.0, 1.0)
                        .toDouble()
                    : null,
              ),
              SizedBox(height: m.kSpace8),
              Text(
                '${dl.nodePushDone.value}/${dl.nodePushTotal.value}',
                style: AppTextStyles.role(
                  dialogCtx,
                  fontSize: m.fontSize11,
                  color: s.textSecondary,
                ),
              ),
            ],
          ),
        );
      }),
    );
    dl
        .downloadEpsToNode(
          comic,
          eps,
          nodeId: nodeId,
          targetDir: targetDir,
          baseFolderId: baseFolderId,
        )
        .then((result) {
          if (navigator.canPop()) navigator.pop();
          if (!mounted) return;
          final msg = result.fail == 0
              ? '成功推送 ${result.success} 章到节点'
              : '推送完成：成功 ${result.success} 章，失败 ${result.fail} 章';
          result.fail == 0 ? AppFeedback.success(msg) : AppFeedback.warning(msg);
        });
  }

  void _showSettingsSheet(BuildContext context) {
    if (_isBottomSheetOpen) return;
    _isBottomSheetOpen = true;
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: AppTheme.metrics.radius16.topLeft,
        ),
      ),
      builder: (ctx) => _ReaderSettingsSheet(viewModel: viewModel),
    ).whenComplete(() => _isBottomSheetOpen = false);
  }

  /// 显示章节列表底部弹窗
  void _showEpsSheet(BuildContext context) {
    if (_isBottomSheetOpen) return;
    _isBottomSheetOpen = true;
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: AppTheme.metrics.radius16.topLeft,
        ),
      ),
      builder: (ctx) {
        final s = AppSemantic.of(ctx);
        final m = AppTheme.metrics;
        return SafeArea(
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.symmetric(vertical: m.kSpace12),
                child: Text('章节列表', style: AppTextStyles.sectionTitle(ctx)),
              ),
              Expanded(
                child: Obx(
                  () => GridView.builder(
                    padding: EdgeInsets.all(m.kSpace12),
                    gridDelegate:
                        SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: m.kSpace8,
                          crossAxisSpacing: m.kSpace8,
                          childAspectRatio: 2.5,
                        ),
                    itemCount: viewModel.epsList.length,
                    itemBuilder: (_, i) {
                      final eps = viewModel.epsList[i];
                      final isCurrent = eps.order == viewModel.currentEpsOrder;
                      return GestureDetector(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          if (!isCurrent) {
                            _scrollController.jumpTo(0);
                            _pageHeights.clear();
                            viewModel.switchEps(eps.order);
                          }
                        },
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? s.accentSolid
                                : s.surfaceSunken,
                            borderRadius: m.radius6,
                          ),
                          // 同下载弹层：固定格高里用 scaleDown 兜住字号放大
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${eps.order}',
                              maxLines: 1,
                              style: AppTextStyles.role(
                                ctx,
                                fontSize: m.fontSize11,
                                color: isCurrent
                                    ? s.accentOn
                                    : s.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ).whenComplete(() => _isBottomSheetOpen = false);
  }

  /// 错误页（支持重试）
  ///
  /// 异常原文不铺在这一屏（读不下去，还盖住正文），它走 AppFeedback；这里只留一个重试入口。
  Widget _buildErrorView(BuildContext context) {
    final s = AppSemantic.of(context);
    return SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(StrokeIcons.errorOutline,
              color: s.onMediaSecondary,
              size: AppTheme.metrics.iconSize48,
            ),
            SizedBox(height: AppTheme.metrics.kSpace16),
            Text(
              '这一话加载失败',
              // 舞台底色固定为黑，字色恒用媒体 chrome 的白，不随主题反转
              style: AppTextStyles.role(
                context,
                fontSize: AppTheme.metrics.fontSize13,
                color: s.onMedia,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: AppTheme.metrics.kSpace16),
            FilledButton(
              onPressed: () =>
                  viewModel.loadPages(widget.comicId, widget.epsOrder),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  /// 放大预览某一页：推入全屏查看器，交互对齐媒体库图片预览
  /// （fade+scale 转场、rootNavigator、可缩放/平移并前后翻页）。
  void _openZoomViewer(int index) {
    final route = PageRouteBuilder<void>(
      opaque: true,
      barrierColor: AppSemantic.of(context).scrim,
      pageBuilder: (_, _, _) => MangaImageViewerPage(
        pages: viewModel.pages.toList(),
        initialIndex: index,
        chapterTitle: widget.epsTitle.isNotEmpty ? widget.epsTitle : '第 ${widget.epsOrder} 话',
      ),
      transitionDuration: AppMotion.slow,
      transitionsBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: AppMotion.accelerate),
        child: ScaleTransition(
          scale: Tween(begin: AppMotion.scaleStage, end: 1.0)
              .animate(CurvedAnimation(parent: animation, curve: AppMotion.decelerate)),
          child: child,
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).push(route);
  }

  /// 阅读器主视图
  /// [Fix] scrollCacheExtent 加大到 2000，防止上滑时因 item 被回收/重建触发布局抖动
  /// [Fix] 使用 ClampingScrollPhysics，去掉 Bouncing 弹性边界减少位置重算
  Widget _buildReaderView(BuildContext context) {
    return Obx(() {
      final extraCount = viewModel.hasMore
          ? 1
          : (viewModel.nextEps != null ? 1 : 0);
      return ListView.builder(
        controller: _scrollController,
        scrollCacheExtent: const ScrollCacheExtent.pixels(2000),
        physics: const ClampingScrollPhysics(),
        itemCount: viewModel.pages.length + extraCount,
        itemBuilder: (ctx, i) {
          if (i >= viewModel.pages.length) {
            if (viewModel.hasMore) {
              return Padding(
                padding: EdgeInsets.all(AppTheme.metrics.kSpace32),
                child: Center(
                  // 加载圈在黑舞台上，属媒体 chrome
                  child: CircularProgressIndicator(
                    color: AppSemantic.of(ctx).onMedia,
                  ),
                ),
              );
            }
            // 所有部分已加载完毕，显示下一章公告
            final next = viewModel.nextEps;
            if (next == null) return const SizedBox.shrink();
            return _NextChapterBanner(
              nextEps: next,
              onTap: () {
                _scrollController.jumpTo(0);
                _pageHeights.clear();
                viewModel.switchEps(next.order);
              },
            );
          }
          final page = viewModel.pages[i];
          return Obx(
            () => Padding(
              padding: EdgeInsets.symmetric(
                horizontal:
                    MediaQuery.of(context).size.width *
                    (viewModel.imageHorizontalPadding.value / 100),
              ),
              child: _ComicPageImage(
                image: page.media,
                pageIndex: i + 1,
                initialHeight: _pageHeights[i],
                onImageLoaded: (h) => _pageHeights[i] = h,
                onTap: () => _openZoomViewer(i),
              ),
            ),
          );
        },
      );
    });
  }
}
