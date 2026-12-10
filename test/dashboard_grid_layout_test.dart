import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/dashboard/dashboard_grid_layout.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';

void main() {
  group('响应式列数与尺寸映射', () {
    test('600 像素及以下使用 4 列，其余使用 12 列', () {
      expect(dashboardGridColumnsForWidth(320), 4);
      expect(dashboardGridColumnsForWidth(600), 4);
      expect(dashboardGridColumnsForWidth(600.5), 12);
      expect(dashboardGridColumnsForWidth(1440), 12);
    });

    test('六种预设在桌面和窄屏的占位符合规格', () {
      const desktop = <DashboardWidgetSize, (int, int)>{
        DashboardWidgetSize.small: (3, 1),
        DashboardWidgetSize.medium: (6, 1),
        DashboardWidgetSize.large: (6, 2),
        DashboardWidgetSize.long: (9, 1),
        DashboardWidgetSize.wide: (12, 1),
        DashboardWidgetSize.tall: (3, 2),
      };
      const compact = <DashboardWidgetSize, (int, int)>{
        DashboardWidgetSize.small: (2, 1),
        DashboardWidgetSize.medium: (2, 1),
        DashboardWidgetSize.large: (4, 2),
        DashboardWidgetSize.long: (3, 1),
        DashboardWidgetSize.wide: (4, 1),
        DashboardWidgetSize.tall: (2, 2),
      };

      for (final entry in desktop.entries) {
        expect(
          dashboardGridSpanForSize(entry.key, columns: 12),
          entry.value,
          reason: '桌面 ${entry.key.name}',
        );
      }
      for (final entry in compact.entries) {
        expect(
          dashboardGridSpanForSize(entry.key, columns: 4),
          entry.value,
          reason: '窄屏 ${entry.key.name}',
        );
      }
    });

    test('default 使用目录映射，窄屏宽度最多 4 列且高度可覆盖', () {
      final desktop = DashboardGridLayoutEngine.layout(
        <DashboardGridSpec>[
          const DashboardGridSpec(widgetId: 'a'),
          const DashboardGridSpec(
            widgetId: 'b',
            defaultColumns: 8,
            defaultHeight: 2,
          ),
          const DashboardGridSpec(widgetId: 'c'),
        ],
        columns: 12,
        defaultColumns: <String, int>{'a': 9, 'c': 4},
        defaultHeights: <String, int>{'a': 2, 'c': 3},
      );

      expect(_cell(desktop, 'a').width, 9);
      expect(_cell(desktop, 'a').height, 2);
      expect(_cell(desktop, 'b').width, 8);
      expect(_cell(desktop, 'b').height, 2);
      expect(_cell(desktop, 'c').width, 4);
      expect(_cell(desktop, 'c').height, 3);

      final compact = DashboardGridLayoutEngine.layout(
        <DashboardGridSpec>[
          const DashboardGridSpec(widgetId: 'a'),
          const DashboardGridSpec(
            widgetId: 'b',
            defaultColumns: 8,
            defaultHeight: 2,
          ),
          const DashboardGridSpec(widgetId: 'c'),
        ],
        columns: 4,
        defaultColumns: <String, int>{'a': 9, 'c': 4},
        defaultHeights: <String, int>{'a': 2, 'c': 3},
      );

      expect(_cell(compact, 'a').width, 4);
      expect(_cell(compact, 'a').height, 2);
      expect(_cell(compact, 'b').width, 4);
      expect(_cell(compact, 'b').height, 2);
      expect(_cell(compact, 'c').width, 4);
      expect(_cell(compact, 'c').height, 3);

      final fallback = DashboardGridLayoutEngine.layout(
        const <DashboardGridSpec>[DashboardGridSpec(widgetId: 'd')],
        columns: 12,
      );
      expect(_cell(fallback, 'd').width, 6);
      expect(_cell(fallback, 'd').height, 1);
    });

    test('超宽和非法非正尺寸会收敛到合法范围', () {
      final result = DashboardGridLayoutEngine.layout(
        const <DashboardGridSpec>[
          DashboardGridSpec(widgetId: 'wide', size: DashboardWidgetSize.wide),
          DashboardGridSpec(widgetId: 'large', size: DashboardWidgetSize.large),
          DashboardGridSpec(
            widgetId: 'default',
            defaultColumns: 99,
            defaultHeight: 0,
          ),
        ],
        columns: 5,
        defaultColumns: <String, int>{'default': 0},
      );

      expect(_cell(result, 'wide').width, 5);
      expect(_cell(result, 'large').width, 5);
      expect(_cell(result, 'large').height, 2);
      expect(_cell(result, 'default').width, 5);
      expect(_cell(result, 'default').height, 1);
    });
  });

  group('二维流式占位', () {
    test('按从左到右、从上到下换行并记录总行数', () {
      final result = DashboardGridLayoutEngine.layout(const <DashboardGridSpec>[
        DashboardGridSpec(widgetId: 'a', size: DashboardWidgetSize.small),
        DashboardGridSpec(widgetId: 'b', size: DashboardWidgetSize.medium),
        DashboardGridSpec(widgetId: 'c', size: DashboardWidgetSize.small),
        DashboardGridSpec(widgetId: 'd', size: DashboardWidgetSize.long),
        DashboardGridSpec(widgetId: 'e', size: DashboardWidgetSize.wide),
      ], columns: 12);

      expect(result.cells, const <DashboardGridCell>[
        DashboardGridCell(widgetId: 'a', x: 0, y: 0, width: 3, height: 1),
        DashboardGridCell(widgetId: 'b', x: 3, y: 0, width: 6, height: 1),
        DashboardGridCell(widgetId: 'c', x: 9, y: 0, width: 3, height: 1),
        DashboardGridCell(widgetId: 'd', x: 0, y: 1, width: 9, height: 1),
        DashboardGridCell(widgetId: 'e', x: 0, y: 2, width: 12, height: 1),
      ]);
      expect(result.totalRows, 3);
    });

    test('tall 占据两行后，后续卡片可填入其第二行右侧空位', () {
      final result = DashboardGridLayoutEngine.layout(const <DashboardGridSpec>[
        DashboardGridSpec(widgetId: 't', size: DashboardWidgetSize.tall),
        DashboardGridSpec(widgetId: 'm', size: DashboardWidgetSize.medium),
        DashboardGridSpec(widgetId: 's1', size: DashboardWidgetSize.small),
        DashboardGridSpec(widgetId: 's2', size: DashboardWidgetSize.small),
      ], columns: 12);

      expect(
        _cell(result, 't'),
        const DashboardGridCell(widgetId: 't', x: 0, y: 0, width: 3, height: 2),
      );
      expect(
        _cell(result, 's2'),
        const DashboardGridCell(
          widgetId: 's2',
          x: 3,
          y: 1,
          width: 3,
          height: 1,
        ),
      );
      expect(result.totalRows, 2);
      _expectValidGeometry(result, columns: 12);
    });

    test('large 旁的第二行也可自动补位且不重叠', () {
      final result = DashboardGridLayoutEngine.layout(const <DashboardGridSpec>[
        DashboardGridSpec(widgetId: 'l', size: DashboardWidgetSize.large),
        DashboardGridSpec(widgetId: 'm', size: DashboardWidgetSize.medium),
        DashboardGridSpec(widgetId: 's', size: DashboardWidgetSize.small),
      ], columns: 12);

      expect(_cell(result, 'l').height, 2);
      expect(
        _cell(result, 's'),
        const DashboardGridCell(widgetId: 's', x: 6, y: 1, width: 3, height: 1),
      );
      expect(result.totalRows, 2);
      _expectValidGeometry(result, columns: 12);
    });

    test('空布局为 0 行，命中测试识别矩形内坐标', () {
      final empty = DashboardGridLayoutEngine.layout(
        const <DashboardGridSpec>[],
        columns: 12,
      );
      expect(empty.cells, isEmpty);
      expect(empty.totalRows, 0);

      final result = DashboardGridLayoutEngine.layout(const <DashboardGridSpec>[
        DashboardGridSpec(widgetId: 't', size: DashboardWidgetSize.tall),
        DashboardGridSpec(widgetId: 's', size: DashboardWidgetSize.small),
      ], columns: 12);
      expect(DashboardGridLayoutEngine.hitTest(result.cells, 1, 1), 't');
      expect(DashboardGridLayoutEngine.hitTest(result.cells, 3, 0), 's');
      expect(DashboardGridLayoutEngine.hitTest(result.cells, 6, 1), isNull);
      expect(DashboardGridLayoutEngine.hitTest(result.cells, -1, 0), isNull);
      expect(DashboardGridLayoutEngine.hitTest(result.cells, 0, -1), isNull);
    });

    test('100 组随机序列在两种列数下均无重叠、越界且结果稳定', () {
      final random = Random(20261209);
      final sizes = DashboardWidgetSize.values;

      for (var group = 0; group < 100; group++) {
        final specs = <DashboardGridSpec>[
          for (var index = 0; index < 1 + random.nextInt(30); index++)
            DashboardGridSpec(
              widgetId: 'g${group}_w$index',
              size: sizes[random.nextInt(sizes.length)],
            ),
        ];
        final defaultColumns = <String, int>{
          for (final spec in specs) spec.widgetId: 1 + random.nextInt(15),
        };
        final defaultHeights = <String, int>{
          for (final spec in specs) spec.widgetId: 1 + random.nextInt(3),
        };

        for (final columns in <int>[12, 4]) {
          final first = DashboardGridLayoutEngine.layout(
            specs,
            columns: columns,
            defaultColumns: defaultColumns,
            defaultHeights: defaultHeights,
          );
          final second = DashboardGridLayoutEngine.layout(
            specs,
            columns: columns,
            defaultColumns: defaultColumns,
            defaultHeights: defaultHeights,
          );

          _expectValidGeometry(
            first,
            columns: columns,
            expectedIds: specs.map((spec) => spec.widgetId).toList(),
          );
          expect(second.cells, first.cells, reason: '随机组 $group');
          expect(second.totalRows, first.totalRows, reason: '随机组 $group');
        }
      }
    });

    test('列数变化后重新归一化保留 id 顺序且可再次切回', () {
      const specs = <DashboardGridSpec>[
        DashboardGridSpec(widgetId: 'a', size: DashboardWidgetSize.wide),
        DashboardGridSpec(widgetId: 'b', size: DashboardWidgetSize.tall),
        DashboardGridSpec(widgetId: 'c', size: DashboardWidgetSize.medium),
        DashboardGridSpec(widgetId: 'd'),
      ];

      final compact = normalizeOrderForWidth(specs, width: 600);
      final desktop = normalizeOrderForWidth(specs, width: 1200);
      final compactAgain = normalizeOrderForWidth(specs, columns: 4);

      for (final result in <DashboardGridLayoutResult>[
        compact,
        desktop,
        compactAgain,
      ]) {
        expect(result.cells.map((cell) => cell.widgetId), <String>[
          'a',
          'b',
          'c',
          'd',
        ]);
      }
      _expectValidGeometry(compact, columns: 4);
      _expectValidGeometry(desktop, columns: 12);
      expect(compactAgain.cells, compact.cells);
    });
  });

  group('拖拽排序与尺寸辅助', () {
    test('按目标卡片前后插入并正确处理向前、向后移动', () {
      const ids = <String>['a', 'b', 'c', 'd'];

      expect(reorderedWidgetIds(ids, 'a', 'c', insertAfter: true), <String>[
        'b',
        'c',
        'a',
        'd',
      ]);
      expect(reorderedWidgetIds(ids, 'd', 'a', insertAfter: false), <String>[
        'd',
        'a',
        'b',
        'c',
      ]);
      expect(reorderedWidgetIds(ids, 'c', 'a', insertAfter: true), <String>[
        'a',
        'c',
        'b',
        'd',
      ]);
      expect(reorderedWidgetIds(ids, 'b', 'a', insertAfter: false), <String>[
        'b',
        'a',
        'c',
        'd',
      ]);
      expect(reorderedWidgetIds(ids, 'a', 'b', insertAfter: false), ids);
      expect(reorderedWidgetIds(ids, 'b', 'a', insertAfter: true), ids);
    });

    test('拖拽自身或未知 id 时返回内容相同的新列表', () {
      const ids = <String>['a', 'b'];
      final self = reorderedWidgetIds(ids, 'a', 'a', insertAfter: true);
      final unknown = reorderedWidgetIds(ids, 'x', 'b', insertAfter: false);

      expect(self, ids);
      expect(unknown, ids);
      expect(identical(self, ids), isFalse);
      expect(identical(unknown, ids), isFalse);
    });

    test('列宽扣除列间距，跨行高度扣除并补回一个间距', () {
      expect(gridColumnWidth(400, 4, 16), 88);
      expect(cellHeight(100, 1, 16), 100);
      expect(cellHeight(100, 2, 16), 216);
      expect(cellHeight(100, 3, 16), 332);
    });
  });
}

