import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 单条 NCM 解密历史记录。
class NcmDecryptHistoryEntry {
  final DateTime completedAt;
  final int totalFiles;
  final int successCount;
  final int failedCount;
  final double elapsedSeconds;

  const NcmDecryptHistoryEntry({
    required this.completedAt,
    this.totalFiles = 0,
    this.successCount = 0,
    this.failedCount = 0,
    this.elapsedSeconds = 0.0,
  });

  /// 转为可持久化的 JSON 结构。
  Map<String, dynamic> toJson() => {
        'completed_at': completedAt.toIso8601String(),
        'total_files': totalFiles,
        'success_count': successCount,
        'failed_count': failedCount,
        'elapsed_seconds': elapsedSeconds,
      };

  /// 从 JSON 解析记录，字段缺失或损坏时返回 null。
  static NcmDecryptHistoryEntry? tryFromJson(dynamic json) {
    if (json is! Map) return null;
    final rawTime = json['completed_at'];
    final completedAt = rawTime is String ? DateTime.tryParse(rawTime) : null;
    if (completedAt == null) return null;
    return NcmDecryptHistoryEntry(
      completedAt: completedAt,
      totalFiles: (json['total_files'] as num?)?.toInt() ?? 0,
      successCount: (json['success_count'] as num?)?.toInt() ?? 0,
      failedCount: (json['failed_count'] as num?)?.toInt() ?? 0,
      elapsedSeconds: (json['elapsed_seconds'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// NCM 解密历史的本地存储，只保留最近 [limit] 条。
class NcmDecryptHistoryStore {
  const NcmDecryptHistoryStore._();

  static const prefsKey = 'ncm_decrypt_history';
  static const limit = 20;

  /// 从 SharedPreferences 读取历史，损坏条目自动丢弃。
  static Future<List<NcmDecryptHistoryEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return <NcmDecryptHistoryEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <NcmDecryptHistoryEntry>[];
      return decoded
          .map(NcmDecryptHistoryEntry.tryFromJson)
          .whereType<NcmDecryptHistoryEntry>()
          .take(limit)
          .toList(growable: false);
    } on FormatException {
      return <NcmDecryptHistoryEntry>[];
    }
  }

  /// 将历史列表写回 SharedPreferences。
  static Future<void> save(List<NcmDecryptHistoryEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = entries.take(limit).map((e) => e.toJson()).toList();
    await prefs.setString(prefsKey, jsonEncode(trimmed));
  }

  /// 清空持久化的历史记录。
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  /// 将新记录插入列表头部并截断到上限。
  static List<NcmDecryptHistoryEntry> prepend(
    List<NcmDecryptHistoryEntry> entries,
    NcmDecryptHistoryEntry entry,
  ) {
    return <NcmDecryptHistoryEntry>[entry, ...entries].take(limit).toList(growable: false);
  }
}
