part of 'ledger_models.dart';

/// 标签：跨分类的第二条检索轴
///
/// 分类必须单选、且是一棵固定的树；标签回答的是"这笔是谁花的、走哪个项目"，
/// 一笔可以挂好几个。分组只是标签的抽屉，不参与记账口径。
class LedgerTag {
  const LedgerTag({
    this.id = 0,
    this.name = '',
    this.groupId = 0,
    this.color = '',
    this.useCount = 0,
    this.sortOrder = 0,
  });

  final int id;
  final String name;
  final int groupId;
  final String color;

  /// 挂在几笔流水上；删之前要给用户看这个数
  final int useCount;
  final int sortOrder;

  LedgerTag copyWith({String? name, int? groupId, String? color, int? sortOrder}) => LedgerTag(
    id: id,
    name: name ?? this.name,
    groupId: groupId ?? this.groupId,
    color: color ?? this.color,
    useCount: useCount,
    sortOrder: sortOrder ?? this.sortOrder,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'group_id': groupId,
    'color': color,
    'sort_order': sortOrder,
  };

  factory LedgerTag.fromJson(Map<String, dynamic> j) => LedgerTag(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    groupId: _i(j, 'group_id'),
    color: _s(j, 'color'),
    useCount: _i(j, 'use_count'),
    sortOrder: _i(j, 'sort_order'),
  );
}

/// 标签分组（"出差报销""家庭"这类抽屉）
class LedgerTagGroup {
  const LedgerTagGroup({
    this.id = 0,
    this.name = '',
    this.color = '',
    this.sortOrder = 0,
    this.tags = const <LedgerTag>[],
  });

  final int id;
  final String name;
  final String color;
  final int sortOrder;

  /// 组内标签。后端一次带回，省得界面为每个组再发一轮请求
  final List<LedgerTag> tags;

  LedgerTagGroup copyWith({String? name, String? color, int? sortOrder, List<LedgerTag>? tags}) =>
      LedgerTagGroup(
        id: id,
        name: name ?? this.name,
        color: color ?? this.color,
        sortOrder: sortOrder ?? this.sortOrder,
        tags: tags ?? this.tags,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'color': color,
    'sort_order': sortOrder,
  };

  factory LedgerTagGroup.fromJson(Map<String, dynamic> j) => LedgerTagGroup(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    color: _s(j, 'color'),
    sortOrder: _i(j, 'sort_order'),
    tags: _mapList(j['tags']).map(LedgerTag.fromJson).toList(growable: false),
  );
}

/// 流水附件。
///
/// 这一轮只有占位：文件名与大小能编排出完整的 UI（选择、缩略、删除、计数），
/// 真正的落盘与 FFI 下一轮接。字段按未来契约写，届时只换数据来源。
class LedgerAttachment {
  const LedgerAttachment({
    this.id = 0,
    this.fileName = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.path = '',
  });

  final int id;
  final String fileName;
  final String mimeType;
  final int sizeBytes;
  final String path;

  bool get isImage => mimeType.startsWith('image/');

  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'file_name': fileName,
    'mime_type': mimeType,
    'size_bytes': sizeBytes,
    'path': path,
  };

  factory LedgerAttachment.fromJson(Map<String, dynamic> j) => LedgerAttachment(
    id: _i(j, 'id'),
    fileName: _s(j, 'file_name'),
    mimeType: _s(j, 'mime_type'),
    sizeBytes: _i(j, 'size_bytes'),
    path: _s(j, 'path'),
  );
}

/// 记账模板：把"经常要重复填的那一笔"存下来，点一下就记
///
/// 注意与 [LedgerTemplate] 不是一回事——那个是邮件账单的解析模板。
/// 这里存的是流水草稿，字段是 [LedgerTx] 的子集，日期不入模板（每次记当天）。
class LedgerTxTemplate {
  const LedgerTxTemplate({
    this.id = 0,
    this.title = '',
    this.txType = kLedgerTxTypeExpense,
    this.direction = kLedgerDirectionExpense,
    this.amount = 0,
    this.destAmount = 0,
    this.accountId = 0,
    this.destAccountId = 0,
    this.categoryId = 0,
    this.tagIds = const <int>[],
    this.merchant = '',
    this.note = '',
    this.useCount = 0,
    this.createdAt = '',
    this.accountName = '',
    this.destAccountName = '',
    this.categoryName = '',
    this.categoryIcon = '',
    this.tagNames = const <String>[],
  });

