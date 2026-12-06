import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';

/// 节点鉴权协议常量与摘要算法，客户端和媒体 URL 共用同一入口。
abstract final class NodeAuth {
  static const String headerName = 'X-SW-Auth';
  static const String queryParamName = 'sw_auth';

  static String digest(String authCode) {
    return sha256.convert(utf8.encode(authCode.trim())).toString();
  }
}

/// 请求体字节的轻量估算，只用于流量显示，不参与序列化。
abstract final class NodePayloadBytes {
  static int estimate(dynamic payload) {
    try {
      return _estimateValue(payload);
    } catch (_) {
      return 0;
    }
  }

  static int _estimateValue(dynamic value) {
    if (value == null) return 4;
    if (value is String) return _estimateString(value) + 2;
    if (value is bool) return value ? 4 : 5;
    if (value is num) return value.toString().length;
    if (value is BigInt) return value.toString().length;
    if (value is DateTime) return 26;
    if (value is Uint8List) return (value.length + 2) ~/ 3 * 4 + 2;
    if (value is Map) {
      var total = 2;
      value.forEach((key, inner) {
        total += _estimateString(key.toString()) + 3;
        total += _estimateValue(inner) + 1;
      });
      return total;
    }
    if (value is Iterable) {
      var total = 2;
      for (final inner in value) {
        total += _estimateValue(inner) + 1;
      }
      return total;
    }
    return _estimateString(value.toString()) + 2;
  }

  static int _estimateString(String text) {
    var ascii = 0;
    var wide = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) < 0x80) {
        ascii++;
      } else {
        wide++;
      }
    }
    return ascii + wide * 12 ~/ 5;
  }
}

/// 按短窗口累计节点流量，空闲后由页面心跳归零。
class NodeTrafficMeter {
  final RxDouble txKbps = 0.0.obs;
  final RxDouble rxKbps = 0.0.obs;

  DateTime? _windowStartAt;
  DateTime? _lastTrafficAt;
  int _windowTxBytes = 0;
  int _windowRxBytes = 0;

  void record({required int txBytes, required int rxBytes, DateTime? now}) {
    final sampledAt = now ?? DateTime.now();
    _lastTrafficAt = sampledAt;
    final windowStart = _windowStartAt;
    if (windowStart == null) {
      _windowStartAt = sampledAt;
      _windowTxBytes = txBytes;
      _windowRxBytes = rxBytes;
      txKbps.value = txBytes / 1024.0;
      rxKbps.value = rxBytes / 1024.0;
      return;
    }

    _windowTxBytes += txBytes;
    _windowRxBytes += rxBytes;

    final elapsedSeconds = sampledAt.difference(windowStart).inMilliseconds / 1000.0;
    if (elapsedSeconds < 0.5) {
      final safeElapsed = elapsedSeconds <= 0 ? 0.1 : elapsedSeconds;
      txKbps.value = (_windowTxBytes / 1024.0) / safeElapsed;
      rxKbps.value = (_windowRxBytes / 1024.0) / safeElapsed;
      return;
    }

    txKbps.value = (_windowTxBytes / 1024.0) / elapsedSeconds;
    rxKbps.value = (_windowRxBytes / 1024.0) / elapsedSeconds;

    _windowStartAt = sampledAt;
    _windowTxBytes = 0;
    _windowRxBytes = 0;
  }

  void syncDisplay({DateTime? now}) {
    final lastTrafficAt = _lastTrafficAt;
    if (lastTrafficAt == null) {
      txKbps.value = 0;
      rxKbps.value = 0;
      return;
    }

    final sampledAt = now ?? DateTime.now();
    final idleSeconds = sampledAt.difference(lastTrafficAt).inMilliseconds / 1000.0;
    if (idleSeconds >= 1.5) {
      txKbps.value = 0;
      rxKbps.value = 0;
      _lastTrafficAt = null;
      _windowStartAt = sampledAt;
      _windowTxBytes = 0;
      _windowRxBytes = 0;
    }
  }
}
