/// 流水账的数据模型。
///
/// 字段名与 Rust `ledger_module` 的 serde 输出逐字对齐（snake_case），
/// 所以这里只做一次 Map 读取，不引入代码生成依赖。
/// 金额一律正数存储，正负由 direction 决定，避免"收入记成负数"这类口径混乱。
library;

import 'dart:convert';

part 'ledger_models_automation.dart';
part 'ledger_models_attachments.dart';
part 'ledger_models_stats.dart';
part 'ledger_models_stats_rows.dart';

const String kLedgerDirectionExpense = 'expense';
const String kLedgerDirectionIncome = 'income';
const String kLedgerSourceManual = 'manual';
const String kLedgerSourceEmail = 'email';
const String kLedgerStatusPending = 'pending';
const String kLedgerStatusPosted = 'posted';
const String kLedgerStatusIgnored = 'ignored';

/// 记账类型。
///
/// 与 [kLedgerDirectionExpense] 那组"方向"不是一回事：方向只有收/支两值，
/// 是汇总口径（邮件流水解析出来天然只有方向）；类型多了转账和余额调整，
/// 它们既不算收入也不算支出，混进方向就会把"这个月花了多少"顶歪。
/// 库里没这一列时按方向回落成支出/收入，老数据一行都不用迁。
const String kLedgerTxTypeExpense = 'expense';
const String kLedgerTxTypeIncome = 'income';
const String kLedgerTxTypeTransfer = 'transfer';
const String kLedgerTxTypeBalance = 'balance';

/// 一次最多挂几个标签：超过这个数说明在拿标签当分类用，提醒一句而不是硬拦
const int kLedgerTagLimit = 10;

/// 定时记账的重复频率
const String kLedgerRepeatDaily = 'daily';
const String kLedgerRepeatWeekly = 'weekly';
const String kLedgerRepeatBiweekly = 'biweekly';
const String kLedgerRepeatMonthly = 'monthly';
const String kLedgerRepeatQuarterly = 'quarterly';
const String kLedgerRepeatYearly = 'yearly';

const Map<String, String> kLedgerRepeatLabels = <String, String>{
  kLedgerRepeatDaily: '每天',
  kLedgerRepeatWeekly: '每周',
  kLedgerRepeatBiweekly: '每两周',
  kLedgerRepeatMonthly: '每月',
  kLedgerRepeatQuarterly: '每季',
  kLedgerRepeatYearly: '每年',
};

/// 下标就是 Dart 的 weekday（1=周一…7=周日），0 留给周日取模后的落点
const List<String> kLedgerWeekdayLabels = <String>['日', '一', '二', '三', '四', '五', '六'];

/// 记账表单的落库结果：`duplicate` 不是错误，是要用户拍板的中间态
enum LedgerSaveResult { saved, duplicate, failed }

Map<String, dynamic> _map(Object? raw) => switch (raw) {
  Map<String, dynamic> m => m,
  Map m => m.map((k, v) => MapEntry(k.toString(), v)),
  _ => <String, dynamic>{},
};

List<Map<String, dynamic>> _mapList(Object? raw) => switch (raw) {
  List list => list.map(_map).toList(),
  _ => const <Map<String, dynamic>>[],
};

String _s(Map<String, dynamic> m, String k) => (m[k] ?? '').toString();

int _i(Map<String, dynamic> m, String k) => switch (m[k]) {
  num n => n.toInt(),
  String str => int.tryParse(str) ?? 0,
  _ => 0,
};

double _d(Map<String, dynamic> m, String k) => switch (m[k]) {
  num n => n.toDouble(),
  String str => double.tryParse(str) ?? 0.0,
  _ => 0.0,
};

bool _b(Map<String, dynamic> m, String k) => switch (m[k]) {
  bool v => v,
  num n => n != 0,
  _ => false,
};

double? _dOpt(Map<String, dynamic> m, String k) => m[k] == null ? null : _d(m, k);

int? _iOpt(Map<String, dynamic> m, String k) => m[k] == null ? null : _i(m, k);

List<int> _iList(Map<String, dynamic> m, String k) => switch (m[k]) {
  List list => list.map(_num).toList(growable: false),
  _ => const <int>[],
};

List<String> _sList(Map<String, dynamic> m, String k) => switch (m[k]) {
  List list => list.map((e) => e.toString()).toList(growable: false),
  _ => const <String>[],
};

