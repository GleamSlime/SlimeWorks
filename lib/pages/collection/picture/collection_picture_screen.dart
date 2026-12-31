import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/dialogs/confirm_dialog.dart';
import 'package:slime_works/components/dialogs/node_directory_picker.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'package:slime_works/mock/seams/media_api_seam.dart' as media_api;
import 'package:slime_works/pages/collection/picture/components/media_browse_grid.dart';
import 'package:slime_works/pages/collection/picture/components/media_collection_detail.dart';
import 'package:slime_works/pages/collection/picture/components/media_load_states.dart';
import 'package:slime_works/pages/collection/picture/components/media_selection_bar.dart';
import 'package:slime_works/pages/collection/picture/components/media_switcher.dart';
import 'package:slime_works/pages/collection/picture/components/picture_library_toolbar.dart';
import 'package:slime_works/pages/collection/picture/components/selection_marquee.dart';
import 'package:slime_works/pages/collection/picture/components/smart_folder.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/collection/picture/components/picture_action_bar.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/core/widgets/navigation_back_button.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/widgets/screen_chrome_title.dart';

part 'picture_screen_dialogs.dart';
part 'picture_screen_transitions.dart';

const Loggers _logger = Loggers(name: '图片浏览');

class CollectionPictureScreen extends BasePage<MediaLibraryViewModel> {
  const CollectionPictureScreen({super.key});

  @override
  State<CollectionPictureScreen> createState() => _CollectionPictureScreenState();
}

