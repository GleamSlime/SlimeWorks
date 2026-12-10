import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

DashboardWidgetItem widgetItem(
  String id, {
  DashboardWidgetSize size = DashboardWidgetSize.defaultSize,
  Map<String, dynamic> config = const <String, dynamic>{},
}) {
  return DashboardWidgetItem(widgetId: id, size: size, config: config);
}

DashboardSection section(
  String id, {
  String title = '分区',
  List<DashboardWidgetItem> items = const <DashboardWidgetItem>[],
}) {
  return DashboardSection(id: id, title: title, items: items);
}

DashboardLayoutDocument document(
  List<DashboardSection> sections, {
  int revision = 0,
  String? updatedAt,
}) {
  return DashboardLayoutDocument(
    revision: revision,
    updatedAt: updatedAt,
    sections: sections,
  );
}

Map<String, dynamic> documentJson(List<Map<String, dynamic>> sections) {
  return <String, dynamic>{
    'schemaVersion': 2,
    'revision': 0,
    'updatedAt': null,
    'sections': sections,
  };
}

Map<String, dynamic> sectionJson(
  String id, {
  String title = '分区',
  List<Map<String, dynamic>> items = const <Map<String, dynamic>>[],
}) {
  return <String, dynamic>{'id': id, 'title': title, 'items': items};
}

Map<String, dynamic> itemJson(
  String id, {
  String size = 'default',
  Map<String, dynamic>? config,
}) {
  return <String, dynamic>{'widgetId': id, 'size': size, 'config': ?config};
}