int _num(Object? raw) => switch (raw) {
  num n => n.toInt(),
  String str => int.tryParse(str) ?? 0,
  _ => 0,
};

/// 账户：信用卡/借记卡/现金/存款
class LedgerAccount {
  const LedgerAccount({
    this.id = 0,
    this.name = '',
    this.type = 'credit_card',
    this.last4 = '',
    this.currency = 'CNY',
    this.creditLimit = 0,
    this.balance = 0,
    this.sortOrder = 0,
    this.enabled = true,
    this.createdAt = '',
  });

  final int id;
  final String name;
  final String type;
  final String last4;
  final String currency;
  final double creditLimit;
  final double balance;
  final int sortOrder;
  final bool enabled;
  final String createdAt;

  /// 尾号展示：信用卡显示"尾号 9842"，现金类不显示
  String get displaySuffix => last4.isEmpty ? '' : '尾号$last4';

  LedgerAccount copyWith({
    int? id,
    String? name,
    String? type,
    String? last4,
    String? currency,
    double? creditLimit,
    double? balance,
    int? sortOrder,
    bool? enabled,
  }) => LedgerAccount(
    id: id ?? this.id,
    name: name ?? this.name,
    type: type ?? this.type,
    last4: last4 ?? this.last4,
    currency: currency ?? this.currency,
    creditLimit: creditLimit ?? this.creditLimit,
    balance: balance ?? this.balance,
    sortOrder: sortOrder ?? this.sortOrder,
    enabled: enabled ?? this.enabled,
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'type': type,
    'last4': last4,
    'currency': currency,
    'credit_limit': creditLimit,
    'balance': balance,
    'sort_order': sortOrder,
    'enabled': enabled,
  };

  factory LedgerAccount.fromJson(Map<String, dynamic> j) => LedgerAccount(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    type: _s(j, 'type').isEmpty ? 'credit_card' : _s(j, 'type'),
    last4: _s(j, 'last4'),
    currency: _s(j, 'currency').isEmpty ? 'CNY' : _s(j, 'currency'),
    creditLimit: _d(j, 'credit_limit'),
    balance: _d(j, 'balance'),
    sortOrder: _i(j, 'sort_order'),
    enabled: j.containsKey('enabled') ? _b(j, 'enabled') : true,
    createdAt: _s(j, 'created_at'),
  );
}

/// 收支类别
///
/// 两级：`parent_id == 0` 是父类，其余挂在某个父类下面。记账时只能选叶子，
/// 统计时按父类汇总——"餐饮"下再分"早餐/午餐/咖啡"这种需求，一级列表放不下。
class LedgerCategory {
  const LedgerCategory({
    this.id = 0,
    this.name = '',
    this.icon = '',
    this.direction = kLedgerDirectionExpense,
    this.sortOrder = 0,
    this.isBuiltin = false,
    this.parentId = 0,
    this.color = '',
  });

  final int id;
  final String name;
  final String icon;
  final String direction;
  final int sortOrder;
  final bool isBuiltin;
  final int parentId;

  /// `#RRGGBB`，空串=跟类别名走语义色（图表要稳定的颜色，不能按 index 轮询）
  final String color;

  bool get isIncome => direction == kLedgerDirectionIncome;
  bool get isRoot => parentId == 0;

  LedgerCategory copyWith({
    String? name,
    String? icon,
    String? direction,
    int? sortOrder,
    int? parentId,
    String? color,
  }) => LedgerCategory(
    id: id,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    direction: direction ?? this.direction,
    sortOrder: sortOrder ?? this.sortOrder,
    isBuiltin: isBuiltin,
    parentId: parentId ?? this.parentId,
    color: color ?? this.color,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'icon': icon,
    'direction': direction,
    'sort_order': sortOrder,
    'parent_id': parentId,
    'color': color,
  };

  factory LedgerCategory.fromJson(Map<String, dynamic> j) => LedgerCategory(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    icon: _s(j, 'icon'),
    direction: _s(j, 'direction').isEmpty ? kLedgerDirectionExpense : _s(j, 'direction'),
    sortOrder: _i(j, 'sort_order'),
    isBuiltin: _b(j, 'is_builtin'),
    parentId: _i(j, 'parent_id'),
    color: _s(j, 'color'),
  );
}

