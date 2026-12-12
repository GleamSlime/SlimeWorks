import 'package:get/get.dart';
import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';
import 'package:slime_works/core/services/ledger_stub_store.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';

/// 流水页：多维筛选 + 月/日两级分组 + 列表与日历双页型 + 分页续读。
///
/// 筛选条件分两拨，这一点必须说清楚：
/// - **后端拨**（时间区间、收支方向、账户、类别、关键词、来源、状态）真的进 SQL，
///   所以它们能作用于全部流水，分页与合计都是准的。
/// - **本地拨**（记账类型、标签、金额区间）库里连列都还没有，只能在已读到的
///   那一页上再筛一遍。所以 [hasClientFilters] 为真时界面要写明"仅在本页筛"，
///   不能让用户以为筛出来的就是全部。
class LedgerRecordsViewModel extends BaseViewModel {
  final LedgerService _service = GetIt.instance.get<LedgerService>();

  static const int _pageSize = 80;

  final Rx<LedgerFilter> filter = const LedgerFilter(
    status: kLedgerStatusPosted,
  ).obs;
  final RxList<LedgerTx> items = <LedgerTx>[].obs;
  final RxInt totalCount = 0.obs;
  final Rx<LedgerSummary> rangeSummary = const LedgerSummary().obs;
  final RxBool loadingMore = false.obs;

  /// 刷新与续读分开保存错误：有旧流水时只显示非遮挡提示，不能整页替换列表。
  final Rxn<Object> refreshError = Rxn<Object>();
  final Rxn<Object> loadMoreError = Rxn<Object>();

  final RxList<LedgerAccount> accounts = <LedgerAccount>[].obs;
  final RxList<LedgerCategory> categories = <LedgerCategory>[].obs;
  final RxList<LedgerTag> tags = <LedgerTag>[].obs;

  /// 当前挂着的区间预设，胶囊要把它原样标回来
  final Rx<LedgerRangePreset> preset = LedgerRangePreset.all.obs;
  final Rx<LedgerPeriod> period = const LedgerPeriod(
    startDate: '',
    endDate: '',
    title: '全部',
  ).obs;

  /// 点中只看的那一天。日历那一档的区间仍然是后端条件，这天只是本地再收一刀，
  /// 所以摘掉它不用重新查询，也不会把区间弄丢。
  final RxString dayFocus = ''.obs;

  /// 页型：列表 / 日历。日历只负责"看哪天有钱动"，点某天回到列表并按那天过滤
  final RxBool calendarMode = false.obs;
  final RxString calendarMonth = ledgerMonthOf(DateTime.now()).obs;
  final RxList<LedgerDayRow> dayRows = <LedgerDayRow>[].obs;

  int _loaded = 0;

  /// 当前 items 对应的后端筛选；筛选条件变了就不能把旧条件的结果留在页面上。
  String? _loadedFilterJson;

  bool get hasMore => _loaded < totalCount.value;

  /// 后端还不认识这几项，筛的是已经读进内存的那部分
  bool get hasClientFilters =>
      filter.value.txType.isNotEmpty ||
      filter.value.tagIds.isNotEmpty ||
      filter.value.minAmount > 0 ||
      filter.value.maxAmount > 0;

  /// 后端条件命中的那一页，再过一遍本地条件（含日历点选的那一天）
  List<LedgerTx> get visibleItems {
    final f = filter.value;
    final day = dayFocus.value;
    if (!hasClientFilters && day.isEmpty) return items.toList(growable: false);
    return items
        .where((tx) {
          if (day.isNotEmpty && tx.billDate != day) return false;
          if (f.txType.isNotEmpty && tx.effectiveType != f.txType) return false;
          if (f.tagIds.isNotEmpty &&
              !tx.tagIds.any((id) => f.tagIds.contains(id))) {
            return false;
          }
          if (f.minAmount > 0 && tx.amount < f.minAmount) return false;
          if (f.maxAmount > 0 && tx.amount > f.maxAmount) return false;
          return true;
        })
        .toList(growable: false);
  }

