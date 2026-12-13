import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const String pageStateSnapshotStorageKey = 'app.page_state_snapshot.v1';
const Duration _snapshotTtl = Duration(days: 3);
const int _maxSnapshotBytes = 64 * 1024;
const Set<String> _allowedLocationQueryKeys = {
  'category',
  'status',
  'sort',
  'view',
  'layout',
  'type',
  'folder-id',
  'category-id',
  'tag-id',
  'did',
  'peer-id',
  'peer-name',
  'eps-title',
};
const Set<String> _sensitiveKeyParts = {
  'password',
  'passwd',
  'token',
  'auth',
  'authcode',
  'authorization',
  'secret',
  'cookie',
  'note',
  'notes',
  'content',
  'text',
  'query',
  'keyword',
  'keywords',
  'draft',
  'term',
};

bool _isSensitiveFilterKey(String key) {
  final localKey = key.contains('.') ? key.split('.').last : key;
  final snakeCase = localKey
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)}_${match.group(2)}',
      )
      .toLowerCase();
  final parts = snakeCase.split(RegExp(r'[^a-z0-9]+'));
  return parts.any(_sensitiveKeyParts.contains) || parts.contains('search');
}

/// 只恢复导航与浏览位置；搜索词、编辑内容和鉴权信息默认不落盘。
/// 如业务确需恢复筛选词，应通过 [allowedFilterKeys] 明确放开白名单。
class PageStateSnapshot {
  const PageStateSnapshot({
    required this.location,
    this.scrollOffsets = const {},
    this.filters = const {},
    required this.savedAt,
  });

  final String location;
  final Map<String, double> scrollOffsets;
  final Map<String, Object?> filters;
  final DateTime savedAt;

  Map<String, Object?> toJson() => {
    'location': location,
    'scrollOffsets': scrollOffsets,
    'filters': filters,
    'savedAt': savedAt.toIso8601String(),
  };

  static String sanitizeLocation(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return '/dashboard';
    final parameters = <String, dynamic>{};
    for (final entry in uri.queryParametersAll.entries) {
      if (!_allowedLocationQueryKeys.contains(entry.key)) continue;
      final values = entry.value
          .where((value) => value.length <= 128)
          .take(3)
          .toList();
      if (values.isNotEmpty) parameters[entry.key] = values;
    }
    final result = uri.replace(queryParameters: parameters).toString();
    return parameters.isEmpty ? result.replaceFirst('?', '') : result;
  }

  /// 筛选按页面隔离；旧版账本的扁平字段只在账本页面读取。
  static Map<String, Object?> filtersForPage(
    Map<String, Object?> filters,
    String pageKey,
  ) {
    final prefix = '$pageKey.';
    final result = <String, Object?>{};
    filters.forEach((key, value) {
      if (key.startsWith(prefix)) result[key.substring(prefix.length)] = value;
    });
    final hasNamespacedFields = filters.keys.any((key) => key.contains('.'));
    if (pageKey == 'ledger_records' && !hasNamespacedFields) return filters;
    return result;
  }