/// 一笔流水
class LedgerTx {
  const LedgerTx({
    this.id = 0,
    this.occurredAt = '',
    this.billDate = '',
    this.direction = kLedgerDirectionExpense,
    this.txType = '',
    this.amount = 0,
    this.currency = 'CNY',
    this.accountId = 0,
    this.destAccountId = 0,
    this.destAmount = 0,
    this.categoryId = 0,
    this.merchant = '',
    this.note = '',
    this.tagIds = const <int>[],
    this.attachments = const <LedgerAttachment>[],
    this.source = kLedgerSourceManual,
    this.ruleId = 0,
    this.emailUid = '',
    this.status = kLedgerStatusPosted,
    this.createdAt = '',
    this.updatedAt = '',
    this.accountName = '',
    this.destAccountName = '',
    this.categoryName = '',
    this.categoryIcon = '',
    this.categoryDirection = '',
    this.tagNames = const <String>[],
    this.hidden = false,
  });

  final int id;
  final String occurredAt;
  final String billDate;
  final String direction;

  /// 空串=旧数据，此时 [effectiveType] 按 direction 回落
  final String txType;
  final double amount;
  final String currency;
  final int accountId;

  /// 转账的落点账户；非转账恒为 0
  final int destAccountId;

  /// 转账到落点的实际到账数（跨账户换算时有出入），0 表示与 [amount] 相同
  final double destAmount;
  final int categoryId;
  final String merchant;
  final String note;
  final List<int> tagIds;
  final List<LedgerAttachment> attachments;
  final String source;
  final int ruleId;
  final String emailUid;
  final String status;
  final String createdAt;
  final String updatedAt;
  final String accountName;
  final String destAccountName;
  final String categoryName;
  final String categoryIcon;
  final String categoryDirection;
  final List<String> tagNames;

  /// 这一笔的金额在列表里打码（公共场合记账，不想让金额跟着截图一起出去）
  final bool hidden;

  String get effectiveType => txType.isEmpty ? direction : txType;
  bool get isIncome => direction == kLedgerDirectionIncome;
  bool get isPending => status == kLedgerStatusPending;
  bool get isIgnored => status == kLedgerStatusIgnored;
  bool get fromEmail => source == kLedgerSourceEmail;
  bool get isTransfer => effectiveType == kLedgerTxTypeTransfer;
  bool get isBalanceAdjust => effectiveType == kLedgerTxTypeBalance;

  /// 转账/余额调整不进收支汇总：把"从储蓄卡挪 5000 到理财"算成支出，
  /// 一个月的支出曲线就会被自己造的搬运刷成灾难。
  bool get countsInFlow => !isTransfer && !isBalanceAdjust;

  /// 这一笔让账户余额变化多少（转账看的是出账那一侧）
  double get signedAmount => isIncome ? amount : -amount;

  /// 落点侧的变化：转账只有这里用得到
  double get destSignedAmount => destAmount <= 0 ? amount : destAmount;

  DateTime get occurredDateTime => DateTime.tryParse(occurredAt.replaceFirst(' ', 'T')) ??
      (DateTime.tryParse(billDate) ?? DateTime.now());

  /// 展示用的"HH:MM"，邮件流水靠它区分同一天多笔
  String get timeLabel {
    if (occurredAt.length >= 16) return occurredAt.substring(11, 16);
    return '';
  }

  String get dateLabel => billDate.isEmpty ? occurredAt.substring(0, 10) : billDate;

  /// 照着这一笔再记一笔：id 归零、日期换成今天、来源退回手动。
  ///
  /// 邮件抓来的那笔带着 rule_id/email_uid，直接复用会被当成重复账单丢掉，
  /// 所以复制出来的必须是"人手记的"那一类。时刻保留原样，只换日期。
  LedgerTx get asDraft {
    final now = ledgerDateOf(DateTime.now());
    final clock = occurredAt.length >= 19 ? occurredAt.substring(11, 19) : '00:00:00';
    return LedgerTx(
      occurredAt: '$now $clock',
      billDate: now,
      direction: direction,
      txType: txType,
      amount: amount,
      currency: currency,
      accountId: accountId,
      destAccountId: destAccountId,
      destAmount: destAmount,
      categoryId: categoryId,
      merchant: merchant,
      note: note,
      tagIds: tagIds,
      attachments: const <LedgerAttachment>[],
      status: kLedgerStatusPosted,
      accountName: accountName,
      destAccountName: destAccountName,
      categoryName: categoryName,
      categoryIcon: categoryIcon,
      categoryDirection: categoryDirection,
      tagNames: tagNames,
      hidden: hidden,
    );
  }

