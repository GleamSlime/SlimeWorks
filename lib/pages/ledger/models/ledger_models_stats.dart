part of 'ledger_models.dart';

class LedgerFilter {
  const LedgerFilter({
    this.startDate = '',
    this.endDate = '',
    this.direction = '',
    this.txType = '',
    this.accountId = 0,
    this.categoryId = 0,
    this.tagIds = const <int>[],
    this.minAmount = 0,
    this.maxAmount = 0,
    this.source = '',
    this.status = '',
    this.keyword = '',
    this.limit = 0,
    this.offset = 0,
  });

  final String startDate;
  final String endDate;
  final String direction;

  /// 记账类型过滤（含转账/余额调整）；与 [direction] 二选一时优先看它
  final String txType;
  final int accountId;
  final int categoryId;

  /// 命中其中任意一个标签即算匹配（OR）——标签是"这笔属于哪些项目"，
  /// 要求同时命中会筛到只剩个位数
  final List<int> tagIds;
  final double minAmount;
  final double maxAmount;
  final String source;
  final String status;
  final String keyword;
  final int limit;
  final int offset;

  /// 一条筛选都没挂：明细页用它决定要不要显示"清除筛选"
  bool get isEmpty =>
      direction.isEmpty &&
      txType.isEmpty &&
      accountId == 0 &&
      categoryId == 0 &&
      tagIds.isEmpty &&
      minAmount <= 0 &&
      maxAmount <= 0 &&
      source.isEmpty &&
      keyword.isEmpty;

  LedgerFilter copyWith({
    String? startDate,
    String? endDate,
    String? direction,
    String? txType,
    int? accountId,
    int? categoryId,
    List<int>? tagIds,
    double? minAmount,
    double? maxAmount,
    String? source,
    String? status,
    String? keyword,
    int? limit,
    int? offset,
  }) => LedgerFilter(
    startDate: startDate ?? this.startDate,
    endDate: endDate ?? this.endDate,
    direction: direction ?? this.direction,
    txType: txType ?? this.txType,
    accountId: accountId ?? this.accountId,
    categoryId: categoryId ?? this.categoryId,
    tagIds: tagIds ?? this.tagIds,
    minAmount: minAmount ?? this.minAmount,
    maxAmount: maxAmount ?? this.maxAmount,
    source: source ?? this.source,
    status: status ?? this.status,
    keyword: keyword ?? this.keyword,
    limit: limit ?? this.limit,
    offset: offset ?? this.offset,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (startDate.isNotEmpty) 'start_date': startDate,
    if (endDate.isNotEmpty) 'end_date': endDate,
    if (direction.isNotEmpty) 'direction': direction,
    if (txType.isNotEmpty) 'tx_type': txType,
    if (accountId > 0) 'account_id': accountId,
    if (categoryId > 0) 'category_id': categoryId,
    if (tagIds.isNotEmpty) 'tag_ids': tagIds,
    if (minAmount > 0) 'min_amount': minAmount,
    if (maxAmount > 0) 'max_amount': maxAmount,
    if (source.isNotEmpty) 'source': source,
    if (status.isNotEmpty) 'status': status,
    if (keyword.isNotEmpty) 'keyword': keyword,
    if (limit > 0) 'limit': limit,
    if (offset > 0) 'offset': offset,
  };

  String get json => jsonEncode(toJson());
}

/// 时间区间：起止都是 'YYYY-MM-DD'，闭区间
///
/// 明细页和统计页都要"选一段时间"，各自算一遍日期就把大小月、跨年、
/// 季度首月这些坑复制两份。这里算一次，两页共用。
class LedgerPeriod {
  const LedgerPeriod({
    required this.startDate,
    required this.endDate,
    required this.title,
    this.preset = LedgerRangePreset.custom,
  });

  final String startDate;
  final String endDate;

  /// 胶囊上显示的那句话（"近 30 天""2026年9月"）
  final String title;
  final LedgerRangePreset preset;

  bool get isAll => startDate.isEmpty && endDate.isEmpty;

