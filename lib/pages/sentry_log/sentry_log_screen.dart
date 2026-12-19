import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_log_reporter.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/components/node/node_switcher_button.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/sentry_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/sentry_log/components/app_log_terminal.dart';
import 'package:slime_works/pages/sentry_log/components/device_log_view.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_filter_bar.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_list.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_stats_panel.dart';
import 'package:slime_works/view_models/sentry_log/app_log_viewmodel.dart';
import 'package:slime_works/view_models/sentry_log/device_log_viewmodel.dart';
import 'package:slime_works/view_models/sentry_log/sentry_log_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';

const Loggers _logger = Loggers(name: 'Sentry日志');

/// 日志中心页面
class SentryLogScreen extends StatefulWidget {
  const SentryLogScreen({
    super.key,
    this.initialDeviceId = '',
    this.deviceOnly = false,
  });

  /// 从诊断设置直达时选中当前设备；普通日志中心默认查看全部设备。
  final String initialDeviceId;

  /// 移动端诊断入口只需要设备日志，不初始化 Sentry/本机应用日志。
  final bool deviceOnly;

  @override
  State<SentryLogScreen> createState() => _SentryLogScreenState();
}

class _SentryLogScreenState extends State<SentryLogScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  SentryLogViewModel? _viewModel;
  AppLogViewModel? _appLogViewModel;
  late DeviceLogViewModel _deviceLogViewModel;
  bool _pageVisible = true;
  bool _appActive = true;
  TabController? _tabController;
  SentrySettingsService? _sentrySettings;
  NodeSettingsService? _nodeService;

  late bool _showAppLogs = false;
  late bool _showDeviceLogs = widget.deviceOnly;

  // 节点状态监听
  StreamSubscription? _nodeListSub;
  StreamSubscription? _nodeConnectivitySub;
  StreamSubscription? _currentNodeSub;

  // 入场动画控制器
  late final AnimationController _entranceController;
  late final Animation<double> _entranceAnimation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (!widget.deviceOnly) {
      _viewModel = Get.put(SentryLogViewModel());
      _appLogViewModel = Get.put(AppLogViewModel());
      _tabController = TabController(length: 2, vsync: this);
      _sentrySettings = GetIt.instance.get<SentrySettingsService>();
    }
    _deviceLogViewModel = Get.put(
      DeviceLogViewModel(initialDeviceId: widget.initialDeviceId),
    );
    _nodeService = GetIt.instance.get<NodeSettingsService>();

    // 入场动画：淡入 + 上滑
    _entranceController = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
    );
    _entranceAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: AppMotion.decelerate,
    );

    _nodeListSub = _nodeService!.remoteNodes.listen((_) {
      if (mounted) setState(() {});
    });
    _nodeConnectivitySub = _nodeService!.nodeConnectivity.listen((_) {
      if (mounted) setState(() {});
    });
    _currentNodeSub = _viewModel?.currentNodeId.listen((_) {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.deviceOnly) {
        _deviceLogViewModel.loadInitial();
      } else {
        _viewModel?.loadInitialData();
      }
      _entranceController.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible = TickerMode.valuesOf(context).enabled;
    _syncPollingActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _appActive = true;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _appActive = false;
    } else {
      return;
    }
    _syncPollingActivity();
  }

  void _syncPollingActivity() {
    final active = _pageVisible && _appActive;
    _viewModel?.setPageActive(active && !_showAppLogs && !_showDeviceLogs);
    _deviceLogViewModel.setPageActive(active);
    _appLogViewModel?.setPageActive(active);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _nodeListSub?.cancel();
    _nodeConnectivitySub?.cancel();
    _currentNodeSub?.cancel();
    _tabController?.dispose();
    _entranceController.dispose();
    try {
      Get.delete<SentryLogViewModel>(force: true);
    } catch (_) {}
    try {
      Get.delete<AppLogViewModel>(force: true);
    } catch (_) {}
    try {
      Get.delete<DeviceLogViewModel>(force: true);
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final theme = Theme.of(context);
    final s = AppSemantic.of(context);

    return ScreenChrome(
      data: ScreenChromeData(
        title: widget.deviceOnly
            ? '本设备诊断日志'
            : (_showAppLogs ? '应用日志' : (_showDeviceLogs ? '设备日志' : '日志中心')),
        actions: [
          if (!_showAppLogs && !_showDeviceLogs && !widget.deviceOnly) ...[
            _buildNodeSwitcher(context, theme, m, s),
            SizedBox(width: m.kSpace8),
          ],
          if (_showDeviceLogs && _deviceLogViewModel.canUseNodeSource)
            Obx(() {
              // 先订阅选中节点，保证远程/本机切换时按钮与可见性都会重建。
              final selectedNodeId = _deviceLogViewModel.selectedNodeId.value;
              if (_nodeService!.isRemoteMode) return const SizedBox.shrink();
              return NodeSwitcherButton(
                nodeService: _nodeService!,
                currentNodeId: selectedNodeId,
                onNodeSelected: _deviceLogViewModel.switchNode,
              );
            }),
          if (_showDeviceLogs) ...[
            SizedBox(width: m.kSpace8),
            _buildActionButton(
              context: context,
              icon: StrokeIcons.refresh,
              tooltip: '刷新设备日志',
              onPressed: _deviceLogViewModel.loadInitial,
            ),
          ],
          if (!widget.deviceOnly) ...[
            _buildDeviceLogToggle(context, theme, m, s),
            SizedBox(width: m.kSpace4),
            _buildAppLogToggle(context, theme, m, s),
          ],
          SizedBox(width: m.kSpace4),
          if (!_showAppLogs && !_showDeviceLogs) ...[
            _buildActionButton(
              context: context,
              icon: StrokeIcons.refresh,
              tooltip: '刷新',
              onPressed: () => _viewModel?.reloadData(),
            ),
            _buildActionButton(
              context: context,
              icon: StrokeIcons.download,
              tooltip: '导出',
              onPressed: () => _exportLogs(context),
            ),
            // 远程节点模式下：把本地日志一键推到节点，节点落到
            // logs/client_<日期>.log。用户报「没数据」时，这样能在节点
            // 机器上直接看到客户端当时的请求与异常，不用让用户导日志。
            if (getIt<NodeSettingsService>().isRemoteMode)
              _buildActionButton(
                context: context,
                icon: StrokeIcons.upload,
                tooltip: '上报到节点',
                onPressed: () => _reportLogsToNode(context),
              ),
          ],
        ],
      ),
      child: Container(
        // color: Colors.red,
        color: Colors.transparent,
        child: AnimatedBuilder(
          animation: _entranceAnimation,
          builder: (context, _) {
            return Opacity(
              opacity: _entranceAnimation.value.clamp(0.0, 1.0),
              child: Transform.translate(
                // 位移走宽度族：窗口拖大时上浮距离要跟着长
                offset: Offset(0, scaleW(16) * (1 - _entranceAnimation.value)),
                child: _showAppLogs
                    ? AppLogTerminal(viewModel: _appLogViewModel!)
                    : _showDeviceLogs
                    ? DeviceLogView(viewModel: _deviceLogViewModel)
                    : Column(
                        children: [
                          SentryLogFilterBar(
                            viewModel: _viewModel!,
                            onFilterChanged: () => _viewModel!.applyFilter(),
                          ),
                          _buildTabBar(context, theme, m, s),
                          SizedBox(height: m.kSpace12),
                          Expanded(
                            child: TabBarView(
                              controller: _tabController!,
                              children: [
                                SentryLogList(viewModel: _viewModel!),
                                SentryLogStatsPanel(viewModel: _viewModel!),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 构建毛玻璃风格 TabBar
  Widget _buildTabBar(
    BuildContext context,
    ThemeData theme,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: m.kSpace16),
      child: ClipRRect(
        borderRadius: m.radius12,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: AppGlass.blurSoft,
            sigmaY: AppGlass.blurSoft,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: s.glassTint,
              borderRadius: m.radius12,
              border: Border.all(
                color: s.glassBorder,
                width: AppTheme.metrics.strokeUltraThin,
              ),
              boxShadow: [
                ...s.elevation(Elevation.raised),
                BoxShadow(
                  color: s.accent.withAlpha(6),
                  blurRadius: scaleW(20),
                  offset: Offset(0, scaleW(4)),
                ),
              ],
            ),
            child: TabBar(
              controller: _tabController!,
              indicatorSize: TabBarIndicatorSize.label,
              indicator: UnderlineTabIndicator(
                borderSide: BorderSide(color: s.accent, width: 3),
                insets: EdgeInsets.symmetric(horizontal: -m.kSpace8),
              ),
              labelColor: s.accent,
              unselectedLabelColor: s.textTertiary,
              labelStyle: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w400,
              ),
              dividerColor: Colors.transparent,
              padding: EdgeInsets.symmetric(horizontal: m.kSpace24),
              tabs: [
                Tab(
                  height: m.kSpace40,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DrawIcon(StrokeIcons.listAlt, size: m.iconSize16),
                      SizedBox(width: m.kSpace6),
                      const Text('日志列表'),
                    ],
                  ),
                ),
                Tab(
                  height: m.kSpace40,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DrawIcon(StrokeIcons.insights, size: m.iconSize16),
                      SizedBox(width: m.kSpace6),
                      const Text('统计'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceLogToggle(
    BuildContext context,
    ThemeData theme,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    return TextButton.icon(
      onPressed: () {
        setState(() {
          _showDeviceLogs = !_showDeviceLogs;
          if (_showDeviceLogs) _showAppLogs = false;
        });
        _syncPollingActivity();
        if (_showDeviceLogs) _deviceLogViewModel.loadInitial();
      },
      icon: DrawIcon(
        StrokeIcons.devices,
        size: m.iconSize16,
        color: _showDeviceLogs ? s.accent : s.textPrimary,
      ),
      label: Text(
        '设备日志',
        style: TextStyle(
          color: _showDeviceLogs ? s.accent : s.textPrimary,
          fontWeight: _showDeviceLogs ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      style: TextButton.styleFrom(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace10,
          vertical: m.kSpace8,
        ),
        backgroundColor: _showDeviceLogs
            ? s.accentContainer
            : s.surfaceSunken.withAlpha(200),
        shape: RoundedRectangleBorder(borderRadius: m.radiusControl),
      ),
    );
  }

  Widget _buildAppLogToggle(
    BuildContext context,
    ThemeData theme,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    final activeRole = s.success;
    final activeColor = activeRole.color;

    return MouseRegion(
      onEnter: (_) => setState(() => _appLogToggleHovered = true),
      onExit: (_) => setState(() => _appLogToggleHovered = false),
      child: GestureDetector(
        onTap: () {
          setState(() {
            _showAppLogs = !_showAppLogs;
            if (_showAppLogs) _showDeviceLogs = false;
          });
          _syncPollingActivity();
          if (_showAppLogs) {
            _appLogViewModel?.loadLogs();
          }
        },
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace10,
            vertical: m.kSpace6,
          ),
          decoration: BoxDecoration(
            gradient: _showAppLogs
                ? LinearGradient(
                    colors: [activeColor.withAlpha(30), s.accent.withAlpha(15)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: _showAppLogs ? null : s.surfaceSunken.withAlpha(200),
            borderRadius: m.radiusControl,
            border: Border.all(
              color: _showAppLogs
                  ? activeRole.containerBorder
                  : (_appLogToggleHovered ? s.accent.withAlpha(40) : s.border),
              width: _showAppLogs ? 1 : 0.5,
            ),
            boxShadow: _showAppLogs
                ? [
                    BoxShadow(
                      color: activeColor.withAlpha(20),
                      blurRadius: scaleW(12),
                      offset: Offset(0, scaleW(2)),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: s.accent.withAlpha(6),
                      blurRadius: scaleW(8),
                      offset: Offset(0, scaleW(2)),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: AppMotion.base,
                child: DrawIcon(
                  _showAppLogs ? StrokeIcons.terminal : StrokeIcons.smartToy,
                  key: ValueKey(_showAppLogs),
                  size: m.iconSize16,
                  color: _showAppLogs ? activeColor : s.textPrimary,
                ),
              ),
              SizedBox(width: m.kSpace6),
              AnimatedDefaultTextStyle(
                duration: AppMotion.base,
                style: theme.textTheme.bodySmall!.copyWith(
                  color: _showAppLogs ? activeColor : s.textPrimary,
                  fontWeight: _showAppLogs ? FontWeight.w600 : FontWeight.w400,
                ),
                child: const Text('应用日志'),
              ),
              if (_showAppLogs) ...[
                SizedBox(width: m.kSpace4),
                Container(
                  width: m.kSpace6,
                  height: m.kSpace6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: activeColor,
                    boxShadow: [
                      BoxShadow(
                        color: activeColor.withAlpha(50),
                        blurRadius: scaleW(4),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool _appLogToggleHovered = false;

  /// 构建节点切换器
  Widget _buildNodeSwitcher(
    BuildContext context,
    ThemeData theme,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    if (_sentrySettings == null || _nodeService == null) {
      return const SizedBox.shrink();
    }

    return Obx(() {
      // 同上：先读可观察量注册依赖，远程模式提前返回时才不会触发
      // “improper use of a GetX” 断言。
      final currentNodeId = _viewModel!.currentNodeId.value;
      if (_nodeService!.isRemoteMode) return const SizedBox.shrink();
      return NodeSwitcherButton(
        nodeService: _nodeService!,
        currentNodeId: currentNodeId,
        onNodeSelected: (nodeId) => _viewModel!.switchNode(nodeId),
      );
    });
  }

  /// 构建操作按钮（带悬停发光效果）
  Widget _buildActionButton({
    required BuildContext context,
    required StrokeIcon icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return _ActionButtonWidget(
      icon: icon,
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }

  /// 把当前日志上报到远程节点（节点侧落盘到 logs/client_<日期>.log）
  Future<void> _reportLogsToNode(BuildContext context) async {
    final reporter = getIt<NodeLogReporter>();
    // 手动上报不受出错限流影响：用户主动点的就应该发出去
    reporter.resetThrottle();
    final ok = await reporter.reportFailure(
      'manual-report',
      extra: <String, Object?>{
        'source': '设置页手动上报',
        'node': getIt<NodeSettingsService>().activeNode?.name ?? '',
      },
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.success(
        '日志已上报到节点，可在节点的 logs/client_<日期>.log 查看',
      );
    } else {
      AppFeedback.error('上报失败：当前没有可用的远程节点或网络不通');
    }
  }

  /// 导出日志到本地文件
  void _exportLogs(BuildContext context) async {
    try {
      final json = await _viewModel!.exportLogs();
      if (json.isEmpty) {
        if (!mounted) return;
        AppFeedback.info('没有可导出的日志');
        return;
      }

      final directory = await _getExportDirectory();
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final file = File('$directory/sentry_log_export_$timestamp.json');
      await file.writeAsString(json);

      if (!mounted) return;
      AppFeedback.success(
        '日志已导出到: $directory/sentry_log_export_$timestamp.json',
      );
    } catch (e) {
      _logger.error('导出日志失败: $e');
      if (!mounted) return;
      AppFeedback.error('导出失败: $e');
    }
  }

  /// 获取导出目录路径
  Future<String> _getExportDirectory() async {
    if (Platform.isMacOS || Platform.isWindows) {
      return '${Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.'}/Downloads';
    }
    return '.';
  }
}

/// 操作按钮组件（带悬停发光 + 缩放动画）
class _ActionButtonWidget extends StatefulWidget {
  final StrokeIcon icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _ActionButtonWidget({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  State<_ActionButtonWidget> createState() => _ActionButtonWidgetState();
}

class _ActionButtonWidgetState extends State<_ActionButtonWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          margin: EdgeInsets.only(right: m.kSpace4),
          padding: EdgeInsets.all(m.kSpace8),
          decoration: BoxDecoration(
            // 悬停用水洗层，方向由语义角色决定，不再自己判明暗
            color: _hovered ? s.surfaceHover : Colors.transparent,
            borderRadius: m.radiusControl,
            boxShadow: _hovered
                ? [
                    BoxShadow(
                      color: s.accent.withAlpha(15),
                      blurRadius: scaleW(12),
                      offset: Offset(0, scaleW(2)),
                    ),
                  ]
                : null,
          ),
          child: AnimatedScale(
            scale: _hovered ? 1.08 : 1.0,
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            child: DrawIcon(
              widget.icon,
              size: m.iconSize18,
              color: s.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