DashboardGridCell _cell(DashboardGridLayoutResult result, String id) {
  return result.cells.firstWhere((cell) => cell.widgetId == id);
}

void _expectValidGeometry(
  DashboardGridLayoutResult result, {
  required int columns,
  List<String>? expectedIds,
}) {
  if (expectedIds != null) {
    expect(result.cells.map((cell) => cell.widgetId).toList(), expectedIds);
  }

  var expectedRows = 0;
  for (final cell in result.cells) {
    expect(cell.x, greaterThanOrEqualTo(0), reason: cell.widgetId);
    expect(cell.y, greaterThanOrEqualTo(0), reason: cell.widgetId);
    expect(cell.width, greaterThanOrEqualTo(1), reason: cell.widgetId);
    expect(cell.height, greaterThanOrEqualTo(1), reason: cell.widgetId);
    expect(
      cell.x + cell.width,
      lessThanOrEqualTo(columns),
      reason: cell.widgetId,
    );
    expectedRows = max(expectedRows, cell.y + cell.height);
  }
  expect(result.totalRows, expectedRows);

  for (var i = 0; i < result.cells.length; i++) {
    final a = result.cells[i];
    for (var j = i + 1; j < result.cells.length; j++) {
      final b = result.cells[j];
      final overlaps =
          a.x < b.x + b.width &&
          b.x < a.x + a.width &&
          a.y < b.y + b.height &&
          b.y < a.y + a.height;
      expect(overlaps, isFalse, reason: '${a.widgetId} 与 ${b.widgetId} 重叠');
    }
  }
}