  LedgerFilter toFilter({String status = kLedgerStatusPosted}) => LedgerFilter(
    startDate: startDate,
    endDate: endDate,
    status: status,
  );

  /// 标题里的日期区间；'2026-09-01' → '9.1'，省掉年份噪音
  String get shortLabel {
    if (isAll) return '全部';
    if (startDate == endDate) return _shortDay(startDate);
    return '${_shortDay(startDate)} - ${_shortDay(endDate)}';
  }

  int get dayCount {
    final s = DateTime.tryParse(startDate);
    final e = DateTime.tryParse(endDate);
    if (s == null || e == null) return 0;
    return e.difference(s).inDays + 1;
  }
}

String _shortDay(String date) {
  if (date.length < 10) return date;
  final m = int.tryParse(date.substring(5, 7)) ?? 0;
  final d = int.tryParse(date.substring(8, 10)) ?? 0;
  return '$m.$d';
}

/// 时间预设。`custom` 由日期选择器填，其余都从"今天"倒推。
enum LedgerRangePreset {
  today,
  yesterday,
  last7,
  last30,
  thisWeek,
  thisMonth,
  lastMonth,
  thisQuarter,
  thisYear,
  lastBillCycle,
  all,
  custom,
}

const Map<LedgerRangePreset, String> kLedgerRangeLabels = <LedgerRangePreset, String>{
  LedgerRangePreset.today: '今天',
  LedgerRangePreset.yesterday: '昨天',
  LedgerRangePreset.last7: '近 7 天',
  LedgerRangePreset.last30: '近 30 天',
  LedgerRangePreset.thisWeek: '本周',
  LedgerRangePreset.thisMonth: '本月',
  LedgerRangePreset.lastMonth: '上月',
  LedgerRangePreset.thisQuarter: '本季',
  LedgerRangePreset.thisYear: '今年',
  LedgerRangePreset.lastBillCycle: '上一账单周期',
  LedgerRangePreset.all: '全部',
  LedgerRangePreset.custom: '自定义',
};

/// 聚合轴：同一区间可以按日/周/月/季/年切，趋势图的分辨率就是这一件事
enum LedgerAxis { day, week, month, quarter, year }

const Map<LedgerAxis, String> kLedgerAxisLabels = <LedgerAxis, String>{
  LedgerAxis.day: '按日',
  LedgerAxis.week: '按周',
  LedgerAxis.month: '按月',
  LedgerAxis.quarter: '按季',
  LedgerAxis.year: '按年',
};

/// 一个聚合格子：`key` 与后端聚合键逐字一致，`label` 给横轴用
class LedgerBucket {
  const LedgerBucket(this.key, this.label);

  final String key;
  final String label;
}

/// 聚合后的一格收支
class LedgerAxisRow {
  const LedgerAxisRow({
    this.bucket = '',
    this.income = 0,
    this.expense = 0,
    this.net = 0,
    this.count = 0,
  });

  final String bucket;
  final double income;
  final double expense;
  final double net;
  final int count;

  factory LedgerAxisRow.fromJson(Map<String, dynamic> j) => LedgerAxisRow(
    bucket: _s(j, 'bucket'),
    income: _d(j, 'income'),
    expense: _d(j, 'expense'),
    net: _d(j, 'net'),
    count: _i(j, 'count'),
  );
}

/// 资产趋势的一格：某天时点上的资产/负债/净资产
class LedgerAssetPoint {
  const LedgerAssetPoint({
    this.date = '',
    this.asset = 0,
    this.liability = 0,
    this.netWorth = 0,
  });

  final String date;

  /// 正数账户加起来
  final double asset;

  /// 负债按正数存（"欠 1.2 万"就是 12000），净资产 = asset - liability
  final double liability;
  final double netWorth;

  factory LedgerAssetPoint.fromJson(Map<String, dynamic> j) => LedgerAssetPoint(
    date: _s(j, 'date'),
    asset: _d(j, 'asset'),
    liability: _d(j, 'liability'),
    netWorth: _d(j, 'net_worth'),
  );
}

