import 'dart:async';

import 'package:flutter/services.dart';

import 'widget_snapshot.dart';

/// 原生 Widget 类型名必须与 Extension 中的实现完全一致。
enum WidgetReloadKind {
  power('PowerWidget'),
  mijiaOverview('MijiaOverviewWidget'),
  mijiaDevice('MijiaDeviceWidget'),
  libraryFavorites('LibraryFavoritesWidget'),
  libraryLongest('LibraryLongestWidget'),
  libraryRecent('LibraryRecentWidget'),
  libraryContinue('LibraryContinueWidget'),
  libraryRecentImports('LibraryRecentImportsWidget');

  const WidgetReloadKind(this.nativeName);

  final String nativeName;

  /// 一个快照 kind 可能对应多个原生组件（书库五类共享 library 快照）。
  static List<WidgetReloadKind> fromSnapshotKind(String kind) {
    return switch (kind) {
      'power' => const [WidgetReloadKind.power],
      'mijia' => const [
        WidgetReloadKind.mijiaOverview,
        WidgetReloadKind.mijiaDevice,
      ],
      'library' => const [
        WidgetReloadKind.libraryFavorites,
        WidgetReloadKind.libraryLongest,
        WidgetReloadKind.libraryRecent,
        WidgetReloadKind.libraryContinue,
        WidgetReloadKind.libraryRecentImports,
      ],
      _ => const [],
    };
  }
}

/// 平台能力的可 mock 边界；测试不依赖真实原生扩展。
abstract interface class WidgetBridge {
  Future<void> updateSnapshots({
    required Map<String, dynamic>? power,
    required Map<String, dynamic>? mijia,
    Map<String, dynamic>? library,
    required Map<String, Map<String, dynamic>> nodes,
    required bool privacyHidden,
  });

  /// 启动时读取上次下发的节点归属；旧版本原生桥返回 null。
  Future<Map<String, String>?> getNodeIds();

  /// 写入用户当前查看的单设备快照，供 iOS 本机无后台 loopback 时展示图表。
  /// key 使用完整 `mijia.device.<did>`，原生不把 did 用作文件路径。
  Future<void> updateDeviceSnapshot({
    required String did,
    required String nodeId,
    required Map<String, dynamic> snapshot,
  });

  Future<void> clearSnapshots();

  Future<void> syncNodeCredential({
    required String nodeId,
    required String digest,
  });

  Future<String?> getInitialDeepLink();

  Stream<String> get deepLinks;

  Future<void> reloadKind(WidgetReloadKind? kind);
}

class MethodChannelWidgetBridge implements WidgetBridge {
  MethodChannelWidgetBridge([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel(WidgetBridgeContract.channel) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final StreamController<String> _deepLinks =
      StreamController<String>.broadcast();

  @override
  Stream<String> get deepLinks => _deepLinks.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == WidgetBridgeContract.deepLink) {
      final arguments = call.arguments;
      if (arguments is String && arguments.isNotEmpty) {
        _deepLinks.add(arguments);
      } else if (arguments is Map) {
        // 兼容原生后续改为 {"url": "..."}，但 Dart 只接受字符串 URL。
        final url = arguments['url'];
        if (url is String && url.isNotEmpty) _deepLinks.add(url);
      }
    }
    return null;
  }

  @override
  Future<void> updateSnapshots({
    required Map<String, dynamic>? power,
    required Map<String, dynamic>? mijia,
    Map<String, dynamic>? library,
    required Map<String, Map<String, dynamic>> nodes,
    required bool privacyHidden,
  }) async {
    await _invoke(WidgetBridgeContract.updateSnapshots, <String, dynamic>{
      'power': power,
      'mijia': mijia,
      'library': library,
      'nodes': nodes,
      // 兼容旧原生读取单一 node；新原生优先使用 nodes。
      if (nodes['power'] != null) 'node': nodes['power'],
      'privacy_hidden': privacyHidden,
    });
  }

  @override
  Future<Map<String, String>?> getNodeIds() async {
    final result = await _invoke(WidgetBridgeContract.getNodeIds);
    if (result is! Map) return null;
    return <String, String>{
      for (final kind in kWidgetSnapshotKinds)
        if (result[kind] is String) kind: result[kind] as String,
    };
  }

  @override
  Future<void> updateDeviceSnapshot({
    required String did,
    required String nodeId,
    required Map<String, dynamic> snapshot,
  }) async {
    if (did.isEmpty || nodeId.isEmpty) return;
    await _invoke(WidgetBridgeContract.updateDeviceSnapshot, <String, dynamic>{
      'key': 'mijia.device.$did',
      'node_id': nodeId,
      'snapshot': snapshot,
    });
  }

  @override
  Future<void> clearSnapshots() => _invoke(WidgetBridgeContract.clearSnapshots);

  @override
  Future<void> syncNodeCredential({
    required String nodeId,
    required String digest,
  }) => _invoke(WidgetBridgeContract.syncNodeCredential, <String, dynamic>{
    'node_id': nodeId,
    'digest': digest,
  });

  @override
  Future<String?> getInitialDeepLink() async {
    final result = await _invoke(WidgetBridgeContract.initialDeepLink);
    return result is String && result.isNotEmpty ? result : null;
  }

  @override
  Future<void> reloadKind(WidgetReloadKind? kind) async {
    await _invoke(WidgetBridgeContract.reloadKind, <String, dynamic>{
      if (kind != null) 'kind': kind.nativeName,
    });
  }

  /// 旧壳、其他平台或测试环境没有 Widget 原生实现时一律安全降级。
  Future<dynamic> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<dynamic>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      // 原生共享容器/Keychain 失败不能影响主 App 启动或页面刷新。
      return null;
    }
  }

  Future<void> dispose() async {
    await _deepLinks.close();
  }
}
