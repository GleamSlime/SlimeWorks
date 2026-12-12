import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// 记录网络是否从无到有；系统会把 Wi-Fi/移动网络切换也报成多次变化。
class NetworkTransitionTracker {
  bool? _wasConnected;

  bool update(List<ConnectivityResult> results) {
    final connected = results.any((result) => result != ConnectivityResult.none);
    final recovered = _wasConnected == false && connected;
    _wasConnected = connected;
    return recovered;
  }
}

/// 全应用共享的连接状态。connectivity 只表示系统链路，不代表节点真正可达；
/// 业务请求仍以实际响应为准，避免 Wi-Fi 已连接但无外网时误判为正常。
class NetworkMonitor extends ChangeNotifier {
  NetworkMonitor({Connectivity? connectivity})
    : _connectivity = connectivity ?? Connectivity();

  static final NetworkMonitor shared = NetworkMonitor();

  final Connectivity _connectivity;
  final NetworkTransitionTracker _tracker = NetworkTransitionTracker();
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool? _isOnline;
  int _recoveryGeneration = 0;

  bool? get isOnline => _isOnline;
  int get recoveryGeneration => _recoveryGeneration;
  bool get isOffline => _isOnline == false;

  Future<void> start() async {
    if (_subscription != null) return;
    try {
      final initial = await _connectivity.checkConnectivity();
      _apply(initial, notify: false);
    } catch (_) {
      // 平台查询失败时保持未知，不能据此阻断业务请求。
    }
    _subscription = _connectivity.onConnectivityChanged.listen(
      _apply,
      onError: (_) {},
    );
  }

  void _apply(List<ConnectivityResult> results, {bool notify = true}) {
    final recovered = _tracker.update(results);
    _isOnline = results.any((result) => result != ConnectivityResult.none);
    if (recovered) _recoveryGeneration++;
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }
}
