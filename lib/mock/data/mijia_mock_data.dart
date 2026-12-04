import 'dart:convert';

/// 米家演示数据：两个智能插座（对齐真实型号）+ 采样、趋势、电量统计与日志。
class MockMijiaData {
  MockMijiaData._();

  static final MockMijiaData instance = MockMijiaData._();

  static const List<Map<String, dynamic>> _devices = [
    {
      'did': '1234567890',
      'name': '客厅主灯插座',
      'model': 'chuangmi.plug.212a01',
      'localip': '192.168.1.31',
      'home_id': 'home-demo',
      'position': 0,
      'supported': true,
    },
    {
      'did': '9876543210',
      'name': '卧室加湿器插座',
      'model': 'cuco.plug.v3',
      'localip': '192.168.1.46',
      'home_id': 'home-demo',
      'position': 1,
      'supported': true,
    },
  ];

  List<Map<String, dynamic>> get devices => _devices;

  String getDevicesJson() => jsonEncode(_devices);

  String getOverviewsJson() {
    final now = DateTime.now();
    return jsonEncode([
      for (var i = 0; i < _devices.length; i++)
        {
          'device': _devices[i],
          'latest': _sampleAt(_devices[i], now.subtract(Duration(minutes: i * 3))),
        },
    ]);
  }

  String getStatusJson() {
    final now = DateTime.now();
    return jsonEncode({
      'enabled': true,
      'logged_in': true,
      'username': 'demo@example.com',
      'device_count': _devices.length,
      'supported_count': _devices.length,
      'last_fetch': _fmt(now),
      'last_result': '抓取成功 ${_devices.length}/2',
      'polling': true,
      'interval_secs': 300,
      'session_saved': true,
    });
  }

  String getSummaryJson(String did) {
    final today = 0.84 + (did.hashCode % 5) * 0.1;
    return jsonEncode({
      'did': did,
      'today_kwh': _r2(today),
      'yesterday_kwh': _r2(today * 1.18),
      'week_kwh': _r2(today * 7.4),
      'month_kwh': _r2(today * 31.2),
      'year_kwh': _r2(today * 340.0),
      'current_power_w': did == _devices[0]['did'] ? 67.0 : 12.4,
      'today_on_seconds': 6 * 3600,
      'device_today_kwh': did == _devices[1]['did'] ? _r2(today * 0.96) : -1.0,
      'sample_count': 168,
    });
  }

  String getTrendJson(String did, String range) {
    final now = DateTime.now();
    final (count, stepMin, hourly) = switch (range) {
      'hour' => (60, 1, true),
      '7days' => (28, 360, false),
      '30days' => (30, 6 * 60, false),
      '1year' => (52, 7 * 24 * 60, false),
      _ => (48, 30, false),
    };
    final base = did == _devices[0]['did'] ? 67.0 : 12.0;
    return jsonEncode(List<Map<String, dynamic>>.generate(count, (i) {
      final t = now.subtract(Duration(minutes: (count - 1 - i) * stepMin));
      final wave = base * (0.55 + 0.45 * ((i % 7) / 6.0));
      final energy = wave * stepMin / 60.0 / 1000.0;
      return {
        'label': hourly
            ? '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
            : '${t.month}/${t.day}',
        'timestamp': t.millisecondsSinceEpoch ~/ 1000,
        'avg_power': _r1(wave),
        'max_power': _r1(wave * 1.32),
        'min_power': _r1(wave * 0.42),
        'energy_kwh': _r4(energy),
      };
    }));
  }