/// 'YYYY-MM-DD'
String ledgerDateOf(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// 按预设算出区间。[billDay] 是账单日（1~28），只有"上一账单周期"用到。
LedgerPeriod ledgerPeriodOf(LedgerRangePreset preset, {DateTime? now, int billDay = 1}) {
  final t = now ?? DateTime.now();
  final today = ledgerDateOf(t);
  String back(int days) => ledgerDateOf(t.subtract(Duration(days: days)));
  String label(LedgerRangePreset p) => kLedgerRangeLabels[p] ?? '';

  return switch (preset) {
    LedgerRangePreset.today => LedgerPeriod(
      startDate: today,
      endDate: today,
      title: label(LedgerRangePreset.today),
      preset: preset,
    ),
    LedgerRangePreset.yesterday => LedgerPeriod(
      startDate: back(1),
      endDate: back(1),
      title: label(LedgerRangePreset.yesterday),
      preset: preset,
    ),
    LedgerRangePreset.last7 => LedgerPeriod(
      startDate: back(6),
      endDate: today,
      title: label(LedgerRangePreset.last7),
      preset: preset,
    ),
    LedgerRangePreset.last30 => LedgerPeriod(
      startDate: back(29),
      endDate: today,
      title: label(LedgerRangePreset.last30),
      preset: preset,
    ),
    LedgerRangePreset.thisWeek => () {
      // 周一为一周之始：周日起算会让"本周"在周日这天只有 1 天
      final start = t.subtract(Duration(days: t.weekday - 1));
      return LedgerPeriod(
        startDate: ledgerDateOf(start),
        endDate: ledgerDateOf(start.add(const Duration(days: 6))),
        title: label(LedgerRangePreset.thisWeek),
        preset: preset,
      );
    }(),
    LedgerRangePreset.thisMonth => LedgerPeriod(
      startDate: ledgerMonthStart(ledgerMonthOf(t)),
      endDate: ledgerMonthEnd(ledgerMonthOf(t)),
      title: label(LedgerRangePreset.thisMonth),
      preset: preset,
    ),
    LedgerRangePreset.lastMonth => () {
      final prev = ledgerMonthShift(ledgerMonthOf(t), -1);
      return LedgerPeriod(
        startDate: ledgerMonthStart(prev),
        endDate: ledgerMonthEnd(prev),
        title: label(LedgerRangePreset.lastMonth),
        preset: preset,
      );
    }(),
    LedgerRangePreset.thisQuarter => () {
      final q = (t.month - 1) ~/ 3;
      final start = DateTime(t.year, q * 3 + 1);
      final end = DateTime(t.year, q * 3 + 4).subtract(const Duration(days: 1));
      return LedgerPeriod(
        startDate: ledgerDateOf(start),
        endDate: ledgerDateOf(end),
        title: label(LedgerRangePreset.thisQuarter),
        preset: preset,
      );
    }(),
    LedgerRangePreset.thisYear => LedgerPeriod(
      startDate: '${t.year}-01-01',
      endDate: '${t.year}-12-31',
      title: label(LedgerRangePreset.thisYear),
      preset: preset,
    ),
    LedgerRangePreset.lastBillCycle => () {
      // 账单日当天出的是上一周期的账，所以"上一账单周期"结束于上一个账单日
      final d = billDay.clamp(1, 28);
      var end = DateTime(t.year, t.month, d);
      if (!end.isBefore(t)) end = DateTime(end.year, end.month - 1, d);
      final start = DateTime(end.year, end.month - 1, d).add(const Duration(days: 1));
      return LedgerPeriod(
        startDate: ledgerDateOf(start),
        endDate: ledgerDateOf(end),
        title: label(LedgerRangePreset.lastBillCycle),
        preset: preset,
      );
    }(),
    LedgerRangePreset.all => LedgerPeriod(
      startDate: '',
      endDate: '',
      title: label(LedgerRangePreset.all),
      preset: preset,
    ),
    LedgerRangePreset.custom => LedgerPeriod(
      startDate: today,
      endDate: today,
      title: label(LedgerRangePreset.custom),
      preset: preset,
    ),
  };
}

/// 区间内的每一天，'YYYY-MM-DD'
List<String> ledgerDateSpan(String from, String to) {
  final start = DateTime.tryParse(from);
  final end = DateTime.tryParse(to);
  if (start == null || end == null || end.isBefore(start)) return const <String>[];
  final out = <String>[];
  var cursor = start;
  // 3660 格 ≈ 10 年，再长就是脏数据，别让它把 UI 拖死
  while (out.length < 3660) {
    out.add(ledgerDateOf(cursor));
    if (!cursor.isBefore(end)) break;
    cursor = cursor.add(const Duration(days: 1));
  }
  return out;
}

/// 按月刻度的短标签：'2026-03' → '3月'
///
/// 聚合轴的月份格和净资产曲线的月份格都从这里取字，两处一旦分叉，同一个"3月"
/// 在两张图上会长得不一样。
String ledgerMonthTick(String monthKey) {
  final m = int.tryParse(monthKey.length >= 7 ? monthKey.substring(5) : '');
  return m == null ? monthKey : '$m月';
}

/// 聚合轴的全部格子（含空白格）
///
/// 后端只返回有账的那些格子，空掉的月份不会出现在结果里。横轴要连续，
/// 所以格子在这里按区间生成，再把行数据往里填——否则"这个月没花钱"
/// 和"这个月没数据"在图上长得一模一样。
List<LedgerBucket> ledgerBuckets(LedgerPeriod period, LedgerAxis axis) {
  if (period.isAll) return const <LedgerBucket>[];
  return switch (axis) {
    LedgerAxis.day => [
      for (final d in ledgerDateSpan(period.startDate, period.endDate))
        LedgerBucket(d, d.substring(8)),
    ],
    LedgerAxis.week => _weekBuckets(period),
    LedgerAxis.month => [
      for (final m in ledgerMonthSpan(period.startDate.substring(0, 7), period.endDate.substring(0, 7)))
        LedgerBucket(m, ledgerMonthTick(m)),
    ],
    LedgerAxis.quarter => _quarterBuckets(period),
    LedgerAxis.year => [
      for (var y = int.parse(period.startDate.substring(0, 4)); y <= int.parse(period.endDate.substring(0, 4)); y++)
        if (y > 0) LedgerBucket('$y', '$y'),
    ],
  };
}

List<LedgerBucket> _weekBuckets(LedgerPeriod period) {
  final start = DateTime.tryParse(period.startDate);
  final end = DateTime.tryParse(period.endDate);
  if (start == null || end == null) return const <LedgerBucket>[];
  var cursor = start.subtract(Duration(days: start.weekday - 1));
  final out = <LedgerBucket>[];
  while (out.length < 560) {
    final key = ledgerDateOf(cursor);
    out.add(LedgerBucket(key, '${cursor.month}.${cursor.day}'));
    if (!cursor.isBefore(end)) break;
    cursor = cursor.add(const Duration(days: 7));
  }
  return out;
}

List<LedgerBucket> _quarterBuckets(LedgerPeriod period) {
  final out = <LedgerBucket>[];
  final from = int.parse(period.startDate.substring(0, 4));
  final to = int.parse(period.endDate.substring(0, 4));
  for (var y = from; y <= to && out.length < 80; y++) {
    for (var q = 1; q <= 4; q++) {
      final first = DateTime(y, (q - 1) * 3 + 1);
      final last = DateTime(y, q * 3 + 1).subtract(const Duration(days: 1));
      // 只保留与区间真有交叠的季度，跨年时首尾各裁一截
      if (ledgerDateOf(last).compareTo(period.startDate) < 0) continue;
      if (ledgerDateOf(first).compareTo(period.endDate) > 0) continue;
      out.add(LedgerBucket('$y-Q$q', '$y年$q季'));
    }
  }
  return out;
}

/// 日期落在哪个聚合格子上——与 [ledgerBuckets] 的 key 规则必须逐字一致
String ledgerBucketKeyOf(String date, LedgerAxis axis) {
  if (date.length < 10) return date;
  final d = DateTime.tryParse(date);
  if (d == null) return date;
  return switch (axis) {
    LedgerAxis.day => date,
    // 与 _weekBuckets 同样以周一为原点回退
    LedgerAxis.week => ledgerDateOf(d.subtract(Duration(days: d.weekday - 1))),
    LedgerAxis.month => date.substring(0, 7),
    LedgerAxis.quarter => '${d.year}-Q${(d.month - 1) ~/ 3 + 1}',
    LedgerAxis.year => '${d.year}',
  };
}

/// 把稀疏的行数据铺满全部格子
List<LedgerAxisRow> ledgerFillBuckets(List<LedgerBucket> buckets, List<LedgerAxisRow> rows) {
  final byKey = <String, LedgerAxisRow>{
    for (final row in rows) row.bucket: row,
  };
  return [
    for (final b in buckets)
      byKey[b.key] ?? LedgerAxisRow(bucket: b.key),
  ];
}

/// 按天分组的一行
class LedgerDayRow {
  const LedgerDayRow({
    this.billDate = '',
    this.income = 0,
    this.expense = 0,
    this.count = 0,
  });

  final String billDate;
  final double income;
  final double expense;
  final int count;

  double get net => income - expense;

  factory LedgerDayRow.fromJson(Map<String, dynamic> j) => LedgerDayRow(
    billDate: _s(j, 'bill_date'),
    income: _d(j, 'income'),
    expense: _d(j, 'expense'),
    count: _i(j, 'count'),
  );
}

/// 按类别分组的一行
class LedgerCategoryRow {
  const LedgerCategoryRow({
    this.categoryId = 0,
    this.categoryName = '',
    this.categoryIcon = '',
    this.direction = kLedgerDirectionExpense,
    this.total = 0,
    this.count = 0,
  });

  final int categoryId;
  final String categoryName;
  final String categoryIcon;
  final String direction;
  final double total;
  final int count;

  factory LedgerCategoryRow.fromJson(Map<String, dynamic> j) => LedgerCategoryRow(
    categoryId: _i(j, 'category_id'),
    categoryName: _s(j, 'category_name'),
    categoryIcon: _s(j, 'category_icon'),
    direction: _s(j, 'direction'),
    total: _d(j, 'total'),
    count: _i(j, 'count'),
  );
}

/// 按商户分组的一行
class LedgerMerchantRow {
  const LedgerMerchantRow({
    this.merchant = '',
    this.total = 0,
    this.count = 0,
    this.lastDate = '',
  });

  final String merchant;
  final double total;
  final int count;
  final String lastDate;

  factory LedgerMerchantRow.fromJson(Map<String, dynamic> j) => LedgerMerchantRow(
    merchant: _s(j, 'merchant'),
    total: _d(j, 'total'),
    count: _i(j, 'count'),
    lastDate: _s(j, 'last_date'),
  );
}

/// 按月的收支
class LedgerMonthRow {
  const LedgerMonthRow({
    this.month = '',
    this.income = 0,
    this.expense = 0,
    this.net = 0,
    this.count = 0,
  });

  final String month;
  final double income;
  final double expense;
  final double net;
  final int count;

  /// "2026-09" → "9月"，图表轴标签用
  String get shortLabel {
    final parts = month.split('-');
    if (parts.length != 2) return month;
    final m = int.tryParse(parts[1]) ?? 0;
    return '$m月';
  }

  factory LedgerMonthRow.fromJson(Map<String, dynamic> j) => LedgerMonthRow(
    month: _s(j, 'month'),
    income: _d(j, 'income'),
    expense: _d(j, 'expense'),
    net: _d(j, 'net'),
    count: _i(j, 'count'),
  );
}

/// 区间汇总
class LedgerSummary {
  const LedgerSummary({
    this.income = 0,
    this.expense = 0,
    this.net = 0,
    this.count = 0,
    this.minDate = '',
    this.maxDate = '',
    this.month = '',
    this.monthIncome = 0,
    this.monthExpense = 0,
    this.monthNet = 0,
  });

  final double income;
  final double expense;
  final double net;
  final int count;
  final String minDate;
  final String maxDate;
  final String month;
  final double monthIncome;
  final double monthExpense;
  final double monthNet;

  bool get isEmpty => count == 0;

  factory LedgerSummary.fromJson(Map<String, dynamic> j) => LedgerSummary(
    income: _d(j, 'income'),
    expense: _d(j, 'expense'),
    net: _d(j, 'net'),
    count: _i(j, 'count'),
    minDate: _s(j, 'min_date'),
    maxDate: _s(j, 'max_date'),
    month: _s(j, 'month'),
    monthIncome: _d(j, 'month_income'),
    monthExpense: _d(j, 'month_expense'),
    monthNet: _d(j, 'month_net'),
  );
}

/// 连接自检结果
class LedgerProbeReport {
  const LedgerProbeReport({
    this.ok = false,
    this.protocol = '',
    this.detail = '',
    this.capabilities = const <String>[],
    this.folders = const <String>[],
  });

  final bool ok;
  final String protocol;
  final String detail;
  final List<String> capabilities;
  final List<String> folders;

  factory LedgerProbeReport.fromJson(Map<String, dynamic> j) => LedgerProbeReport(
    ok: _b(j, 'ok'),
    protocol: _s(j, 'protocol'),
    detail: _s(j, 'detail'),
    capabilities: switch (j['capabilities']) {
      List list => list.map((e) => e.toString()).toList(),
      _ => const <String>[],
    },
    folders: switch (j['folders']) {
      List list => list.map((e) => e.toString()).toList(),
      _ => const <String>[],
    },
  );
}

/// 查重结果
class LedgerDupCheck {
  const LedgerDupCheck({this.duplicated = false, this.existingId = 0, this.existingDesc = ''});

  final bool duplicated;
  final int existingId;
  final String existingDesc;

  factory LedgerDupCheck.fromJson(Map<String, dynamic> j) => LedgerDupCheck(
    duplicated: _b(j, 'duplicated'),
    existingId: _i(j, 'existing_id'),
    existingDesc: _s(j, 'existing_desc'),
  );
}

/// 金额展示：千分位 + 两位小数，符号交给调用方按方向加
String formatLedgerAmount(double value, {bool withSign = false, bool income = false}) {
  final abs = value.abs();
  final fixed = abs.toStringAsFixed(2);
  final parts = fixed.split('.');
  final buf = StringBuffer();
  final intPart = parts[0];
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(',');
    buf.write(intPart[i]);
  }
  buf.write('.${parts[1]}');
  if (!withSign) return buf.toString();
  return income ? '+$buf' : '-$buf';
}