void main() {
  group('尺寸与值对象', () {
    test('七种尺寸的 JSON 值和中文标签固定', () {
      expect(DashboardWidgetSize.values.map((size) => size.jsonValue), <String>[
        'default',
        'small',
        'medium',
        'large',
        'long',
        'wide',
        'tall',
      ]);
      expect(DashboardWidgetSize.values.map((size) => size.label), <String>[
        '默认',
        '小',
        '中',
        '大',
        '长',
        '宽',
        '高',
      ]);
      expect(DashboardWidgetSize.fromJson('wide'), DashboardWidgetSize.wide);
      expect(() => DashboardWidgetSize.fromJson('huge'), throwsFormatException);
    });

    test('组件配置 defensive copy，copyWith 覆盖指定字段', () {
      final config = <String, dynamic>{'city': '杭州'};
      final item = widgetItem('weather', config: config);
      config['city'] = '北京';

      expect(item.config, <String, dynamic>{'city': '杭州'});
      expect(() => item.config['city'] = '上海', throwsUnsupportedError);

      final changed = item.copyWith(
        size: DashboardWidgetSize.wide,
        config: <String, dynamic>{'city': '深圳'},
      );
      expect(changed.widgetId, 'weather');
      expect(changed.size, DashboardWidgetSize.wide);
      expect(changed.config, <String, dynamic>{'city': '深圳'});
      expect(item.copyWith(widgetId: 'clock').size, item.size);
    });

    test('分区复制保留未覆盖字段并冻结组件列表', () {
      final items = [widgetItem('a')];
      final original = section('s1', title: '原标题', items: items);
      items.add(widgetItem('b'));

      expect(original.items, hasLength(1));
      expect(() => original.items.add(widgetItem('b')), throwsUnsupportedError);

      final changed = original.copyWith(title: '新标题');
      expect(changed.id, 's1');
      expect(changed.title, '新标题');
      expect(changed.items, original.items);
      expect(original.copyWith(id: 's2').id, 's2');
    });
  });

  group('JSON 序列化与校验', () {
    test('完整文档经 JSON 编解码后值相等', () {
      final original = document(
        [
          section(
            's1',
            title: '系统',
            items: [
              widgetItem('cpu', size: DashboardWidgetSize.small),
              widgetItem(
                'weather',
                size: DashboardWidgetSize.tall,
                config: <String, dynamic>{
                  'city': '杭州',
                  'auto': false,
                  'nested': <String, dynamic>{'days': 3},
                },
              ),
            ],
          ),
          section('s2', title: '空分区'),
        ],
        revision: 7,
        updatedAt: '2026-12-09T10:00:00Z',
      );

      final encoded = jsonEncode(original.toJson());
      final decoded = DashboardLayoutDocument.fromJson(
        jsonDecode(encoded) as Object?,
      );

      expect(decoded, original);
      expect(decoded.schemaVersion, 2);
      expect(decoded.revision, 7);
      expect(decoded.updatedAt, '2026-12-09T10:00:00Z');
      expect(decoded.sections.first.items[1].config['city'], '杭州');
    });

    test('revision 和 config 缺省时使用默认值，updatedAt 可省略', () {
      final decoded = DashboardLayoutDocument.fromJson(<String, dynamic>{
        'schemaVersion': 2,
        'sections': [
          sectionJson('s1', items: [itemJson('a')..remove('config')]),
        ],
      });

      expect(decoded.revision, 0);
      expect(decoded.updatedAt, isNull);
      expect(decoded.sections.single.items.single.config, isEmpty);
      expect(
        decoded.sections.single.items.single.size,
        DashboardWidgetSize.defaultSize,
      );
    });

    test('拒绝错误根类型、schema、revision 和 updatedAt', () {
      expect(
        () => DashboardLayoutDocument.fromJson('not-json'),
        throwsFormatException,
      );
      for (final version in [1, 3, '2', null, 2.0]) {
        final json = documentJson([sectionJson('s1')])
          ..['schemaVersion'] = version;
        expect(
          () => DashboardLayoutDocument.fromJson(json),
          throwsFormatException,
          reason: 'schemaVersion=$version',
        );
      }
      for (final revision in [-1, 1.5, '1', true]) {
        final json = documentJson([sectionJson('s1')])..['revision'] = revision;
        expect(
          () => DashboardLayoutDocument.fromJson(json),
          throwsFormatException,
          reason: 'revision=$revision',
        );
      }
      final badUpdatedAt = documentJson([sectionJson('s1')])
        ..['updatedAt'] = 123;
      expect(
        () => DashboardLayoutDocument.fromJson(badUpdatedAt),
        throwsFormatException,
      );
    });

    test('至少一个分区且最多 30 个，分区 id 非空且唯一', () {
      expect(
        () => DashboardLayoutDocument.fromJson(documentJson([])),
        throwsFormatException,
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([sectionJson('s1'), sectionJson('s1', title: '另一个')]),
        ),
        throwsFormatException,
      );
      for (final id in ['', '   ']) {
        expect(
          () =>
              DashboardLayoutDocument.fromJson(documentJson([sectionJson(id)])),
          throwsFormatException,
        );
      }

      final valid = List<Map<String, dynamic>>.generate(
        DashboardLayoutDocument.maxSections,
        (index) => sectionJson('s$index', title: '分区$index'),
      );
      expect(
        DashboardLayoutDocument.fromJson(documentJson(valid)).sections,
        hasLength(DashboardLayoutDocument.maxSections),
      );
      valid.add(sectionJson('overflow'));
      expect(
        () => DashboardLayoutDocument.fromJson(documentJson(valid)),
        throwsFormatException,
      );
    });

    test('标题 trim 后必须为 1 到 30 个字符', () {
      for (final title in ['', '   ', '\n\t']) {
        expect(
          () => DashboardLayoutDocument.fromJson(
            documentJson([sectionJson('s1', title: title)]),
          ),
          throwsFormatException,
          reason: 'title=$title',
        );
      }
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([sectionJson('s1', title: '三' * 31)]),
        ),
        throwsFormatException,
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([sectionJson('s1', title: '三' * 30)]),
        ),
        returnsNormally,
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([sectionJson('s1', title: '  合法标题  ')]),
        ),
        returnsNormally,
      );
    });

    test('组件 id 非空且全局唯一，size 必须合法', () {
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([
            sectionJson('s1', items: [itemJson('')]),
          ]),
        ),
        throwsFormatException,
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([
            sectionJson('s1', items: [itemJson('a')]),
            sectionJson('s2', items: [itemJson('a')]),
          ]),
        ),
        throwsFormatException,
      );
      for (final size in ['huge', '', null, 1]) {
        final json = itemJson('a')..['size'] = size;
        expect(
          () => DashboardLayoutDocument.fromJson(
            documentJson([
              sectionJson('s1', items: [json]),
            ]),
          ),
          throwsFormatException,
          reason: 'size=$size',
        );
      }
    });

    test('组件总数最多 200，边界值可读取', () {
      Map<String, dynamic> build(int count) {
        return documentJson([
          sectionJson(
            's1',
            items: List<Map<String, dynamic>>.generate(
              count,
              (index) => itemJson('w$index'),
            ),
          ),
        ]);
      }

      expect(
        DashboardLayoutDocument.fromJson(
          build(DashboardLayoutDocument.maxWidgets),
        ).sections.single.items,
        hasLength(DashboardLayoutDocument.maxWidgets),
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          build(DashboardLayoutDocument.maxWidgets + 1),
        ),
        throwsFormatException,
      );
    });

    test('未知组件默认接受，传入目录校验器后拒绝未知 id', () {
      final json = documentJson([
        sectionJson('s1', items: [itemJson('unknown')]),
      ]);

      expect(() => DashboardLayoutDocument.fromJson(json), returnsNormally);
      expect(
        () => DashboardLayoutDocument.fromJson(
          json,
          isKnownWidget: (id) => id == 'known',
        ),
        throwsFormatException,
      );
      expect(
        () => DashboardLayoutDocument.fromJson(
          documentJson([
            sectionJson('s1', items: [itemJson('known')]),
          ]),
          isKnownWidget: (id) => id == 'known',
        ),
        returnsNormally,
      );
    });
  });

  group('v1 迁移', () {
    DashboardWidgetKind? kindOf(String id) {
      if (id.startsWith('metric_')) return DashboardWidgetKind.metric;
      if (id.startsWith('insight_')) return DashboardWidgetKind.insight;
      if (id.startsWith('feature_')) return DashboardWidgetKind.feature;
      return null;
    }

    test('按 kind 分区且区内保序、去重并跳过未知 id', () {
      final migrated = DashboardLayoutDocument.migrateV1(<String>[
        'feature_b',
        'metric_cpu',
        'metric_memory',
        'feature_b',
        'insight_ledger',
        'unknown',
        'metric_cpu',
        'feature_a',
      ], kindOf: kindOf);

      expect(migrated.revision, 0);
      expect(migrated.updatedAt, isNull);
      expect(migrated.sections.map((s) => s.id), <String>[
        'section_metric',
        'section_insight',
        'section_feature',
      ]);
      expect(migrated.sections.map((s) => s.title), <String>[
        '系统状态',
        '业务概览',
        '功能模块',
      ]);
      expect(migrated.sections[0].items.map((item) => item.widgetId), <String>[
        'metric_cpu',
        'metric_memory',
      ]);
      expect(migrated.sections[1].items.map((item) => item.widgetId), <String>[
        'insight_ledger',
      ]);
      expect(migrated.sections[2].items.map((item) => item.widgetId), <String>[
        'feature_b',
        'feature_a',
      ]);
      expect(
        migrated.sections
            .expand((s) => s.items)
            .every(
              (item) =>
                  item.size == DashboardWidgetSize.defaultSize &&
                  item.config.isEmpty,
            ),
        isTrue,
      );
    });

    test('只为有组件的 kind 建分区', () {
      final migrated = DashboardLayoutDocument.migrateV1([
        'feature_a',
        'feature_b',
      ], kindOf: kindOf);
      expect(migrated.sections, hasLength(1));
      expect(migrated.sections.single.id, 'section_feature');
      expect(migrated.sections.single.title, '功能模块');
    });

    test('空输入或全部未知时创建固定的主要空分区', () {
      for (final ids in [
        <String>[],
        ['unknown'],
      ]) {
        final migrated = DashboardLayoutDocument.migrateV1(ids, kindOf: kindOf);
        expect(migrated.sections, hasLength(1));
        expect(migrated.sections.single.id, 'section_main');
        expect(migrated.sections.single.title, '主要');
        expect(migrated.sections.single.items, isEmpty);
      }
    });

    test('相同输入重复迁移结果完全一致', () {
      const ids = ['metric_cpu', 'feature_a', 'metric_cpu', 'insight_x'];
      final first = DashboardLayoutDocument.migrateV1(ids, kindOf: kindOf);
      final second = DashboardLayoutDocument.migrateV1(ids, kindOf: kindOf);
      expect(second, first);
      expect(second.toJson(), first.toJson());
    });
  });

  group('分区 CRUD', () {
    test('新建分区 trim 标题、生成连续不同 id 并保留修订信息', () {
      final original = document(
        [section('s1')],
        revision: 4,
        updatedAt: 'time',
      );
      final first = original.addSection('  新分区  ');
      final second = first.addSection('第二分区');

      expect(first.sections.last.title, '新分区');
      expect(first.revision, 4);
      expect(first.updatedAt, 'time');
      expect(first.sections.last.id, startsWith('section_'));
      expect(second.sections.last.id, isNot(first.sections.last.id));
      expect(original.sections, hasLength(1));
    });

    test('新建分区校验标题和 30 个上限', () {
      final original = document([section('s1')]);
      expect(() => original.addSection('  '), throwsArgumentError);
      expect(() => original.addSection('三' * 31), throwsArgumentError);

      var full = original;
      for (var i = 1; i < DashboardLayoutDocument.maxSections; i++) {
        full = full.addSection('s$i');
      }
      expect(full.sections, hasLength(30));
      expect(() => full.addSection('overflow'), throwsStateError);
    });

    test('重命名校验标题、trim 并要求分区存在', () {
      final original = document([section('s1', title: '旧')], revision: 2);
      final renamed = original.renameSection('s1', '  新标题 ');
      expect(renamed.sections.single.title, '新标题');
      expect(renamed.revision, 2);
      expect(original.sections.single.title, '旧');

      expect(() => renamed.renameSection('s1', ''), throwsArgumentError);
      expect(() => renamed.renameSection('s1', '三' * 31), throwsArgumentError);
      expect(() => renamed.renameSection('missing', '标题'), throwsArgumentError);
    });

    test('删除分区可连同组件删除，最后一个分区不能删除', () {
      final original = document([
        section('s1', items: [widgetItem('a')]),
        section('s2', items: [widgetItem('b')]),
      ]);
      final removed = original.removeSection('s1');
      expect(removed.sections.single.id, 's2');
      expect(removed.sections.single.items.single.widgetId, 'b');
      expect(original.sections, hasLength(2));

      final discardedWithBlankTarget = original.removeSection(
        's1',
        moveItemsTo: '   ',
      );
      expect(discardedWithBlankTarget.sections.single.id, 's2');

      expect(() => removed.removeSection('s2'), throwsStateError);
      expect(() => original.removeSection('missing'), throwsArgumentError);
    });

    test('删除分区时把组件追加到目标分区末尾', () {
      final original = document([
        section('s1', items: [widgetItem('a'), widgetItem('b')]),
        section('s2', items: [widgetItem('c')]),
        section('s3'),
      ]);
      final moved = original.removeSection('s1', moveItemsTo: 's3');

      expect(moved.sections.map((s) => s.id), ['s2', 's3']);
      expect(moved.sectionById('s3')!.items.map((item) => item.widgetId), [
        'a',
        'b',
      ]);
      expect(moved.sectionById('s2')!.items.single.widgetId, 'c');
      expect(
        () => original.removeSection('s1', moveItemsTo: 's1'),
        throwsArgumentError,
      );
      expect(
        () => original.removeSection('s1', moveItemsTo: 'missing'),
        throwsArgumentError,
      );
    });
  });

  group('组件 CRUD 与查询', () {
    test('添加组件成功，重复 id、缺失分区和超数量分别失败', () {
      final original = document([section('s1')], revision: 9);
      final added = original.addWidget('s1', widgetItem('a'));
      expect(added.sections.single.items.single.widgetId, 'a');
      expect(added.revision, 9);
      expect(original.sections.single.items, isEmpty);

      expect(() => added.addWidget('s1', widgetItem('a')), throwsArgumentError);
      final twoSections = added.addSection('s2');
      expect(
        () => twoSections.addWidget('s2', widgetItem('a')),
        throwsArgumentError,
      );
      expect(
        () => added.addWidget('missing', widgetItem('b')),
        throwsArgumentError,
      );

      var full = original;
      for (var i = 0; i < DashboardLayoutDocument.maxWidgets; i++) {
        full = full.addWidget('s1', widgetItem('w$i'));
      }
      expect(
        () => full.addWidget('s1', widgetItem('overflow')),
        throwsStateError,
      );
    });

    test('移除、改尺寸和查询便利方法', () {
      final original = document([
        section('s1', items: [widgetItem('a')]),
        section('s2', items: [widgetItem('b')]),
      ]);

      final removed = original.removeWidget('a');
      expect(removed.itemById('a'), isNull);
      expect(removed.sections.first.items, isEmpty);
      expect(original.itemById('a'), isNotNull);
      expect(original.removeWidget('missing'), original);

      final resized = original.resizeWidget('b', DashboardWidgetSize.wide);
      expect(resized.itemById('b')!.size, DashboardWidgetSize.wide);
      expect(original.itemById('b')!.size, DashboardWidgetSize.defaultSize);
      expect(
        () => original.resizeWidget('missing', DashboardWidgetSize.small),
        throwsArgumentError,
      );

      expect(original.sectionById('s1')!.title, '分区');
      expect(original.sectionById('missing'), isNull);
      expect(original.itemById('a')!.widgetId, 'a');
      expect(original.itemById('missing'), isNull);
      expect(original.sectionIndexOfWidget('b'), 1);
      expect(original.sectionIndexOfWidget('missing'), -1);
    });

    test('更新组件配置只替换目标 config，尺寸与顺序保持不变', () {
      final original = document([
        section(
          's1',
          items: [
            widgetItem('a', config: {'city': '北京'}),
            widgetItem('b', size: DashboardWidgetSize.wide),
          ],
        ),
        section('s2', items: [widgetItem('c')]),
      ]);

      final updated = original.updateWidgetConfig('a', {
        'latitude': 39.9,
        'city': '上海',
      });

      expect(updated.itemById('a')!.config, {'latitude': 39.9, 'city': '上海'});
      expect(updated.itemById('a')!.size, DashboardWidgetSize.defaultSize);
      expect(updated.itemById('b')!.size, DashboardWidgetSize.wide);
      expect(updated.sections[1].items.single.widgetId, 'c');
      expect(original.itemById('a')!.config, {'city': '北京'});
      expect(
        () => original.updateWidgetConfig('missing', const {}),
        throwsArgumentError,
      );
    });
  });

  group('组件与分区移动', () {
    test('同区移动按移除后的列表索引插入并 clamp', () {
      final original = document([
        section(
          's1',
          items: [
            widgetItem('a'),
            widgetItem('b'),
            widgetItem('c'),
            widgetItem('d'),
          ],
        ),
      ]);

      List<String> idsOf(DashboardLayoutDocument value) {
        return value.sections.single.items
            .map((item) => item.widgetId)
            .toList();
      }

      expect(
        idsOf(original.moveWidget('a', toSectionId: 's1', targetIndex: 1)),
        ['b', 'a', 'c', 'd'],
      );
      expect(
        idsOf(original.moveWidget('a', toSectionId: 's1', targetIndex: 2)),
        ['b', 'c', 'a', 'd'],
      );
      expect(
        idsOf(original.moveWidget('d', toSectionId: 's1', targetIndex: 1)),
        ['a', 'd', 'b', 'c'],
      );
      expect(
        idsOf(original.moveWidget('a', toSectionId: 's1', targetIndex: 99)),
        ['b', 'c', 'd', 'a'],
      );
      expect(
        idsOf(original.moveWidget('c', toSectionId: 's1', targetIndex: -5)),
        ['c', 'a', 'b', 'd'],
      );
      expect(idsOf(original), ['a', 'b', 'c', 'd']);
    });

    test('跨区移动可插入指定位置、追加并保留源区其余组件', () {
      final original = document([
        section('s1', items: [widgetItem('a'), widgetItem('b')]),
        section('s2', items: [widgetItem('x'), widgetItem('y')]),
      ]);

      final inserted = original.moveWidget(
        'a',
        toSectionId: 's2',
        targetIndex: 1,
      );
      expect(inserted.sectionById('s1')!.items.map((item) => item.widgetId), [
        'b',
      ]);
      expect(inserted.sectionById('s2')!.items.map((item) => item.widgetId), [
        'x',
        'a',
        'y',
      ]);

      final appended = original.moveWidget(
        'b',
        toSectionId: 's2',
        targetIndex: 99,
      );
      expect(appended.sectionById('s2')!.items.map((item) => item.widgetId), [
        'x',
        'y',
        'b',
      ]);
      expect(
        () => original.moveWidget('missing', toSectionId: 's2', targetIndex: 0),
        throwsArgumentError,
      );
      expect(
        () => original.moveWidget('a', toSectionId: 'missing', targetIndex: 0),
        throwsArgumentError,
      );
    });

    test('分区重排必须提供完整且无重复的 id 集合', () {
      final original = document([
        section('s1'),
        section('s2'),
        section('s3'),
      ], revision: 11);
      final reordered = original.reorderSections(['s3', 's1', 's2']);
      expect(reordered.sections.map((s) => s.id), ['s3', 's1', 's2']);
      expect(reordered.revision, 11);
      expect(original.sections.map((s) => s.id), ['s1', 's2', 's3']);

      for (final ids in [
        ['s1', 's2'],
        ['s1', 's2', 'missing'],
        ['s1', 's1', 's3'],
        ['s1', 's2', 's3', 's3'],
      ]) {
        expect(
          () => original.reorderSections(ids),
          throwsArgumentError,
          reason: '$ids',
        );
      }
    });
  });
}
