import 'dart:async';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '压缩状态');

/// 压缩任务状态的唯一轮询源。
///
/// 工具页卡片、任务页、右下角悬浮入口和 iOS 只读页共用同一份状态，避免每个
/// 组件各自定时拉取。仅在存在进行中任务时 1 秒刷新，空闲时不轮询（进入页面、
/// 节点切换、应用回前台或用户操作时触发查询），应用进入后台立即停止。
class CompressionStatusController extends GetxController
    with WidgetsBindingObserver {
  CompressionStatusController(this.service);

  /// 全局唯一实例：多个入口共享，避免重复轮询。
  static CompressionStatusController ensure([CompressionService? service]) {
    if (Get.isRegistered<CompressionStatusController>()) {
      return Get.find<CompressionStatusController>();
    }
    final resolved =
        service ??
        (GetIt.instance.isRegistered<CompressionService>()
            ? getIt<CompressionService>()
            : CompressionService());
    return Get.put(CompressionStatusController(resolved), permanent: true);
  }

  final CompressionService service;

  final Rxn<CompressionStatus> status = Rxn<CompressionStatus>();
  final Rxn<CompressionCapabilities> capabilities =
      Rxn<CompressionCapabilities>();
  final RxBool loading = false.obs;

  /// 应用在后台或页面主动暂停时的标记；iOS 据此显示“暂停刷新”。
  final RxBool paused = false.obs;

  /// 最近一次失败原文（空串表示连接正常）。
  final RxString lastError = ''.obs;

  /// 当前节点/本机接口不支持压缩（旧节点），入口应隐藏并提示升级。
  final RxBool unsupported = false.obs;

  final RxString scopeName = ''.obs;

  Timer? _timer;
  Worker? _nodeWorker;
  int _generation = 0;
  int _holders = 0;
  bool _inFlight = false;
  bool _observerAttached = false;
  String _scopeKey = '';
  String _capabilityScope = '';
  String? _loggedError;

  bool get hasTasks => status.value?.hasTasks ?? false;
  bool get isActive => status.value?.isActive ?? false;

  /// 是否处于“连接断开/刷新暂停”的降级展示。
  bool get connectionLost => paused.value || lastError.value.isNotEmpty;

  /// 入口需要持有控制器期间调用；引用计数归零后停止轮询。
  void acquire() {
    _holders++;
    if (_holders != 1) return;
    _attach();
    _scopeKey = service.scopeKey;
    scopeName.value = service.activeScopeName;
    _nodeWorker?.dispose();
    final observable = service.activeNodeIdObservable;
    if (observable != null) {
      _nodeWorker = ever<String>(observable, (_) => _handleScopeChanged());
    }
    unawaited(refresh());
  }

  void release() {
    if (_holders == 0) return;
    _holders--;
    if (_holders > 0) return;
    _detach();
  }

  void _attach() {
    if (_observerAttached) return;
    WidgetsBinding.instance.addObserver(this);
    _observerAttached = true;
  }

  void _detach() {
    _timer?.cancel();
    _timer = null;
    if (_observerAttached) {
      WidgetsBinding.instance.removeObserver(this);
      _observerAttached = false;
    }
    _generation++;
    _inFlight = false;
  }

  @override
  void onClose() {
    _detach();
    _nodeWorker?.dispose();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (background == paused.value) return;
    paused.value = background;
    if (background) {
      _timer?.cancel();
      _timer = null;
    } else {
      unawaited(refresh());
    }
  }

  /// 节点切换：立即丢弃旧节点的状态和过期在飞结果。
  void _handleScopeChanged() {
    final nextScope = service.scopeKey;
    if (nextScope == _scopeKey) return;
    _scopeKey = nextScope;
    _generation++;
    _inFlight = false;
    status.value = null;
    capabilities.value = null;
    unsupported.value = false;
    lastError.value = '';
    _loggedError = null;
    scopeName.value = service.activeScopeName;
    _timer?.cancel();
    _timer = null;
    unawaited(refresh());
  }

  /// 立即刷新一次状态；[showLoading] 用于没有缓存时的首屏。
  @override
  Future<void> refresh({bool showLoading = true}) async {
    if (_inFlight) return;
    if (!service.hasAvailableBackend) {
      unsupported.value = true;
      return;
    }
    final generation = _generation;
    _inFlight = true;
    if (showLoading && status.value == null) loading.value = true;
    try {
      final next = await service.fetchStatus();
      if (generation != _generation || isClosed) return;
      status.value = next;
      lastError.value = '';
      _loggedError = null;
      unsupported.value = false;
      scopeName.value = service.activeScopeName;
      if (capabilities.value == null && _capabilityScope != _scopeKey) {
        _capabilityScope = _scopeKey;
        unawaited(_loadCapabilities(generation));
      }
    } on CompressionException catch (error) {
      if (generation != _generation || isClosed) return;
      if (error.stale) return; // 节点已切换，旧响应直接丢
      unsupported.value = error.unsupported;
      lastError.value = error.message;
      if (!error.retryable) status.value = null;
      // 轮询失败不逐次刷日志，只在错误文本变化时记一条。
      if (_loggedError != error.message) {
        _loggedError = error.message;
        _logger.info('压缩状态刷新失败（${service.activeScopeName}）：${error.message}');
      }
    } catch (error) {
      if (generation != _generation || isClosed) return;
      final mapped = CompressionException.from(error);
      if (mapped.stale) return;
      lastError.value = mapped.message;
    } finally {
      if (generation == _generation) {
        _inFlight = false;
        loading.value = false;
        _scheduleNext();
      }
    }
  }

  Future<void> _loadCapabilities(int generation) async {
    try {
      final next = await service.fetchCapabilities();
      if (generation != _generation || isClosed) return;
      capabilities.value = next;
    } catch (error) {
      if (generation != _generation || isClosed) return;
      final mapped = CompressionException.from(error);
      if (mapped.stale) return;
      // 能力探测失败不清空任务状态：老节点可能只是不认识该 action。
      _logger.info('压缩能力探测失败：${mapped.message}');
      if (_capabilityScope == _scopeKey) _capabilityScope = '';
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    _timer = null;
    // 没有进行中的任务就不定时查询进度，避免空闲持续请求 compression_get_status。
    if (_holders <= 0 || paused.value || !service.hasAvailableBackend) return;
    if (!isActive) return;
    _timer = Timer(
      const Duration(seconds: 1),
      () => unawaited(refresh(showLoading: false)),
    );
  }
}