  final int id;
  final String title;
  final String txType;
  final String direction;
  final double amount;
  final double destAmount;
  final int accountId;
  final int destAccountId;
  final int categoryId;
  final List<int> tagIds;
  final String merchant;
  final String note;
  final int useCount;
  final String createdAt;
  final String accountName;
  final String destAccountName;
  final String categoryName;
  final String categoryIcon;
  final List<String> tagNames;

  bool get isIncome => direction == kLedgerDirectionIncome;
  bool get isTransfer => txType == kLedgerTxTypeTransfer;

  /// 展开成一张待确认的流水草稿；日期与 id 交给调用方填
  LedgerTx toDraft({String? billDate, String? occurredAt}) => LedgerTx(
    billDate: billDate ?? '',
    occurredAt: occurredAt ?? '',
    txType: txType,
    direction: direction,
    amount: amount,
    destAmount: destAmount,
    accountId: accountId,
    destAccountId: destAccountId,
    categoryId: categoryId,
    tagIds: tagIds,
    merchant: merchant,
    note: note,
    accountName: accountName,
    destAccountName: destAccountName,
    categoryName: categoryName,
    categoryIcon: categoryIcon,
    tagNames: tagNames,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'tx_type': txType,
    'direction': direction,
    'amount': amount,
    'dest_amount': destAmount,
    'account_id': accountId,
    'dest_account_id': destAccountId,
    'category_id': categoryId,
    'tag_ids': tagIds,
    'merchant': merchant,
    'note': note,
  };

  factory LedgerTxTemplate.fromJson(Map<String, dynamic> j) => LedgerTxTemplate(
    id: _i(j, 'id'),
    title: _s(j, 'title'),
    txType: _s(j, 'tx_type').isEmpty ? kLedgerTxTypeExpense : _s(j, 'tx_type'),
    direction: _s(j, 'direction').isEmpty ? kLedgerDirectionExpense : _s(j, 'direction'),
    amount: _d(j, 'amount'),
    destAmount: _d(j, 'dest_amount'),
    accountId: _i(j, 'account_id'),
    destAccountId: _i(j, 'dest_account_id'),
    categoryId: _i(j, 'category_id'),
    tagIds: _iList(j, 'tag_ids'),
    merchant: _s(j, 'merchant'),
    note: _s(j, 'note'),
    useCount: _i(j, 'use_count'),
    createdAt: _s(j, 'created_at'),
    accountName: _s(j, 'account_name'),
    destAccountName: _s(j, 'dest_account_name'),
    categoryName: _s(j, 'category_name'),
    categoryIcon: _s(j, 'category_icon'),
    tagNames: _sList(j, 'tag_names'),
  );
}

/// 定时记账：模板 + 一套重复规则
class LedgerSchedule {
  const LedgerSchedule({
    this.id = 0,
    this.name = '',
    this.templateId = 0,
    this.repeat = kLedgerRepeatMonthly,
    this.dayOfMonth = 1,
    this.weekday = 1,
    this.timeOfDay = '09:00',
    this.startDate = '',
    this.endDate = '',
    this.enabled = true,
    this.lastRunAt = '',
    this.nextRunAt = '',
    this.templateTitle = '',
  });

  final int id;
  final String name;
  final int templateId;
  final String repeat;

  /// monthly/biweekly 用；monthly 超过当月天数时落在月末
  final int dayOfMonth;

  /// weekly 用，1=周一
  final int weekday;
  final String timeOfDay;
  final String startDate;

  /// 空串=无限期
  final String endDate;
  final bool enabled;
  final String lastRunAt;
  final String nextRunAt;
  final String templateTitle;

  bool get hasEnd => endDate.isNotEmpty;

  String get repeatLabel => kLedgerRepeatLabels[repeat] ?? repeat;

