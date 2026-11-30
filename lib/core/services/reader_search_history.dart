import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ReaderSearchHistory {
  const ReaderSearchHistory._();

  static const _globalKey = 'reader_search_history_global';
  static const _limit = 20;

  static Future<List<String>> load({String? legacyKey}) async {
    final prefs = await SharedPreferences.getInstance();
    final global = _read(prefs, _globalKey);
    final legacy = legacyKey == null ? <String>[] : _read(prefs, legacyKey);
    final merged = _normalize([...global, ...legacy]);
    if (legacy.isNotEmpty) {
      await prefs.setString(_globalKey, jsonEncode(merged));
      await prefs.remove(legacyKey!);
    }
    return merged;
  }

  static Future<List<String>> saveAndReturn(Iterable<String> keywords) async {
    final prefs = await SharedPreferences.getInstance();
    final merged = _normalize([...keywords, ..._read(prefs, _globalKey)]);
    await prefs.setString(_globalKey, jsonEncode(merged));
    return merged;
  }

  static Future<void> save(Iterable<String> keywords) async {
    await saveAndReturn(keywords);
  }

  static List<String> _read(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return <String>[];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List
          ? decoded.whereType<String>().toList(growable: false)
          : <String>[];
    } on FormatException {
      return <String>[];
    }
  }

  static List<String> _normalize(Iterable<String> keywords) {
    final result = <String>[];
    final seen = <String>{};
    for (final value in keywords) {
      final keyword = value.trim();
      if (keyword.isEmpty || !seen.add(keyword)) continue;
      result.add(keyword);
      if (result.length == _limit) break;
    }
    return result;
  }
}