  /// 按天分组；日期倒序，组内按发生时间倒序
  List<LedgerDayGroup> get groups {
    final map = <String, List<LedgerTx>>{};
    for (final tx in visibleItems) {
      map.putIfAbsent(tx.dateLabel, () => <LedgerTx>[]).add(tx);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return keys
        .map(
          (date) => LedgerDayGroup(
            date: date,
            txs: map[date]!,
            income: map[date]!
                .where((t) => t.isIncome)
                .fold(0.0, (a, b) => a + b.amount),
            expense: map[date]!
                .where((t) => !t.isIncome)
                .fold(0.0, (a, b) => a + b.amount),
          ),
        )
        .toList(growable: false);
  }

  /// 月分组：跨月区间要看到"这个月一共花了多少"，而不是只有一堆日组
  List<LedgerMonthGroup> get monthGroups {
    final map = <String, List<LedgerDayGroup>>{};
    for (final day in groups) {
      final month = day.date.substring(0, 7);
      map.putIfAbsent(month, () => <LedgerDayGroup>[]).add(day);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return keys
        .map((month) {
          final days = map[month]!;
          return LedgerMonthGroup(
            month: month,
            days: days,
            income: days.fold(0.0, (a, d) => a + d.income),
            expense: days.fold(0.0, (a, d) => a + d.expense),
            count: days.fold(0, (a, d) => a + d.txs.length),
          );
        })
        .toList(growable: false);
  }

  String get filterLabel => period.value.shortLabel;

  bool _stateRestored = false;

  /// 只恢复筛选与视图类型；搜索词和备注属于敏感自由文本，不写入快照。
  void restorePageState(PageStateSnapshot? snapshot) {
    if (_stateRestored || snapshot == null) return;
    _stateRestored = true;
    final f = snapshot.filters;
    final restored = LedgerFilter(
      startDate: _date(f['start_date']),
      endDate: _date(f['end_date']),
      direction: _enumText(f['direction']),
      txType: _enumText(f['tx_type']),
      accountId: _id(f['account_id']),
      categoryId: _id(f['category_id']),
      tagIds: _idList(f['tag_ids']),
      minAmount: _amount(f['min_amount']),
      maxAmount: _amount(f['max_amount']),
      source: _enumText(f['source']),
      status: _enumText(f['status']).isEmpty
          ? kLedgerStatusPosted
          : _enumText(f['status']),
    );
    filter.value = restored;
    final start = restored.startDate;
    final end = restored.endDate;
    if (start.isNotEmpty || end.isNotEmpty) {
      final presetName = _enumText(f['preset']);
      final preset = LedgerRangePreset.values
          .where((value) => value.name == presetName)
          .firstOrNull;
      period.value = LedgerPeriod(
        startDate: start,
        endDate: end,
        title: start == end && start.isNotEmpty
            ? start
            : '${start.isEmpty ? '不限' : start} ~ ${end.isEmpty ? '不限' : end}',
        preset: preset ?? LedgerRangePreset.custom,
      );
      this.preset.value = preset ?? LedgerRangePreset.custom;
    }
    calendarMode.value = f['calendar_mode'] == true;
    final month = _date(f['calendar_month']);
    if (month.length == 7) calendarMonth.value = month;
    final day = _date(f['day_focus']);
    if (day.length == 10) dayFocus.value = day;
  }

  static String _date(Object? value) {
    final text = value is String ? value : '';
    final pattern = RegExp(r'^\d{4}-\d{2}(-\d{2})?$');
    return pattern.hasMatch(text) ? text : '';
  }

  static String _enumText(Object? value) {
    final text = value is String ? value : '';
    return RegExp(r'^[a-z_]{1,32}$').hasMatch(text) ? text : '';
  }

  static int _id(Object? value) =>
      value is num && value.isFinite && value >= 0 && value < 1 << 31
      ? value.toInt()
      : 0;

  static double _amount(Object? value) =>
      value is num && value.isFinite && value >= 0 && value <= 100000000
      ? value.toDouble()
      : 0;

  static List<int> _idList(Object? value) => value is List
      ? value
            .whereType<num>()
            .take(50)
            .where((id) => id >= 0 && id < 1 << 31)
            .map((id) => id.toInt())
            .toSet()
            .toList()
      : const [];

  Map<String, Object?> exportPageState() => {
    ...filter.value.toJson()..remove('keyword'),
    'preset': preset.value.name,
    'calendar_mode': calendarMode.value,
    'calendar_month': calendarMonth.value,
    'day_focus': dayFocus.value,
  };

  @override
  Future<void> onInitAsync() async {
    await _service.ensureInitialized();
    accounts.assignAll(await _service.listAccounts());
    categories.assignAll(await _service.listCategories());
    // 标签仓库这一轮还在 Dart 侧：后端建表前只能筛已读到的那一页
    tags.assignAll(await LedgerStubStore.instance.listTags());
    await reload();
    super.onInitAsync();
  }

  /// 每次筛选/搜索自增；旧请求回来时对不上就丢弃，避免慢响应覆盖新结果。
  int _reloadGeneration = 0;

  Future<void> reload() async {
    final generation = ++_reloadGeneration;
    final filterJson = filter.value.copyWith(limit: 0, offset: 0).json;
    final canPreserveItems =
        items.isNotEmpty && _loadedFilterJson == filterJson;
    final previousTotal = totalCount.value;
    final previousSummary = rangeSummary.value;
    loadingMore.value = false;
    loadMoreError.value = null;
    refreshError.value = null;
    if (!canPreserveItems) {
      items.clear();
      _loaded = 0;
      _loadedFilterJson = null;
    }
    setLoading(true);
    try {
      // 同一筛选的刷新保留旧列表，失败时仍可查看；换筛选后失败则显示重试页。
      final pageFuture = _fetchPage(0);
      await Future.wait([pageFuture, _loadMeta(generation: generation)]);
      if (generation != _reloadGeneration) return;
      if (calendarMode.value) {
        await _loadCalendar(generation: generation);
      }
      if (generation != _reloadGeneration) return;
      // 统计、日历和首页都成功后再提交，避免部分失败却替换掉可查看的旧数据。
      final page = await pageFuture;
      items.assignAll(page);
      _loaded = page.length;
      _loadedFilterJson = filterJson;
      clearError();
    } catch (error) {
      if (generation == _reloadGeneration) {
        // 统计可能先于首页成功；整次刷新失败时恢复旧快照，避免总数和列表错位。
        if (canPreserveItems) {
          totalCount.value = previousTotal;
          rangeSummary.value = previousSummary;
        }
        // 首屏失败交给 AsyncErrorView；已有数据只显示列表上方的可重试提示。
        refreshError.value = error;
      }
    } finally {
      if (generation == _reloadGeneration) setLoading(false);
    }
  }

  Future<void> _loadMeta({required int generation}) async {
    final f = filter.value;
    final total = await _service.countTransactions(f);
    if (generation != _reloadGeneration) return;
    final summary = await _service.statsSummary(
      f.copyWith(limit: 0, offset: 0),
    );
    if (generation != _reloadGeneration) return;
    totalCount.value = total;
    rangeSummary.value = summary;
  }

  Future<List<LedgerTx>> _fetchPage(int offset) => _service.listTransactions(
    filter.value.copyWith(limit: _pageSize, offset: offset),
  );

  Future<void> _appendPage(int generation) async {
    final page = await _fetchPage(_loaded);
    if (generation != _reloadGeneration) return;
    items.addAll(page);
    _loaded += page.length;
  }

  Future<void> loadMore() async {
    if (loadingMore.value || !hasMore) return;
    final generation = _reloadGeneration;
    loadingMore.value = true;
    loadMoreError.value = null;
    try {
      await _appendPage(generation);
    } catch (error) {
      if (generation == _reloadGeneration) loadMoreError.value = error;
    } finally {
      if (generation == _reloadGeneration) loadingMore.value = false;
    }
  }

  // ── 区间 ──────────────────────────────────────────────────────────────────

  /// 预设区间。[billDay] 只有"上一账单周期"用得到，其余预设忽略它
  Future<void> setPreset(LedgerRangePreset next, {int billDay = 1}) async {
    if (next == LedgerRangePreset.custom) return;
    final p = ledgerPeriodOf(next, billDay: billDay);
    period.value = p;
    preset.value = next;
    await applyFilter(
      filter.value.copyWith(startDate: p.startDate, endDate: p.endDate),
    );
  }

  Future<void> setCustomRange(DateTime start, DateTime end) async {
    final s = ledgerDateOf(start);
    final e = ledgerDateOf(end.isBefore(start) ? start : end);
    period.value = LedgerPeriod(
      startDate: s,
      endDate: e,
      title: '$s ~ $e',
      preset: LedgerRangePreset.custom,
    );
    preset.value = LedgerRangePreset.custom;
    await applyFilter(filter.value.copyWith(startDate: s, endDate: e));
  }

  // ── 其它维度 ──────────────────────────────────────────────────────────────

  Future<void> setMonth(String month) async {
    // 从别处跳到某个月时，区间胶囊要跟着改口，不能还写着"全部时间"
    final p = LedgerPeriod(
      startDate: ledgerMonthStart(month),
      endDate: ledgerMonthEnd(month),
      title: month,
      preset: LedgerRangePreset.custom,
    );
    period.value = p;
    preset.value = LedgerRangePreset.custom;
    await applyFilter(
      filter.value.copyWith(startDate: p.startDate, endDate: p.endDate),
    );
  }

  Future<void> setDirection(String direction) =>
      applyFilter(filter.value.copyWith(direction: direction));

  Future<void> setAccount(int accountId) =>
      applyFilter(filter.value.copyWith(accountId: accountId));

  Future<void> setCategory(int categoryId) =>
      applyFilter(filter.value.copyWith(categoryId: categoryId));

  Future<void> setTxType(String txType) =>
      applyFilter(filter.value.copyWith(txType: txType));

  Future<void> setTags(List<int> tagIds) =>
      applyFilter(filter.value.copyWith(tagIds: tagIds));

  Future<void> setAmountRange(double min, double max) =>
      applyFilter(filter.value.copyWith(minAmount: min, maxAmount: max));

  Future<void> setKeyword(String keyword) =>
      applyFilter(filter.value.copyWith(keyword: keyword.trim()));

  /// 0 表示"全部"，回到无过滤态；区间也一并清掉，"清空"就该真的清空
  Future<void> clearFilters() async {
    period.value = const LedgerPeriod(startDate: '', endDate: '', title: '全部');
    preset.value = LedgerRangePreset.all;
    dayFocus.value = '';
    filter.value = const LedgerFilter(status: kLedgerStatusPosted);
    await reload();
  }

  Future<void> applyFilter(LedgerFilter next) async {
    if (next.json == filter.value.json) return;
    filter.value = next;
    await reload();
  }

  bool get isFiltered =>
      !filter.value.isEmpty ||
      filter.value.startDate.isNotEmpty ||
      filter.value.endDate.isNotEmpty ||
      dayFocus.value.isNotEmpty;

  // ── 日历页型 ──────────────────────────────────────────────────────────────

  Future<void> setCalendarMode(bool on) async {
    if (calendarMode.value == on) return;
    calendarMode.value = on;
    if (!on) return;
    // 列表已经筛到某个月，切日历就该落在那个月，而不是跳回这个月
    final start = period.value.startDate;
    if (start.length >= 7) calendarMonth.value = start.substring(0, 7);
    await _loadCalendar();
  }

  Future<void> shiftCalendarMonth(int delta) async {
    calendarMonth.value = ledgerMonthShift(calendarMonth.value, delta);
    await _loadCalendar();
  }

  int _calendarGeneration = 0;

  Future<void> _loadCalendar({int? generation}) async {
    final month = calendarMonth.value;
    final request = ++_calendarGeneration;
    final filterAtRequest = filter.value;
    final rows = await _service.statsByDay(
      filterAtRequest.copyWith(
        startDate: ledgerMonthStart(month),
        endDate: ledgerMonthEnd(month),
        limit: 0,
        offset: 0,
      ),
    );
    if (request != _calendarGeneration ||
        month != calendarMonth.value ||
        filterAtRequest.json != filter.value.json ||
        (generation != null && generation != _reloadGeneration)) {
      return;
    }
    dayRows.assignAll(rows);
  }

  /// 日历里点某一天：切回列表并只看这天。再点同一天等于取消
  void focusDay(String date) {
    dayFocus.value = dayFocus.value == date ? '' : date;
    calendarMode.value = false;
  }

  LedgerDayRow dayRowOf(String date) => dayRows.firstWhere(
    (r) => r.billDate == date,
    orElse: () => const LedgerDayRow(),
  );

  // ── 增删改 ────────────────────────────────────────────────────────────────

  Future<bool> deleteTx(int id) async {
    try {
      final deleted = await _service.deleteTransaction(id);
      if (!deleted) {
        // 后端 0 行 = 流水不存在或已被删除，不能当作删除成功去刷新。
        setError('删除失败：流水不存在或已被删除');
        return false;
      }
      await reload();
      clearError();
      return true;
    } catch (e) {
      setError('删除流水失败: $e');
      return false;
    }
  }

  Future<LedgerSaveResult> save(
    LedgerTx tx, {
    bool ignoreDuplicate = false,
  }) async {
    try {
      if (!ignoreDuplicate) {
        final dup = await _service.checkDuplicate(
          merchant: tx.merchant,
          amount: tx.amount,
          billDate: tx.billDate,
          accountId: tx.accountId,
        );
        if (dup.duplicated) return LedgerSaveResult.duplicate;
      }
      if (tx.id > 0) {
        await _service.updateTransaction(tx);
      } else {
        await _service.addTransaction(tx);
      }
      await reload();
      return LedgerSaveResult.saved;
    } catch (e) {
      setError('保存流水失败: $e');
      return LedgerSaveResult.failed;
    }
  }
}

/// 列表里的一天：组头要显示当日收支
class LedgerDayGroup {
  const LedgerDayGroup({
    required this.date,
    required this.txs,
    required this.income,
    required this.expense,
  });

  final String date;
  final List<LedgerTx> txs;
  final double income;
  final double expense;

  double get net => income - expense;
}

/// 列表里的一个月：跨月区间要先看到本月总账，再往下看每天
class LedgerMonthGroup {
  const LedgerMonthGroup({
    required this.month,
    required this.days,
    required this.income,
    required this.expense,
    required this.count,
  });

  final String month;
  final List<LedgerDayGroup> days;
  final double income;
  final double expense;
  final int count;

  double get net => income - expense;

  /// "2026-03" → "2026 年 3 月"
  String get title {
    final parts = month.split('-');
    if (parts.length != 2) return month;
    return '${parts[0]} 年 ${int.tryParse(parts[1]) ?? 0} 月';
  }
}