  /// "每月 5 日 09:00" 这种一行话
  String get whenLabel {
    final hm = timeOfDay.length >= 5 ? timeOfDay.substring(0, 5) : timeOfDay;
    return switch (repeat) {
      kLedgerRepeatDaily => '每天 $hm',
      kLedgerRepeatWeekly => '每${kLedgerWeekdayLabels[weekday % 7]} $hm',
      kLedgerRepeatBiweekly => '每两周 周${kLedgerWeekdayLabels[weekday % 7]} $hm',
      kLedgerRepeatMonthly => '每月 $dayOfMonth 日 $hm',
      kLedgerRepeatQuarterly => '每季 $dayOfMonth 日 $hm',
      kLedgerRepeatYearly => '每年 $dayOfMonth 日 $hm',
      _ => repeat,
    };
  }

  LedgerSchedule copyWith({
    String? name,
    int? templateId,
    String? repeat,
    int? dayOfMonth,
    int? weekday,
    String? timeOfDay,
    String? startDate,
    String? endDate,
    bool? enabled,
  }) => LedgerSchedule(
    id: id,
    name: name ?? this.name,
    templateId: templateId ?? this.templateId,
    repeat: repeat ?? this.repeat,
    dayOfMonth: dayOfMonth ?? this.dayOfMonth,
    weekday: weekday ?? this.weekday,
    timeOfDay: timeOfDay ?? this.timeOfDay,
    startDate: startDate ?? this.startDate,
    endDate: endDate ?? this.endDate,
    enabled: enabled ?? this.enabled,
    lastRunAt: lastRunAt,
    nextRunAt: nextRunAt,
    templateTitle: templateTitle,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'template_id': templateId,
    'repeat': repeat,
    'day_of_month': dayOfMonth,
    'weekday': weekday,
    'time_of_day': timeOfDay,
    'start_date': startDate,
    'end_date': endDate,
    'enabled': enabled,
  };

  factory LedgerSchedule.fromJson(Map<String, dynamic> j) => LedgerSchedule(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    templateId: _i(j, 'template_id'),
    repeat: _s(j, 'repeat').isEmpty ? kLedgerRepeatMonthly : _s(j, 'repeat'),
    dayOfMonth: j.containsKey('day_of_month') ? _i(j, 'day_of_month') : 1,
    weekday: j.containsKey('weekday') ? _i(j, 'weekday') : 1,
    timeOfDay: _s(j, 'time_of_day').isEmpty ? '09:00' : _s(j, 'time_of_day'),
    startDate: _s(j, 'start_date'),
    endDate: _s(j, 'end_date'),
    enabled: j.containsKey('enabled') ? _b(j, 'enabled') : true,
    lastRunAt: _s(j, 'last_run_at'),
    nextRunAt: _s(j, 'next_run_at'),
    templateTitle: _s(j, 'template_title'),
  );
}

/// 邮件自动记账规则
class LedgerRule {
  const LedgerRule({
    this.id = 0,
    this.name = '',
    this.enabled = true,
    this.protocol = 'imap',
    this.host = '',
    this.port = 0,
    this.useSsl = true,
    this.username = '',
    this.mailbox = 'INBOX',
    this.senderMatch = '',
    this.subjectMatch = '',
    this.matchIsRegex = false,
    this.templateId = 'auto',
    this.templateConfig = '{}',
    this.intervalMinutes = 0,
    this.dailyTime = '',
    this.defaultAccountId = 0,
    this.autoApply = false,
    this.acceptInvalidCerts = false,
    this.lastRunAt = '',
    this.lastResult = '',
  });

  final int id;
  final String name;
  final bool enabled;
  final String protocol;
  final String host;
  final int port;
  final bool useSsl;
  final String username;
  final String mailbox;
  final String senderMatch;
  final String subjectMatch;
  final bool matchIsRegex;
  final String templateId;
  final String templateConfig;
  final int intervalMinutes;
  final String dailyTime;
  final int defaultAccountId;
  final bool autoApply;
  final bool acceptInvalidCerts;
  final String lastRunAt;
  final String lastResult;

  /// 当前版本真正能跑的协议；EAS/CardDAV 只占位，选中即给出明确提示
  bool get protocolSupported =>
      protocol == 'imap' || protocol == 'pop3' || protocol == 'smtp';

