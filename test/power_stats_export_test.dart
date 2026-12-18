import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/power_stats_service.dart';
import 'package:slime_works/view_models/power_stats_viewmodel.dart';

class _StubPowerStatsService implements PowerStatsService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUp(() {
    GetIt.instance.registerSingleton<PowerStatsService>(
      _StubPowerStatsService(),
    );
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  PowerStatsViewModel buildVm() {
    final vm = PowerStatsViewModel();
    vm.selectedRange.value = '7days';
    vm.summary.value = {
      'current_yuan': 68.31,
      'day_cost': 13.08,
      'note': 'a,b"c',
    };
    vm.buckets.value = const [
      PowerStatBucket(
        label: '10-13',
        timestamp: 1760313600,
        consumptionKwh: 2.5,
        costYuan: 1.45,
        balanceYuan: 68.31,
        balanceKwh: 569.4,
      ),
    ];
    vm.logs.value = [
      {
        'success': true,
        'timestamp': '2026-10-13 19:05:02',
        'message': '抓取成功,余额\n正常',
        'kwh': 68.44,
      },
    ];
    vm.totalConsumption.value = 2.5;
    vm.totalCost.value = 1.45;
    vm.avgBalance.value = 68.31;
    vm.aggregatedSampleCount.value = 12;
    return vm;
  }

  test('JSON 导出包含当前区间、汇总、分桶与日志', () {
    final vm = buildVm();
    final decoded =
        jsonDecode(vm.exportDataJson(now: DateTime.utc(2026, 12, 18, 8)))
            as Map<String, dynamic>;
    expect(decoded['schema'], 'slimeworks.power_stats/v1');
    expect(decoded['exported_at'], '2026-12-18T08:00:00.000Z');
    expect(decoded['range'], '7days');
    expect(decoded['range_label'], '7天');
    expect((decoded['summary'] as Map)['current_yuan'], 68.31);
    expect(decoded['total_consumption'], 2.5);
    expect(decoded['sample_count'], 12);
    final buckets = decoded['buckets'] as List;
    expect(buckets.single['label'], '10-13');
    expect(buckets.single['consumption_kwh'], 2.5);
    expect((decoded['logs'] as List).single['success'], true);
    vm.onClose();
  });

  test('CSV 导出按汇总/分桶/日志分区并转义特殊字符', () {
    final vm = buildVm();
    final csv = vm.exportDataCsv();
    expect(csv, contains('# 汇总'));
    expect(csv, contains('current_yuan,68.31'));
    expect(csv, contains('"a,b""c"'));
    expect(csv, contains('# 区间分桶 (7days / 7天)'));
    expect(
      csv,
      contains('10-13,1760313600,2.5,1.45,68.31,569.4'),
    );
    expect(csv, contains('# 抓取日志'));
    expect(csv, contains('"抓取成功,余额\n正常"'));
    vm.onClose();
  });
}