/// 月份工具：流水页的"上一月/下一月"游标
String ledgerMonthOf(DateTime date) => '${date.year}-${date.month.toString().padLeft(2, '0')}';

String ledgerMonthShift(String month, int delta) {
  final parts = month.split('-');
  final rawMonth = parts.length > 1 ? parts[1] : null;
  final m = rawMonth == null ? null : int.tryParse(rawMonth);
  // 月份段缺失或非数字时整体回落到当前月：只回落年份会把 '2026' 算成
  // "2026 年的当月"，跨年后（2027）就与"当前月"分叉，语义也不成立。
  // 数字但越界（13、00）保留 DateTime 归一行为（见 ledger_models_test）。
  if (rawMonth == null || m == null) {
    final now = DateTime.now();
    return ledgerMonthOf(DateTime(now.year, now.month + delta));
  }
  final y = int.tryParse(parts.first) ?? DateTime.now().year;
  final base = DateTime(y, m);
  final shifted = DateTime(base.year, base.month + delta);
  return ledgerMonthOf(shifted);
}

String ledgerMonthStart(String month) => '$month-01';

/// '2026-03' → '2026年3月'
String ledgerMonthLabel(String month) {
  final parts = month.split('-');
  if (parts.length != 2) return month;
  return '${parts[0]}年${int.tryParse(parts[1]) ?? 0}月';
}