  LedgerRule copyWith({
    int? id,
    String? name,
    bool? enabled,
    String? protocol,
    String? host,
    int? port,
    bool? useSsl,
    String? username,
    String? mailbox,
    String? senderMatch,
    String? subjectMatch,
    bool? matchIsRegex,
    String? templateId,
    String? templateConfig,
    int? intervalMinutes,
    String? dailyTime,
    int? defaultAccountId,
    bool? autoApply,
    bool? acceptInvalidCerts,
  }) => LedgerRule(
    id: id ?? this.id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    protocol: protocol ?? this.protocol,
    host: host ?? this.host,
    port: port ?? this.port,
    useSsl: useSsl ?? this.useSsl,
    username: username ?? this.username,
    mailbox: mailbox ?? this.mailbox,
    senderMatch: senderMatch ?? this.senderMatch,
    subjectMatch: subjectMatch ?? this.subjectMatch,
    matchIsRegex: matchIsRegex ?? this.matchIsRegex,
    templateId: templateId ?? this.templateId,
    templateConfig: templateConfig ?? this.templateConfig,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    dailyTime: dailyTime ?? this.dailyTime,
    defaultAccountId: defaultAccountId ?? this.defaultAccountId,
    autoApply: autoApply ?? this.autoApply,
    acceptInvalidCerts: acceptInvalidCerts ?? this.acceptInvalidCerts,
    lastRunAt: lastRunAt,
    lastResult: lastResult,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'enabled': enabled,
    'protocol': protocol,
    'host': host,
    'port': port,
    'use_ssl': useSsl,
    'username': username,
    'mailbox': mailbox,
    'sender_match': senderMatch,
    'subject_match': subjectMatch,
    'match_is_regex': matchIsRegex,
    'template_id': templateId,
    'template_config': templateConfig,
    'interval_minutes': intervalMinutes,
    'daily_time': dailyTime,
    'default_account_id': defaultAccountId,
    'auto_apply': autoApply,
    'accept_invalid_certs': acceptInvalidCerts,
  };

  factory LedgerRule.fromJson(Map<String, dynamic> j) => LedgerRule(
    id: _i(j, 'id'),
    name: _s(j, 'name'),
    enabled: j.containsKey('enabled') ? _b(j, 'enabled') : true,
    protocol: _s(j, 'protocol').isEmpty ? 'imap' : _s(j, 'protocol'),
    host: _s(j, 'host'),
    port: _i(j, 'port'),
    useSsl: j.containsKey('use_ssl') ? _b(j, 'use_ssl') : true,
    username: _s(j, 'username'),
    mailbox: _s(j, 'mailbox').isEmpty ? 'INBOX' : _s(j, 'mailbox'),
    senderMatch: _s(j, 'sender_match'),
    subjectMatch: _s(j, 'subject_match'),
    matchIsRegex: _b(j, 'match_is_regex'),
    templateId: _s(j, 'template_id').isEmpty ? 'auto' : _s(j, 'template_id'),
    templateConfig: _s(j, 'template_config').isEmpty ? '{}' : _s(j, 'template_config'),
    intervalMinutes: _i(j, 'interval_minutes'),
    dailyTime: _s(j, 'daily_time'),
    defaultAccountId: _i(j, 'default_account_id'),
    autoApply: _b(j, 'auto_apply'),
    acceptInvalidCerts: _b(j, 'accept_invalid_certs'),
    lastRunAt: _s(j, 'last_run_at'),
    lastResult: _s(j, 'last_result'),
  );
}

/// 待确认（或已入账）的一封账单邮件
class LedgerPendingEmail {
  const LedgerPendingEmail({
    this.id = 0,
    this.ruleId = 0,
    this.ruleName = '',
    this.messageUid = '',
    this.fromAddr = '',
    this.subject = '',
    this.receivedAt = '',
    this.billDate = '',
    this.txCount = 0,
    this.applied = false,
    this.availableCredit,
    this.pointsBalance,
    this.warnings = const <String>[],
    this.htmlLen = 0,
  });

