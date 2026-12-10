// 测试只需 MaterialApp/Scaffold；项目页面仍统一使用 Material 组件。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/dashboard/dashboard_grid_view.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

void main() {
  for (final width in [599.0, 600.0, 1200.0]) {
    testWidgets('${width.toInt()}px 下七种尺寸与环境组件无布局溢出', (tester) async {
      const sampleIds = [
        DashboardWidgets.cpu,
        DashboardWidgets.memory,
        DashboardWidgets.rx,
        DashboardWidgets.tx,
        DashboardWidgets.nodeRequests,
        DashboardWidgets.ledgerInsight,
        DashboardWidgets.tools,
      ];
      final items = <DashboardWidgetItem>[
        for (var index = 0; index < DashboardWidgetSize.values.length; index++)
          DashboardWidgetItem(
            widgetId: sampleIds[index],
            size: DashboardWidgetSize.values[index],
          ),
        DashboardWidgetItem(
          widgetId: DashboardWidgets.clock,
          size: DashboardWidgetSize.medium,
        ),
        DashboardWidgetItem(
          widgetId: DashboardWidgets.weather,
          size: DashboardWidgetSize.large,
          config: {'mode': 'manual', 'city': '杭州', 'lat': 30.29, 'lon': 120.16},
        ),
        DashboardWidgetItem(
          widgetId: DashboardWidgets.temperature,
          size: DashboardWidgetSize.tall,
          config: {'mode': 'manual', 'city': '杭州', 'lat': 30.29, 'lon': 120.16},
        ),
      ];
      final section = DashboardSection(
        id: 'responsive',
        title: '自由分区',
        items: items,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: DashboardSectionGrid(
                  section: section,
                  items: items,
                  editing: false,
                  cardBuilder: (context, item, placement) {
                    return Container(
                      key: ValueKey('card-${item.widgetId}'),
                      width: placement.width,
                      height: placement.height,
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.widgetId, maxLines: 1),
                          if (placement.showHistory)
                            const Expanded(child: Placeholder()),
                        ],
                      ),
                    );
                  },
                  menuBuilder: (_) => const [],
                  onRemove: (_) {},
                  onAddWidgets: () {},
                  onCardHover: (_) {},
                  onCardLeave: (_) {},
                  onSectionHover: (_, _) {},
                  onDragStarted: (_, _) {},
                  onActivateEditing: () {},
                  onDragUpdate: (_) {},
                  onDragEnd: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('ambient_weather'), findsOneWidget);
      expect(
        section.items
            .firstWhere((item) => item.widgetId == 'ambient_weather')
            .config['city'],
        '杭州',
      );

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -600),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
