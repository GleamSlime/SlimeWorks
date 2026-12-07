import 'package:material_ui/material_ui.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/mijia/components/mijia_charts.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';

void main() {
  testWidgets('PsGlassCard 在网格紧宽度下填满整格，而不是收缩成内容宽度', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(800, 600),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: Material(
              child: Center(
                child: SizedBox(
                  width: 600,
                  height: 200,
                  child: GridView.count(
                    crossAxisCount: 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.5,
                    children: const [
                      PsGlassCard(child: Text('今日')),
                      PsGlassCard(child: Text('昨日')),
                      PsGlassCard(child: Text('近7天')),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    // PsGlassCard 外层 Stack 在有限高网格中本来就是整格尺寸；真正会随内容
    // 收缩的是内部玻璃表面，因此必须量 GlassSurface。
    final cardFinder = find.byType(GlassSurface).first;
    final size = tester.getSize(cardFinder);
    expect(size.width, closeTo((600 - 2 * 10) / 3, 0.1));
    expect(size.width, greaterThan(150));
  });

  testWidgets('PsGlassCard 在纵向滚动的无界高度中仍按内容自适应', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PsGlassCard(child: Text('区间总用电 0.000 kWh')),
                    SizedBox(height: 12),
                    PsGlassCard(child: Text('功率趋势')),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(PsGlassCard), findsNWidgets(2));
    final first = tester.getSize(find.byType(GlassSurface).first);
    expect(first.width, greaterThan(300));
    expect(first.height, greaterThan(40));
  });

  testWidgets('Obx 内读取 RxList 快照时趋势图正常构建并随数据更新', (
    tester,
  ) async {
    final points = <MjTrendPoint>[].obs;
    Widget chart() => Obx(() {
      final snapshot = points.toList(growable: false);
      return MjTrendChart(
        points: snapshot,
        height: 180,
        trigger: 'test',
      );
    });

    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(800, 600),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: chart()),
          );
        },
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(MjTrendChart), findsOneWidget);

    points.value = [
      for (var i = 0; i < 12; i++)
        MjTrendPoint(
          label: '$i:00',
          timestamp: 1765000000 + i * 3600,
          avgPower: 100 + i * 8,
          maxPower: 130 + i * 8,
          minPower: 80 + i * 8,
          energyKwh: 0.1,
        ),
    ];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byType(MjTrendChart), findsOneWidget);
  });
}
