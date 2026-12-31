part of 'ledger_models.dart';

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
