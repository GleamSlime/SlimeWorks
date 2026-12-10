import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_call_rate_tracker.dart';

void main() {
  group('NodeCallRateTracker', () {
    test('首次采样只建立基线，不产生速率或请求增量', () {
      final tracker = NodeCallRateTracker();
      final result = tracker.update(const {
        'node_requests_total': 10,
        'node_uplink_bytes': 1024,
        'node_downlink_bytes': 2048,
      }, now: DateTime(2026, 12, 9, 12));

      expect(result, isNotNull);
      expect(result!.supported, isTrue);
      expect(result.requestsTotal, 10);
      expect(result.requestDelta, 0);
      expect(result.rxKbps, 0);
      expect(result.txKbps, 0);
    });

    test('按实际间隔把字节差换算为 KB/s，并返回请求增量', () {
      final tracker = NodeCallRateTracker();
      final start = DateTime(2026, 12, 9, 12);
      tracker.update(const {
        'node_requests_total': 10,
        'node_uplink_bytes': 1024,
        'node_downlink_bytes': 2048,
      }, now: start);
      final result = tracker.update(const {
        'node_requests_total': 16,
        'node_uplink_bytes': 3072,
        'node_downlink_bytes': 6144,
      }, now: start.add(const Duration(seconds: 2)));

      expect(result!.requestsTotal, 16);
      expect(result.requestDelta, 6);
      // 下行 4096 字节 / 2 秒 / 1024 = 2 KB/s；上行同理为 1 KB/s。
      expect(result.rxKbps, closeTo(2, 0.0001));
      expect(result.txKbps, closeTo(1, 0.0001));
    });

    test('节点重启导致计数回退时只重建基线，不产生负增量或峰值', () {
      final tracker = NodeCallRateTracker();
      final start = DateTime(2026, 12, 9, 12);
      tracker.update(const {
        'node_requests_total': 100,
        'node_uplink_bytes': 90000,
        'node_downlink_bytes': 90000,
      }, now: start);
      final result = tracker.update(const {
        'node_requests_total': 1,
        'node_uplink_bytes': 100,
        'node_downlink_bytes': 100,
      }, now: start.add(const Duration(seconds: 1)));

      expect(result!.requestsTotal, 1);
      expect(result.requestDelta, 0);
      expect(result.rxKbps, 0);
      expect(result.txKbps, 0);
    });

    test('旧节点缺少任一字段或返回负数时标记不支持', () {
      final tracker = NodeCallRateTracker();
      expect(
        tracker.update(const {'node_requests_total': 1}, now: DateTime.now()),
        isNull,
      );
      expect(
        tracker.update(const {
          'node_requests_total': -1,
          'node_uplink_bytes': 0,
          'node_downlink_bytes': 0,
        }, now: DateTime.now()),
        isNull,
      );
    });

    test('reset 后重新建立基线，适用于切换节点', () {
      final tracker = NodeCallRateTracker();
      final start = DateTime(2026, 12, 9, 12);
      tracker.update(const {
        'node_requests_total': 10,
        'node_uplink_bytes': 1024,
        'node_downlink_bytes': 2048,
      }, now: start);
      tracker.reset();
      final result = tracker.update(const {
        'node_requests_total': 500,
        'node_uplink_bytes': 90000,
        'node_downlink_bytes': 90000,
      }, now: start.add(const Duration(seconds: 1)));

      expect(result!.requestsTotal, 500);
      expect(result.requestDelta, 0);
      expect(result.rxKbps, 0);
      expect(result.txKbps, 0);
    });
  });
}