  final int id;
  final int ruleId;
  final String ruleName;
  final String messageUid;
  final String fromAddr;
  final String subject;
  final String receivedAt;
  final String billDate;
  final int txCount;
  final bool applied;
  final double? availableCredit;
  final int? pointsBalance;
  final List<String> warnings;
  final int htmlLen;

  factory LedgerPendingEmail.fromJson(Map<String, dynamic> j) => LedgerPendingEmail(
    id: _i(j, 'id'),
    ruleId: _i(j, 'rule_id'),
    ruleName: _s(j, 'rule_name'),
    messageUid: _s(j, 'message_uid'),
    fromAddr: _s(j, 'from_addr'),
    subject: _s(j, 'subject'),
    receivedAt: _s(j, 'received_at'),
    billDate: _s(j, 'bill_date'),
    txCount: _i(j, 'tx_count'),
    applied: _b(j, 'applied'),
    availableCredit: _dOpt(j, 'available_credit'),
    pointsBalance: _iOpt(j, 'points_balance'),
    warnings: switch (j['warnings']) {
      List list => list.map((e) => e.toString()).toList(),
      _ => const <String>[],
    },
    htmlLen: _i(j, 'html_len'),
  );
}

/// 解析出的一笔账单行（模板引擎产物）
class LedgerParsedTx {
  const LedgerParsedTx({
    this.time = '',
    this.datetime = '',
    this.currency = 'CNY',
    this.amount = 0,
    this.rawAmount = '',
    this.description = '',
    this.cardTail = '',
    this.entryType = '',
    this.merchant = '',
    this.direction = kLedgerDirectionExpense,
    this.txId = 0,
    this.status = kLedgerStatusPending,
  });

  final String time;
  final String datetime;
  final String currency;
  final double amount;
  final String rawAmount;
  final String description;
  final String cardTail;
  final String entryType;
  final String merchant;
  final String direction;

  /// 已落库时对应的流水 id（待确认队列展开用）；0 表示还没入库
  final int txId;
  final String status;

  bool get isIncome => direction == kLedgerDirectionIncome;

  factory LedgerParsedTx.fromJson(Map<String, dynamic> j) => LedgerParsedTx(
    time: _s(j, 'time'),
    datetime: _s(j, 'datetime'),
    currency: _s(j, 'currency').isEmpty ? 'CNY' : _s(j, 'currency'),
    amount: _d(j, 'amount'),
    rawAmount: _s(j, 'raw_amount'),
    description: _s(j, 'description'),
    cardTail: _s(j, 'card_tail'),
    entryType: _s(j, 'entry_type'),
    merchant: _s(j, 'merchant'),
    direction: _s(j, 'direction').isEmpty ? kLedgerDirectionExpense : _s(j, 'direction'),
    txId: _i(j, 'tx_id'),
    status: _s(j, 'status'),
  );
}

/// 模板引擎对一封邮件的解析产物（预览与真实收信共用）
class LedgerParseResult {
  const LedgerParseResult({
    this.templateId = '',
    this.billDate = '',
    this.transactions = const <LedgerParsedTx>[],
    this.availableCredit,
    this.pointsBalance,
    this.warnings = const <String>[],
  });

  final String templateId;
  final String billDate;
  final List<LedgerParsedTx> transactions;
  final double? availableCredit;
  final int? pointsBalance;
  final List<String> warnings;

  bool get isEmpty => transactions.isEmpty;

  factory LedgerParseResult.fromJson(Map<String, dynamic> j) => LedgerParseResult(
    templateId: _s(j, 'template_id'),
    billDate: _s(j, 'bill_date'),
    transactions: _mapList(j['transactions']).map(LedgerParsedTx.fromJson).toList(),
    availableCredit: _dOpt(j, 'available_credit'),
    pointsBalance: _iOpt(j, 'points_balance'),
    warnings: switch (j['warnings']) {
      List list => list.map((e) => e.toString()).toList(),
      _ => const <String>[],
    },
  );
}

/// 预览收取到的一封邮件
class LedgerFetchedEmail {
  const LedgerFetchedEmail({
    this.uid = '',
    this.from = '',
    this.subject = '',
    this.date = '',
    this.sizeBytes = 0,
    this.htmlLen = 0,
    this.matched = false,
    this.templateId = '',
    this.billDate = '',
    this.txCount = 0,
    this.warnings = const <String>[],
    this.transactions = const <LedgerParsedTx>[],
    this.availableCredit,
    this.pointsBalance,
    this.bodyTextHead = '',
  });

