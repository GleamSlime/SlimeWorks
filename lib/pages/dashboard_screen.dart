import 'package:material_ui/material_ui.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:smart_context_menu/smart_context_menu.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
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
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/dashboard/dashboard_card_shell.dart';
import 'package:slime_works/pages/dashboard/dashboard_context_menu.dart';
import 'package:slime_works/pages/dashboard/dashboard_customization.dart';
import 'package:slime_works/pages/dashboard/dashboard_grid_view.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_ambient_cards.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_insight_cards.dart';

/// 概览页面
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final SystemMetricsService _metricsService = getIt<SystemMetricsService>();
  final DashboardLayoutService _layout = getIt<DashboardLayoutService>();
  final DashboardRefreshController _refreshController =
      DashboardRefreshController();
  final ScrollController _scrollController = ScrollController();
  Object? _layoutInitError;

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
    _entranceController = AnimationController(
      vsync: this,
      duration: AppMotion.cascade,
    );

    _cardAnimations = List.generate(DashboardWidgetCatalog.all.length + 5, (
      index,
    ) {
      final start = (index * 0.06).clamp(0.0, 0.7);
      return CurvedAnimation(
        parent: _entranceController,
        curve: Interval(
          start,
          (start + 0.3).clamp(0.0, 1.0),
          curve: AppMotion.decelerate,
        ),
      );
    });

    unawaited(_initializeLayoutAndSync());

    // 系统指标由 SystemMetricsService 按秒采集并 notifyListeners，
    // 这里不再用每秒全页 setState 重建整棵 dashboard 树（避免每秒一次全量 rebuild 拖住主线程）。
    // 指标区通过 ListenableBuilder 只订阅指标变化自身重建，功能模块/头部保持静态。

    Future.delayed(AppMotion.fast, () {
      if (mounted) _entranceController.forward();
    });
  }

  Future<void> _initializeLayoutAndSync() async {
    try {
      await _layout.ensureInitialized();
      if (!mounted) return;
      setState(() => _layoutInitError = null);
      _activeNodeId = getIt<NodeSettingsService>().activeNodeId.value;
      _syncLayoutVisibility();
    } catch (error) {
      if (mounted) setState(() => _layoutInitError = error);
    }
  }

  Future<void> _refresh() async {
    if (!_layout.isReady.value) {
      await _initializeLayoutAndSync();
      return;
    }
    await Future.wait([
      _layout.refreshFromRemote(),
      _refreshController.refreshAll(),
    ]);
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
      unawaited(_layout.startSync());
    } else {
      _layout.stopSync();
    }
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
      _layout.stopSync();
    }
  }

  void _syncActiveNodeIfNeeded() {
    if (!_layout.isReady.value) return;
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
      ),
      child: SafeArea(
        bottom: false,
        child: Obx(() {
          final nodeService = getIt<NodeSettingsService>();
          // 读取 activeNodeId/localNodeEnabled 以订阅节点切换和本机服务状态。
          nodeService.activeNodeId.value;
          nodeService.localNodeEnabled.value;
          _syncActiveNodeIfNeeded();
          if (!_layout.isReady.value) {
            if (_layoutInitError case final error?) {
              return AppPullRefresh(
                onRefresh: _initializeLayoutAndSync,
                child: RefreshableEmptyView(
                  onRefresh: _initializeLayoutAndSync,
                  child: AsyncErrorView(
                    error: error,
                    onRetry: _initializeLayoutAndSync,
                  ),
                ),
              );
            }
            return const DashboardSkeleton();
          }
          final document = _layout.document;
          if (document == null) {
            if (_layoutInitError case final error?) {
              return AppPullRefresh(
                onRefresh: _initializeLayoutAndSync,
                child: RefreshableEmptyView(
                  onRefresh: _initializeLayoutAndSync,
                  child: AsyncErrorView(
                    error: error,
                    onRetry: _initializeLayoutAndSync,
                  ),
                ),
              );
            }
            return const DashboardSkeleton();
          }
          final remoteMode = nodeService.isRemoteMode;
          final localNodeEnabled = nodeService.localNodeEnabled.value;
          final visibleBySection = <String, List<DashboardWidgetItem>>{};
          var visibleCount = 0;
          for (final section in document.sections) {
            final visible = [
              for (final item in section.items)
                if (DashboardWidgetCatalog.byId[item.widgetId]
                    case final definition?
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
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace20,
                  vertical: AppTheme.metrics.kSpace16,
                ),
                sliver: SliverToBoxAdapter(child: _buildHeader(context)),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace20,
                ),
                sliver: SliverToBoxAdapter(child: _buildSyncStatus(context)),
              ),
              if (_editing)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    AppTheme.metrics.kSpace20,
                    AppTheme.metrics.kSpace8,
                    AppTheme.metrics.kSpace20,
                    AppTheme.metrics.kSpace12,
                  ),
                  sliver: SliverToBoxAdapter(child: _buildEditHint(context)),
                ),
              if (visibleCount == 0)
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTheme.metrics.kSpace20,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _buildEmptyLayout(context, configured: configured),
                  ),
                ),
              for (final section in document.sections) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    AppTheme.metrics.kSpace20,
                    AppTheme.metrics.kSpace24,
                    AppTheme.metrics.kSpace20,
                    AppTheme.metrics.kSpace12,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _buildSectionHeader(
                      context,
                      section,
                      document.sections.length,
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTheme.metrics.kSpace20,
                  ),
                  sliver: SliverToBoxAdapter(
                    // 指标监听位于每张指标卡内部；这里保持静态，避免每秒
                    // 重建同分区的功能、天气、时钟卡片和拖拽目标。
                    child: _buildSectionGrid(
                      section,
                      visibleBySection[section.id] ?? const [],
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SizedBox(height: AppTheme.metrics.kSpace40),
              ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final s = AppSemantic.of(context);
    final anim = _cardAnimations[0];
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        return Opacity(
          opacity: anim.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, scaleW(20) * (1 - anim.value)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: AppTheme.metrics.kSpace12),
                // 标题不再做渐变：主色换成近黑之后渐变两端同色，ShaderMask 只剩
                // 一层无意义的蒙版开销，直接落到主文字色。
                Text(
                  '工坊系统',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize32,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                    height: 1.25,
                    letterSpacing: -0.5,
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace6),
                // 中文不做正向字距：拉丁字母拉开是排版惯例，CJK 拉开只会散。
                Text('实时监控 · 模块管理 · 一站式工具', style: AppTextStyles.body(context)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderActions(BuildContext context) {
    final s = AppSemantic.of(context);
    final compact = MediaQuery.sizeOf(context).width <= 600;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          IconButton(
            key: const ValueKey('dashboard-open-catalog'),
            onPressed: () => _openCatalog(),
            tooltip: '添加组件',
            icon: DrawIcon(
              StrokeIcons.addCircle,
              size: AppTheme.metrics.iconSize22,
              color: s.accentText,
            ),
          )
        else
          TextButton.icon(
            onPressed: () => _openCatalog(),
            icon: DrawIcon(
              StrokeIcons.add,
              size: AppTheme.metrics.iconSize16,
              color: s.accentText,
            ),
            label: const Text('添加组件'),
          ),
        if (_editing) ...[
          SizedBox(width: AppTheme.metrics.kSpace4),
          TextButton.icon(
            key: const ValueKey('dashboard-add-section'),
            onPressed: _createSection,
            icon: const Icon(Icons.create_new_folder_outlined, size: 16),
            label: const Text('新建分区'),
          ),
          SizedBox(width: AppTheme.metrics.kSpace4),
          FilledButton.tonal(
            onPressed: () => setState(() => _editing = false),
            child: const Text('完成'),
          ),
        ],
      ],
    );
  }

  Widget _buildEditHint(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '长按卡片整体拖动排序，点右上角 ··· 调整尺寸或移除；配置会自动保存。',
              style: AppTextStyles.caption(
                context,
              ).copyWith(color: s.accentText),
            ),
          ),
          TextButton(onPressed: _resetLayout, child: const Text('恢复默认')),
        ],
      ),
    );
  }

  Widget _buildEmptyLayout(BuildContext context, {required bool configured}) {
    return GestureDetector(
      onLongPress: () => setState(() => _editing = true),
      child: AppCard(
        fullWidth: true,
        onTap: _openCatalog,
        child: EmptyState(
          compact: true,
          icon: StrokeIcons.gridView,
          title: configured ? '当前没有可显示的组件' : '还没有添加组件',
          description: configured
              ? '布局已保留；切换回本机、开启节点服务或恢复访问权限后会自动显示。'
              : '从组件库选择系统状态、业务概览或常用功能入口。',
          action: FilledButton.icon(
            onPressed: _openCatalog,
            icon: const Icon(Icons.add),
            label: Text(configured ? '打开组件库' : '添加第一个组件'),
          ),
        ),
      ),
    );
  }

  Future<void> _openCatalog({String? sectionId}) async {
    await _layout.ensureInitialized();
    if (!mounted) return;
    final document = _layout.document;
    if (document == null || document.sections.isEmpty) return;
    final targetSectionId =
        document.sectionById(sectionId ?? '')?.id ?? document.sections.first.id;
    await showDashboardWidgetCatalog(
      context: context,
      layout: _layout,
      sectionId: targetSectionId,
      remoteMode: getIt<NodeSettingsService>().isRemoteMode,
      localNodeEnabled: getIt<NodeSettingsService>().localNodeEnabled.value,
    );
  }

  Future<void> _resetLayout() async {
    await _layout.reset();
  }

  void _removeWidget(String id) {
    unawaited(_layout.remove(id));
  }

  Widget _buildSyncStatus(BuildContext context) {
    return Obx(() {
      final status = _layout.syncStatus.value;
      if (status == DashboardSyncStatus.local) {
        return const SizedBox.shrink();
      }
      final label = switch (status) {
        DashboardSyncStatus.loading => '正在读取节点布局',
        DashboardSyncStatus.synced => '布局已同步',
        DashboardSyncStatus.saving => '正在保存布局',
        DashboardSyncStatus.dirty => '有未同步的修改',
        DashboardSyncStatus.error => '同步失败，修改已保留',
        DashboardSyncStatus.unsupported => '当前节点不支持布局同步',
        DashboardSyncStatus.local => '',
      };
      final issue =
          status == DashboardSyncStatus.error ||
          status == DashboardSyncStatus.unsupported;
      final s = AppSemantic.of(context);
      return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: _layout.syncError.value,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                key: const ValueKey('dashboard-sync-status'),
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: issue ? s.danger.color : s.textTertiary),
              ),
              if (issue)
                TextButton(
                  key: const ValueKey('dashboard-sync-retry'),
                  onPressed: () => unawaited(_layout.retrySync()),
                  child: const Text('重试'),
                ),
            ],
          ),
        ),
      );
    });
  }

  Widget _buildSectionHeader(
    BuildContext context,
    DashboardSection section,
    int sectionCount,
  ) {
    final s = AppSemantic.of(context);
    final index =
        _layout.document?.sections.indexWhere(
          (candidate) => candidate.id == section.id,
        ) ??
        0;
    return Row(
      children: [
        Container(
          width: scaleW(3),
          height: scaleW(16),
          decoration: BoxDecoration(
            color: s.accent,
            borderRadius: BorderRadius.circular(scaleW(2)),
          ),
        ),
        SizedBox(width: AppTheme.metrics.kSpace8),
        Expanded(
          child: Text(
            section.title,
            key: ValueKey('dashboard-section-title-${section.id}'),
            style: AppTextStyles.sectionTitle(context),
          ),
        ),
        if (_editing) ...[
          TextButton.icon(
            key: ValueKey('dashboard-add-to-section-${section.id}'),
            onPressed: () => _openCatalog(sectionId: section.id),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('添加到此分区'),
          ),
          PopupMenuButton<String>(
            key: ValueKey('dashboard-section-menu-${section.id}'),
            tooltip: '分区操作',
            onSelected: (value) => _onSectionAction(value, section, index),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'rename', child: Text('重命名')),
              PopupMenuItem(
                value: 'up',
                enabled: index > 0,
                child: const Text('上移'),
              ),
              PopupMenuItem(
                value: 'down',
                enabled: index >= 0 && index < sectionCount - 1,
                child: const Text('下移'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _onSectionAction(
    String action,
    DashboardSection section,
    int index,
  ) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null || !mounted) return;
    switch (action) {
      case 'rename':
        final title = await _showSectionNameDialog(
          title: '重命名分区',
          initialValue: section.title,
          confirmLabel: '保存',
        );
        if (title == null) return;
        await _commitDocument(
          document.renameSection(section.id, title),
          source: source,
        );
      case 'up':
      case 'down':
        final nextIndex = action == 'up' ? index - 1 : index + 1;
        if (nextIndex < 0 || nextIndex >= document.sections.length) return;
        final ids = document.sections.map((item) => item.id).toList();
        final id = ids.removeAt(index);
        ids.insert(nextIndex, id);
        await _commitDocument(document.reorderSections(ids), source: source);
      case 'delete':
        await _confirmRemoveSection(section);
    }
  }

  Future<void> _createSection() async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    final title = await _showSectionNameDialog(
      title: '新建分区',
      confirmLabel: '创建',
    );
    if (title == null) return;
    try {
      await _commitDocument(document.addSection(title), source: source);
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  Future<String?> _showSectionNameDialog({
    required String title,
    required String confirmLabel,
    String initialValue = '',
  }) async {
    final controller = TextEditingController(text: initialValue);
    final formKey = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: Form(
            key: formKey,
            child: TextFormField(
              key: const ValueKey('dashboard-section-name'),
              controller: controller,
              autofocus: true,
              maxLength: 30,
              decoration: const InputDecoration(
                labelText: '分区名称',
                hintText: '1..30 个字符',
              ),
              validator: (value) {
                final length = value?.trim().runes.length ?? 0;
                if (length < 1 || length > 30) return '名称需为 1..30 个字符';
                return null;
              },
              onFieldSubmitted: (_) {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmRemoveSection(DashboardSection section) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    if (document.sections.length == 1) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('至少保留一个分区')));
      }
      return;
    }

    final targets = document.sections
        .where((candidate) => candidate.id != section.id)
        .toList();
    var moveItems = section.items.isNotEmpty;
    var targetId = targets.first.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('删除分区'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('确认删除“${section.title}”？此操作会同步到当前节点。'),
                  if (section.items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    RadioGroup<bool>(
                      groupValue: moveItems,
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() => moveItems = value);
                      },
                      child: Column(
                        children: [
                          const RadioListTile<bool>(
                            value: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('移动到其他分区'),
                          ),
                          if (moveItems)
                            DropdownButtonFormField<String>(
                              initialValue: targetId,
                              decoration: const InputDecoration(
                                labelText: '目标分区',
                              ),
                              items: [
                                for (final target in targets)
                                  DropdownMenuItem(
                                    value: target.id,
                                    child: Text(target.title),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) targetId = value;
                              },
                            ),
                          const RadioListTile<bool>(
                            value: false,
                            contentPadding: EdgeInsets.zero,
                            title: Text('同时移除分区内组件'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppSemantic.of(context).danger.color,
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('删除分区'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true) return;
    try {
      await _commitDocument(
        document.removeSection(
          section.id,
          moveItemsTo: moveItems && section.items.isNotEmpty ? targetId : null,
        ),
        source: source,
      );
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  Future<void> _commitDocument(
    DashboardLayoutDocument next, {
    required DashboardLayoutMutationContext source,
  }) async {
    if (!_layout.isMutationCurrent(source)) return;
    try {
      await _layout.updateDocument(next, source: source);
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  void _showLayoutError(Object error) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('布局操作失败：$error')));
  }

  Map<String, _MetricData> _buildMetricData(BuildContext context) {
    final viz = AppVizSet.of(context);
    final snapshot = _metricsService.lastSnapshot;

    String fmtPercent(List<double> h) {
      if (h.isEmpty) return '--';
      return '${h.reduce(math.max).toStringAsFixed(1)}%';
    }

    String fmtPercentVal(List<double> h) {
      if (h.isEmpty) return '--';
      return '${h.reduce(math.min).toStringAsFixed(1)}%';
    }

    String fmtPercentAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return '${(h.reduce((a, b) => a + b) / h.length).toStringAsFixed(1)}%';
    }

    String fmtSpeedVal(double kbps) {
      if (kbps >= 1024) return '${(kbps / 1024).toStringAsFixed(2)} MB/s';
      return '${kbps.toStringAsFixed(0)} KB/s';
    }

    String fmtSpeedPeak(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce(math.max));
    }

    String fmtSpeedValley(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce(math.min));
    }

    String fmtSpeedAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce((a, b) => a + b) / h.length);
    }

    String fmtMemVal(double mb) {
      if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
      return '${mb.toStringAsFixed(0)} MB';
    }

    String fmtMemPeak(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce(math.max));
    }

    String fmtMemValley(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce(math.min));
    }

    String fmtMemAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce((a, b) => a + b) / h.length);
    }

    final nodeSettings = getIt<NodeSettingsService>();
    final showNodeRequests =
        nodeSettings.isRemoteMode || nodeSettings.localNodeEnabled.value;
    final nodeStatsUnavailable =
        showNodeRequests && !_metricsService.nodeStatsSupported;
    final metricsById = <String, _MetricData>{
      DashboardWidgets.cpu: _MetricData(
        id: DashboardWidgets.cpu,
        icon: StrokeIcons.memory,
        title: 'CPU',
        value: snapshot == null || _metricsService.hasError
            ? '--'
            : '${snapshot.cpuUsagePercent.toStringAsFixed(1)}%',
        history: List<double>.from(_metricsService.cpuHistory),
        viz: viz.sky,
        peak: fmtPercent(_metricsService.cpuHistory),
        valley: fmtPercentVal(_metricsService.cpuHistory),
        average: fmtPercentAvg(_metricsService.cpuHistory),
      ),
      DashboardWidgets.memory: _MetricData(
        id: DashboardWidgets.memory,
        icon: StrokeIcons.storage,
        title: '内存',
        value: snapshot == null || _metricsService.hasError
            ? '--'
            : _formatMemory(snapshot),
        history: List<double>.from(_metricsService.memHistory),
        viz: viz.amber,
        peak: fmtMemPeak(_metricsService.memHistory),
        valley: fmtMemValley(_metricsService.memHistory),
        average: fmtMemAvg(_metricsService.memHistory),
      ),
      DashboardWidgets.rx: _MetricData(
        id: DashboardWidgets.rx,
        icon: StrokeIcons.download,
        title: '下行',
        value:
            snapshot == null || _metricsService.hasError || nodeStatsUnavailable
            ? '--'
            : _formatSpeed(_metricsService.appRxKbps),
        history: List<double>.from(_metricsService.rxHistory),
        viz: viz.mint,
        peak: fmtSpeedPeak(_metricsService.rxHistory),
        valley: fmtSpeedValley(_metricsService.rxHistory),
        average: fmtSpeedAvg(_metricsService.rxHistory),
      ),
      DashboardWidgets.tx: _MetricData(
        id: DashboardWidgets.tx,
        icon: StrokeIcons.upload,
        title: '上行',
        value:
            snapshot == null || _metricsService.hasError || nodeStatsUnavailable
            ? '--'
            : _formatSpeed(_metricsService.appTxKbps),
        history: List<double>.from(_metricsService.txHistory),
        viz: viz.lilac,
        peak: fmtSpeedPeak(_metricsService.txHistory),
        valley: fmtSpeedValley(_metricsService.txHistory),
        average: fmtSpeedAvg(_metricsService.txHistory),
      ),
      if (showNodeRequests)
        DashboardWidgets.nodeRequests: _MetricData(
          id: DashboardWidgets.nodeRequests,
          icon: StrokeIcons.hub,
          title: '节点请求',
          value: _metricsService.hasError || nodeStatsUnavailable
              ? '--'
              : _metricsService.nodeRequestCount.toString(),
          history: List<double>.from(_metricsService.reqHistory),
          viz: viz.sea,
        ),
    };
    return metricsById;
  }

  Widget _buildSectionGrid(
    DashboardSection section,
    List<DashboardWidgetItem> items,
  ) {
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
        onLocationChanged: (location) =>
            _persistWeatherLocation(item, location, source: source),
      );
    } else if (item.widgetId == DashboardWidgets.temperature) {
      child = DashboardTemperatureCard(
        config: item.config,
        compact: placement.minimal,
        refreshController: _refreshController,
        onLocationChanged: (location) =>
            _persistWeatherLocation(item, location, source: source),
      );
    } else {
      child = switch (definition.kind) {
        DashboardWidgetKind.metric => ListenableBuilder(
          listenable: _metricsService,
          builder: (context, _) => _MetricCardWidget(
            width: placement.width,
            data: _buildMetricData(context)[item.widgetId]!,
            placement: placement,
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
        return Opacity(
          opacity: anim.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, scaleW(12) * (1 - anim.value)),
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  List<SmartContextMenuItem> _buildCardMenuItems(
    DashboardWidgetItem item,
    String sectionId,
  ) {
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
    await _commitDocument(
      document.resizeWidget(widgetId, size),
      source: source,
    );
  }

  Future<void> _moveWidgetToSection(String widgetId, String sectionId) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    final target = document.sectionById(sectionId);
    if (target == null) return;
    await _commitDocument(
      document.moveWidget(
        widgetId,
        toSectionId: sectionId,
        targetIndex: target.items.length,
      ),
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
    final remaining = section.items
        .where((item) => item.widgetId != draggedId)
        .toList();
    final targetIndex = remaining.indexWhere(
      (item) => item.widgetId == hover.widgetId,
    );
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
    if (!mounted ||
        (_hoverSectionId == null &&
            _hoverIndex == null &&
            _hoverCardId == null)) {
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
      if (!accepted ||
          draggedId == null ||
          sectionId == null ||
          index == null) {
        return;
      }
      if (document == null) return;
      final currentSection = document.sectionById(sectionId);
      final currentIndex = currentSection?.items.indexWhere(
        (item) => item.widgetId == draggedId,
      );
      if (currentIndex == index) return;
      try {
        if (source == null) return;
        await _commitDocument(
          document.moveWidget(
            draggedId,
            toSectionId: sectionId,
            targetIndex: index,
          ),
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

  AppViz _insightViz(BuildContext context, String id) {
    final viz = AppVizSet.of(context);
    return switch (id) {
      DashboardWidgets.ledgerInsight => viz.lagoon,
      DashboardWidgets.powerInsight => viz.amber,
      _ => viz.sky,
    };
  }

  _FeatureData _featureData(
    BuildContext context,
    DashboardWidgetDefinition definition,
  ) {
    final viz = AppVizSet.of(context);
    final identity = switch (definition.id) {
      DashboardWidgets.capture => viz.sky,
      DashboardWidgets.ledger => viz.lagoon,
      DashboardWidgets.aliyun => viz.amber,
      DashboardWidgets.tools => viz.lilac,
      DashboardWidgets.media => viz.coral,
      DashboardWidgets.lanTransfer => viz.mint,
      DashboardWidgets.powerStats => viz.amber,
      DashboardWidgets.mijia => viz.mint,
      DashboardWidgets.game => viz.lilac,
      DashboardWidgets.manga => viz.coral,
      DashboardWidgets.music => viz.sky,
      _ => viz.sea,
    };
    return _FeatureData(
      icon: definition.displayIcon,
      title: definition.displayTitle,
      description: definition.description,
      viz: identity,
      onTap: _editing ? null : () => _openWidget(context, definition),
    );
  }

  void _openWidget(BuildContext context, DashboardWidgetDefinition definition) {
    if (_editing || definition.location.isEmpty) return;
    context.go(definition.location);
  }
}

class _MetricData {
  final String id;
  final StrokeIcon icon;
  final String title;
  final String value;
  final List<double> history;
  final AppViz viz;
  final String? peak;
  final String? valley;
  final String? average;

  const _MetricData({
    required this.id,
    required this.icon,
    required this.title,
    required this.value,
    required this.history,
    required this.viz,
    this.peak,
    this.valley,
    this.average,
  });
}

class _FeatureData {
  final StrokeIcon icon;
  final String title;
  final String description;
  final AppViz viz;
  final VoidCallback? onTap;

  const _FeatureData({
    required this.icon,
    required this.title,
    required this.description,
    required this.viz,
    this.onTap,
  });
}

/// 概览指标卡列数：宽窗四张并排，窄窗保持两列。
///
/// 只按可用内容宽度分档，不看窗口像素，避免侧栏展开后同一窗口误判。
int dashboardMetricColumns(double availableWidth) =>
    availableWidth >= 960 ? 4 : 2;

/// 指标卡宽度：平分本行，不再用 300px 封顶把宽窗右侧留空。
double dashboardMetricCardWidth(
  double availableWidth,
  int columns,
  double spacing,
) {
  final usable = availableWidth - spacing * (columns - 1);
  return usable / columns;
}

class _MetricCardWidget extends StatefulWidget {
  final double width;
  final _MetricData data;
  final DashboardCardPlacement placement;

  const _MetricCardWidget({
    required this.width,
    required this.data,
    required this.placement,
  });

  @override
  State<_MetricCardWidget> createState() => _MetricCardWidgetState();
}

class _MetricCardWidgetState extends State<_MetricCardWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final viz = widget.data.viz;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.base,
        curve: AppMotion.standard,
        transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0, 0),
        width: widget.width,
        height: widget.placement.height,
        padding: EdgeInsets.all(m.kSpace14),
        // 卡片不再半透明叠背景模糊：实色表面 + 1px 描边 + 中性抬升就是它全部的
        // 高度信息，身份色只留在图标底和折线图上。
        decoration: AppCard.glassDecoration(
          context,
          borderRadius: m.radiusCard,
          borderColor: _hovered ? s.borderStrong : null,
          lifted: _hovered,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // 图标盒整体走宽度族：卡片宽是被 clamp 死的宽度族量，图标若吃字号族
                // 就会在用户字号 >1 时把这一行顶破（历史上侧栏图标条的同一条坑）。
                Container(
                  width: scaleW(28),
                  height: scaleW(28),
                  decoration: BoxDecoration(
                    // 水洗底 + 同色图标，替代整块渐变实底：渐变是旧语言的招牌
                    color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
                    borderRadius: m.radiusControl,
                  ),
                  child: Center(
                    child: DrawIcon(
                      widget.data.icon,
                      size: scaleW(16),
                      color: viz.base,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.data.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          weight: FontWeight.w500,
                          color: s.textSecondary,
                        ),
                      ),
                      SizedBox(height: m.kSpace2),
                      Text(
                        widget.data.value,
                        style:
                            AppTextStyles.role(
                              context,
                              fontSize: m.fontSize13,
                              weight: FontWeight.w600,
                              color: s.textSecondary,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (widget.placement.showMetricStats &&
                    (widget.data.peak != null ||
                        widget.data.valley != null ||
                        widget.data.average != null))
                  ConstrainedBox(
                    // 行尾这簇附属内容必须封顶：字号比例拉满时它自己就能吃掉整行，
                    // 上限取宽度族，跟行宽同比。
                    constraints: BoxConstraints(maxWidth: m.kSpace80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (widget.data.peak != null)
                          _statLine(context, '↑ ${widget.data.peak}'),
                        if (widget.data.valley != null)
                          _statLine(context, '↓ ${widget.data.valley}'),
                        if (widget.data.average != null)
                          _statLine(context, '≈ ${widget.data.average}'),
                      ],
                    ),
                  ),
              ],
            ),
            if (widget.placement.showHistory) ...[
              SizedBox(height: m.kSpace10),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: widget.placement.height >= 300
                        ? 104
                        : scaleW(40).clamp(32.0, 52.0),
                    child: _SparklineChart(
                      data: List<double>.from(widget.data.history),
                      viz: viz,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 峰值/谷值/均值这三行是次要中的次要，但要读得出来，不能用透明黑叠透明黑
  Widget _statLine(BuildContext context, String text) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.role(
        context,
        fontSize: AppTheme.metrics.fontSize9,
        weight: FontWeight.w600,
        color: AppSemantic.of(context).textTertiary,
        letterSpacing: 0.6,
      ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }
}

class _FeatureCardWidget extends StatefulWidget {
  final _FeatureData feature;
  final DashboardCardPlacement placement;

  const _FeatureCardWidget({required this.feature, required this.placement});

  @override
  State<_FeatureCardWidget> createState() => _FeatureCardWidgetState();
}

class _FeatureCardWidgetState extends State<_FeatureCardWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final viz = widget.feature.viz;
    // 功能卡是纵向结构：空间不足时压缩图标和间距；说明与“进入”的
    // 显隐统一由 placement 按实际宽高决定，避免同一规则出现第二份阈值。
    final dense = widget.placement.minimal || widget.placement.height < 200;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.feature.onTap,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0, 0),
          width: widget.placement.width,
          height: widget.placement.height,
          padding: EdgeInsets.all(
            dense ? m.kSpace12 : m.kSpace16,
          ),
          decoration: AppCard.glassDecoration(
            context,
            borderRadius: m.radiusCard,
            borderColor: _hovered ? s.borderStrong : null,
            lifted: _hovered,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: AppMotion.base,
                curve: AppMotion.standard,
                // 同指标卡：图标盒是宽度族，不能跟用户的字号比例一起长
                width: dense ? scaleW(32) : scaleW(40),
                height: dense ? scaleW(32) : scaleW(40),
                decoration: BoxDecoration(
                  color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
                  borderRadius: m.radiusControl,
                ),
                child: Center(
                  child: DrawIcon(
                    widget.feature.icon,
                    size: scaleW(24),
                    color: viz.base,
                  ),
                ),
              ),
              SizedBox(
                height: dense ? m.kSpace8 : m.kSpace12,
              ),
              Text(
                widget.feature.title,
                style: AppTextStyles.sectionTitle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (widget.placement.showDescription) ...[
                SizedBox(height: m.kSpace6),
                Expanded(
                  child: Text(
                    widget.feature.description,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.textSecondary,
                      height: 1.4,
                    ),
                    maxLines: widget.placement.height >= 300 ? 5 : 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ] else
                const Spacer(),
              // 「进入」是可点标签，走强调色而不是卡片身份色：
              // 淡紫/浅海蓝压在白卡上只有 1.9:1，读不出"这行能点"
              if (widget.placement.showFooter)
                Row(
                  children: [
                    Text(
                      '进入',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w600,
                        color: s.accent,
                      ),
                    ),
                    SizedBox(width: m.kSpace4),
                    AnimatedSlide(
                      duration: AppMotion.base,
                      curve: AppMotion.standard,
                      offset: Offset(_hovered ? 0.15 : 0.0, 0),
                      child: DrawIcon(
                        StrokeIcons.arrowForward,
                        size: m.iconSize16,
                        color: s.accent,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 迷你折线图（Sparkline），通过 [CustomPainter] 绘制渐变填充面积图。
class _SparklineChart extends StatelessWidget {
  const _SparklineChart({required this.data, required this.viz});

  final List<double> data;
  final AppViz viz;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SparklinePainter(data: data, viz: viz),
      child: const SizedBox.expand(),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({required this.data, required this.viz});

  final List<double> data;
  final AppViz viz;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;

    final maxVal = data.reduce(math.max);
    final scale = maxVal > 0 ? maxVal : 1.0;
    final chartHeight = size.height * 0.85;
    final bottomPadding = size.height * 0.15;

    final glowPaint = Paint()
      ..color = viz.base.withValues(alpha: 0.15)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final linePaint = Paint()
      ..shader = LinearGradient(
        colors: viz.gradient,
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ).createShader(Offset.zero & size)
      ..strokeWidth = AppTheme.metrics.strokeRegular
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          viz.base.withValues(alpha: 0.25),
          viz.to.withValues(alpha: 0.02),
        ],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.fill;

    final points = <Offset>[];
    final step = size.width / (data.length - 1);

    for (int i = 0; i < data.length; i++) {
      final x = i * step;
      final normalizedVal = (data[i] / scale).clamp(0.0, 1.0);
      final y = size.height - bottomPadding - normalizedVal * chartHeight;
      points.add(Offset(x, y));
    }

    final linePath = _buildSmoothPath(points);
    final fillPath = Path.from(linePath);
    fillPath.lineTo(points.last.dx, size.height);
    fillPath.lineTo(points.first.dx, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(linePath, glowPaint);
    canvas.drawPath(linePath, linePaint);

    if (points.isNotEmpty) {
      final lastPoint = points.last;
      final dotPaint = Paint()..color = viz.base;
      final dotGlow = Paint()
        ..color = viz.base.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
      canvas.drawCircle(lastPoint, 4, dotGlow);
      canvas.drawCircle(lastPoint, 2.5, dotPaint);
    }
  }

  Path _buildSmoothPath(List<Offset> points) {
    final path = Path();
    if (points.isEmpty) return path;

    path.moveTo(points.first.dx, points.first.dy);

    if (points.length == 2) {
      path.lineTo(points.last.dx, points.last.dy);
      return path;
    }

    for (int i = 0; i < points.length - 1; i++) {
      final p0 = i > 0 ? points[i - 1] : points[i];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = i < points.length - 2 ? points[i + 2] : points[i + 1];

      final cp1x = p1.dx + (p2.dx - p0.dx) / 6;
      final cp1y = p1.dy + (p2.dy - p0.dy) / 6;
      final cp2x = p2.dx - (p3.dx - p1.dx) / 6;
      final cp2y = p2.dy - (p3.dy - p1.dy) / 6;

      path.cubicTo(cp1x, cp1y, cp2x, cp2y, p2.dx, p2.dy);
    }

    return path;
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.data != data || old.viz.base != viz.base || old.viz.to != viz.to;
}
