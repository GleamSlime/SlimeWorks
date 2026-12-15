import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard_screen.dart';

import 'helpers/page_golden.dart';

Future<void> _enterEditingFromCardMenu(
  WidgetTester tester,
  String widgetId,
) async {
  await tester.longPress(find.byKey(ValueKey('dashboard-widget-$widgetId')));
  for (var index = 0; index < 12; index++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  await tester.tap(find.byKey(ValueKey('dashboard-edit-$widgetId')));
  for (var index = 0; index < 20; index++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    if (find.text('完成').evaluate().isNotEmpty) return;
  }
  await tester.pumpAndSettle(const Duration(milliseconds: 300));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    if (getIt.isRegistered<DashboardLayoutService>()) {
      getIt.unregister<DashboardLayoutService>();
    }
    registerPageServices();
    final nodes = getIt<NodeSettingsService>();
    nodes.activeNodeId.value = '';
    nodes.remoteNodes.clear();
    Get.put(
      SidebarController()
        ..selectedRoute.value = const DashboardRoute().location,
    );
  });

  tearDown(() async {
    Get.reset();
  });

  testWidgets('长按组件进入编辑模式，可删除并从组件库补回', (tester) async {
    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 8);

    expect(find.text('功能模块'), findsOneWidget);
    expect(find.text('数据捕获'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
      findsOneWidget,
    );

    await _enterEditingFromCardMenu(tester, DashboardWidgets.cpu);

    expect(find.text('完成'), findsOneWidget);
    expect(find.text('添加组件'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dashboard-remove-metric_cpu')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('dashboard-remove-metric_cpu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
      findsNothing,
    );

    await tester.tap(find.text('添加组件'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(find.text('组件库'), findsOneWidget);
    final addCpu = find.byKey(const ValueKey('dashboard-add-metric_cpu'));
    expect(addCpu, findsOneWidget);
    await tester.tap(addCpu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
      findsOneWidget,
    );
    expect(find.text('编辑布局'), findsNothing);
    expect(find.text('添加组件'), findsOneWidget);

    await unmountPage(tester);
  });

  testWidgets('拖动 CPU 到内存卡片后顺序持久化', (tester) async {
    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 12);

    final card = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final activate = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 550));
    await activate.moveBy(const Offset(24, 0));
    await tester.pump();
    await activate.up();
    await tester.pumpAndSettle();
    expect(find.text('完成'), findsOneWidget);

    final memory = find.byKey(const ValueKey('dashboard-widget-metric_memory'));
    final memoryRect = tester.getRect(memory);
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveTo(memoryRect.center + Offset(memoryRect.width * 0.2, 0));
    await tester.pump(const Duration(milliseconds: 220));
    await gesture.up();
    await tester.pumpAndSettle();

    final ids = getIt<DashboardLayoutService>().widgetIds;
    expect(
      ids.indexOf(DashboardWidgets.memory),
      lessThan(ids.indexOf(DashboardWidgets.cpu)),
    );

    await unmountPage(tester);
  });

  testWidgets('390px 窄屏可打开组件库，编辑操作不溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final desktop = getIt<DesktopScreenProvider>();
    desktop.isMobile.value = true;
    addTearDown(() => desktop.isMobile.value = false);

    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(390, 844),
    );
    await advance(tester, steps: 12);

    expect(
      find.byKey(const ValueKey('dashboard-open-catalog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('dashboard-open-catalog')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('组件库'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    await _enterEditingFromCardMenu(tester, DashboardWidgets.cpu);
    expect(find.text('完成'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('远程模式隐藏本机专属组件但保留布局配置', (tester) async {
    final nodes = getIt<NodeSettingsService>();
    nodes.remoteNodes.add(
      const NodeEndpoint(
        id: 'remote-test',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    );
    nodes.activeNodeId.value = 'remote-test';

    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 12);

    expect(find.text('数据捕获'), findsNothing);
    // 远程工具页仍提供节点侧自适应压缩，因此首页保留工具入口；
    // 解压/NCM/日志等本机专属卡片由工具页内部隐藏。
    expect(find.text('工具箱'), findsOneWidget);
    expect(find.text('流水账'), findsOneWidget);
    final layout = getIt<DashboardLayoutService>();
    expect(layout.widgetIds, contains(DashboardWidgets.capture));

    await unmountPage(tester);
  });

  testWidgets('清空组件后显示添加提示，恢复默认还原原始布局', (tester) async {
    SharedPreferences.setMockInitialValues({
      'dashboard_widget_ids_v1': <String>[],
    });
    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 8);

    expect(find.text('还没有添加组件'), findsOneWidget);
    expect(find.text('添加第一个组件'), findsOneWidget);

    await tester.longPress(find.text('还没有添加组件'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tap(find.text('恢复默认'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
      findsOneWidget,
    );
    expect(find.text('数据捕获'), findsOneWidget);

    await unmountPage(tester);
  });
}