class _CollectionPictureScreenState
    extends BasePageState<MediaLibraryViewModel, CollectionPictureScreen>
    with PictureScreenDialogs {
  /// 详情页网格列数：持久化在 MediaPrefsService，切页/重启都沿用。
  int get _detailColumnCount => viewModel.mediaPrefs.detailColumnCount.value;

  void _setDetailColumnCount(int value) {
    viewModel.mediaPrefs.setDetailColumnCount(value).ignore();
  }

  /// 上一次「重扫封面」触发时间：用于吞掉长按之后补发的那次 onTap。
  DateTime? _lastCoverRescanAt;

  /// 重扫封面入口：单击 = 只补缺失，长按 = 覆盖重生成。
  ///
  /// 长按结束时 Flutter 仍会补一次 onTap，若不拦就会出现「长按了却走普通模式」，
  /// 表现为覆盖模式形同无效。这里用一个很短的窗口把紧随其后的 onTap 丢弃。
  void _handleRescanCovers({bool force = false}) {
    final now = DateTime.now();
    final last = _lastCoverRescanAt;
    if (!force && last != null && now.difference(last) < const Duration(milliseconds: 600)) {
      return;
    }
    _lastCoverRescanAt = now;
    viewModel.rescanFolderCovers(force: force).ignore();
  }

  // 同样每次导航时重建，避免 AnimatedSwitcher 过渡期间两个 GridView 同时 attach 同一个 controller
  late ExpandablePullScrollController _scrollController;
  ExpandablePullScrollController? _detailScrollController;
  final GlobalKey _switcherAreaKey = GlobalKey();

  /// 前进方向：新页面从该卡片矩形展开（切换区域局部坐标 + 封面副本）。
  Rect? _expandOrigin;
  WidgetBuilder? _expandCover;

  /// 返回方向：旧页面收回到进入时的卡片矩形，并从松手下拉位移继续。
  Rect? _collapseOrigin;
  WidgetBuilder? _collapseCover;
  double _exitStartPull = 0;

  /// ExpandableInPageSurface 松手过阈值时暂存的下拉位移。
  double _pendingExitPull = 0;

  /// 各层子页的展开起点（按页面 key 存取）：返回收回时按退出层取用，
  /// 连续多层（根→文件夹→集合）各自记住自己是被哪张卡片点开的。
  final Map<String, (Rect, WidgetBuilder?)> _pageOrigins = {};

  /// 文件/文件夹正被拖入窗口（桌面端）。
  bool _isDraggingFiles = false;

  /// MediaViewerPage 是否压在集合列表之上：操作栏的返回按钮据此决定是
  /// 「关闭预览」还是「退出集合」（避免预览里再出现第二个返回键）。
  ///
  /// 这里刻意用普通字段而不是 setState：这个值只在按钮的 onTap 里被读一次，
  /// 是「点击时才需要知道」的信息。原先 push/pop 都会 setState，整棵
  /// buildContent（含媒体网格）被重建两遍，正是「预览返回列表时 cover 重新加载」
  /// 的第二个来源（第一个是图片缓存被挤掉）。改成赋值后由闭包按需读取，
  /// 预览进出不再触发任何重绘。
  final _viewerActiveFlag = _BoolFlag();

  /// 导航方向：true = 向前（进入子页），false = 向后（返回上级）。
  bool _navForward = true;

  // 已经注册过就复用：Get.put 对已存在的 key 不会替换实例，
  // 再 new 一个只会多出一份没人用的队列与监听（每次进页面都会漏）。
  late final MediaLibraryViewModel _persistentViewModel = Get.isRegistered<MediaLibraryViewModel>()
      ? Get.find<MediaLibraryViewModel>()
      : Get.put(MediaLibraryViewModel(), permanent: true);

  @override
  MediaLibraryViewModel createViewModel() => _persistentViewModel;

  @override
  bool get keepContentOnInitError => true;

  @override
  bool get hasDisplayableContent =>
      viewModel.isInDetail ? viewModel.currentItems.isNotEmpty : viewModel.hasBrowseData;

  @override
  Widget buildLoadingSkeleton(BuildContext context) {
    if (viewModel.isInDetail) {
      return MediaCollectionLoadingSkeleton(
        columnCount: viewModel.mediaPrefs.detailColumnCount.value,
        masonry: viewModel.useMasonryGrid.value,
      );
    }
    return const MediaGridLoadingSkeleton();
  }

  @override
  Future<void> fetchData() async {
    if (viewModel.isInDetail) {
      await viewModel.loadCurrentCollectionItems();
    } else {
      await viewModel.refreshCurrentBrowse();
    }
  }

  @override
  Future<void> retryInitialization() async {
    await fetchData();
    if (mounted) await super.retryInitialization();
  }

  Worker? _scrollRestoreWorker;

  /// 正文按键层（Ctrl+A / Delete / ESC）的宿主节点。
  ///
  /// 必须显式持有并主动收回焦点：点搜索结果里的卡片时，搜索框会因 TapRegion 判定
  /// 「点到外面」而释放焦点，primary focus 退回最近的 FocusScopeNode。页面里的
  /// Focus 都挂在这个 scope 下面，按键派发只从 primary focus 往上走，于是 ESC
  /// 谁都送不到——表现就是「从搜索结果进集合/文件夹后 ESC 没反应，普通列表进的却正常」。
  final FocusNode _bodyFocusNode = FocusNode();

  // ── 导航包装方法（同时设置动画方向） ─────────────────────────────────────

  /// 导航时重建 [_scrollController]，并同步保存当前滚动位置到 viewModel。
  void _replaceScrollController() {
    _logger.info(
      '[Scroll] _replaceScrollController START: hasClients=${_scrollController.hasClients}, offset=${_scrollController.hasClients ? _scrollController.offset : "N/A"}',
    );
    if (_scrollController.hasClients) {
      viewModel.savedScrollOffset.value = _scrollController.offset;
      _logger.info(
        '[Scroll] _replaceScrollController: saved offset=${_scrollController.offset} to viewModel',
      );
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _scrollController = ExpandablePullScrollController();
    _scrollController.addListener(_onScroll);
    _logger.info(
      '[Scroll] _replaceScrollController END: new controller with initialScrollOffset=${_scrollController.initialScrollOffset}',
    );
  }

  void _enterFolder(String id) {
    // 关闭可能打开中的右键菜单
    Navigator.of(
      context,
      rootNavigator: false,
    ).popUntil((route) => route.settings.name != null || route.isFirst);
    final snapshot = _takeExpandOrigin();
    if (snapshot != null) {
      _pageOrigins['browse_$id'] = snapshot;
    }
    setState(() {
      _navForward = true;
      _expandOrigin = snapshot?.$1;
      _expandCover = snapshot?.$2;
      _collapseOrigin = null;
      _collapseCover = null;
      _exitStartPull = 0;
    });
    _replaceScrollController();
    viewModel.enterFolder(id);
    // 焦点收回正文，ESC 才有地方送（见 _bodyFocusNode 注释）
    _bodyFocusNode.requestFocus();
  }

  void _exitFolder() {
    Navigator.of(
      context,
      rootNavigator: false,
    ).popUntil((route) => route.settings.name != null || route.isFirst);
    // 退出前先取当前层的展开起点，转场把旧页面收回到那张卡片。
    final origin = _pageOrigins.remove(_pageContentKey);
    final exitPull = _consumeExitPull();
    setState(() {
      _navForward = false;
      _collapseOrigin = origin?.$1;
      _collapseCover = origin?.$2;
      _exitStartPull = exitPull;
      _expandOrigin = null;
      _expandCover = null;
    });
    _replaceScrollController();
    viewModel.exitFolder();
  }

  void _enterCollection(String id) {
    _logger.info(
      '[Scroll] _enterCollection START: id=$id, savedScrollOffset=${viewModel.savedScrollOffset.value}',
    );
    final snapshot = _takeExpandOrigin();
    if (snapshot != null) {
      _pageOrigins['detail_$id'] = snapshot;
    }
    setState(() {
      _navForward = true;
      _expandOrigin = snapshot?.$1;
      _expandCover = snapshot?.$2;
      _collapseOrigin = null;
      _collapseCover = null;
      _exitStartPull = 0;
    });
    viewModel.enterCollection(id);
    // 同上：从搜索结果点进来时焦点多半刚被搜索框释放，不收回来 ESC 就是死键
    _bodyFocusNode.requestFocus();
    _logger.info('[Scroll] _enterCollection END');
  }

  void _exitCollection() {
    _logger.info(
      '[Scroll] _exitCollection START: savedScrollOffset=${viewModel.savedScrollOffset.value}',
    );
    final origin = _pageOrigins.remove(_pageContentKey);
    final exitPull = _consumeExitPull();
    setState(() {
      _navForward = false;
      _collapseOrigin = origin?.$1;
      _collapseCover = origin?.$2;
      _exitStartPull = exitPull;
      _expandOrigin = null;
      _expandCover = null;
    });
    viewModel.exitCollection();
    _logger.info(
      '[Scroll] _exitCollection END: scrollRestoreTarget=${viewModel.scrollRestoreTarget.value}',
    );
  }

  void _exitToRoot() {
    // 深层一步退回根目录：旧页面收回到进入当前层的那张卡片。
    final origin = _pageOrigins.remove(_pageContentKey);
    final exitPull = _consumeExitPull();
    setState(() {
      _navForward = false;
      _collapseOrigin = origin?.$1;
      _collapseCover = origin?.$2;
      _exitStartPull = exitPull;
      _expandOrigin = null;
      _expandCover = null;
    });
    _replaceScrollController();
    viewModel.exitToRoot();
  }

  /// 当前页面内容的唯一标识 key（切换时触发 AnimatedSwitcher 动画）。
  String get _pageContentKey {
    final folderId = viewModel.currentFolderId.value ?? 'root';
    final collectionId = viewModel.currentCollectionId.value;
    if (collectionId != null) return 'detail_$collectionId';
    return 'browse_$folderId';
  }

  @override
  void initState() {
    super.initState();
    final initialOffset = viewModel.savedScrollOffset.value;
    _logger.info(
      '[Scroll] initState: creating ScrollController with initialScrollOffset=$initialOffset',
    );
    _scrollController = ExpandablePullScrollController(
      initialScrollOffset: initialOffset,
    );
    _scrollController.addListener(_onScroll);
    _detailScrollController = ExpandablePullScrollController();
    // Consume scroll-restore signals emitted by the viewmodel on exitCollection / exitFolder
    _scrollRestoreWorker = ever<double?>(viewModel.scrollRestoreTarget, (offset) {
      _logger.info('[Scroll] _scrollRestoreWorker triggered: offset=$offset');
      if (offset == null) return;
      final scrollController = _scrollController;
      int attempts = 0;
      void performRestore() {
        attempts++;
        if (!mounted) {
          _logger.info('[Scroll] _scrollRestoreWorker: not mounted, abort');
          return;
        }
        _logger.info(
          '[Scroll] _scrollRestoreWorker attempt $attempts: hasClients=${scrollController.hasClients}, offset=$offset',
        );
        if (!scrollController.hasClients && attempts < 10) {
          WidgetsBinding.instance.addPostFrameCallback((_) => performRestore());
          return;
        }
        if (scrollController.hasClients) {
          final clamped = offset.clamp(
            scrollController.position.minScrollExtent,
            scrollController.position.maxScrollExtent,
          );
          _logger.info('[Scroll] _scrollRestoreWorker: jumpTo $clamped (from $offset)');
          scrollController.jumpTo(clamped);
          _logger.info(
            '[Scroll] _scrollRestoreWorker: after jumpTo, position=${scrollController.offset}',
          );
        }
        viewModel.scrollRestoreTarget.value = null;
        _logger.info('[Scroll] _scrollRestoreWorker: set scrollRestoreTarget=null');
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => performRestore());
    });
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      viewModel.savedScrollOffset.value = _scrollController.offset;
      // _logger.info('[Scroll] _onScroll: saved offset=${_scrollController.offset}');
    }
  }

  @override
  void dispose() {
    _scrollRestoreWorker?.dispose();
    if (_scrollController.hasClients) {
      viewModel.savedScrollOffset.value = _scrollController.offset;
    }
    _scrollController.dispose();
    _detailScrollController?.dispose();
    _bodyFocusNode.dispose();
    super.dispose();
  }

  /// 唯一返回入口：预览层 → 集合 → 文件夹，逐级退一层。
  ///
  /// 原先「操作栏返回键 / 正文 ESC / PopScope / 移动端左滑」各自判断一遍
  /// （操作栏还额外读 `_viewerActiveFlag`），新增状态必漏一处。
  /// 现在四条入口全部收敛到这里，行为只有一份定义。
  ///
  /// 预览层优先：MediaViewerPage 压在栈顶时，返回键的语义是「关预览」，
  /// 而不是把底下的集合一起退掉（那样用户会以为点错了）。
  void _handleBack() {
    if (_viewerActiveFlag.value) {
      Navigator.of(context, rootNavigator: true).maybePop();
      return;
    }
    if (viewModel.isInDetail) {
      _exitCollection();
      return;
    }
    if (viewModel.currentFolderId.value != null) {
      _exitFolder();
      return;
    }
    // 根目录的同一按钮只在确有路由上一级时显示；点击后退出媒体库。
    goBackOrDashboard(context);
  }

  /// ESC 逐级返回：退出多选 → 交给 [_handleBack]。
  ///
  /// 为什么要单独一层挂在 chrome 控件上：工具栏和面包屑走 ScreenChrome 的 AppBar 槽，
  /// 与正文里那层 Focus 是兄弟而不是后代。焦点一旦落进搜索框或工具栏按钮，ESC 就再也
  /// 回不到正文，而 app 层的 DefaultTextEditingShortcuts 把 Escape 绑成「什么都不做并
  /// 停止冒泡」——于是从搜索结果点进集合后按 ESC 毫无反应。这一层拦住它。
  KeyEventResult _onEscapeKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (viewModel.isSelecting.value) {
      viewModel.exitSelection();
      return KeyEventResult.handled;
    }
    if (_viewerActiveFlag.value ||
        viewModel.isInDetail ||
        viewModel.currentFolderId.value != null) {
      _handleBack();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 给顶部 chrome 控件套 ESC 拦截层；不抢焦点，null 原样返回。
  Widget? _escLayer(Widget? child) =>
      child == null ? null : Focus(canRequestFocus: false, onKeyEvent: _onEscapeKey, child: child);

  ScreenChromeData _buildScreenChromeData(BuildContext context) {
    final isMobile = PlatformUtil.isMobile || getIt<DesktopScreenProvider>().isMobile.value;
    // PictureLibraryToolbar：移动端传入 columnCount 以启用移动端控件（排序+列数调节）。
    // 桌面端传 null，对应控件由 leading 区域的 _buildActionBar 负责。
    final toolbar = PictureLibraryToolbar(
      viewModel: viewModel,
      onCreateFolder: () => _showCreateFolderDialog(),
      onScanFolder: () => _handleFolderAction(scanMode: true),
      onImportFolder: () => _handleFolderAction(scanMode: false),
      onRescanCollection: () => viewModel.rescanCollection(),
      onRescanCovers: ({bool force = false}) => _handleRescanCovers(force: force),
      onRefresh: () async => viewModel.refreshAll(),
      onClearLibrary: () => _confirmClearLibrary(),
      onCreateSmartFolder: () => _showCreateSmartFolderDialog(),
      columnCount: isMobile ? _detailColumnCount : null,
      onColumnDecrement: isMobile && viewModel.isInDetail && _detailColumnCount > 1
          ? () => _setDetailColumnCount(_detailColumnCount - 1)
          : null,
      onColumnIncrement: isMobile && viewModel.isInDetail && _detailColumnCount < 10
          ? () => _setDetailColumnCount(_detailColumnCount + 1)
          : null,
      onUpload:
          (isMobile &&
              viewModel.isInDetail &&
              viewModel.isRemoteCollection(viewModel.currentCollectionId.value ?? ''))
          ? () => viewModel.uploadMediaToCurrentCollection()
          : null,
    );

    final router = GoRouter.maybeOf(context);
    final canPopRoute =
        (router?.canPop() ?? false) || (Navigator.maybeOf(context)?.canPop() ?? false);
    final location = router == null ? '' : GoRouterState.of(context).uri.path;
    final fromSidebar =
        router != null && GoRouterState.of(context).extra == kSidebarNavigationExtra;
    final showRootRouteBack =
        location.isNotEmpty &&
        shouldShowSharedBackButton(
          location: location,
          canPop: canPopRoute,
          fromSidebar: fromSidebar,
        );

    if (isMobile) {
      // 移动端：AppBar 第一行显示当前位置，操作控件放 toolbar 第二行。
      // 浏览态根目录也保留「媒体库」标题，不能把整行都让给搜索和排序。
      final inDetail = viewModel.isInDetail;
      final showBack = inDetail || viewModel.currentFolderId.value != null || showRootRouteBack;
      return ScreenChromeData(
        mobileBodyHandlesInsets: true,
        titleWidget: Obx(
          () => ScreenChromeTitleText(
            inDetail ? viewModel.currentCollectionTitle : viewModel.currentBrowseTitle,
          ),
        ),
        leading: _escLayer(
          showBack
              ? SizedBox(
                  width: AppTheme.metrics.kSpace48,
                  child: IconButton(
                    key: const ValueKey('media-library-internal-back'),
                    tooltip: '返回上一级',
                    icon: DrawIcon(StrokeIcons.arrowBack),
                    onPressed: _handleBack,
                  ),
                )
              : null,
        ),
        toolbar: _escLayer(toolbar),
        toolbarHeight: AppTheme.metrics.kSpace32,
      );
    }

    // 桌面端：leading 显示操作栏（面包屑/统计/排序），toolbar 显示图书馆快捷按钮
    return ScreenChromeData(
      // 集合详情在标题格显示集合名；浏览态的文件夹路径已在左侧操作栏，
      // 这里留空，避免同一行出现两份当前位置。
      titleWidget: Obx(
        () => viewModel.isInDetail
            ? ScreenChromeTitleText(viewModel.currentCollectionTitle)
            : const SizedBox.shrink(),
      ),
      leading: _escLayer(
        PictureActionBar(
          viewModel: viewModel,
          // 返回键只调这一个入口，判断全在 _handleBack 里（含预览层优先）
          onBack: _handleBack,
          detailColumnCount: _detailColumnCount,
          onColumnDecrement: () => _setDetailColumnCount(_detailColumnCount - 1),
          onColumnIncrement: () => _setDetailColumnCount(_detailColumnCount + 1),
          onExitToRoot: _exitToRoot,
          onEnterFolder: _enterFolder,
          showRootRouteBack: showRootRouteBack,
        ),
      ),
      toolbarHeight: AppTheme.metrics.kSpace32,
      toolbar: _escLayer(toolbar),
    );
  }

  /// 底部居中悬浮「清除搜索结果」按钮（相似查找激活时显示，点击清除筛选）。
  /// 返回 null 表示相似查找未激活，无需渲染。
  Widget? _similarClearOverlay(BuildContext context) {
    if (viewModel.similarSearchQuery.value.trim().isEmpty) return null;
    final s = AppSemantic.of(context);
    return Positioned(
      left: 0,
      right: 0,
      bottom: AppTheme.metrics.kSpace20,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: viewModel.clearSimilarSearch,
            borderRadius: AppTheme.metrics.radius999,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace16,
                vertical: AppTheme.metrics.kSpace8,
              ),
              decoration: BoxDecoration(
                color: s.accentContainer.withAlpha(235),
                borderRadius: AppTheme.metrics.radius999,
                boxShadow: [
                  BoxShadow(
                    color: s.shadowKey,
                    blurRadius: scaleW(12),
                    offset: Offset(0, scaleW(4)),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DrawIcon(
                    StrokeIcons.close,
                    size: AppTheme.metrics.iconSize18,
                    color: s.textPrimary,
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace6),
                  Text(
                    '清除搜索结果',
                    style: AppTextStyles.role(
                      context,
                      fontSize: AppTheme.metrics.fontSize13,
                      color: s.textPrimary,
                      weight: FontWeight.w600,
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

  @override
  Widget buildContent(BuildContext context) {
    return Obx(() {
      // 当处于文件夹或集合内时，拦截系统返回手势（Android 返回键 / iOS 左划），
      // 退回到上一层浏览内容而非退出整个媒体库页面。
      final inFolder = viewModel.currentFolderId.value != null;
      final inCollection = viewModel.isInDetail;
      final hasInternalBackLevel = inFolder || inCollection;

      return PopScope(
        canPop: !hasInternalBackLevel,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBack();
        },
        child: ScreenChrome(
          data: _buildScreenChromeData(context),
          child: Focus(
            focusNode: _bodyFocusNode,
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              // ESC：与顶部 chrome 共用同一套逐级返回逻辑（见 _onEscapeKey）
              if (_onEscapeKey(node, event) == KeyEventResult.handled) {
                return KeyEventResult.handled;
              }
              if (viewModel.isInDetail) {
                return KeyEventResult.ignored;
              }
              if ((HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isMetaPressed) &&
                  event.logicalKey == LogicalKeyboardKey.keyA) {
                if (!viewModel.isSelecting.value) {
                  viewModel.isSelecting.value = true;
                }
                viewModel.toggleSelectAll();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.delete &&
                  viewModel.isSelecting.value &&
                  viewModel.selectedIds.isNotEmpty) {
                _confirmDeleteSelected(context);
                return KeyEventResult.handled;
              }
              // 鼠标悬停集合 + Delete：直接删除本地文件及文件夹（无需二次确认）
              if (event.logicalKey == LogicalKeyboardKey.delete && !viewModel.isSelecting.value) {
                final hovered = viewModel.hoveredLocalCollection();
                if (hovered != null) {
                  _deleteCollectionFolder(hovered.id, hovered.folderPath);
                  return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            child: Obx(() {
              final s = AppSemantic.of(context);
              final pageKey = _pageContentKey;
              final pageContent = !viewModel.isInDetail
                  ? _buildBrowseGridWidget(context)
                  : _buildCollectionDetailWidget(context);
              final inlineError = viewModel.browseInlineError ?? initializationError;
              final showInlineError =
                  viewModel.showBrowseInlineError ||
                  (initializationError != null && viewModel.hasBrowseData);
              final body = Column(
                children: [
                  if (!viewModel.isInDetail && showInlineError && inlineError != null)
                    MediaBrowseInlineError(
                      error: inlineError,
                      onRetry: () => unawaited(fetchData()),
                    ),
                  Expanded(
                    child: _buildExpandableSwitcher(
                      pageContent: pageContent,
                      pageKey: pageKey,
                    ),
                  ),
                  if (viewModel.isSelecting.value)
                    MediaSelectionBar(
                      selectedCount: viewModel.selectedIds.length,
                      onDelete: () => _confirmDeleteSelected(context),
                      onCancel: viewModel.exitSelection,
                      onSelectUnfavorited: viewModel.selectUnfavoritedCollections,
                    ),
                ],
              );
              // 相似查找激活时的底部悬浮「清除搜索结果」按钮（null 表示未激活）
              final clearBtn = _similarClearOverlay(context);
              // 仅桌面端启用文件拖拽导入
              if (Platform.isAndroid || Platform.isIOS) {
                // 移动端：有内部导航层级时，在左边缘叠加一个右滑返回手势区域。
                // 补偿 PopScope 在 iOS CupertinoPage 中只拦截 Android 返回键的不足。
                if (!hasInternalBackLevel) {
                  return clearBtn == null ? body : Stack(children: [body, clearBtn]);
                }
                return Stack(
                  children: [
                    body,
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: AppTheme.metrics.kSpace24,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragEnd: (details) {
                          if ((details.primaryVelocity ?? 0) > 200) _handleBack();
                        },
                        child: const SizedBox.expand(),
                      ),
                    ),
                    ?clearBtn,
                  ],
                );
              }
              // 任意点按先收回正文焦点：否则焦点留在搜索框/工具栏时 ESC 送不到正文
              return Listener(
                onPointerDown: (_) => _bodyFocusNode.requestFocus(),
                child: DropTarget(
                  onDragEntered: (_) => setState(() => _isDraggingFiles = true),
                  onDragExited: (_) => setState(() => _isDraggingFiles = false),
                  onDragDone: (detail) async {
                    setState(() => _isDraggingFiles = false);
                    // 与点击"导入文件夹"完全一致：先弹窗确认选项再导入
                    final options = await _showImportOptionsDialog();
                    if (options == null) return;
                    await viewModel.importDroppedPaths(
                      detail.files.map((f) => f.path).toList(),
                      generateThumbnails: options.$1,
                      preserveStructure: options.$2,
                      softLink: options.$3,
                    );
                  },
                  child: Stack(
                    children: [
                      body,
                      if (_isDraggingFiles)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: s.accent.withAlpha(40),
                                border: Border.all(
                                  color: s.accent,
                                  width: AppTheme.metrics.strokeRegular,
                                ),
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    DrawIcon(
                                      StrokeIcons.folderOpen,
                                      size: AppTheme.metrics.iconSize64,
                                      color: s.accent,
                                    ),
                                    SizedBox(height: AppTheme.metrics.kSpace12),
                                    Text(
                                      '松开以导入媒体',
                                      style: AppTextStyles.role(
                                        context,
                                        fontSize: AppTheme.metrics.fontSize14,
                                        color: s.accent,
                                        weight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ?clearBtn,
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      );
    });
  }

  /// 浏览网格视图（首页列表 / 文件夹内列表），由 [MediaBrowseGridView] 实现。
  /// 桌面端外面包一层 [SelectionMarquee] 处理拖框多选（拖框不重建网格）；
  /// 移动端多选走长按进入，不需要框选层。
  Widget _buildBrowseGridWidget(BuildContext context) {
    final grid = MediaBrowseGridView(
      viewModel: viewModel,
      scrollController: _scrollController,
      onEnterFolder: _enterFolder,
      onEnterCollection: _enterCollection,
      onRenameFolderDialog: _showRenameFolderDialog,
      onConfirmDeleteFolder: _confirmDeleteFolder,
      onRenameSmartFolderDialog: _showRenameSmartFolderDialog,
      onEditSmartFolder: (sf, {bool isRemote = false}) =>
          _showEditSmartFolderDialog(sf, isRemote: isRemote),
      onDeleteSmartFolder: (id, name, {bool isRemote = false}) => isRemote
          ? _confirmDeleteRemoteSmartFolder(id, name)
          : _confirmDeleteSmartFolder(id, name),
      onRenameCollection: _showRenameDialog,
      onDeleteCollection: _confirmDeleteSingle,
      onMoveCollection: _showMoveCollectionDialog,
      onOpenFolder: (path, {bool isRemote = false}) =>
          isRemote ? _showRemotePathDialog(path) : _openFolderInExplorer(path),
      onDeleteCollectionFolder: (id, path, title) =>
          _confirmDeleteCollectionFolder(id, path, title),
      onDeleteNodeLocalFilesForFolder: _confirmDeleteNodeLocalFilesForFolder,
      onDeleteNodeLocalFilesForCollection: _confirmDeleteNodeLocalFilesForCollection,
      onOpenConfigDir: _openCollectionConfigDir,
    );
    final isMobile = PlatformUtil.isMobile || getIt<DesktopScreenProvider>().isMobile.value;
    if (isMobile) return grid;
    return SelectionMarquee(
      viewModel: viewModel,
      scrollController: _scrollController,
      // 外部文件拖入期间停用框选：否则拖入动作被当作框选手势，
      // 既会框出一片选中，也压掉了 DropTarget 的落点反馈
      enabled: !_isDraggingFiles,
      child: grid,
    );
  }

  /// 集合详情视图（集合内的媒体列表），由 [MediaCollectionDetailView] 实现。
  Widget _buildCollectionDetailWidget(BuildContext context) {
    return MediaCollectionDetailView(
      viewModel: viewModel,
      columnCount: _detailColumnCount,
      onConfirmDelete: _confirmDeleteItemFile,
      onConfirmDeleteNodeLocalFile:
          viewModel.isRemoteCollection(viewModel.currentCollectionId.value ?? '')
          ? _confirmDeleteNodeLocalItemFile
          : null,
      onViewerStateChanged: (active) {
        // 只记录状态，不 setState：见 _viewerActiveFlag 的说明。
        if (mounted) _viewerActiveFlag.value = active;
      },
      scrollController: _detailScrollController ?? _scrollController,
    );
  }
}

/// 一个不通知任何人的 bool 容器。
///
/// 存在的意义：预览层的激活状态只有「操作栏返回按钮被按下」那一刻才被读，
/// 用 ValueNotifier/Rx 反而会给不需要的地方挂上监听，用 setState 会把整棵
/// 内容树重建。这里就是要「写进去、读到就行」，所以用最朴素的字段容器。
class _BoolFlag {
  bool value = false;
}
