import 'dart:convert';

import 'package:slime_works/core/services/clipboard_service.dart';

/// 剪切板本地收藏集合（仅本机 SharedPreferences 保存，不同步到节点）。
///
/// 收藏只是对条目 ID 的本地标记：节点条目被删除/清理后，对应收藏在下次规范化时自动丢弃。
class ClipboardFavorites {
  const ClipboardFavorites(this.ids);

  final Set<String> ids;

  static const int maxEntries = 500;
  static const String prefsKey = 'clipboard_favorite_ids_v1';

  static const ClipboardFavorites empty = ClipboardFavorites(<String>{});

  /// 从持久化字符串解析：兼容 JSON 数组；非法内容返回空集合。
  static ClipboardFavorites decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return empty;
      final ids = <String>{};
      for (final item in decoded) {
        if (item is String && item.trim().isNotEmpty) ids.add(item.trim());
        if (ids.length >= maxEntries) break;
      }
      return ClipboardFavorites(ids);
    } catch (_) {
      return empty;
    }
  }

  String encode() => jsonEncode(ids.toList()..sort());

  bool contains(String id) => ids.contains(id);

  /// 切换收藏状态并返回新集合（不修改原对象）。
  ClipboardFavorites toggle(String id) {
    final next = Set<String>.from(ids);
    if (!next.remove(id)) {
      if (next.length >= maxEntries) return this;
      next.add(id);
    }
    return ClipboardFavorites(next);
  }

  /// 丢弃已不存在于历史中的收藏 ID，避免无限增长。
  ClipboardFavorites prune(Iterable<String> existingIds) {
    final alive = existingIds.toSet();
    final next = ids.where(alive.contains).toSet();
    return next.length == ids.length ? this : ClipboardFavorites(next);
  }
}

/// 剪切板历史搜索与富文本辅助（纯函数，便于单测）。
class ClipboardSearch {
  const ClipboardSearch._();

  /// 判断条目是否匹配查询：多关键词以空白分隔，全部命中（AND）才算匹配。
  ///
  /// 匹配范围：条目 ID、类型文字（文本/图片）、MIME、设备 ID、已解密的明文（若有）。
  static bool matches({
    required String query,
    required ClipboardEntry entry,
    String? decryptedText,
  }) {
    final terms = query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toList();
    if (terms.isEmpty) return true;
    final kindLabel = entry.isImage
        ? '图片 image'
        : (entry.isText ? '文本 text' : entry.kind);
    final haystack = [
      entry.itemId,
      entry.kind,
      entry.mime,
      entry.deviceId,
      kindLabel,
      decryptedText ?? '',
    ].join('\n').toLowerCase();
    return terms.every(haystack.contains);
  }

  /// 过滤历史条目：先按关键词，再按「仅收藏」；保持原顺序。
  static List<ClipboardEntry> filter({
    required List<ClipboardEntry> entries,
    required String query,
    required Set<String> favoriteIds,
    required bool favoritesOnly,
    String? Function(String itemId)? decryptedTextOf,
  }) {
    final result = <ClipboardEntry>[];
    for (final entry in entries) {
      if (favoritesOnly && !favoriteIds.contains(entry.itemId)) continue;
      if (!matches(
        query: query,
        entry: entry,
        decryptedText: decryptedTextOf?.call(entry.itemId),
      )) {
        continue;
      }
      result.add(entry);
    }
    return result;
  }

  /// 是否为富文本 HTML 条目（`text/html` 或 `application/xhtml+xml`）。
  static bool isHtmlMime(String mime) {
    final normalized = mime.toLowerCase().split(';').first.trim();
    return normalized == 'text/html' || normalized == 'application/xhtml+xml';
  }

  /// 从 HTML 中提取纯文本，用于同时写入系统剪切板的纯文本表示（富文本保真：html 原样保留）。
  static String plainTextFromHtml(String html) {
    var text = html;
    text = text.replaceAll(
      RegExp(r'<(script|style)[^>]*>.*?</\1>', dotAll: true, caseSensitive: false),
      '',
    );
    text = text.replaceAll(
      RegExp(r'<br\s*/?>', caseSensitive: false),
      '\n',
    );
    text = text.replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    const entities = <String, String>{
      '&nbsp;': ' ',
      '&amp;': '&',
      '&lt;': '<',
      '&gt;': '>',
      '&quot;': '"',
      '&#39;': "'",
      '&apos;': "'",
    };
    entities.forEach((key, value) => text = text.replaceAll(key, value));
    return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }
}