  final String uid;
  final String from;
  final String subject;
  final String date;
  final int sizeBytes;
  final int htmlLen;
  final bool matched;
  final String templateId;
  final String billDate;
  final int txCount;
  final List<String> warnings;
  final List<LedgerParsedTx> transactions;
  final double? availableCredit;
  final int? pointsBalance;
  final String bodyTextHead;

  factory LedgerFetchedEmail.fromJson(Map<String, dynamic> j) => LedgerFetchedEmail(
    uid: _s(j, 'uid'),
    from: _s(j, 'from'),
    subject: _s(j, 'subject'),
    date: _s(j, 'date'),
    sizeBytes: _i(j, 'size_bytes'),
    htmlLen: _i(j, 'html_len'),
    matched: _b(j, 'matched'),
    templateId: _s(j, 'template_id'),
    billDate: _s(j, 'bill_date'),
    txCount: _i(j, 'tx_count'),
    warnings: switch (j['warnings']) {
      List list => list.map((e) => e.toString()).toList(),
      _ => const <String>[],
    },
    transactions: _mapList(j['transactions']).map(LedgerParsedTx.fromJson).toList(),
    availableCredit: _dOpt(j, 'available_credit'),
    pointsBalance: _iOpt(j, 'points_balance'),
    bodyTextHead: _s(j, 'body_text_head'),
  );
}

/// 邮件规则模板说明
class LedgerTemplate {
  const LedgerTemplate({this.id = '', this.name = '', this.description = ''});

  final String id;
  final String name;
  final String description;

  factory LedgerTemplate.fromJson(Map<String, dynamic> j) => LedgerTemplate(
    id: _s(j, 'id'),
    name: _s(j, 'name'),
    description: _s(j, 'description'),
  );
}

/// 一次收信的日志
class LedgerFetchLog {
  const LedgerFetchLog({
    this.id = 0,
    this.ruleId = 0,
    this.startedAt = '',
    this.finishedAt = '',
    this.ok = false,
    this.newEmails = 0,
    this.newTx = 0,
    this.skippedTx = 0,
    this.detail = '',
  });

  final int id;
  final int ruleId;
  final String startedAt;
  final String finishedAt;
  final bool ok;
  final int newEmails;
  final int newTx;
  final int skippedTx;
  final String detail;

  factory LedgerFetchLog.fromJson(Map<String, dynamic> j) => LedgerFetchLog(
    id: _i(j, 'id'),
    ruleId: _i(j, 'rule_id'),
    startedAt: _s(j, 'started_at'),
    finishedAt: _s(j, 'finished_at'),
    ok: _b(j, 'ok'),
    newEmails: _i(j, 'new_emails'),
    newTx: _i(j, 'new_tx'),
    skippedTx: _i(j, 'skipped_tx'),
    detail: _s(j, 'detail'),
  );
}

/// 调度器状态
class LedgerSchedulerStatus {
  const LedgerSchedulerStatus({
    this.running = false,
    this.enabled = false,
    this.checkIntervalSecs = 60,
    this.lastCheckAt = '',
    this.nextCheckAt = '',
    this.activeRules = 0,
    this.lastSummary = '',
  });

  final bool running;
  final bool enabled;
  final int checkIntervalSecs;
  final String lastCheckAt;
  final String nextCheckAt;
  final int activeRules;
  final String lastSummary;

  factory LedgerSchedulerStatus.fromJson(Map<String, dynamic> j) => LedgerSchedulerStatus(
    running: _b(j, 'running'),
    enabled: _b(j, 'enabled'),
    checkIntervalSecs: _i(j, 'check_interval_secs'),
    lastCheckAt: _s(j, 'last_check_at'),
    nextCheckAt: _s(j, 'next_check_at'),
    activeRules: _i(j, 'active_rules'),
    lastSummary: _s(j, 'last_summary'),
  );
}

/// 查询条件：所有统计接口共用这一个形态
