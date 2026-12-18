import 'dart:convert';

import 'package:slime_works/pages/ledger/models/ledger_models.dart';

/// 账本 CSV 编解码：导出与导入预览共用同一套列名与转义规则。
class LedgerCsv {
  LedgerCsv._();

  /// 导出的列顺序，也是导入时"标准格式"的表头
  static const List<String> columns = <String>[
    '日期',
    '类型',
    '方向',
    '金额',
    '账户',
    '对方账户',
    '类别',
    '标签',
    '商户',
    '备注',
    '来源',
  ];

  static String encode(List<LedgerTx> rows) {
    final buf = StringBuffer(columns.join(','));
    for (final tx in rows) {
      buf
        ..write('\n')
        ..write(<String>[
          tx.dateLabel,
          ledgerTxTypeName(tx.effectiveType),
          tx.isIncome ? '收入' : '支出',
          tx.amount.toStringAsFixed(2),
          tx.accountName,
          tx.destAccountName,
          tx.categoryName,
          tx.tagNames.join('|'),
          tx.merchant,
          tx.note,
          tx.source == kLedgerSourceEmail ? '邮件' : '手动',
        ].map(_cell).join(','));
    }
    return buf.toString();
  }

  static String _cell(String raw) {
    final v = raw.replaceAll('"', '""');
    return (v.contains(',') || v.contains('"') || v.contains('\n')) ? '"$v"' : v;
  }

  /// 按表头映射解析；列名对不上时给中文错误而不是抛格式异常
  static LedgerCsvPreview decode(
    String text, {
    Map<String, String> columnMap = const <String, String>{},
  }) {
    final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) {
      return const LedgerCsvPreview(error: '文件是空的');
    }
    final header = _splitLine(lines.first);
    final hasHeader = header.any((h) => columns.contains(h.trim()));
    final body = hasHeader ? lines.sublist(1) : lines;
    final cols = hasHeader ? header : List<String>.filled(columns.length, '');

    final index = <String, int>{};
    for (var i = 0; i < cols.length; i++) {
      final mapped = columnMap[cols[i].trim()];
      final key = (mapped != null && mapped.isNotEmpty) ? mapped : cols[i].trim();
      if (columns.contains(key) || kCsvCanonical.containsKey(key)) {
        index[kCsvCanonical[key] ?? key] = i;
      }
    }
    if (!index.containsKey('日期') || !index.containsKey('金额')) {
      return const LedgerCsvPreview(error: '至少要能对上"日期"和"金额"两列');
    }

    final rows = <LedgerTx>[];
    final skipped = <String>[];
    for (var n = 0; n < body.length; n++) {
      final cells = _splitLine(body[n]);
      String at(String col) {
        final i = index[col];
        return (i == null || i >= cells.length) ? '' : cells[i].trim();
      }

      final date = _normalizeDate(at('日期'));
      final amount = double.tryParse(at('金额').replaceAll(',', ''));
      if (date == null || amount == null) {
        skipped.add('第 ${n + 2} 行：日期或金额读不出来');
        continue;
      }
      final type = at('类型');
      rows.add(LedgerTx(
        billDate: date,
        occurredAt: '$date 00:00',
        txType: kCsvTypeNameReverse[type] ?? kLedgerTxTypeExpense,
        direction: at('方向') == '收入' ? kLedgerDirectionIncome : kLedgerDirectionExpense,
        amount: amount.abs(),
        merchant: at('商户'),
        note: at('备注'),
        categoryName: at('类别'),
        accountName: at('账户'),
        tagNames: at('标签').isEmpty ? const <String>[] : at('标签').split('|'),
      ));
    }
    return LedgerCsvPreview(
      rows: rows,
      warnings: skipped.take(5).toList(growable: false),
      skipped: skipped.length,
      hasHeader: hasHeader,
    );
  }

  /// 用户导出的表格列名五花八门，这里只认几种常见写法
  static const Map<String, String> kCsvCanonical = <String, String>{
    'date': '日期',
    'time': '日期',
    'amount': '金额',
    'account': '账户',
    'category': '类别',
    'merchant': '商户',
    'note': '备注',
    'comment': '备注',
    'tags': '标签',
    'type': '类型',
  };

  static List<String> _splitLine(String line) {
    final out = <String>[];
    final cur = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          cur.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (ch == ',' && !quoted) {
        out.add(cur.toString());
        cur.clear();
      } else {
        cur.write(ch);
      }
    }
    out.add(cur.toString());
    return out;
  }

  static String? _normalizeDate(String raw) {
    if (raw.isEmpty) return null;
    final slashed = raw.replaceAll(RegExp(r'[./年月]'), '-').replaceAll('日', '');
    final parts = slashed.split('-').where((p) => p.trim().isNotEmpty).toList();
    if (parts.length < 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2].replaceAll(RegExp(r'[^0-9]'), ''));
    if (y == null || m == null || d == null || y < 1970) return null;
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    return '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
  }
}

/// CSV 导入的解析产物：先预览再落库
class LedgerCsvPreview {
  const LedgerCsvPreview({
    this.rows = const <LedgerTx>[],
    this.warnings = const <String>[],
    this.skipped = 0,
    this.hasHeader = true,
    this.error,
  });

  final List<LedgerTx> rows;
  final List<String> warnings;
  final int skipped;
  final bool hasHeader;
  final String? error;

  bool get ok => error == null && rows.isNotEmpty;
}

String ledgerTxTypeName(String txType) => switch (txType) {
  kLedgerTxTypeIncome => '收入',
  kLedgerTxTypeTransfer => '转账',
  kLedgerTxTypeBalance => '余额调整',
  _ => '支出',
};

const Map<String, String> kCsvTypeNameReverse = <String, String>{
  '支出': kLedgerTxTypeExpense,
  '收入': kLedgerTxTypeIncome,
  '转账': kLedgerTxTypeTransfer,
  '余额调整': kLedgerTxTypeBalance,
};