  static PageStateSnapshot? fromJson(
    Map<String, Object?> json, {
    DateTime? now,
    Set<String> allowedFilterKeys = const {},
  }) {
    final location = json['location'];
    final savedAtRaw = json['savedAt'];
    if (location is! String || savedAtRaw is! String) return null;
    var uri = Uri.tryParse(location);
    if (uri == null ||
        !uri.hasAbsolutePath ||
        uri.hasScheme ||
        uri.hasAuthority ||
        location.contains('..')) {
      return null;
    }
    uri = Uri.parse(sanitizeLocation(location));
    final safeLocation = uri.toString();
    final savedAt = DateTime.tryParse(savedAtRaw);
    if (savedAt == null ||
        (now ?? DateTime.now()).difference(savedAt) > _snapshotTtl ||
        savedAt.isAfter((now ?? DateTime.now()).add(const Duration(minutes: 5)))) {
      return null;
    }
    final offsets = <String, double>{};
    final rawOffsets = json['scrollOffsets'];
    if (rawOffsets is Map) {
      for (final entry in rawOffsets.entries.take(40)) {
        final value = entry.value;
        if (entry.key is String && value is num && value.isFinite && value >= 0) {
          offsets[entry.key as String] = value.toDouble().clamp(0, 10000000);
        }
      }
    }
    final filters = <String, Object?>{};
    final rawFilters = json['filters'];
    if (rawFilters is Map) {
      for (final entry in rawFilters.entries.take(60)) {
        if (entry.key is! String) continue;
        final key = entry.key as String;
        final localKey = key.contains('.') ? key.split('.').last : key;
        if (_isSensitiveFilterKey(key) &&
            !allowedFilterKeys.contains(key) &&
            !allowedFilterKeys.contains(localKey)) {
          continue;
        }
        final value = entry.value;
        if (value is List) {
          if (localKey == 'categories') {
            filters[key] = value
                .whereType<String>()
                .where((item) => item.isNotEmpty && item.length <= 64)
                .take(20)
                .toSet()
                .toList();
          } else if (localKey == 'tag_ids') {
            filters[key] = value
                .whereType<num>()
                .take(50)
                .where((id) => id.isFinite && id >= 0 && id < 1 << 31)
                .map((id) => id.toInt())
                .toSet()
                .toList();
          } else {
            continue;
          }
        } else if (value == null ||
            value is bool ||
            value is num ||
            value is String) {
          if (value is num && !value.isFinite) continue;
          if (value is String && value.length > 200) continue;
          filters[key] = value;
        }
      }
    }
    return PageStateSnapshot(
      location: safeLocation,
      scrollOffsets: offsets,
      filters: filters,
      savedAt: savedAt,
    );
  }
}

class PageStateRestoration {
  PageStateRestoration({SharedPreferences? preferences})
    : _preferences = preferences;

  SharedPreferences? _preferences;

  Future<SharedPreferences> get _prefs async =>
      _preferences ??= await SharedPreferences.getInstance();

  Future<void> save(
    PageStateSnapshot snapshot, {
    Set<String> allowedFilterKeys = const {},
  }) async {
    final safeFilters = Map<String, Object?>.from(snapshot.filters)
      ..removeWhere((key, value) {
        final localKey = key.contains('.') ? key.split('.').last : key;
        return _isSensitiveFilterKey(key) &&
            !allowedFilterKeys.contains(key) &&
            !allowedFilterKeys.contains(localKey);
      });
    final rawUri = Uri.tryParse(snapshot.location);
    if (rawUri == null ||
        !rawUri.hasAbsolutePath ||
        rawUri.hasScheme ||
        rawUri.hasAuthority ||
        snapshot.location.contains('..')) {
      return;
    }
    final safeSnapshot = PageStateSnapshot(
      location: PageStateSnapshot.sanitizeLocation(snapshot.location),
      scrollOffsets: snapshot.scrollOffsets,
      filters: safeFilters,
      savedAt: snapshot.savedAt,
    );
    final encoded = jsonEncode(safeSnapshot.toJson());
    if (encoded.length > _maxSnapshotBytes) return;
    try {
      await (await _prefs).setString(pageStateSnapshotStorageKey, encoded);
    } catch (_) {
      // 磁盘不可写时不影响切后台。
    }
  }

  Future<PageStateSnapshot?> read({
    Set<String> allowedFilterKeys = const {},
  }) async {
    try {
      final raw = (await _prefs).getString(pageStateSnapshotStorageKey);
      if (raw == null || raw.length > _maxSnapshotBytes) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return PageStateSnapshot.fromJson(
        Map<String, Object?>.from(decoded),
        allowedFilterKeys: allowedFilterKeys,
      );
    } catch (_) {
      await clear();
      return null;
    }
  }

  Future<PageStateSnapshot?> takeInitialSnapshot({
    required bool Function(String location) supported,
    Set<String> allowedFilterKeys = const {},
  }) async {
    final snapshot = await read(allowedFilterKeys: allowedFilterKeys);
    if (snapshot == null || !supported(snapshot.location)) {
      await clear();
      return null;
    }
    return snapshot;
  }

  Future<String?> takeInitialLocation({
    required bool Function(String location) supported,
  }) async {
    final snapshot = await takeInitialSnapshot(supported: supported);
    return snapshot?.location;
  }

  Future<void> clear() async {
    try {
      await (await _prefs).remove(pageStateSnapshotStorageKey);
    } catch (_) {}
  }
}
