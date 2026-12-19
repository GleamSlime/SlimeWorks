import 'dart:async';

import 'package:get/get.dart';

import '../node/node_settings_service.dart';
import '../../utils/logger.dart';
import 'library_widget_snapshot.dart';
import 'widget_snapshot_fetcher.dart';

const Loggers _logger = Loggers(name: '书库小组件');

/// App 内书库小组件共享数据服务，与系统组件共用 `widget_get_snapshot(kind=library)` 唯一来源。
class LibraryWidgetService extends GetxService {
  LibraryWidgetService({
    required NodeSettingsService nodes,
    required WidgetSnapshotFetcher fetcher,
    RxMap<String, int>? readingSeconds,
    Duration statsDebounce = const Duration(seconds: 2),
  }) : _nodes = nodes,
       _fetcher = fetcher,
       _statsDebounce = statsDebounce {
    _nodeWorker = ever<String>(_nodes.activeNodeId, (_) {
      // 切换节点后旧书库内容不能继续展示，也不允许在途旧响应回写。
      snapshot.value = null;
      failed.value = false;
      errorCode.value = '';
      unawaited(refresh());
    });
    if (readingSeconds != null) {
      _statsSub = readingSeconds.listen((_) {
        _statsTimer?.cancel();
        _statsTimer = Timer(_statsDebounce, () {
          unawaited(refresh());
        });
      });
    }
  }

  final NodeSettingsService _nodes;
  final WidgetSnapshotFetcher _fetcher;
  final Duration _statsDebounce;

  /// 最近一次成功的书库快照；首次加载前或切节点后为 null。
  final Rx<LibraryWidgetSnapshot?> snapshot = Rx<LibraryWidgetSnapshot?>(null);
  final RxBool loading = false.obs;
  final RxBool failed = false.obs;
  final RxString errorCode = ''.obs;

  late final Worker _nodeWorker;
  StreamSubscription<Map<String, int>>? _statsSub;
  Timer? _statsTimer;
  Future<void>? _inFlight;
  String? _inFlightNode;
  int _generation = 0;
  bool _disposed = false;

  /// 拉取书库快照；同一节点在途请求合并，旧代次响应直接丢弃。
  Future<void> refresh({bool force = false}) {
    if (_disposed) return Future<void>.value();
    final nodeId = _nodes.activeNodeId.value;
    final existing = _inFlight;
    if (existing != null && !force && _inFlightNode == nodeId) {
      return existing;
    }
    final generation = ++_generation;
    loading.value = true;
    failed.value = false;
    _inFlightNode = nodeId;

    late final Future<void> future;
    future = () async {
      try {
        final raw = await _fetcher.fetch(
          kind: 'library',
          nodeId: nodeId,
          local: nodeId.isEmpty,
        );
        if (_disposed ||
            generation != _generation ||
            _nodes.activeNodeId.value != nodeId) {
          return;
        }
        snapshot.value = LibraryWidgetSnapshot.fromEnvelope(raw);
        failed.value = false;
        errorCode.value = '';
      } catch (error) {
        if (_disposed ||
            generation != _generation ||
            _nodes.activeNodeId.value != nodeId) {
          return;
        }
        // 刷新失败保留上次成功内容，只标错误供卡片提示重试。
        final code = WidgetSnapshotFetchException.classify(error);
        failed.value = true;
        errorCode.value = code;
        _logger.log('书库小组件快照刷新失败: $code');
      } finally {
        if (!_disposed && generation == _generation) {
          loading.value = false;
        }
      }
    }();
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightNode = null;
      }
    });
  }

  @override
  void onClose() {
    dispose();
    super.onClose();
  }

  /// 释放节点/阅读统计订阅与计时器，避免挂起的定时回写。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _nodeWorker.dispose();
    _statsSub?.cancel();
    _statsSub = null;
    _statsTimer?.cancel();
    _statsTimer = null;
    _inFlight = null;
    _inFlightNode = null;
  }
}