/// 月末日期：用"下个月第 0 天"这种写法规避大小月与闰年分支
String ledgerMonthEnd(String month) {
  final parts = month.split('-');
  final y = int.tryParse(parts.first) ?? 1970;
  final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
  final lastDay = DateTime(y, m + 1, 0).day;
  return '$month-$lastDay';
}

/// 这个月的每一天（'YYYY-MM-DD'）
///
/// 日趋势图按整月排格子：只画有账的那几天，横轴就成了"有账的日子"而不是"这个月"，
/// 三天没花钱和二十天没花钱看起来一模一样。
List<String> ledgerMonthDays(String month) {
  if (month.length < 7) return const <String>[];
  final parts = month.split('-');
  final y = int.tryParse(parts.first) ?? 1970;
  final m = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
  final lastDay = DateTime(y, m + 1, 0).day;
  return <String>[
    for (var d = 1; d <= lastDay; d++) '$month-${d.toString().padLeft(2, '0')}',
  ];
}

/// 从 [from] 到 [to] 的连续月份（含两端），'YYYY-MM'
///
/// 统计接口只返回有账的月份，中间空掉的月份得自己补上格子：不然柱子互相错位，
/// "这个月没花钱"看着跟"这个月没数据"一模一样。
List<String> ledgerMonthSpan(String from, String to) {
  final start = DateTime.tryParse('$from-01');
  final end = DateTime.tryParse('$to-01');
  if (from.length < 7 || to.length < 7 || start == null || end == null) {
    return const <String>[];
  }
  if (end.isBefore(start)) return const <String>[];
  final out = <String>[];
  var cursor = start;
  // 600 格是脏数据的兜底，不让这里跟着离谱的月份一直转
  while (out.length < 600) {
    out.add(ledgerMonthOf(cursor));
    if (!cursor.isBefore(end)) break;
    cursor = DateTime(cursor.year, cursor.month + 1);
  }
  return out;
}

