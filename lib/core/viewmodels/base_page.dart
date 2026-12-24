library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/services/network_monitor.dart';
import 'package:slime_works/core/services/page_state_lifecycle.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'base_viewmodel.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '网络监听');

/// 基础页面（StatefulWidget）
abstract class BasePage<VM extends BaseViewModel> extends StatefulWidget {
  const BasePage({super.key});
}

/// 页面初始化状态
enum PageInitState {
  /// 初始化中
  loading,

  /// 初始化成功
  success,

  /// 初始化失败
  error,
}

/// 基础页面状态
abstract class BasePageState<VM extends BaseViewModel, T extends BasePage<VM>>
    extends State<T> {
  late VM viewModel;

  /// ViewModel 的唯一标识（可选，用于避免同类型实例冲突）
  String? get viewModelTag => null;

  final Connectivity _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  final NetworkTransitionTracker _networkTracker = NetworkTransitionTracker();
  bool _wasConnected = true;
  bool _autoRetrying = false;
  Timer? _slowLoadTimer;
  bool _slowLoad = false;
  bool? _pageVisible;
  int _initGeneration = 0;

  /// 当前页面标题（支持动态更新）
  String? _currentTitle;

  /// 页面初始化状态
  PageInitState _pageInitState = PageInitState.loading;

  /// 初始化错误信息
  String? _initErrorMessage;
  Object? _initError;

  /// 页面标题（可选，可被 setTitle 覆盖）
  String? get title => null;

  /// 是否显示 AppBar
  bool get showAppBar => true;

  /// 是否在初始化失败时显示错误页面
  bool get showErrorPageOnInitFailed => true;

  /// 是否启用网络状态监听和自动重连
  bool get enableNetworkMonitoring => true;

  /// 非空时启用页面筛选状态恢复；字段名应使用稳定的 snake_case。
  String? get pageStateKey => null;

  /// 只导出排序、分类等非敏感字段；搜索词、草稿和令牌禁止返回。
  Map<String, Object?> exportPageState() => const {};

  /// 冷启动初始化前调用；只执行一次，非法值由页面自行校验。
  void restorePageState(Map<String, Object?> filters) {}

  PageStateLifecycleState? _pageStateLifecycle;
  String? _filterRegistrationKey;
  bool _pageStateRestored = false;

  void _registerPageState() {
    final key = pageStateKey;
    if (key == null) return;
    final lifecycle = PageStateLifecycle.maybeOf(context);
    if (!identical(lifecycle, _pageStateLifecycle)) {
      _pageStateLifecycle?.unregisterFilters(_filterRegistrationKey);
      _pageStateLifecycle = lifecycle;
      _filterRegistrationKey = lifecycle?.registerFilters(key, exportPageState);
    }
  }

  Future<void> _restorePageStateIfNeeded() async {
    final key = pageStateKey;
    if (key == null || _pageStateRestored) return;
    _pageStateRestored = true;
    final lifecycle = _pageStateLifecycle;
    if (lifecycle == null) return;
    await lifecycle.ready;
    if (!mounted || !lifecycle.consumeFiltersForPage(key)) return;
    final snapshot = lifecycle.coldStartSnapshot;
    if (snapshot != null) {
      restorePageState(PageStateSnapshot.filtersForPage(snapshot.filters, key));
    }
  }

  /// 首屏骨架类型；仪表盘等特殊页面可覆盖。
  Widget buildLoadingSkeleton(BuildContext context) => const ListSkeleton();

  /// 首屏 loading 的完整内容。
  ///
  /// 默认只显示骨架；有稳定筛选/工具栏的页面可覆盖此方法保留外壳，
  /// 只把数据区域换成 [buildLoadingSkeleton]，避免加载完成后整页下移。
  Widget buildLoadingContent(BuildContext context) =>
      buildLoadingSkeleton(context);

  /// 首屏 loading / error 切换到正文时是否整页交叉淡入。
  ///
  /// 加载态与正文共用同一页面外壳的页面应返回 false，避免交叉淡入期间
  /// 同时存在两份相同 key 的外壳。
  bool get animateInitTransition => true;

  /// 初始化失败后，已有内容是否仍可展示。默认失败页保留重试入口。
  bool get keepContentOnInitError => false;

  /// 当前是否已有可保留的列表/内容；与 [keepContentOnInitError] 共同决定错误形态。
  bool get hasDisplayableContent => false;

  /// 供页面把初始化错误并入已有内容上方的非遮挡提示。
  Object? get initializationError => _initError;

  /// 首屏失败页的重试动作；默认重新执行初始化，有幂等缓存的页面可覆盖。
  Future<void> retryInitialization() => _initializePage();

  /// 创建 ViewModel（子类必须实现）
  VM createViewModel();

  /// 构建页面内容（子类必须实现）
  Widget buildContent(BuildContext context);

  /// 页面初始化（可选覆盖，用于加载初始数据）
  Future<void> onPageInit() async {
    // 默认调用 ViewModel 的异步初始化
    await viewModel.onInitAsync();
  }

  /// 请求或获取数据的生命周期方法
  ///
  /// 此方法会在以下情况下被调用：
  /// 1. 页面初始化时（如果 onPageInit 中调用）
  /// 2. 网络重连时（如果启用了 enableNetworkMonitoring）
  /// 3. 手动调用刷新时
  ///
  /// 子类应该覆盖此方法来实现具体的数据获取逻辑
  Future<void> fetchData() async {
    // 默认实现为空，子类可根据需要覆盖
  }

  /// 网络重连时调用（可选覆盖）
  ///
  /// 默认行为：调用 fetchData() 重新获取数据
  Future<void> onNetworkReconnected() async {
    // 网络恢复时重新获取数据
    await fetchData();
  }

  /// 动态设置标题
  void setTitle(String? newTitle) {
    if (mounted) {
      setState(() {
        _currentTitle = newTitle;
      });
    }
  }

  /// 获取当前显示的标题
  String? get currentTitle => _currentTitle ?? title;

  /// 构建 AppBar（可选覆盖）
  PreferredSizeWidget? buildAppBar(BuildContext context) {
    if (!showAppBar) return null;
    final displayTitle = currentTitle;
    if (displayTitle == null) return null;

    final m = AppTheme.metrics;
    return AppBar(
      title: Text(displayTitle),
      actions: [const FeedbackBell(), SizedBox(width: m.kSpace8)],
    );
  }

  /// 构建错误页面（可选覆盖）
  Widget buildErrorPage(BuildContext context, String errorMessage) {
    return RefreshableEmptyView(
      onRefresh: retryInitialization,
      child: AsyncErrorView(
        error: _initError ?? errorMessage,
        onRetry: retryInitialization,
      ),
    );
  }

  /// 初始化页面
  Future<void> _initializePage() async {
    if (!mounted) return;
    final generation = ++_initGeneration;
    _registerPageState();
    await _restorePageStateIfNeeded();
    if (!mounted || generation != _initGeneration) return;

    setState(() {
      _pageInitState = PageInitState.loading;
      _initErrorMessage = null;
      _initError = null;
      _slowLoad = false;
    });
    _slowLoadTimer?.cancel();
    _slowLoadTimer = Timer(const Duration(seconds: 12), () {
      if (mounted && _pageInitState == PageInitState.loading) {
        setState(() => _slowLoad = true);
      }
    });

    try {
      await onPageInit();
      if (mounted && generation == _initGeneration) {
        setState(() {
          _pageInitState = PageInitState.success;
          _slowLoad = false;
        });
      }
    } catch (e) {
      if (mounted && generation == _initGeneration) {
        final error = AppError.from(e);
        setState(() {
          _pageInitState = PageInitState.error;
          _initError = e;
          _initErrorMessage = error.message;
        });
      }
    } finally {
      if (generation == _initGeneration) _slowLoadTimer?.cancel();
    }
  }

  @override
  void initState() {
    super.initState();
    viewModel = createViewModel();

    // 异步初始化页面
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializePage();
    });

    // 如果启用网络监听，添加网络状态监听
    if (enableNetworkMonitoring) {
      _startNetworkMonitoring();
    }
  }

  /// 开始网络状态监听
  void _startNetworkMonitoring() async {
    try {
      final initial = await _connectivity.checkConnectivity();
      _networkTracker.update(initial);
      _wasConnected = _isConnected(initial);
      if (kDebugMode) {
        _logger.info(
          '[网络监听] 初始网络状态: ${initial.map((e) => e.name).join(", ")} | 已连接: $_wasConnected',
        );
      }
    } catch (e) {
      _wasConnected = true;
      if (kDebugMode) {
        _logger.error('[网络监听] 获取初始状态失败: $e');
      }
    }

    // await 期间页面可能已经销毁：此时再订阅会留下无人取消的 StreamSubscription。
    if (!mounted) return;
    _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
      final isConnected = _isConnected(results);
      if (kDebugMode) {
        _logger.info(
          '[网络监听] 网络状态变化: ${results.map((e) => e.name).join(", ")} | 已连接: $isConnected | 之前状态: $_wasConnected',
        );
      }

      final recovered = _networkTracker.update(results);
      _wasConnected = isConnected;
      if (recovered) {
        if (kDebugMode) {
          _logger.info('[网络监听] 检测到网络恢复，触发 onNetworkReconnected()');
        }
        if (mounted && !_autoRetrying && TickerMode.valuesOf(context).enabled) {
          _autoRetrying = true;
          Future<void>(() async {
            try {
              if (GetIt.instance.isRegistered<NodeSettingsService>()) {
                await GetIt.instance<NodeSettingsService>()
                    .recheckOfflineNodes();
              }
              if (!mounted) return;
              if (_pageInitState == PageInitState.error) {
                await retryInitialization();
              } else {
                await onNetworkReconnected();
              }
            } catch (_) {
              // 页面自身的加载状态负责展示失败，监听异常不能进入 Zone。
            } finally {
              _autoRetrying = false;
            }
          });
        }
      } else if (_wasConnected && !isConnected) {
        _wasConnected = false;
        if (kDebugMode) {
          _logger.info('[网络监听] 检测到网络断开');
        }
      }
    });

    if (kDebugMode) {
      _logger.info('[网络监听] 已启用：根据设备网络状态触发数据刷新');
    }
  }

  bool _isConnected(List<ConnectivityResult> results) {
    return results.any((result) => result != ConnectivityResult.none);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (pageStateKey != null) _registerPageState();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_pageVisible != visible) {
      _pageVisible = visible;
      viewModel.onPageVisibilityChanged(visible);
    }
  }

  @override
  void dispose() {
    if (_pageVisible == true) {
      _pageVisible = false;
      viewModel.onPageVisibilityChanged(false);
    }
    if (pageStateKey != null) {
      _pageStateLifecycle?.unregisterFilters(_filterRegistrationKey);
    }
    _initGeneration++;
    _slowLoadTimer?.cancel();
    _connectivitySub?.cancel();
    _connectivitySub = null;

    // 触发 GetxController 的关闭回调，并从 GetX 注册表中删除
    try {
      if (viewModelTag != null) {
        Get.delete<VM>(tag: viewModelTag, force: true);
      } else {
        // 仅当注册的实例就是当前实例时才删除，避免影响其他页面
        try {
          final registered = Get.find<VM>();
          if (identical(registered, viewModel)) {
            // permanent 注册的 ViewModel 要跨页面存活（如媒体库封面队列、播放进度），
            // 而 Get.delete 的 force 会绕过 permanent 标记把它连同定时器一起销毁；
            // 不拦这一下，切页后任务队列与进度状态会全部重建归零。
            final isPermanent = GetInstance()
                .getInstanceInfo<VM>(tag: viewModelTag)
                .isPermanent;
            if (isPermanent != true) {
              Get.delete<VM>(force: true);
            }
          } else {
            viewModel.onClose();
          }
        } catch (_) {
          viewModel.onClose();
        }
      }
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: buildAppBar(context),
      backgroundColor: Colors.transparent,
      body: _buildBody(context),
    );
  }

  /// 按页面配置决定是否给首屏状态切换套整页交叉淡入。
  Widget _withInitTransition(String key, Widget child) {
    if (!animateInitTransition) return child;
    return SkeletonSwitcher(
      child: KeyedSubtree(key: ValueKey(key), child: child),
    );
  }

  /// 构建页面主体
  Widget _buildBody(BuildContext context) {
    // 显示初始化错误页面；已有旧数据时由页面内联提示承接，保留可操作性。
    if (_pageInitState == PageInitState.error &&
        showErrorPageOnInitFailed &&
        !(keepContentOnInitError && hasDisplayableContent)) {
      return _withInitTransition(
        'base-page-error',
        buildErrorPage(context, _initErrorMessage ?? '未知错误'),
      );
    }

    // 首屏按真实内容结构展示骨架；慢请求只补充说明，不换成整页转圈。
    if (_pageInitState == PageInitState.loading &&
        !(keepContentOnInitError && hasDisplayableContent)) {
      return _withInitTransition(
        'base-page-loading',
        Column(
          children: [
            Expanded(child: buildLoadingContent(context)),
            if (_slowLoad)
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: AppTheme.metrics.kSpace12,
                  ),
                  child: Text(
                    '网络响应较慢，正在等待数据…',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // 初始化成功，显示正常内容
    return _withInitTransition(
      'base-page-content',
      GetBuilder<VM>(
        tag: viewModelTag,
        init: viewModel,
        builder: (_) {
          // ViewModel 的一次性错误统一进入顶部 Toast；按 VM 实例去重，
          // 避免多个 GetBuilder 或下一帧重建重复弹出同一条错误。
          final errorMessage = viewModel.errorMessage;
          if (errorMessage != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || viewModel.errorMessage != errorMessage) return;
              AppFeedback.error(
                errorMessage,
                key: 'base-page-error-${identityHashCode(viewModel)}',
              );
              viewModel.clearError();
            });
          }

          // 刷新时保留已有内容，顶部细进度条表示请求仍在进行，避免整页闪烁。
          // 始终保留同一 Stack 结构，loading 切换不重建内容子树，骨架才能持续淡出。
          final content = buildContent(context);
          return Stack(
            fit: StackFit.expand,
            children: [
              content,
              if (viewModel.isLoading)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    minHeight: AppTheme.metrics.strokeRegular,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
