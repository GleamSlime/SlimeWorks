import 'dart:async';

import 'package:flutter/widgets.dart';

import 'widget_bridge.dart';
import 'widget_snapshot.dart';

/// 等待首帧后仅导航白名单 location。窗口唤起失败不阻断路由。
Future<void> navigateToWidgetLink(
  String raw, {
  Future<void> Function()? showWindow,
  Future<void> Function()? waitForFirstFrame,
  required void Function(String location) go,
}) async {
  final uri = Uri.tryParse(raw);
  if (uri == null) return;
  final link = WidgetDeepLink.parse(uri);
  if (link == null) return;

  if (showWindow != null) {
    try {
      await showWindow();
    } catch (_) {
      // 窗口通道在冷启动早期可能尚未就绪；继续等待首帧并导航。
    }
  }

  if (waitForFirstFrame != null) {
    await waitForFirstFrame();
  } else {
    final completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!completer.isCompleted) completer.complete();
    });
    WidgetsBinding.instance.scheduleFrame();
    await completer.future;
  }
  go(link.location);
}

class WidgetDeepLinkService {
  WidgetDeepLinkService({
    required WidgetBridge bridge,
    required Future<void> Function(String raw) navigate,
  }) : _bridge = bridge,
       _navigate = navigate;

  final WidgetBridge _bridge;
  final Future<void> Function(String raw) _navigate;
  StreamSubscription<String>? _subscription;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _subscription = _bridge.deepLinks.listen(
      (raw) => unawaited(_navigate(raw).catchError((Object _) {})),
      onError: (_) {},
    );
    try {
      final initial = await _bridge.getInitialDeepLink();
      if (initial != null) await _navigate(initial);
    } catch (_) {
      // 缺少原生实现时安全忽略。
    }
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
