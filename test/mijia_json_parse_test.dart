import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

void main() {
  group('Mijia JSON 容错解析', () {
    test('MijiaLatest 兼容字符串数值与 0/1 开关', () {
      final latest = MijiaLatest.fromMap({
        'timestamp': '1764900000',
        'power_w': '12.5',
        'cumulative_kwh': '3.2',
        'today_kwh': '0.4',
        'voltage': '230.1',
        'current_a': '0.05',
        'temperature': '31',
        'switch_on': 1,
      });
      expect(latest.powerW, 12.5);
      expect(latest.cumulativeKwh, 3.2);
      expect(latest.todayKwh, 0.4);
      expect(latest.voltage, 230.1);
      expect(latest.currentA, 0.05);
      expect(latest.temperature, 31);
      expect(latest.timestamp, 1764900000);
      expect(latest.switchOn, isTrue);
    });

    test('MijiaLatest 缺失/非法值回落 -1，不抛类型异常', () {
      final latest = MijiaLatest.fromMap({
        'power_w': 'not-a-number',
        'switch_on': 'yes',
      });
      expect(latest.powerW, -1);
      expect(latest.voltage, -1);
      expect(latest.switchOn, isTrue);
      expect(latest.timestamp, 0);
    });

    test('当前功率只接受 30 分钟内的采样，旧值不冒充实时功率', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1_765_000_000_000);
      MijiaLatest latestAt(int ageSeconds) => MijiaLatest.fromMap({
        'timestamp': now.millisecondsSinceEpoch ~/ 1000 - ageSeconds,
        'power_w': 550.0,
      });

      expect(latestAt(29 * 60).isPowerFresh(now: now), isTrue);
      expect(latestAt(31 * 60).isPowerFresh(now: now), isFalse);
      expect(latestAt(3 * 86400).powerDisplay(now: now), '采样已过期');
      expect(latestAt(60).powerDisplay(now: now), '550.0 W');

      final missing = MijiaLatest.fromMap({'timestamp': 0, 'power_w': -1});
      expect(missing.isPowerFresh(now: now), isFalse);
      expect(missing.powerDisplay(now: now), '—');
    });

    test('MijiaDeviceCard 兼容数字 did、0/1 supported 与 dynamic Map', () {
      final card = MijiaDeviceCard.fromMap({
        'device': <dynamic, dynamic>{
          'did': 123456,
          'name': '插座',
          'model': 'cuco-v3',
          'supported': 1,
          'position': '2',
        },
      });
      expect(card.did, '123456');
      expect(card.name, '插座');
      expect(card.supported, isTrue);
      expect(card.position, 2);
    });

    test('MijiaDeviceCard 缺 device 时使用安全默认值', () {
      final card = MijiaDeviceCard.fromMap({});
      expect(card.did, '');
      expect(card.name, '未命名设备');
      expect(card.supported, isFalse);
      expect(card.position, 9999);
      expect(card.latest, isNull);
    });
  });
}
