import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/mijia/components/mijia_charts.dart';
import 'package:slime_works/pages/mijia/mijia_shared.dart';
import 'package:slime_works/pages/mijia/mijia_device_screen.dart';
import 'package:slime_works/pages/mijia/mijia_stats_screen.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

void main() {
  setUp(() async {
    Get.reset();
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<MijiaService>(_FakeMijiaService());
  });

  tearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  testWidgets('PsGlassCard 在网格紧宽度下填满整格，而不是收缩成内容宽度', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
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

  testWidgets('网格中的实际玻璃容器同时填满宽高，而不只是外层 Stack 撑满', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: GridView.count(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.55,
                children: const [
                  PsGlassCard(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [Text('今日'), Text('0.000 kWh')],
                    ),
                  ),
                  PsGlassCard(child: Text('昨日')),
                ],
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    final grid = tester.getSize(find.byType(GridView).first);
    final expectedWidth = (grid.width - 10) / 2;
    final expectedHeight = expectedWidth / 1.55;
    final panel = tester.getSize(
      find.descendant(
        of: find.byType(GlassSurface).first,
        matching: find.byType(Container).first,
      ),
    );
    expect(panel.width, closeTo(expectedWidth, 0.1));
    expect(panel.height, closeTo(expectedHeight, 0.1));
  });

  testWidgets('PsGlassCard 在纵向滚动的无界高度中仍按内容自适应', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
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
      ScreenMetricsScope(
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

  testWidgets('注册表没有 MijiaViewModel 时设备卡开关仍正常构建', (
    tester,
  ) async {
    final viewModel = MijiaViewModel();
    const card = MijiaDeviceCard(
      did: 'plug-1',
      name: '米家智能插座3',
      model: 'cuco.plug.v3',
      supported: true,
      position: 0,
      latest: MijiaLatest(
        timestamp: 1765000000,
        powerW: 659,
        cumulativeKwh: 12,
        todayKwh: 0.1,
        voltage: 220,
        currentA: 3,
        temperature: 30,
        switchOn: true,
      ),
    );

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(800, 600),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: MijiaDeviceTile(
                card: card,
                viewModel: viewModel,
                onTap: () {},
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    expect(Get.isRegistered<MijiaViewModel>(), isFalse);
    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('未适配设备不提供进入空采集详情的点击入口和箭头', (tester) async {
    final viewModel = MijiaViewModel();
    const card = MijiaDeviceCard(
      did: 'camera-1',
      name: '小米智能摄像机',
      model: 'chuangmi.camera',
      supported: false,
      position: 0,
    );
    var tapped = 0;

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: MijiaDeviceTile(
                card: card,
                viewModel: viewModel,
                onTap: () => tapped++,
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    final cardWidget = tester.widget<PsGlassCard>(find.byType(PsGlassCard));
    expect(cardWidget.onTap, isNull);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    await tester.tap(find.text('小米智能摄像机'));
    expect(tapped, 0);
  });

  testWidgets('统计页窄屏日期箭头保持同一行，缺数据不显示负零', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dotenv.loadFromString(
      envString: 'APP_NAME=测试\nAPP_SIZE_WIDTH=390\nAPP_SIZE_HEIGHT=844\n',
    );
    GetIt.instance.registerSingleton<DesktopScreenProvider>(
      DesktopScreenProviderImpl(),
    );
    final service = _FakeMijiaService();
    GetIt.instance.unregister<MijiaService>();
    GetIt.instance.registerSingleton<MijiaService>(service);
    service.overviews.value = [
      <String, dynamic>{
        'device': <String, dynamic>{
          'did': 'camera-1',
          'name': '摄像机',
          'model': 'camera',
          'supported': false,
          'position': 0,
        },
      },
      <String, dynamic>{
        'device': <String, dynamic>{
          'did': 'plug-1',
          'name': '测试插座',
          'model': 'plug',
          'supported': true,
          'position': 1,
        },
      },
    ];
    service.loggedIn.value = true;

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            builder: (context, child) => MediaQuery(
              // 与 MobileLayout 写入的悬浮底栏预留一致；内部网格不得重复消费。
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(bottom: 110),
              ),
              child: child!,
            ),
            home: const MijiaStatsScreen(initialDid: 'plug-1'),
          );
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(find.text('今日'), findsOneWidget);
    expect(find.textContaining('-0.000'), findsNothing);
    expect(find.text('— kWh'), findsWidgets);
    final left = tester.getCenter(find.byIcon(Icons.chevron_left).first);
    final right = tester.getCenter(find.byIcon(Icons.chevron_right).first);
    expect(right.dy, closeTo(left.dy, 1));
    final lastSummaryCard = find.ancestor(
      of: find.text('今日开启'),
      matching: find.byType(PsGlassCard),
    );
    final summaryBottom = tester.getRect(lastSummaryCard.first).bottom;
    final energyCard = find.ancestor(
      of: find.text('区间总用电'),
      matching: find.byType(PsGlassCard),
    );
    final energyRect = tester.getRect(energyCard.first);
    expect(energyRect.top - summaryBottom, lessThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('设备指标网格不重复消费悬浮底栏安全区', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dotenv.loadFromString(
      envString: 'APP_NAME=测试\nAPP_SIZE_WIDTH=390\nAPP_SIZE_HEIGHT=844\n',
    );
    GetIt.instance.registerSingleton<DesktopScreenProvider>(
      DesktopScreenProviderImpl(),
    );
    final service = _FakeMijiaService();
    GetIt.instance.unregister<MijiaService>();
    GetIt.instance.registerSingleton<MijiaService>(service);
    service.loggedIn.value = true;
    service.overviews.value = [
      <String, dynamic>{
        'device': <String, dynamic>{
          'did': 'plug-1',
          'name': '测试插座',
          'model': 'plug',
          'supported': true,
          'position': 0,
        },
      },
    ];

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(bottom: 110),
              ),
              child: child!,
            ),
            home: const MijiaDeviceScreen(did: 'plug-1'),
          );
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 800));

    final grid = find.byType(GridView);
    expect(grid, findsOneWidget);
    final metricCards = find.descendant(
      of: grid,
      matching: find.byType(PsGlassCard),
    );
    expect(metricCards, findsNWidgets(5));
    final lastMetricBottom = tester.getRect(metricCards.last).bottom;
    final trendCard = find.ancestor(
      of: find.text('功率趋势'),
      matching: find.byType(PsGlassCard),
    );
    final trendTop = tester.getRect(trendCard.first).top;
    expect(trendTop - lastMetricBottom, lessThan(30));
    expect(tester.takeException(), isNull);
  });

  test('采样时间跨天时补日期，当天只显示时分', () {
    final now = DateTime(2026, 12, 9, 8);
    expect(
      mjSampleTime(DateTime(2026, 12, 9, 7, 5), now: now),
      '07:05',
    );
    expect(
      mjSampleTime(DateTime(2026, 12, 8, 23, 55), now: now),
      '昨日 23:55',
    );
    expect(
      mjSampleTime(DateTime.fromMillisecondsSinceEpoch(0), now: now),
      '暂无',
    );
  });

  test('共享 ViewModel 等最后一个页面退出才销毁，旧页面不能误删新实例', () {
    final first = MijiaViewModel.acquireForPage();
    final second = MijiaViewModel.acquireForPage();
    expect(identical(first, second), isTrue);

    first.releaseFromPage();
    expect(Get.isRegistered<MijiaViewModel>(), isTrue);
    expect(identical(Get.find<MijiaViewModel>(), first), isTrue);

    // 模拟路由重建：旧实例的延迟 dispose 不得删掉后来注册的新实例。
    final replacement = MijiaViewModel();
    Get.delete<MijiaViewModel>(force: true);
    Get.put<MijiaViewModel>(replacement);
    second.releaseFromPage();
    expect(identical(Get.find<MijiaViewModel>(), replacement), isTrue);

    MijiaViewModel.acquireForPage();
    replacement.releaseFromPage();
    expect(Get.isRegistered<MijiaViewModel>(), isFalse);
  });
}

/// 只绕过平台初始化和网络刷新；ViewModel 生命周期仍走真实实现。
class _FakeMijiaService extends MijiaService {
  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> refreshStatus({bool throwOnError = false}) async {}

  @override
  Future<void> refreshOverviews({bool throwOnError = false}) async {}

  @override
  Future<void> refreshLogs({bool throwOnError = false}) async {}

  @override
  Future<Map<String, dynamic>> summary(String did) async => {
    'today_kwh': -1.0,
    'yesterday_kwh': -1.0,
    'week_kwh': -1.0,
    'month_kwh': -1.0,
    'year_kwh': -1.0,
    'today_on_seconds': 0,
  };

  @override
  Future<Map<String, dynamic>> energyStats(
    String did,
    String preset,
    String anchor,
  ) async => {'total_kwh': -1.0, 'buckets': <dynamic>[]};
}
