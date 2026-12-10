import 'package:flutter/foundation.dart';

import 'dashboard_widget_catalog.dart' show DashboardWidgetKind;

/// 组件预设尺寸，JSON 值与界面文案在此统一维护。
enum DashboardWidgetSize {
  defaultSize('default', '默认'),
  small('small', '小'),
  medium('medium', '中'),
  large('large', '大'),
  long('long', '长'),
  wide('wide', '宽'),
  tall('tall', '高');

  const DashboardWidgetSize(this.jsonValue, this.label);

  final String jsonValue;
  final String label;

  static DashboardWidgetSize fromJson(Object? value) {
    for (final size in values) {
      if (size.jsonValue == value) return size;
    }
    throw FormatException('非法组件尺寸: $value');
  }

  String toJson() => jsonValue;
}

/// 分区内的一个组件及其尺寸、私有配置。
@immutable
class DashboardWidgetItem {
  DashboardWidgetItem({
    required this.widgetId,
    this.size = DashboardWidgetSize.defaultSize,
    Map<String, dynamic> config = const <String, dynamic>{},
  }) : config = Map<String, dynamic>.unmodifiable(
         Map<String, dynamic>.from(config),
       ) {
    _validateWidgetId(widgetId);
  }

  final String widgetId;
  final DashboardWidgetSize size;

  /// 仅冻结配置顶层；嵌套 JSON 数据仍按浅拷贝约定共享。
  final Map<String, dynamic> config;

  DashboardWidgetItem copyWith({
    String? widgetId,
    DashboardWidgetSize? size,
    Map<String, dynamic>? config,
  }) {
    return DashboardWidgetItem(
      widgetId: widgetId ?? this.widgetId,
      size: size ?? this.size,
      config: config ?? this.config,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'widgetId': widgetId,
    'size': size.jsonValue,
    'config': Map<String, dynamic>.from(config),
  };

  factory DashboardWidgetItem.fromJson(
    Object? json, {
    bool Function(String widgetId)? isKnownWidget,
  }) {
    if (json is! Map) {
      throw const FormatException('组件项必须是 JSON 对象');
    }
    final rawWidgetId = json['widgetId'];
    if (rawWidgetId is! String) {
      throw const FormatException('组件 widgetId 必须是字符串');
    }
    final rawConfig = json['config'];
    if (rawConfig != null && rawConfig is! Map) {
      throw const FormatException('组件 config 必须是 JSON 对象');
    }
    if (rawConfig is Map && rawConfig.keys.any((key) => key is! String)) {
      throw const FormatException('组件 config 的键必须是字符串');
    }

    final item = DashboardWidgetItem(
      widgetId: rawWidgetId,
      size: DashboardWidgetSize.fromJson(json['size']),
      config: rawConfig == null
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(rawConfig),
    );
    if (isKnownWidget != null && !isKnownWidget(item.widgetId)) {
      throw FormatException('未知组件: ${item.widgetId}');
    }
    return item;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DashboardWidgetItem &&
            widgetId == other.widgetId &&
            size == other.size &&
            _deepEquals(config, other.config);
  }

  @override
  int get hashCode => Object.hash(widgetId, size, _deepHash(config));
}

/// 一个稳定 id 对应的命名分区。
@immutable
class DashboardSection {
  DashboardSection({
    required String id,
    required String title,
    List<DashboardWidgetItem> items = const <DashboardWidgetItem>[],
  }) : id = _validatedSectionId(id),
       title = _normalizedTitle(title),
       items = List<DashboardWidgetItem>.unmodifiable(items) {
    if (items.length > DashboardLayoutDocument.maxWidgets) {
      throw StateError('单个分区组件数超过上限');
    }
    final ids = <String>{};
    for (final item in items) {
      if (!ids.add(item.widgetId)) {
        throw ArgumentError('分区内组件重复: ${item.widgetId}');
      }
    }
  }

  final String id;
  final String title;
  final List<DashboardWidgetItem> items;