/// 折进聚合格的一格收支（[date] 用 'YYYY-MM-DD' 或 'YYYY-MM'，与 [axis] 的粒度对齐）
typedef LedgerFlowSlot = ({String date, double income, double expense, int count});

/// 把日/月的收支折进聚合轴。
///
/// 后端只有按日与按月两种粒度，按周/季/年就在这儿按键归并，不用动 Rust。
/// 格子由 [ledgerBuckets] 生成，键的规则两边共用 [ledgerBucketKeyOf]。
List<LedgerAxisRow> ledgerFoldAxis(
  List<LedgerBucket> buckets,
  List<LedgerFlowSlot> rows,
  LedgerAxis axis,
) {
  final income = <String, double>{};
  final expense = <String, double>{};
  final count = <String, int>{};
  for (final row in rows) {
    // 按月给的 'YYYY-MM' 补成'当月 1 号'再落格，季/年轴才认得出它是哪一年
    final key = ledgerBucketKeyOf(
      row.date.length == 7 ? '${row.date}-01' : row.date,
      axis,
    );
    income[key] = (income[key] ?? 0) + row.income;
    expense[key] = (expense[key] ?? 0) + row.expense;
    count[key] = (count[key] ?? 0) + row.count;
  }
  return <LedgerAxisRow>[
    for (final bucket in buckets)
      LedgerAxisRow(
        bucket: bucket.key,
        income: income[bucket.key] ?? 0,
        expense: expense[bucket.key] ?? 0,
        net: (income[bucket.key] ?? 0) - (expense[bucket.key] ?? 0),
        count: count[bucket.key] ?? 0,
      ),
  ];
}

/// "今天/昨天"友好标签，其余给月日
String ledgerDateLabel(String date) {
  if (date.length < 10) return date;
  final today = DateTime.now();
  final asDate = DateTime(today.year, today.month, today.day);
  final parsed = DateTime.tryParse(date);
  if (parsed == null) return date;
  final diff = asDate.difference(DateTime(parsed.year, parsed.month, parsed.day)).inDays;
  return switch (diff) {
    0 => '今天',
    1 => '昨天',
    2 => '前天',
    _ => '${parsed.month}月${parsed.day}日',
  };
}
