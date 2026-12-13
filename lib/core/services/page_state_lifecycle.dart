import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';

/// 后台快照的滚动数据由各页面的 [PageStorage] 桶汇聚到这里。
class PageStateLifecycle extends StatefulWidget {
  const PageStateLifecycle({
    super.key,
    required this.router,
    required this.restoration,
    required this.child,
    this.enabled = true,
    this.isPrivacyLocked = false,
    this.isRouteSupported,
  });

  final GoRouter router;
  final PageStateRestoration restoration;
  final Widget child;

  /// 桌面端无需这套进程恢复；测试可显式开启。
  final bool enabled;
  final bool isPrivacyLocked;
  final bool Function(String location)? isRouteSupported;

  static PageStateLifecycleState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<PageStateLifecycleState>();

  @override
  State<PageStateLifecycle> createState() => PageStateLifecycleState();
}

class PageStateLifecycleState extends State<PageStateLifecycle>
    with WidgetsBindingObserver {
  bool _enteredBackground = false;
  bool _restoredColdStart = false;
  final Map<String, double> _scrollOffsets = {};
  Timer? _saveDebounce;
  Future<void> _snapshotQueue = Future<void>.value();
  PageStateSnapshot? _coldStartSnapshot;
  PageStateSnapshot? get coldStartSnapshot => _coldStartSnapshot;
  late final Future<void> _ready;
  Future<void> get ready => _ready;
  bool _offsetApplied = false;

  final Set<String> _consumedFilterPages = {};

  /// 每个页面只消费一次冷启动筛选，进程内再次进入不得覆盖新状态。
  bool consumeFiltersForPage(String pageKey) {
    final snapshot = _coldStartSnapshot;
    if (snapshot == null) return false;
    final currentPath = Uri.parse(widget.router.state.uri.toString()).path;
    if (Uri.parse(snapshot.location).path != currentPath) return false;
    return _consumedFilterPages.add(pageKey);
  }

  String? _lastLocation;
  int _restoreAttempts = 0;

  static const Set<String> restorableFilterKeys = {
    'start_date',
    'end_date',
    'direction',
    'tx_type',
    'account_id',
    'category_id',
    'tag_ids',
    'min_amount',
    'max_amount',
    'source',
    'status',
    'preset',
    'calendar_mode',
    'calendar_month',
    'day_focus',
    // 主要列表的非敏感筛选；存储时带页面 key 前缀。
    'sort',
    'categories',
    'tag',
    'folder_id',
    'filter_tag',
  };

  bool get _shouldRestore => widget.enabled && !_restoredColdStart;

  bool _routeSupported(String location) {
    if (widget.isRouteSupported != null) {
      return widget.isRouteSupported!(location);
    }
    final nodeSettings = GetIt.instance.isRegistered<NodeSettingsService>()
        ? GetIt.instance<NodeSettingsService>()
        : null;
    return RouteAccessPolicy.redirectPath(
          Uri.parse(location).path,
          remoteMode: nodeSettings?.isRemoteMode ?? false,
          canAccess: RoleManager.canAccess,
        ) ==
        null;
  }

  /// 冷启动只恢复快照所在路由的主滚动位置。
  double? get restoredMainOffset {
    final snapshot = _coldStartSnapshot;
    if (snapshot == null || _offsetApplied) return null;
    final path = Uri.parse(snapshot.location).path;
    for (final entry in snapshot.scrollOffsets.entries) {
      if (entry.key.startsWith('$path#') || !entry.key.contains('#')) {
        return entry.value;
      }
    }
    return snapshot.scrollOffsets.values.firstOrNull;
  }

  void markOffsetApplied() {
    _offsetApplied = true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ready = _restoreIfNeeded();
  }

  Future<void> _restoreIfNeeded() async {
    if (!_shouldRestore) return;
    _restoredColdStart = true;
    final snapshot = await widget.restoration.takeInitialSnapshot(
      supported: _routeSupported,
      allowedFilterKeys: restorableFilterKeys,
    );
    if (!mounted || snapshot == null) return;
    final initialLocation = widget.router.state.uri.toString();
    final location = snapshot.location;
    if (initialLocation != '/dashboard' && initialLocation != location) {
      _coldStartSnapshot = null;
      return;
    }
    _coldStartSnapshot = snapshot;
    // 首帧后再 go，避免和启动深链、节点初始化同时改路由。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentLocation = widget.router.state.uri.toString();
      if (currentLocation != initialLocation &&
          currentLocation != location) {
        // Widget 深链或鉴权重定向已经接管启动导航，旧页面不能覆盖它。
        _coldStartSnapshot = null;
        return;
      }
      if (currentLocation == location) return;
      try {
        widget.router.go(location);
      } catch (error) {
        debugPrint('页面恢复路由失败: $error');
      }
    });
  }

  /// 滚动通知只更新内存；切后台时一次性写盘，避免每帧写 SharedPreferences。
  void updateScroll(String location, double pixels) {
    if (!widget.enabled || pixels < 0) return;
    final path = Uri.parse(widget.router.state.uri.toString()).path;
    _scrollOffsets['$path#$location'] = pixels;
  }

  Map<String, double> consumeOffsetsFor(String location) {
    final result = <String, double>{};
    for (final entry in _scrollOffsets.entries) {
      if (entry.key.startsWith('$location#')) {
        result[entry.key.substring(location.length + 1)] = entry.value;
      }
    }
    return result;
  }

  Map<String, Object?> _collectFilters(String path) {
    final filters = <String, Object?>{};
    for (final entry in _filterProviders.entries) {
      if (entry.key.startsWith('$path#')) {
        final pageKey = entry.key.substring(path.length + 1);
        final values = entry.value();
        values.forEach((field, value) {
          filters['$pageKey.$field'] = value;
        });
      }
    }
    return filters;
  }

  final Map<String, Map<String, Object?> Function()> _filterProviders = {};

  void registerFilters(
    String pageKey,
    Map<String, Object?> Function() provider,
  ) {
    final path = Uri.parse(widget.router.state.uri.toString()).path;
    _filterProviders['$path#$pageKey'] = provider;
  }

  void unregisterFilters(String pageKey) {
    final path = Uri.parse(widget.router.state.uri.toString()).path;
    _filterProviders.remove('$path#$pageKey');
  }

  Future<void> _enqueueSnapshotWrite(Future<void> Function() operation) {
    final result = _snapshotQueue.then((_) => operation());
    // 单次写入失败不能卡住后续保存和清理。
    _snapshotQueue = result.catchError((Object _) {});
    return result;
  }

  Future<void> saveSnapshot() {
    if (!widget.enabled || widget.isPrivacyLocked) return Future.value();
    final location = widget.router.state.uri.toString();
    if (!_routeSupported(location)) return Future.value();
    final path = Uri.parse(location).path;
    final restoration = widget.restoration;
    final snapshot = PageStateSnapshot(
      location: location,
      scrollOffsets: consumeOffsetsFor(path),
      filters: _collectFilters(path),
      savedAt: DateTime.now(),
    );
    return _enqueueSnapshotWrite(
      () => restoration.save(
        snapshot,
        allowedFilterKeys: restorableFilterKeys,
      ),
    );
  }

  void scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 250), saveSnapshot);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.enabled) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 只在真正退到后台时保存；inactive 还包括控制中心、来电和系统弹窗，
      // 此时若误判恢复会清掉仍需保留的后台快照。
      _enteredBackground = true;
      unawaited(saveSnapshot());
    } else if (state == AppLifecycleState.resumed && _enteredBackground) {
      _enteredBackground = false;
      // 排在后台保存之后，避免慢保存晚于清理落盘。
      final restoration = widget.restoration;
      unawaited(_enqueueSnapshotWrite(restoration.clear));
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        _handleScroll(notification.metrics, notification.context);
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0) return false;
          _handleScroll(notification.metrics, notification.context);
          return false;
        },
        child: widget.child,
      ),
    );
  }

  void _handleScroll(ScrollMetrics metrics, BuildContext? context) {
    if (!widget.enabled || metrics.axis != Axis.vertical) return;
    final location = widget.router.state.uri.toString();
    final path = Uri.parse(location).path;
    final position = context == null
        ? null
        : Scrollable.maybeOf(context)?.position;
    // StatefulShell 的分支可能同时保留在树中；只记录当前路由主滚动体。
    if (position != null && position.debugLabel != null) return;
    updateScroll('main', metrics.pixels);
    if (_lastLocation != path) {
      _lastLocation = path;
      _restoreAttempts = 0;
    }
    if (_coldStartSnapshot != null && _restoreAttempts < 8) {
      _scheduleOffsetRestore(metrics, context);
    }
  }

  void _scheduleOffsetRestore(ScrollMetrics metrics, BuildContext? context) {
    final snapshot = _coldStartSnapshot;
    if (snapshot == null) return;
    final snapshotPath = Uri.parse(snapshot.location).path;
    final currentPath = Uri.parse(widget.router.state.uri.toString()).path;
    if (snapshotPath != currentPath) return;
    final target = restoredMainOffset;
    final position = context == null
        ? null
        : Scrollable.maybeOf(context)?.position;
    if (target == null ||
        position == null ||
        !position.hasContentDimensions ||
        position.axisDirection != AxisDirection.down) {
      return;
    }
    final max = position.maxScrollExtent;
    // 数据还没加载到足够高度时先等待后续列表变更，不把目标截断成 0。
    if (max + 1 < target && _restoreAttempts < 7) {
      _restoreAttempts++;
      return;
    }
    _restoreAttempts++;
    final clamped = target.clamp(0.0, max);
    if ((position.pixels - clamped).abs() > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!position.hasPixels) return;
        position.jumpTo(clamped);
      });
    }
    if (max + 1 >= target || _restoreAttempts >= 8) {
      markOffsetApplied();
    }
  }
}

/// 挂在每个路由内容外层，采集主滚动位置并在冷启动后通过 PageStorage 恢复。
class RestorablePageScroll extends StatefulWidget {
  const RestorablePageScroll({
    super.key,
    required this.pageKey,
    required this.child,
    this.restoration,
  });

  final String pageKey;
  final Widget child;

  /// 由测试注入；正式环境从最近的 PageStateLifecycle 获取。
  final PageStateSnapshot? restoration;

  @override
  State<RestorablePageScroll> createState() => _RestorablePageScrollState();
}

class _RestorablePageScrollState extends State<RestorablePageScroll> {
  PageStateLifecycleState? _lifecycle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lifecycle = PageStateLifecycle.maybeOf(context);
  }

  bool _handle(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final pixels = notification.metrics.pixels;
    _lifecycle?.updateScroll(widget.pageKey, pixels);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _handle,
      child: widget.child,
    );
  }
}