  String getEnergyStatsJson(String did, String preset, String anchor) {
    final now = DateTime.now();
    final base = did == _devices[0]['did'] ? 0.42 : 0.12;
    final buckets = switch (preset) {
      'week' => List<Map<String, dynamic>>.generate(7, (i) {
          final t = now.subtract(Duration(days: 6 - i));
          return _energyBucket(t, '${t.month}/${t.day}', base * (1.0 + (i % 3) * 0.24));
        }),
      'month' => List<Map<String, dynamic>>.generate(30, (i) {
          final t = now.subtract(Duration(days: 29 - i));
          return _energyBucket(t, '${t.month}/${t.day}', base * (0.8 + (i % 5) * 0.14));
        }),
      'year' => List<Map<String, dynamic>>.generate(12, (i) {
          final m = ((now.month - 11 + i) % 12) + 1;
          return _energyBucket(DateTime(now.year, m, 1), '$m月', base * 30 * (0.85 + (i % 4) * 0.1));
        }),
      _ => List<Map<String, dynamic>>.generate(24, (i) {
          // 夜间待机低、晚间高峰的作息曲线
          final factor = i < 6 ? 0.06 : (i >= 18 && i <= 22 ? 1.6 : 0.5 + (i % 6) * 0.12);
          return _energyBucket(DateTime(now.year, now.month, now.day, i), '${i.toString().padLeft(2, '0')}:00', base / 24 * factor * 4);
        }),
    };
    var total = 0.0;
    var maxPower = 0.0;
    var maxAt = '';
    for (final b in buckets) {
      total += b['energy_kwh'] as num;
      if ((b['max_power'] as num) > maxPower) {
        maxPower = (b['max_power'] as num).toDouble();
        maxAt = b['label'] as String;
      }
    }
    return jsonEncode({
      'did': did,
      'preset': preset,
      'anchor': anchor.isEmpty ? _fmt(now).substring(0, 10) : anchor,
      'buckets': buckets,
      'total_kwh': _r3(total),
      'avg_power': _r1(base * 1000 / 24),
      'max_power': _r1(maxPower),
      'max_power_at': maxAt,
      'on_seconds': 6 * 3600,
      'peak_hour': preset == 'day' ? 20 : -1,
      'sample_count': 168,
    });
  }

  Map<String, dynamic> _energyBucket(DateTime t, String label, double kwh) {
    return {
      'label': label,
      'timestamp': t.millisecondsSinceEpoch ~/ 1000,
      'energy_kwh': _r3(kwh),
      'avg_power': _r1(kwh * 1000),
      'max_power': _r1(kwh * 1000 * 1.4),
    };
  }

  /// 扫码演示：发起后第 3 次轮询视为手机上确认成功，模拟真实节奏
  int _qrPollCount = 0;

  String getQrStartJson() {
    _qrPollCount = 0;
    return jsonEncode({
      'login_url':
          'https://account.xiaomi.com/fe/service/loginqrcode?sid=xiaomiio&_qrsize=240&mock=1',
      'expires_in': 300,
    });
  }

  String getQrStatusJson() {
    _qrPollCount++;
    final success = _qrPollCount >= 3;
    return jsonEncode({
      'status': success ? 'success' : 'pending',
      'message': success ? '登录成功' : '请用米家 App 扫码',
      'login_url': '',
      'expires_in': (300 - _qrPollCount * 2).clamp(0, 300),
    });
  }

  String getLogsJson() {
    final now = DateTime.now();
    return jsonEncode([
      for (var i = 0; i < 10; i++)
        {
          'timestamp': _fmt(now.subtract(Duration(minutes: i * 5))),
          'success': i % 5 != 4,
          'message': i % 5 == 4 ? '会话已过期，请重新登录' : '抓取成功：客厅主灯插座 67.2W / 卧室加湿器插座 12.4W',
        },
    ]);
  }

  Map<String, dynamic> _sampleAt(Map<String, dynamic> device, DateTime t) {
    final isLiving = device['did'] == _devices[0]['did'];
    final cum = isLiving ? 128.46 : 56.32;
    return {
      'timestamp': t.millisecondsSinceEpoch ~/ 1000,
      'power_w': isLiving ? 67.0 : 12.4,
      'cumulative_kwh': cum,
      'today_kwh': isLiving ? -1.0 : 0.84,
      'voltage': 220.6,
      'current_a': isLiving ? 0.304 : 0.056,
      'temperature': isLiving ? 38.2 : 31.5,
      'switch_on': true,
    };
  }

  static double _r1(double v) => double.parse(v.toStringAsFixed(1));
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));
  static double _r3(double v) => double.parse(v.toStringAsFixed(3));
  static double _r4(double v) => double.parse(v.toStringAsFixed(4));

  static String _fmt(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:'
      '${t.second.toString().padLeft(2, '0')}';
}
