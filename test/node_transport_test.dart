import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_transport.dart';

void main() {
  group('NodeAuth', () {
    test('摘要去除首尾空白并与节点算法一致', () {
      expect(NodeAuth.digest('  ABCD-1234  '), sha256.convert(utf8.encode('ABCD-1234')).toString());
      expect(NodeAuth.headerName, 'X-SW-Auth');
      expect(NodeAuth.queryParamName, 'sw_auth');
    });
  });

  group('NodePayloadBytes', () {
    test('基础类型保持稳定估算', () {
      expect(NodePayloadBytes.estimate(<String, dynamic>{}), 2);
      expect(NodePayloadBytes.estimate(null), 4);
      expect(NodePayloadBytes.estimate(true), 4);
      expect(NodePayloadBytes.estimate(false), 5);
      expect(NodePayloadBytes.estimate(Uint8List(3)), 6);
    });

    test('异常对象不会中断流量统计', () {
      expect(() => NodePayloadBytes.estimate(_Unestimated()), returnsNormally);
    });
  });

  group('NodeTrafficMeter', () {
    test('首次采样显示 KiB 总量，后续按窗口计算速率', () {
      final meter = NodeTrafficMeter();
      final now = DateTime(2026, 1, 1);

      meter.record(txBytes: 1024, rxBytes: 2048, now: now);
      expect(meter.txKbps.value, 1);
      expect(meter.rxKbps.value, 2);

      meter.record(
        txBytes: 1024,
        rxBytes: 1024,
        now: now.add(const Duration(seconds: 1)),
      );
      // 首个采样点建立窗口，因此第二次仍累计首包。
      expect(meter.txKbps.value, 2);
      expect(meter.rxKbps.value, 3);

      meter.record(
        txBytes: 1024,
        rxBytes: 1024,
        now: now.add(const Duration(seconds: 2)),
      );
      expect(meter.txKbps.value, 1);
      expect(meter.rxKbps.value, 1);
    });

    test('空闲超过阈值后清零', () {
      final meter = NodeTrafficMeter();
      final now = DateTime(2026, 1, 1);
      meter.record(txBytes: 1024, rxBytes: 1024, now: now);

      meter.syncDisplay(now: now.add(const Duration(milliseconds: 1600)));
      expect(meter.txKbps.value, 0);
      expect(meter.rxKbps.value, 0);
    });
  });
}

class _Unestimated {
  @override
  String toString() => throw StateError('无法估算');
}
