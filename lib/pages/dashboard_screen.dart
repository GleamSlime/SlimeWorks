import 'package:material_ui/material_ui.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:smart_context_menu/smart_context_menu.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/services/weather_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_rust/rust/api/system_metrics.dart' as rust_sys;
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/dashboard/dashboard_card_shell.dart';
import 'package:slime_works/pages/dashboard/dashboard_context_menu.dart';
import 'package:slime_works/pages/dashboard/dashboard_customization.dart';
import 'package:slime_works/pages/dashboard/dashboard_grid_view.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_transfer.dart';
import 'package:slime_works/pages/dashboard/dashboard_states.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_ambient_cards.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_insight_cards.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_library_cards.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

part 'dashboard_actions.dart';
part 'dashboard_widgets.dart';

/// 概览页面
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// 供同库拆分的扩展方法触发页面刷新（`setState` 是 State 的受保护成员）。
  void _updateState(VoidCallback fn) => setState(fn);

  final SystemMetricsService _metricsService = getIt<SystemMetricsService>();
  final DashboardLayoutService _layout = getIt<DashboardLayoutService>();
  final DashboardRefreshController _refreshController = DashboardRefreshController();
  final ScrollController _scrollController = ScrollController();
  Object? _layoutInitError;
  bool _layoutInitializing = false;

  /// 拖拽到视口边缘时自动滚动；指针离开边缘或松手即取消。
  Timer? _edgeScrollTimer;
  Offset? _dragPointerPosition;

  late final AnimationController _entranceController;
  late final List<Animation<double>> _cardAnimations;
  bool _editing = false;
  String? _activeNodeId;

  /// 应用前台状态与保活路由可见性共同决定是否允许布局轮询。
  bool _appActive = true;
  bool _routeVisible = true;
  bool _visibilityFrameScheduled = false;

  /// 当前在屏（已挂载）的指标组件数量；为 0 时概览不需要请求 get_system_metrics。
  int _mountedMetricCards = 0;
  bool _metricsDemandScheduled = false;

  /// 拖拽期间只保存目标，不修改服务文档；松手时才提交一次。
  String? _draggedWidgetId;
  Offset? _dragAnchor;
  DashboardLayoutMutationContext? _dragSource;
  String? _hoverSectionId;
  int? _hoverIndex;
  String? _hoverCardId;
  bool _hoverInsertAfter = false;
  bool _hoverHorizontal = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _entranceController = AnimationController(vsync: this, duration: AppMotion.cascade);

    _cardAnimations = List.generate(DashboardWidgetCatalog.all.length + 5, (index) {
      final start = (index * 0.06).clamp(0.0, 0.7);
      return CurvedAnimation(
        parent: _entranceController,
        curve: Interval(start, (start + 0.3).clamp(0.0, 1.0), curve: AppMotion.decelerate),
      );
    });

    // 初始是否要拉取布局要等 TickerMode / 生命周期就绪后判断，避免保活路由在
    // 非概览页面提前请求 get_dashboard_layout。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _routeVisible = TickerMode.valuesOf(context).enabled;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
      if (_appActive && _routeVisible) {
        unawaited(_initializeLayoutAndSync());
      } else {
        _syncLayoutVisibility();
      }
    });

    // 系统指标由 SystemMetricsService 按秒采集并 notifyListeners，
    // 这里不再用每秒全页 setState 重建整棵 dashboard 树（避免每秒一次全量 rebuild 拖住主线程）。
    // 指标区通过 ListenableBuilder 只订阅指标变化自身重建，功能模块/头部保持静态。

    Future.delayed(AppMotion.fast, () {
      if (mounted) _entranceController.forward();
    });
  }

  Future<void> _initializeLayoutAndSync() async {
    if (_layoutInitializing) return;
    _layoutInitializing = true;
    final requestNodeId = getIt<NodeSettingsService>().activeNodeId.value;
    try {
      // ensureInitialized 内部已完成首次节点拉取，这里不重复触发 startSync。
      await _layout.ensureInitialized();
      _layoutInitializing = false;
      if (!mounted) return;
      setState(() => _layoutInitError = null);
      _activeNodeId = getIt<NodeSettingsService>().activeNodeId.value;
      if (_activeNodeId != requestNodeId) {
        _syncLayoutVisibility();
      } else {
        _syncMetricsDemand();
      }
    } catch (error) {
      _layoutInitializing = false;
      if (mounted) setState(() => _layoutInitError = error);
    }
  }

  Future<void> _refresh() async {
    // 下拉刷新同样只在概览页可见且应用在前台时允许触发请求。
    if (!mounted || !_appActive || !_routeVisible) return;
    if (!_layout.isReady.value) {
      await _initializeLayoutAndSync();
      return;
    }
    await Future.wait([_layout.refreshFromRemote(), _refreshController.refreshAll()]);
  }

  void _scheduleRouteVisibilityCheck() {
    if (_visibilityFrameScheduled) return;
    _visibilityFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityFrameScheduled = false;
      if (!mounted) return;
      final visible = TickerMode.valuesOf(context).enabled;
      if (_routeVisible == visible) return;
      _routeVisible = visible;
      _syncLayoutVisibility();
    });
  }

  void _syncLayoutVisibility() {
    if (!mounted) return;
    if (_appActive && _routeVisible) {
      if (!_layout.isReady.value) {
        _activeNodeId ??= getIt<NodeSettingsService>().activeNodeId.value;
        unawaited(_initializeLayoutAndSync());
      } else {
        unawaited(_layout.startSync());
      }
    } else {
      _layout.stopSync();
    }
    _syncMetricsDemand();
  }

  void _handleMetricCardActiveChanged(bool active) {
    _mountedMetricCards += active ? 1 : -1;
    if (_mountedMetricCards < 0) _mountedMetricCards = 0;
    _scheduleMetricsDemandSync();
  }

  void _scheduleMetricsDemandSync() {
    if (_metricsDemandScheduled) return;
    _metricsDemandScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsDemandScheduled = false;
      _syncMetricsDemand();
    });
  }

  /// get_system_metrics 只在概览页可见、应用在前台，并且确实有指标组件显示时请求。
  void _syncMetricsDemand() {
    if (!mounted) return;
    _metricsService.setDashboardDemand(_appActive && _routeVisible && _mountedMetricCards > 0);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appActive = true;
      _syncLayoutVisibility();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _appActive = false;
      _syncLayoutVisibility();
    }
  }

  void _syncActiveNodeIfNeeded() {
    if (!_layout.isReady.value || _layoutInitializing) return;
    final nodeId = getIt<NodeSettingsService>().activeNodeId.value;
    if (_activeNodeId == nodeId) return;
    _activeNodeId = nodeId;
    // service 内部会等待节点激活并丢弃旧节点响应；不可见时保持停止。
    _syncLayoutVisibility();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _layout.stopSync();
    _metricsService.setDashboardDemand(false);
    _stopEdgeAutoScroll();
    _scrollController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  String _formatMemory(rust_sys.SystemResourceSnapshot snapshot) {
    return '${snapshot.memoryUsedMb} MB';
  }

  String _formatSpeed(double kbps) {
    if (kbps >= 1024) {
      return '${(kbps / 1024).toStringAsFixed(2)} MB/s';
    }
    return '${kbps.toStringAsFixed(0)} KB/s';
  }

  @override
  Widget build(BuildContext context) {
    // IndexedStack 保活分支切走时不会 dispose，但 Go Router 会用
    // TickerMode(enabled: false) 标记隐藏分支。建立继承依赖，在帧后同步
    // 启停状态，避免在 build 中直接发请求。
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (tickerEnabled != _routeVisible) _scheduleRouteVisibilityCheck();
    return ScreenChrome(
      data: ScreenChromeData(
        title: '概览',
        actions: [_buildHeaderActions(context)],
        mobileBodyHandlesInsets: true,
      ),
      child: Builder(
        builder: (bodyContext) {
          // 顶栏高度由外壳写入 MediaQuery，作为首个 sliver 滚动离开后，正文卡片
          // 会从模糊顶栏下方经过。
          final topInset = MediaQuery.paddingOf(bodyContext).top;
          return Obx(() {
            final nodeService = getIt<NodeSettingsService>();
            // 读取 activeNodeId/localNodeEnabled 以订阅节点切换和本机服务状态。
            nodeService.activeNodeId.value;
            nodeService.localNodeEnabled.value;
            _syncActiveNodeIfNeeded();
            if (!_layout.isReady.value) {
              if (_layoutInitError case final error?) {
                return Padding(
                  padding: EdgeInsets.only(top: topInset),
                  child: DashboardInitError(error: error, onRetry: _initializeLayoutAndSync),
                );
              }
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: const DashboardSkeleton(),
              );
            }
            final document = _layout.document;
            if (document == null) {
              if (_layoutInitError case final error?) {
                return Padding(
                  padding: EdgeInsets.only(top: topInset),
                  child: DashboardInitError(error: error, onRetry: _initializeLayoutAndSync),
                );
              }
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: const DashboardSkeleton(),
              );
            }
            final remoteMode = nodeService.isRemoteMode;
            final localNodeEnabled = nodeService.localNodeEnabled.value;
            final visibleBySection = <String, List<DashboardWidgetItem>>{};
            var visibleCount = 0;
            for (final section in document.sections) {
              final visible = [
                for (final item in section.items)
                  if (DashboardWidgetCatalog.byId[item.widgetId] case final definition?
                      when DashboardLayoutService.isRenderable(
                        definition,
                        remoteMode: remoteMode,
                        localNodeEnabled: localNodeEnabled,
                      ))
                    item,
              ];
              visibleBySection[section.id] = visible;
              visibleCount += visible.length;
            }
            final configured = document.widgetCount > 0;

            return AppPullRefresh(
              onRefresh: _refresh,
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: SizedBox(height: topInset)),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppTheme.metrics.kSpace12,
                      AppTheme.metrics.kSpace8,
                      AppTheme.metrics.kSpace12,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(child: DashboardSyncStatusView(layout: _layout)),
                  ),
                  if (_editing)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        AppTheme.metrics.kSpace12,
                        AppTheme.metrics.kSpace8,
                        AppTheme.metrics.kSpace12,
                        AppTheme.metrics.kSpace12,
                      ),
                      sliver: SliverToBoxAdapter(child: _buildEditHint(context)),
                    ),
                  if (visibleCount == 0)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace12),
                      sliver: SliverToBoxAdapter(
                        child: DashboardEmptyLayout(
                          configured: configured,
                          onOpenCatalog: _openCatalog,
                          onEnableEditing: () => setState(() => _editing = true),
                        ),
                      ),
                    ),
                  for (final section in document.sections) ...[
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        AppTheme.metrics.kSpace12,
                        AppTheme.metrics.kSpace24,
                        AppTheme.metrics.kSpace12,
                        AppTheme.metrics.kSpace12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: _buildSectionHeader(context, section, document.sections.length),
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace12),
                      sliver: SliverToBoxAdapter(
                        // 指标监听位于每张指标卡内部；这里保持静态，避免每秒
                        // 重建同分区的功能、天气、时钟卡片和拖拽目标。
                        child: _buildSectionGrid(section, visibleBySection[section.id] ?? const []),
                      ),
                    ),
                  ],
                  SliverToBoxAdapter(
                    child: SizedBox(height: MediaQuery.of(context).padding.bottom),
                  ),
                ],
              ),
            );
          });
        },
      ),
    );
  }

  Widget _buildSectionGrid(DashboardSection section, List<DashboardWidgetItem> items) {
    return DashboardSectionGrid(
      section: section,
      items: items,
      editing: _editing,
      cardBuilder: _buildGridCard,
      menuBuilder: (item) => _buildCardMenuItems(item, section.id),
      onRemove: _removeWidget,
      onAddWidgets: () => _openCatalog(sectionId: section.id),
      onCardHover: _handleCardHover,
      onCardLeave: _handleCardLeave,
      onSectionHover: _updateDragTarget,
      onDragStarted: _handleDragStarted,
      onActivateEditing: () {
        if (!_editing) setState(() => _editing = true);
      },
      onDragUpdate: _handleDragUpdate,
      onDragEnd: _handleDragEnd,
      dragAnchor: _dragAnchor,
      hoverCardId: _hoverCardId,
      hoverInsertAfter: _hoverInsertAfter,
      hoverHorizontal: _hoverHorizontal,
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    DashboardWidgetItem item,
    DashboardCardPlacement placement,
  ) {
    final definition = DashboardWidgetCatalog.byId[item.widgetId];
    if (definition == null) return const SizedBox.shrink();
    final source = _layout.mutationContext;
    final Widget child;
    if (item.widgetId == DashboardWidgets.clock) {
      child = DashboardClockCard(compact: placement.minimal);
    } else if (item.widgetId == DashboardWidgets.weather) {
      child = DashboardWeatherCard(
        config: item.config,
        compact: placement.minimal,
        refreshController: _refreshController,
        onLocationChanged: (location) => _persistWeatherLocation(item, location, source: source),
      );
    } else if (item.widgetId == DashboardWidgets.temperature) {
      child = DashboardTemperatureCard(
        config: item.config,
        compact: placement.minimal,
        refreshController: _refreshController,
        onLocationChanged: (location) => _persistWeatherLocation(item, location, source: source),
      );
    } else if (DashboardWidgets.libraryWidgetIds.contains(item.widgetId)) {
      child = DashboardLibraryCard(
        widgetId: item.widgetId,
        refreshController: _refreshController,
        onTap: _editing ? () {} : () => _openWidget(context, definition),
      );
    } else {
      child = switch (definition.kind) {
        DashboardWidgetKind.metric => _MetricDemandScope(
          onActiveChanged: _handleMetricCardActiveChanged,
          child: ListenableBuilder(
            listenable: _metricsService,
            builder: (context, _) => _MetricCardWidget(
              width: placement.width,
              data: _buildMetricData(context)[item.widgetId]!,
              placement: placement,
            ),
          ),
        ),
        DashboardWidgetKind.feature => _FeatureCardWidget(
          feature: _featureData(context, definition),
          placement: placement,
        ),
        DashboardWidgetKind.insight => DashboardInsightCard(
          widgetId: definition.id,
          viz: _insightViz(context, definition.id),
          refreshController: _refreshController,
          onTap: _editing ? () {} : () => _openWidget(context, definition),
        ),
      };
    }
    final index = item.widgetId.hashCode.abs() % _cardAnimations.length;
    final anim = _cardAnimations[index];
    return AnimatedBuilder(
      animation: anim,
      builder: (context, child) {
        final value = anim.value;
        // 入场结束后直接返回原卡片，避免稳定态保留透明层和位移层。
        if (value >= 1) return child!;
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(0, scaleW(12) * (1 - value)), child: child),
        );
      },
      child: child,
    );
  }

  List<SmartContextMenuItem> _buildCardMenuItems(DashboardWidgetItem item, String sectionId) {
    final document = _layout.document;
    if (document == null) return const [];
    return [
      buildDashboardSubmenu(
        context,
        id: 'dashboard-size-${item.widgetId}',
        title: '尺寸',
        children: [
          for (final size in DashboardWidgetSize.values)
            buildDashboardMenuItem(
              context,
              id: 'dashboard-size-${item.widgetId}-${size.name}',
              title: size.label,
              selected: item.size == size,
              onTap: () => _resizeWidget(item.widgetId, size),
            ),
        ],
      ),
      buildDashboardSubmenu(
        context,
        id: 'dashboard-move-${item.widgetId}',
        title: '移动到分区',
        children: [
          for (final target in document.sections)
            buildDashboardMenuItem(
              context,
              id: 'dashboard-move-${item.widgetId}-${target.id}',
              title: target.title,
              selected: target.id == sectionId,
              onTap: target.id == sectionId
                  ? null
                  : () => _moveWidgetToSection(item.widgetId, target.id),
            ),
        ],
      ),
      buildDashboardMenuItem(
        context,
        id: 'dashboard-remove-${item.widgetId}',
        title: '移除组件',
        destructive: true,
        onTap: () => _removeWidget(item.widgetId),
      ),
      if (!_editing)
        buildDashboardMenuItem(
          context,
          id: 'dashboard-edit-${item.widgetId}',
          title: '进入编辑',
          onTap: () => setState(() => _editing = true),
        ),
    ];
  }

  Future<void> _resizeWidget(String widgetId, DashboardWidgetSize size) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    await _commitDocument(document.resizeWidget(widgetId, size), source: source);
  }

  Future<void> _moveWidgetToSection(String widgetId, String sectionId) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    final target = document.sectionById(sectionId);
    if (target == null) return;
    await _commitDocument(
      document.moveWidget(widgetId, toSectionId: sectionId, targetIndex: target.items.length),
      source: source,
    );
  }

  void _handleDragStarted(String widgetId, Offset? anchor) {
    // 拖拽尚未产生草稿，也要阻止轮询在拖动途中替换整个文档。
    _layout.beginInteraction();
    _dragPointerPosition = null;
    final source = _layout.mutationContext;
    setState(() {
      _draggedWidgetId = widgetId;
      _dragAnchor = anchor;
      _dragSource = source;
      _hoverSectionId = null;
      _hoverIndex = null;
      _hoverCardId = null;
    });
  }

  void _handleDragUpdate(Offset globalPosition) {
    _dragPointerPosition = globalPosition;
    _ensureEdgeAutoScrollRunning();
  }

  void _ensureEdgeAutoScrollRunning() {
    if (_edgeScrollTimer != null) return;
    _edgeScrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final position = _dragPointerPosition;
      if (position == null || !mounted || !_scrollController.hasClients) {
        _stopEdgeAutoScroll();
        return;
      }
      final renderBox = context.findRenderObject() as RenderBox?;
      if (renderBox == null || !renderBox.hasSize) return;
      final viewportTop = renderBox.localToGlobal(Offset.zero).dy;
      final viewportBottom = viewportTop + renderBox.size.height;
      const edgeDistance = 72.0;
      final distanceFromTop = position.dy - viewportTop;
      final distanceFromBottom = viewportBottom - position.dy;
      var direction = 0.0;
      if (distanceFromTop >= 0 && distanceFromTop < edgeDistance) {
        direction = -(1 - distanceFromTop / edgeDistance);
      } else if (distanceFromBottom >= 0 && distanceFromBottom < edgeDistance) {
        direction = 1 - distanceFromBottom / edgeDistance;
      }
      final scrollPosition = _scrollController.position;
      final atBoundary = direction < 0
          ? scrollPosition.pixels <= scrollPosition.minScrollExtent
          : scrollPosition.pixels >= scrollPosition.maxScrollExtent;
      if (direction == 0 || atBoundary) return;
      final delta = direction * 18.0;
      final target = (scrollPosition.pixels + delta).clamp(
        scrollPosition.minScrollExtent,
        scrollPosition.maxScrollExtent,
      );
      scrollPosition.jumpTo(target);
    });
  }

  void _stopEdgeAutoScroll() {
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = null;
    _dragPointerPosition = null;
  }

  Future<void> _persistWeatherLocation(
    DashboardWidgetItem item,
    WeatherLocation location, {
    required DashboardLayoutMutationContext? source,
  }) async {
    if (source == null || !_layout.isMutationCurrent(source)) return;
    final document = _layout.document;
    if (document == null) return;
    await _commitDocument(
      document.updateWidgetConfig(item.widgetId, location.toConfig()),
      source: source,
    );
  }

  void _handleCardHover(DashboardCardHover hover) {
    final draggedId = _draggedWidgetId;
    if (draggedId == null) return;
    final section = _layout.document?.sectionById(hover.sectionId);
    if (section == null) return;
    final remaining = section.items.where((item) => item.widgetId != draggedId).toList();
    final targetIndex = remaining.indexWhere((item) => item.widgetId == hover.widgetId);
    if (targetIndex < 0) {
      _clearDragTarget();
      return;
    }
    _updateDragTarget(
      hover.sectionId,
      hover.insertAfter ? targetIndex + 1 : targetIndex,
      cardId: hover.widgetId,
      insertAfter: hover.insertAfter,
      horizontal: hover.horizontal,
    );
  }

  void _handleCardLeave(String widgetId) {
    if (_hoverCardId != widgetId) return;
    _clearDragTarget();
  }

  void _updateDragTarget(
    String sectionId,
    int index, {
    String? cardId,
    bool insertAfter = false,
    bool horizontal = true,
  }) {
    if (!mounted) return;
    if (_hoverSectionId == sectionId &&
        _hoverIndex == index &&
        _hoverCardId == cardId &&
        _hoverInsertAfter == insertAfter &&
        _hoverHorizontal == horizontal) {
      return;
    }
    setState(() {
      _hoverSectionId = sectionId;
      _hoverIndex = index;
      _hoverCardId = cardId;
      _hoverInsertAfter = insertAfter;
      _hoverHorizontal = horizontal;
    });
  }

  void _clearDragTarget() {
    if (!mounted || (_hoverSectionId == null && _hoverIndex == null && _hoverCardId == null)) {
      return;
    }
    setState(() {
      _hoverSectionId = null;
      _hoverIndex = null;
      _hoverCardId = null;
    });
  }

  Future<void> _handleDragEnd(bool accepted) async {
    final draggedId = _draggedWidgetId;
    final sectionId = _hoverSectionId;
    final index = _hoverIndex;
    final document = _layout.document;
    final source = _dragSource;
    _stopEdgeAutoScroll();
    setState(() {
      _draggedWidgetId = null;
      _dragAnchor = null;
      _dragSource = null;
      _hoverSectionId = null;
      _hoverIndex = null;
      _hoverCardId = null;
    });
    try {
      if (!accepted || draggedId == null || sectionId == null || index == null) {
        return;
      }
      if (document == null) return;
      final currentSection = document.sectionById(sectionId);
      final currentIndex = currentSection?.items.indexWhere((item) => item.widgetId == draggedId);
      if (currentIndex == index) return;
      try {
        if (source == null) return;
        await _commitDocument(
          document.moveWidget(draggedId, toSectionId: sectionId, targetIndex: index),
          source: source,
        );
      } catch (_) {
        // 非法落点保持原文档；错误提示由统一提交入口展示。
      }
    } finally {
      // 若产生了新草稿，endInteraction 不会立即应用暂存远端版本；
      // 等保存成功且无草稿后，同步层才收敛其他客户端的更新。
      _layout.endInteraction();
    }
  }
}
