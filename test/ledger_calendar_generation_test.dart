import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';
import 'package:slime_works/view_models/ledger/ledger_records_viewmodel.dart';

class _FakeLedgerService extends LedgerService {
  final Map<String, Completer<List<LedgerDayRow>>> pending = {};
  final List<String> months = [];

  @override
  Future<List<LedgerDayRow>> statsByDay(LedgerFilter filter) {
    final month = filter.startDate.substring(0, 7);
    months.add(month);
    final completer = Completer<List<LedgerDayRow>>();
    pending[month] = completer;
    return completer.future;
  }
}

void main() {
  setUp(() async {
    await GetIt.instance.reset();
  });
  tearDown(() => GetIt.instance.reset());

  test('慢旧月份响应不能覆盖新月份日历', () async {
    final service = _FakeLedgerService();
    GetIt.instance.registerSingleton<LedgerService>(service);
    final vm = LedgerRecordsViewModel();
    vm.calendarMode.value = true;
    vm.calendarMonth.value = '2026-10';

    final oldRequest = vm.shiftCalendarMonth(-1);
    await Future<void>.delayed(Duration.zero);
    final newRequest = vm.shiftCalendarMonth(1);
    await Future<void>.delayed(Duration.zero);
    expect(service.months, ['2026-09', '2026-10']);

    service.pending['2026-10']!.complete([
      const LedgerDayRow(billDate: '2026-10-13', count: 1),
    ]);
    await newRequest;
    expect(vm.dayRows.single.billDate, '2026-10-13');

    service.pending['2026-09']!.complete([
      const LedgerDayRow(billDate: '2026-09-01', count: 9),
    ]);
    await oldRequest;
    expect(vm.calendarMonth.value, '2026-10');
    expect(vm.dayRows.single.billDate, '2026-10-13');
  });
}
