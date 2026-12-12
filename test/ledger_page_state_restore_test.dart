import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/core/services/page_state_lifecycle.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';
import 'package:slime_works/view_models/ledger/ledger_records_viewmodel.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<LedgerService>(LedgerService());
  });

  tearDown(() => GetIt.instance.reset());

  test('恢复账本日期、分类、标签与视图，非法值回退且搜索词不恢复', () {
    final vm = LedgerRecordsViewModel();
    vm.restorePageState(
      PageStateSnapshot(
        location: '/ledger/records',
        filters: const {
          'start_date': '2026-12-01',
          'end_date': '2026-12-31',
          'direction': 'expense',
          'category_id': 12,
          'tag_ids': [3, 3, 8, -1, 'bad'],
          'min_amount': 12.5,
          'calendar_mode': true,
          'calendar_month': '2026-12',
          'day_focus': '2026-12-13',
          'keyword': '不应恢复',
        },
        savedAt: DateTime.now(),
      ),
    );

    expect(vm.filter.value.startDate, '2026-12-01');
    expect(vm.filter.value.endDate, '2026-12-31');
    expect(vm.filter.value.direction, 'expense');
    expect(vm.filter.value.categoryId, 12);
    expect(vm.filter.value.tagIds, [3, 8]);
    expect(vm.filter.value.minAmount, 12.5);
    expect(vm.filter.value.keyword, isEmpty);
    expect(vm.calendarMode.value, isTrue);
    expect(vm.calendarMonth.value, '2026-12');
    expect(vm.dayFocus.value, '2026-12-13');

    final exported = vm.exportPageState();
    expect(exported.containsKey('keyword'), isFalse);
    expect(exported['category_id'], 12);
  });

  test('真实持久化往返后标签列表仍可恢复', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/ledger/records',
        filters: const {
          'tag_ids': [3, 8],
          'category_id': 12,
        },
        savedAt: DateTime.now(),
      ),
      allowedFilterKeys: PageStateLifecycleState.restorableFilterKeys,
    );
    final snapshot = await restoration.read(
      allowedFilterKeys: PageStateLifecycleState.restorableFilterKeys,
    );
    final vm = LedgerRecordsViewModel();
    vm.restorePageState(snapshot);
    expect(vm.filter.value.tagIds, [3, 8]);
    expect(vm.filter.value.categoryId, 12);
  });

  test('非法快照值不会进入查询，重复恢复不覆盖用户新筛选', () {
    final vm = LedgerRecordsViewModel();
    final snapshot = PageStateSnapshot(
      location: '/ledger/records',
      filters: const {
        'start_date': '../../etc/passwd',
        'direction': 'expense;drop table',
        'category_id': -99,
        'min_amount': double.nan,
        'calendar_month': 'not-a-month',
      },
      savedAt: DateTime.now(),
    );
    vm.restorePageState(snapshot);
    expect(vm.filter.value.startDate, isEmpty);
    expect(vm.filter.value.direction, isEmpty);
    expect(vm.filter.value.categoryId, 0);
    expect(vm.filter.value.minAmount, 0);
    expect(vm.calendarMonth.value, isNot('not-a-month'));

    vm.filter.value = vm.filter.value.copyWith(categoryId: 7);
    vm.restorePageState(snapshot);
    expect(vm.filter.value.categoryId, 7);
  });
}