  LedgerTx copyWith({
    int? accountId,
    int? categoryId,
    String? direction,
    String? txType,
    double? amount,
    int? destAccountId,
    double? destAmount,
    String? merchant,
    String? note,
    String? billDate,
    String? occurredAt,
    String? status,
    List<int>? tagIds,
    List<LedgerAttachment>? attachments,
    String? categoryName,
    String? categoryIcon,
    String? categoryDirection,
    String? accountName,
    String? destAccountName,
    List<String>? tagNames,
    bool? hidden,
  }) => LedgerTx(
    id: id,
    occurredAt: occurredAt ?? this.occurredAt,
    billDate: billDate ?? this.billDate,
    direction: direction ?? this.direction,
    txType: txType ?? this.txType,
    amount: amount ?? this.amount,
    currency: currency,
    accountId: accountId ?? this.accountId,
    destAccountId: destAccountId ?? this.destAccountId,
    destAmount: destAmount ?? this.destAmount,
    categoryId: categoryId ?? this.categoryId,
    merchant: merchant ?? this.merchant,
    note: note ?? this.note,
    tagIds: tagIds ?? this.tagIds,
    attachments: attachments ?? this.attachments,
    source: source,
    ruleId: ruleId,
    emailUid: emailUid,
    status: status ?? this.status,
    createdAt: createdAt,
    updatedAt: updatedAt,
    accountName: accountName ?? this.accountName,
    destAccountName: destAccountName ?? this.destAccountName,
    categoryName: categoryName ?? this.categoryName,
    categoryIcon: categoryIcon ?? this.categoryIcon,
    categoryDirection: categoryDirection ?? this.categoryDirection,
    tagNames: tagNames ?? this.tagNames,
    hidden: hidden ?? this.hidden,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'occurred_at': occurredAt,
    'bill_date': billDate,
    'direction': direction,
    'tx_type': effectiveType,
    'amount': amount,
    'currency': currency,
    'account_id': accountId,
    'dest_account_id': destAccountId,
    'dest_amount': destAmount,
    'category_id': categoryId,
    'merchant': merchant,
    'note': note,
    'tag_ids': tagIds,
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'source': source,
    'rule_id': ruleId,
    'email_uid': emailUid,
    'status': status,
    'hidden': hidden,
  };

  factory LedgerTx.fromJson(Map<String, dynamic> j) => LedgerTx(
    id: _i(j, 'id'),
    occurredAt: _s(j, 'occurred_at'),
    billDate: _s(j, 'bill_date'),
    direction: _s(j, 'direction').isEmpty ? kLedgerDirectionExpense : _s(j, 'direction'),
    txType: _s(j, 'tx_type'),
    amount: _d(j, 'amount'),
    currency: _s(j, 'currency').isEmpty ? 'CNY' : _s(j, 'currency'),
    accountId: _i(j, 'account_id'),
    destAccountId: _i(j, 'dest_account_id'),
    destAmount: _d(j, 'dest_amount'),
    categoryId: _i(j, 'category_id'),
    merchant: _s(j, 'merchant'),
    note: _s(j, 'note'),
    tagIds: _iList(j, 'tag_ids'),
    attachments: _mapList(j['attachments']).map(LedgerAttachment.fromJson).toList(growable: false),
    source: _s(j, 'source').isEmpty ? kLedgerSourceManual : _s(j, 'source'),
    ruleId: _i(j, 'rule_id'),
    emailUid: _s(j, 'email_uid'),
    status: _s(j, 'status').isEmpty ? kLedgerStatusPosted : _s(j, 'status'),
    createdAt: _s(j, 'created_at'),
    updatedAt: _s(j, 'updated_at'),
    accountName: _s(j, 'account_name'),
    destAccountName: _s(j, 'dest_account_name'),
    categoryName: _s(j, 'category_name'),
    categoryIcon: _s(j, 'category_icon'),
    categoryDirection: _s(j, 'category_direction'),
    tagNames: _sList(j, 'tag_names'),
    hidden: _b(j, 'hidden'),
  );
}