  DashboardSection copyWith({
    String? id,
    String? title,
    List<DashboardWidgetItem>? items,
  }) {
    return DashboardSection(
      id: id ?? this.id,
      title: title ?? this.title,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'items': items.map((item) => item.toJson()).toList(growable: false),
  };

  factory DashboardSection.fromJson(
    Object? json, {
    bool Function(String widgetId)? isKnownWidget,
  }) {
    if (json is! Map) {
      throw const FormatException('分区必须是 JSON 对象');
    }
    final id = json['id'];
    final title = json['title'];
    final rawItems = json['items'];
    if (id is! String) {
      throw const FormatException('分区 id 必须是字符串');
    }
    if (title is! String) {
      throw const FormatException('分区 title 必须是字符串');
    }
    if (rawItems is! List) {
      throw const FormatException('分区 items 必须是数组');
    }

    return DashboardSection(
      id: id,
      title: title,
      items: rawItems
          .map(
            (rawItem) => DashboardWidgetItem.fromJson(
              rawItem,
              isKnownWidget: isKnownWidget,
            ),
          )
          .toList(growable: false),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DashboardSection ||
        id != other.id ||
        title != other.title ||
        items.length != other.items.length) {
      return false;
    }
    for (var index = 0; index < items.length; index++) {
      if (items[index] != other.items[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(id, title, Object.hashAll(items));
}

/// 可持久化、可同步的完整概览布局文档。
@immutable
class DashboardLayoutDocument {
  DashboardLayoutDocument({
    this.schemaVersion = currentSchemaVersion,
    this.revision = 0,
    this.updatedAt,
    required List<DashboardSection> sections,
  }) : sections = List<DashboardSection>.unmodifiable(sections) {
    if (schemaVersion != currentSchemaVersion) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', '仅支持 2');
    }
    if (revision < 0) {
      throw ArgumentError.value(revision, 'revision', '不能小于 0');
    }
    _validateSections(this.sections);
  }

  static const int currentSchemaVersion = 2;
  static const int maxSections = 30;
  static const int maxWidgets = 200;

  final int schemaVersion;
  final int revision;
  final String? updatedAt;
  final List<DashboardSection> sections;

  int get widgetCount =>
      sections.fold(0, (count, section) => count + section.items.length);

  /// 严格解析 v2 文档；未知组件默认保留，可传入目录校验器。
  factory DashboardLayoutDocument.fromJson(
    Object? json, {
    bool Function(String widgetId)? isKnownWidget,
  }) {
    try {
      if (json is! Map) {
        throw const FormatException('布局文档必须是 JSON 对象');
      }
      final rawSchemaVersion = json['schemaVersion'];
      if (rawSchemaVersion is! int ||
          rawSchemaVersion != currentSchemaVersion) {
        throw const FormatException('仅支持整数 schemaVersion=2');
      }

      final rawRevision = json['revision'];
      if (rawRevision != null && rawRevision is! int) {
        throw const FormatException('revision 必须是整数');
      }
      final revision = rawRevision ?? 0;
      final updatedAt = json['updatedAt'];
      if (updatedAt != null && updatedAt is! String) {
        throw const FormatException('updatedAt 必须是字符串或 null');
      }
      final rawSections = json['sections'];
      if (rawSections is! List) {
        throw const FormatException('sections 必须是数组');
      }

      final document = DashboardLayoutDocument(
        revision: revision,
        updatedAt: updatedAt,
        sections: rawSections
            .map(
              (rawSection) => DashboardSection.fromJson(
                rawSection,
                isKnownWidget: isKnownWidget,
              ),
            )
            .toList(growable: false),
      );
      return document;
    } on FormatException {
      rethrow;
    } on ArgumentError catch (error) {
      throw FormatException(error.message?.toString() ?? '布局参数非法');
    } on StateError catch (error) {
      throw FormatException(error.message);
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schemaVersion': schemaVersion,
    'revision': revision,
    'updatedAt': updatedAt,
    'sections': sections
        .map((section) => section.toJson())
        .toList(growable: false),
  };

  /// 将 v1 扁平 id 按组件类别迁移到固定分区。
  static DashboardLayoutDocument migrateV1(
    Iterable<String> ids, {
    required DashboardWidgetKind? Function(String) kindOf,
  }) {
    final groups = <DashboardWidgetKind, List<DashboardWidgetItem>>{
      for (final kind in DashboardWidgetKind.values) kind: [],
    };
    final seen = <String>{};
    for (final id in ids) {
      if (id.trim().isEmpty || !seen.add(id)) continue;
      final kind = kindOf(id);
      if (kind == null) continue;
      groups[kind]!.add(DashboardWidgetItem(widgetId: id));
    }

    const metadata = <DashboardWidgetKind, (String, String)>{
      DashboardWidgetKind.metric: ('section_metric', '系统状态'),
      DashboardWidgetKind.insight: ('section_insight', '业务概览'),
      DashboardWidgetKind.feature: ('section_feature', '功能模块'),
    };
    final migratedSections = <DashboardSection>[
      for (final kind in DashboardWidgetKind.values)
        if (groups[kind]!.isNotEmpty)
          DashboardSection(
            id: metadata[kind]!.$1,
            title: metadata[kind]!.$2,
            items: groups[kind]!,
          ),
    ];
    if (migratedSections.isEmpty) {
      migratedSections.add(
        DashboardSection(
          id: 'section_main',
          title: '主要',
          items: const <DashboardWidgetItem>[],
        ),
      );
    }
    return DashboardLayoutDocument(sections: migratedSections);
  }

  DashboardSection? sectionById(String id) {
    for (final section in sections) {
      if (section.id == id) return section;
    }
    return null;
  }

  DashboardWidgetItem? itemById(String widgetId) {
    for (final section in sections) {
      for (final item in section.items) {
        if (item.widgetId == widgetId) return item;
      }
    }
    return null;
  }

  int sectionIndexOfWidget(String widgetId) {
    for (var index = 0; index < sections.length; index++) {
      if (sections[index].items.any((item) => item.widgetId == widgetId)) {
        return index;
      }
    }
    return -1;
  }

  static int _sectionIdCounter = 0;

  static String _nextSectionId(Set<String> existingIds) {
    while (true) {
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final id = 'section_${timestamp}_${_sectionIdCounter++}';
      if (!existingIds.contains(id)) return id;
    }
  }

  DashboardLayoutDocument addSection(String title) {
    if (sections.length >= maxSections) {
      throw StateError('分区数量不能超过 $maxSections');
    }
    final normalizedTitle = _normalizedTitle(title);
    final id = _nextSectionId(sections.map((section) => section.id).toSet());
    return _withSections([
      ...sections,
      DashboardSection(id: id, title: normalizedTitle, items: const []),
    ]);
  }

  DashboardLayoutDocument renameSection(String id, String title) {
    final index = _sectionIndexById(id);
    final normalizedTitle = _normalizedTitle(title);
    final updated = sections.toList(growable: false);
    updated[index] = sections[index].copyWith(title: normalizedTitle);
    return _withSections(updated);
  }

  DashboardLayoutDocument removeSection(String id, {String? moveItemsTo}) {
    final index = _sectionIndexById(id);
    if (sections.length == 1) {
      throw StateError('至少保留一个分区');
    }
    final removed = sections[index];
    final targetId = moveItemsTo?.trim().isEmpty ?? false ? null : moveItemsTo;
    if (targetId == id) {
      throw ArgumentError('目标分区不能是待删除分区');
    }
    if (targetId != null && sectionById(targetId) == null) {
      throw ArgumentError.value(targetId, 'moveItemsTo', '目标分区不存在');
    }

    final remaining = [
      for (final section in sections)
        if (section.id != id) section,
    ];
    if (targetId == null) return _withSections(remaining);

    return _withSections([
      for (final section in remaining)
        if (section.id == targetId)
          section.copyWith(items: [...section.items, ...removed.items])
        else
          section,
    ]);
  }

  DashboardLayoutDocument addWidget(
    String sectionId,
    DashboardWidgetItem item,
  ) {
    final index = _sectionIndexById(sectionId);
    if (itemById(item.widgetId) != null) {
      throw ArgumentError.value(item.widgetId, 'item.widgetId', '组件已存在');
    }
    if (widgetCount >= maxWidgets) {
      throw StateError('组件数量不能超过 $maxWidgets');
    }
    final updated = sections.toList(growable: false);
    final target = sections[index];
    updated[index] = target.copyWith(items: [...target.items, item]);
    return _withSections(updated);
  }

  DashboardLayoutDocument removeWidget(String widgetId) {
    final sectionIndex = sectionIndexOfWidget(widgetId);
    if (sectionIndex < 0) return this;
    final section = sections[sectionIndex];
    return _withSections([
      for (var index = 0; index < sections.length; index++)
        if (index == sectionIndex)
          section.copyWith(
            items: section.items
                .where((item) => item.widgetId != widgetId)
                .toList(growable: false),
          )
        else
          sections[index],
    ]);
  }

  DashboardLayoutDocument resizeWidget(
    String widgetId,
    DashboardWidgetSize size,
  ) {
    final sectionIndex = sectionIndexOfWidget(widgetId);
    if (sectionIndex < 0) {
      throw ArgumentError.value(widgetId, 'widgetId', '组件不存在');
    }
    final section = sections[sectionIndex];
    return _withSections([
      for (var index = 0; index < sections.length; index++)
        if (index == sectionIndex)
          section.copyWith(
            items: [
              for (final item in section.items)
                if (item.widgetId == widgetId)
                  item.copyWith(size: size)
                else
                  item,
            ],
          )
        else
          sections[index],
    ]);
  }

  /// 更新某个组件的非尺寸配置（如天气城市），保留其他字段与顺序。
  DashboardLayoutDocument updateWidgetConfig(
    String widgetId,
    Map<String, dynamic> config,
  ) {
    final sectionIndex = sectionIndexOfWidget(widgetId);
    if (sectionIndex < 0) {
      throw ArgumentError.value(widgetId, 'widgetId', '组件不存在');
    }
    final section = sections[sectionIndex];
    return _withSections([
      for (var index = 0; index < sections.length; index++)
        if (index == sectionIndex)
          section.copyWith(
            items: [
              for (final item in section.items)
                if (item.widgetId == widgetId)
                  item.copyWith(config: Map<String, dynamic>.from(config))
                else
                  item,
            ],
          )
        else
          sections[index],
    ]);
  }

  /// 同区按移除后的长度计算目标索引；跨区按目标分区原长度计算。
  DashboardLayoutDocument moveWidget(
    String widgetId, {
    required String toSectionId,
    required int targetIndex,
  }) {
    final fromIndex = sectionIndexOfWidget(widgetId);
    if (fromIndex < 0) {
      throw ArgumentError.value(widgetId, 'widgetId', '组件不存在');
    }
    final toIndex = _sectionIndexById(toSectionId);
    final source = sections[fromIndex];
    final moved = source.items.firstWhere((item) => item.widgetId == widgetId);

    if (fromIndex == toIndex) {
      final remaining = source.items
          .where((item) => item.widgetId != widgetId)
          .toList(growable: true);
      final insertionIndex = targetIndex.clamp(0, remaining.length);
      remaining.insert(insertionIndex, moved);
      final updated = sections.toList(growable: false);
      updated[fromIndex] = source.copyWith(items: remaining);
      return _withSections(updated);
    }

    final target = sections[toIndex];
    final insertionIndex = targetIndex.clamp(0, target.items.length);
    final targetItems = [...target.items]..insert(insertionIndex, moved);
    final sourceItems = source.items
        .where((item) => item.widgetId != widgetId)
        .toList(growable: false);
    return _withSections([
      for (var index = 0; index < sections.length; index++)
        if (index == fromIndex)
          source.copyWith(items: sourceItems)
        else if (index == toIndex)
          target.copyWith(items: targetItems)
        else
          sections[index],
    ]);
  }

  DashboardLayoutDocument reorderSections(List<String> orderedIds) {
    final currentIds = sections.map((section) => section.id).toSet();
    final incomingIds = orderedIds.toSet();
    if (orderedIds.length != sections.length ||
        incomingIds.length != orderedIds.length ||
        !currentIds.containsAll(incomingIds)) {
      throw ArgumentError('orderedIds 必须是完整且无重复的分区 id 集合');
    }
    final byId = {for (final section in sections) section.id: section};
    return _withSections([for (final id in orderedIds) byId[id]!]);
  }

  int _sectionIndexById(String id) {
    final index = sections.indexWhere((section) => section.id == id);
    if (index < 0) {
      throw ArgumentError.value(id, 'id', '分区不存在');
    }
    return index;
  }

  DashboardLayoutDocument _withSections(List<DashboardSection> newSections) {
    return DashboardLayoutDocument(
      revision: revision,
      updatedAt: updatedAt,
      sections: newSections,
    );
  }

  static void _validateSections(List<DashboardSection> sections) {
    if (sections.isEmpty) {
      throw ArgumentError('至少需要一个分区');
    }
    if (sections.length > maxSections) {
      throw StateError('分区数量不能超过 $maxSections');
    }
    final sectionIds = <String>{};
    final widgetIds = <String>{};
    var widgetCount = 0;
    for (final section in sections) {
      if (!sectionIds.add(section.id)) {
        throw ArgumentError('分区 id 重复: ${section.id}');
      }
      widgetCount += section.items.length;
      for (final item in section.items) {
        if (!widgetIds.add(item.widgetId)) {
          throw ArgumentError('组件 widgetId 全局重复: ${item.widgetId}');
        }
      }
    }
    if (widgetCount > maxWidgets) {
      throw StateError('组件数量不能超过 $maxWidgets');
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DashboardLayoutDocument ||
        schemaVersion != other.schemaVersion ||
        revision != other.revision ||
        updatedAt != other.updatedAt ||
        sections.length != other.sections.length) {
      return false;
    }
    for (var index = 0; index < sections.length; index++) {
      if (sections[index] != other.sections[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(schemaVersion, revision, updatedAt, Object.hashAll(sections));
}

String _validatedSectionId(String id) {
  if (id.trim().isEmpty) throw ArgumentError('分区 id 不能为空');
  return id;
}

void _validateWidgetId(String widgetId) {
  if (widgetId.trim().isEmpty) throw ArgumentError('组件 widgetId 不能为空');
}

String _normalizedTitle(String title) {
  final normalized = title.trim();
  final length = normalized.runes.length;
  if (length < 1 || length > 30) {
    throw ArgumentError('分区标题 trim 后必须为 1..30 个字符');
  }
  return normalized;
}

bool _deepEquals(Object? left, Object? right) {
  if (identical(left, right)) return true;
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final key in left.keys) {
      if (!right.containsKey(key) || !_deepEquals(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!_deepEquals(left[index], right[index])) return false;
    }
    return true;
  }
  return left == right;
}

int _deepHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (entry) => Object.hash(entry.key, _deepHash(entry.value)),
      ),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}
