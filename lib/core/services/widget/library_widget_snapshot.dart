import 'dart:convert';

import 'widget_bridge.dart';

/// 书库小组件分类；App 内卡片与系统组件共用同一组 snapshot key 与文案。
enum LibraryWidgetCategory {
  favorites('favorites', '我的收藏', '还没有收藏的书籍'),
  longest('longest_reading', '阅读时间最长', '开始阅读后，这里会按累计阅读时长为你排名'),
  recent('recent_reading', '最近阅读', '还没有阅读记录，打开一本书开始阅读吧'),
  continueReading('continue_reading', '继续阅读', '没有读到一半的书籍'),
  recentImports('recent_imports', '最近导入', '还没有导入记录，先去导入几本书吧');

  const LibraryWidgetCategory(this.snapshotKey, this.title, this.emptyText);

  final String snapshotKey;
  final String title;
  final String emptyText;

  /// 概览布局中对应的稳定组件 id。
  String get dashboardWidgetId =>
      'library_${switch (this) {
        LibraryWidgetCategory.favorites => 'favorites',
        LibraryWidgetCategory.longest => 'longest',
        LibraryWidgetCategory.recent => 'recent',
        LibraryWidgetCategory.continueReading => 'continue',
        LibraryWidgetCategory.recentImports => 'recent_imports',
      }}';

  /// 组件库重新加载后的文案或顺序仍以枚举声明为准。
  static LibraryWidgetCategory? fromSnapshotKey(String? key) {
    for (final category in values) {
      if (category.snapshotKey == key) return category;
    }
    return null;
  }

  static LibraryWidgetCategory? fromDashboardWidgetId(String id) {
    for (final category in values) {
      if (category.dashboardWidgetId == id) return category;
    }
    return null;
  }
}

/// 单本书的展示摘要；不包含文件路径、封面路径或备注。
class LibraryWidgetBook {
  const LibraryWidgetBook({
    required this.id,
    required this.title,
    required this.author,
    required this.format,
    required this.progress,
    required this.lastReadAt,
    required this.addedAt,
    required this.readingSeconds,
    required this.isFavorite,
  });

  final String id;
  final String title;
  final String? author;
  final String format;
  final double progress;
  final int? lastReadAt;
  final int addedAt;
  final int readingSeconds;
  final bool isFavorite;

  /// 兼容旧数据可能写入毫秒时间戳的情况，统一换算为秒。
  static int? _epochSeconds(Object? value) {
    if (value is num) {
      final raw = value.toInt();
      if (raw <= 0) return null;
      return raw > 100000000000 ? raw ~/ 1000 : raw;
    }
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed == null || parsed <= 0) return null;
    return parsed > 100000000000 ? parsed ~/ 1000 : parsed;
  }

  factory LibraryWidgetBook.fromJson(Map<String, dynamic> json) {
    final rawProgress = json['progress'];
    final progress = rawProgress is num
        ? rawProgress.toDouble()
        : double.tryParse(rawProgress?.toString() ?? '') ?? 0;
    return LibraryWidgetBook(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      author: json['author']?.toString(),
      format: json['format']?.toString() ?? '',
      progress: progress.isFinite ? progress.clamp(0.0, 1.0) : 0,
      lastReadAt: _epochSeconds(json['last_read_at']),
      addedAt: _epochSeconds(json['added_at']) ?? 0,
      readingSeconds: _intValue(json['reading_seconds']) ?? 0,
      isFavorite: _boolValue(json['is_favorite']) ?? false,
    );
  }

  DateTime? get lastReadTime => lastReadAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastReadAt! * 1000);

  DateTime get addedTime => DateTime.fromMillisecondsSinceEpoch(addedAt * 1000);
}

int? _intValue(Object? value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

bool? _boolValue(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = value?.toString().toLowerCase();
  if (text == 'true' || text == '1') return true;
  if (text == 'false' || text == '0') return false;
  return null;
}

/// `widget_get_snapshot(kind=library)` 的 Dart 解析结果。
class LibraryWidgetSnapshot {
  const LibraryWidgetSnapshot({
    required this.state,
    required this.generatedAt,
    required this.count,
    required this.books,
  });

  final String state;
  final int generatedAt;
  final int count;
  final Map<LibraryWidgetCategory, List<LibraryWidgetBook>> books;

  bool get isEmpty => count == 0 || state == 'no_data';
  bool get isUnavailable => state == 'unavailable';

  List<LibraryWidgetBook> booksFor(LibraryWidgetCategory category) =>
      books[category] ?? const <LibraryWidgetBook>[];

  /// 严格校验 schema/kind，但字段级缺失按空值容错，避免旧节点字段差异崩溃。
  factory LibraryWidgetSnapshot.fromEnvelope(Map<String, dynamic> raw) {
    final schema = raw['schema_version'];
    if (schema != null && _intValue(schema) != 1) {
      throw FormatException('不支持的书库 Widget schema: $schema');
    }
    final kind = raw['kind']?.toString();
    if (kind != null && kind.isNotEmpty && kind != 'library') {
      throw FormatException('书库 Widget 快照 kind 不匹配: $kind');
    }
    final data = raw['data'];
    if (data != null && data is! Map) {
      throw const FormatException('书库 Widget 快照 data 必须是对象');
    }
    final rawData = data is Map
        ? Map<String, dynamic>.from(data)
        : <String, dynamic>{};
    final library = rawData['library'];
    final root = library is Map ? Map<String, dynamic>.from(library) : rawData;
    final parsed = <LibraryWidgetCategory, List<LibraryWidgetBook>>{};
    for (final category in LibraryWidgetCategory.values) {
      final value = root[category.snapshotKey];
      final items = <LibraryWidgetBook>[];
      if (value is List) {
        for (final entry in value) {
          if (entry is Map) {
            final book = LibraryWidgetBook.fromJson(
              Map<String, dynamic>.from(entry),
            );
            if (book.id.isNotEmpty) items.add(book);
          }
        }
      }
      parsed[category] = List<LibraryWidgetBook>.unmodifiable(items);
    }
    final count = _intValue(root['count']) ?? 0;
    final state = raw['state']?.toString() ?? (count > 0 ? 'ok' : 'no_data');
    return LibraryWidgetSnapshot(
      state: state,
      generatedAt: _intValue(raw['generated_at']) ?? 0,
      count: count,
      books: Map<LibraryWidgetCategory, List<LibraryWidgetBook>>.unmodifiable(
        parsed,
      ),
    );
  }

  /// 测试与本地回退可直接从 JSON 字符串解析。
  factory LibraryWidgetSnapshot.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('书库 Widget 快照不是 JSON 对象');
    }
    return LibraryWidgetSnapshot.fromEnvelope(
      Map<String, dynamic>.from(decoded),
    );
  }
}

/// 将书库分类映射为对应的原生组件 reload kind（供测试与调用方复用）。
List<WidgetReloadKind> libraryReloadKinds() =>
    WidgetReloadKind.fromSnapshotKind('library');
