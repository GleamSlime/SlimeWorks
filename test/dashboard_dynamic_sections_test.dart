import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_rust/rust/api/system_metrics.dart' as rust_sys;
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';

import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_ambient_cards.dart';
import 'package:slime_works/pages/dashboard_screen.dart';

import 'dashboard_layout_sync_test.dart'
    show FakeDashboardLayoutRemote, layoutDocument;

import 'helpers/page_golden.dart';

void main() {
  final getIt = GetIt.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      DashboardLayoutService.layoutV2Key: jsonEncode(<String, dynamic>{
        'schemaVersion': 2,
        'revision': 0,
        'sections': [
          <String, dynamic>{
            'id': 's1',
            'title': '系统状态',
            'items': [
              <String, dynamic>{
                'widgetId': DashboardWidgets.cpu,
                'size': 'default',
                'config': <String, dynamic>{},
              },
              <String, dynamic>{
                'widgetId': DashboardWidgets.memory,
                'size': 'default',
                'config': <String, dynamic>{},
              },
            ],
          },
          <String, dynamic>{'id': 's2', 'title': '业务概览', 'items': <dynamic>[]},
        ],
      }),
    });
    Get.reset();
    await getIt.reset();
    registerPageServices();
    final nodes = getIt<NodeSettingsService>();
    nodes.activeNodeId.value = '';
    nodes.remoteNodes.clear();
    Get.put(
      SidebarController()
        ..selectedRoute.value = const DashboardRoute().location,
    );
    await getIt<DashboardLayoutService>().ensureInitialized();
  });

  tearDown(() async {
    Get.reset();
    await getIt.reset();
  });

  testWidgets('入场动画结束后卡片不再被透明和位移层包裹', (tester) async {
    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await tester.pump(const Duration(milliseconds: 140));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
        matching: find.byType(Opacity),
      ),
      findsWidgets,
    );

    // 覆盖 fast 延迟与 900ms 入场动画，确认稳定态不再保留包裹层。
    await advance(tester, steps: 60);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Transform &&
              widget.transform.getTranslation().y != 0,
          description: '带纵向位移的 Transform',
        ),
      ),
      findsNothing,
    );
    await unmountPage(tester);
  });

  testWidgets('远程同步失败显示保留提示，恢复后可点击重试', (tester) async {
    final remote = FakeDashboardLayoutRemote();
    remote.fetchHook = (_) async => throw StateError('network down');
    final prefs = await SharedPreferences.getInstance();
    final service = DashboardLayoutService(
      remote: remote,
      activeNodeIdReader: () => 'node-a',
      prefs: prefs,
    );
    await getIt.unregister<DashboardLayoutService>();
    getIt.registerSingleton<DashboardLayoutService>(service);
    remote.documents['node-a'] = layoutDocument([DashboardWidgets.cpu]);

    await _mount(tester);
    expect(find.text('同步失败，修改已保留'), findsOneWidget);
    expect(find.byKey(const ValueKey('dashboard-sync-retry')), findsOneWidget);

    remote.fetchHook = null;
    await tester.tap(find.byKey(const ValueKey('dashboard-sync-retry')));
    for (var index = 0; index < 12; index++) {
      await tester.pump(const Duration(milliseconds: 80));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    expect(find.text('布局已同步'), findsOneWidget);
    expect(find.byKey(const ValueKey('dashboard-sync-retry')), findsNothing);

    service.stopSync();
    await unmountPage(tester);
  });

  testWidgets('页面后台/离开停止布局同步，回前台立即刷新', (tester) async {
    final remote = FakeDashboardLayoutRemote();
    final prefs = await SharedPreferences.getInstance();
    final service = DashboardLayoutService(
      remote: remote,
      activeNodeIdReader: () => 'node-a',
      prefs: prefs,
    );
    await getIt.unregister<DashboardLayoutService>();
    getIt.registerSingleton<DashboardLayoutService>(service);
    remote.documents['node-a'] = layoutDocument([DashboardWidgets.cpu]);

    await _mount(tester);
    await _waitForRemoteFetch(remote, 1);
    expect(remote.fetchCounts['node-a'], greaterThanOrEqualTo(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    final pausedCount = remote.fetchCounts['node-a']!;
    await tester.pump(const Duration(seconds: 12));
    expect(remote.fetchCounts['node-a'], pausedCount);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _waitForRemoteFetch(remote, pausedCount + 1);
    expect(remote.fetchCounts['node-a']!, greaterThan(pausedCount));

    final resumedCount = remote.fetchCounts['node-a']!;
    await unmountPage(tester);
    await tester.pump(const Duration(seconds: 12));
    expect(remote.fetchCounts['node-a'], resumedCount);
    service.stopSync();
  });

  testWidgets('保活分支切走时停止同步，切回概览立即恢复同步', (tester) async {
    final remote = FakeDashboardLayoutRemote();
    final prefs = await SharedPreferences.getInstance();
    final service = DashboardLayoutService(
      remote: remote,
      activeNodeIdReader: () => 'node-a',
      prefs: prefs,
    );
    await getIt.unregister<DashboardLayoutService>();
    getIt.registerSingleton<DashboardLayoutService>(service);
    remote.documents['node-a'] = layoutDocument([DashboardWidgets.cpu]);
    final visibility = ValueNotifier<bool>(true);
    addTearDown(visibility.dispose);

    await _mount(tester, tickerMode: visibility);
    await _waitForRemoteFetch(remote, 1);

    visibility.value = false;
    await tester.pump();
    final hiddenCount = remote.fetchCounts['node-a']!;
    await tester.pump(const Duration(milliseconds: 500));
    expect(remote.fetchCounts['node-a'], hiddenCount);

    visibility.value = true;
    await tester.pump();
    await _waitForRemoteFetch(remote, hiddenCount + 1);
    expect(remote.fetchCounts['node-a']!, greaterThan(hiddenCount));

    await unmountPage(tester);
    service.stopSync();
  });

  testWidgets('新建、重命名、上移和删除分区会更新完整文档', (tester) async {
    await _mount(tester, editing: true);

    await tester.tap(find.byKey(const ValueKey('dashboard-add-section')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('dashboard-section-name')),
      '  我的分区  ',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    final layout = getIt<DashboardLayoutService>();
    final created = layout.sections.last;
    expect(created.title, '我的分区');
    expect(find.text('我的分区'), findsOneWidget);

    await _openSectionMenu(tester, created.id);
    await tester.tap(find.text('重命名').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('dashboard-section-name')),
      '常用指标',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(layout.document!.sectionById(created.id)!.title, '常用指标');

    await _openSectionMenu(tester, created.id);
    await tester.tap(find.text('上移').last);
    await tester.pumpAndSettle();
    expect(layout.sections[1].id, created.id);

    await _openSectionMenu(tester, created.id);
    await tester.tap(find.text('上移').last);
    await tester.pumpAndSettle();
    expect(layout.sections.first.id, created.id);

    await _openSectionMenu(tester, created.id);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除分区').last);
    await tester.pumpAndSettle();
    expect(layout.document!.sectionById(created.id), isNull);
    expect(find.text('常用指标'), findsNothing);

    await unmountPage(tester);
  });

  testWidgets('删除非空分区时可把组件迁移到另一个分区', (tester) async {
    await _mount(tester, editing: true);

    await _openSectionMenu(tester, 's1');
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('移动到'), findsWidgets);

    await tester.tap(find.text('删除分区').last);
    await tester.pumpAndSettle();

    final layout = getIt<DashboardLayoutService>();
    expect(layout.document!.sectionById('s1'), isNull);
    expect(
      layout.document!.sectionById('s2')!.items.map((item) => item.widgetId),
      contains(DashboardWidgets.cpu),
    );
    expect(find.text('系统状态'), findsNothing);

    await unmountPage(tester);
  });

  testWidgets('卡片菜单可跨区移动并保留组件尺寸配置', (tester) async {
    await _mount(tester);
    final service = getIt<DashboardLayoutService>();
    final original = service.document!.itemById(DashboardWidgets.cpu)!;

    await tester.longPress(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
    );
    await _settleMenu(tester);
    await tester.tap(find.text('移动到分区').last);
    await _settleMenu(tester);
    await tester.tap(find.text('业务概览').last);
    await _settleMenu(tester);

    final moved = service.document!.itemById(DashboardWidgets.cpu)!;
    expect(service.document!.sectionById('s1')!.items, hasLength(1));
    expect(
      service.document!.sectionById('s2')!.items.single.widgetId,
      DashboardWidgets.cpu,
    );
    expect(moved.size, original.size);
    expect(moved.config, original.config);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('组件库可切换目标分区并把时钟添加到该分区', (tester) async {
    await _mount(tester, editing: true);

    await tester.tap(find.byKey(const ValueKey('dashboard-add-to-section-s1')));
    await tester.pumpAndSettle();
    final dropdown = find.byKey(
      const ValueKey('dashboard-catalog-target-section'),
    );
    expect(dropdown, findsOneWidget);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('业务概览').last);
    await tester.pumpAndSettle();

    final clockTile = find.byKey(const ValueKey('dashboard-add-ambient_clock'));
    await tester.scrollUntilVisible(
      clockTile,
      220,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(clockTile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();

    final document = getIt<DashboardLayoutService>().document!;
    expect(
      document.sectionById('s2')!.items.single.widgetId,
      DashboardWidgets.clock,
    );
    expect(document.sectionById('s1')!.items.map((item) => item.widgetId), [
      DashboardWidgets.cpu,
      DashboardWidgets.memory,
    ]);
    expect(find.byType(DashboardClockCard), findsOneWidget);

    await unmountPage(tester);
  });

  testWidgets('编辑态整卡长按拖拽显示完整组件并保存新顺序', (tester) async {
    await _mount(tester, editing: true);

    final card = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final feedback = find.byKey(
      const ValueKey('dashboard-drag-feedback-metric_cpu'),
    );
    final originalSize = tester.getSize(card);
    final center = tester.getCenter(card);
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveBy(const Offset(24, 12));
    await tester.pump(const Duration(milliseconds: 120));

    expect(feedback, findsOneWidget);
    expect(tester.getSize(feedback), originalSize);
    expect(
      find.descendant(of: feedback, matching: find.text('CPU')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: feedback, matching: find.text('内存')),
      findsNothing,
    );

    await gesture.moveBy(const Offset(260, 20));
    await tester.pump(const Duration(milliseconds: 180));
    await gesture.up();
    await tester.pumpAndSettle();

    final ids = getIt<DashboardLayoutService>().document!
        .sectionById('s1')!
        .items
        .map((item) => item.widgetId)
        .toList();
    expect(ids, [DashboardWidgets.memory, DashboardWidgets.cpu]);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('形成有效目标后回到源卡片松手会还原，不提交旧落点', (tester) async {
    await _mount(tester, editing: true);
    final service = getIt<DashboardLayoutService>();
    final before = jsonEncode(service.document!.toJson());

    final cpu = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final memory = find.byKey(const ValueKey('dashboard-widget-metric_memory'));
    final cpuCenter = tester.getCenter(cpu);
    final memoryRect = tester.getRect(memory);
    final gesture = await tester.startGesture(cpuCenter);
    await tester.pump(const Duration(milliseconds: 550));

    final sourcePosition = find.byKey(
      const ValueKey('dashboard-position-metric_cpu'),
    );
    final initialCpu = tester.getTopLeft(sourcePosition);
    await gesture.moveTo(
      memoryRect.center + Offset(memoryRect.width * 0.2, 0),
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.getTopLeft(sourcePosition), initialCpu);
    expect(
      find.byKey(const ValueKey('dashboard-drop-indicator-metric_memory')),
      findsOneWidget,
    );

    await gesture.moveTo(cpuCenter);
    await tester.pump(const Duration(milliseconds: 220));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(jsonEncode(service.document!.toJson()), before);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('拖到无放置目标的空白区域不改变布局也不保存', (tester) async {
    await _mount(tester, editing: true);
    final service = getIt<DashboardLayoutService>();
    final before = jsonEncode(service.document!.toJson());

    final card = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 550));
    for (var index = 0; index < 5; index++) {
      await gesture.moveBy(const Offset(12, 8));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.moveTo(const Offset(1100, 120));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(jsonEncode(service.document!.toJson()), before);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('节点断连时 CPU/内存显示不可用，恢复后显示新采样', (tester) async {
    final metrics = _DisconnectableMetricsService();
    await getIt.unregister<SystemMetricsService>();
    getIt.registerSingleton<SystemMetricsService>(metrics);
    metrics.publish(cpu: 37.5, memoryMb: 8192);
    await _mount(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
        matching: find.text('37.5%'),
      ),
      findsOneWidget,
    );
    expect(find.text('8192 MB'), findsOneWidget);

    metrics.disconnect();
    await tester.pump();
    final cpuCard = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final memoryCard = find.byKey(
      const ValueKey('dashboard-widget-metric_memory'),
    );
    expect(
      find.descendant(of: cpuCard, matching: find.text('37.5%')),
      findsNothing,
    );
    expect(
      find.descendant(of: cpuCard, matching: find.text('--')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: memoryCard, matching: find.text('8192 MB')),
      findsNothing,
    );
    expect(
      find.descendant(of: memoryCard, matching: find.text('--')),
      findsOneWidget,
    );

    metrics.publish(cpu: 55, memoryMb: 10240);
    await tester.pump();
    expect(find.text('55.0%'), findsOneWidget);
    expect(find.text('10240 MB'), findsOneWidget);
  });

  testWidgets('每秒指标更新只重建指标区，不重建整个 DashboardScreen', (tester) async {
    await _mount(tester);
    var builds = 0;
    final previousObserver = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is DashboardScreen) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previousObserver);

    // 页面没有全局秒表，指标 notify 应只标记 ListenableBuilder 子树，
    // 而不是让 StatefulElement 整体 rebuild。
    final metrics = getIt<SystemMetricsService>();
    final before = builds;
    metrics.notifyListenersForTest();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(builds, before);
    expect(find.byType(DashboardScreen), findsOneWidget);

    var featureBuilds = 0;
    final featureObserver = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget.runtimeType.toString() == '_FeatureCardWidget') {
        featureBuilds++;
      }
      featureObserver?.call(element, builtOnce);
    };
    metrics.notifyListenersForTest();
    await tester.pump();
    expect(featureBuilds, 0);
    debugOnRebuildDirtyWidget = featureObserver;
  });

  testWidgets('真实指标和功能卡在七种尺寸与窄屏下不产生布局异常', (tester) async {
    final ids = [
      for (final definition in DashboardWidgetCatalog.all)
        if (definition.kind == DashboardWidgetKind.metric ||
            definition.kind == DashboardWidgetKind.feature ||
            definition.id == DashboardWidgets.clock)
          definition.id,
    ];

    for (final width in [1280.0, 390.0]) {
      for (final size in DashboardWidgetSize.values) {
        getIt<DashboardLayoutService>().documentRx.value =
            DashboardLayoutDocument(
              revision: 1,
              sections: [
                DashboardSection(
                  id: 'size_matrix',
                  title: '尺寸矩阵',
                  items: [
                    for (final id in ids)
                      DashboardWidgetItem(widgetId: id, size: size),
                  ],
                ),
              ],
            );
        await _mount(tester, width: width);
        final exception = tester.takeException();
        expect(
          exception,
          isNull,
          reason: 'width=$width size=${size.name} 出现布局异常: $exception',
        );
        await unmountPage(tester);
      }
    }
  });

  testWidgets('窄桌面的默认卡片仍展示趋势图、功能说明和进入入口', (tester) async {
    getIt<DashboardLayoutService>().documentRx.value = DashboardLayoutDocument(
      revision: 1,
      sections: [
        DashboardSection(
          id: 's1',
          title: '常用组件',
          items: [
            DashboardWidgetItem(widgetId: DashboardWidgets.cpu),
            DashboardWidgetItem(widgetId: DashboardWidgets.capture),
          ],
        ),
      ],
    );
    pageMetrics().cpuHistory
      ..clear()
      ..addAll([for (var i = 0; i < 20; i++) 20 + i.toDouble()]);

    await _mount(tester, width: 390);

    final cpuCard = find.byKey(
      const ValueKey('dashboard-widget-metric_cpu'),
    );
    expect(cpuCard, findsOneWidget);
    expect(
      find.descendant(
        of: cpuCard,
        matching: find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_SparklineChart',
        ),
      ),
      findsOneWidget,
      reason: '默认高度的指标卡不能因为窄桌面就删掉趋势图',
    );
    expect(
      find.text('强大的数据采集和流量处理中心').hitTestable(),
      findsOneWidget,
      reason: '说明文字必须真正显示，不能只在 Offstage/隐藏分支中构建',
    );
    expect(find.text('进入').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('两行高的大卡和高卡仍展示趋势图、说明和进入入口', (tester) async {
    getIt<DashboardLayoutService>().documentRx.value = DashboardLayoutDocument(
      revision: 1,
      sections: [
        DashboardSection(
          id: 's1',
          title: '系统状态',
          items: [
            DashboardWidgetItem(
              widgetId: DashboardWidgets.cpu,
              size: DashboardWidgetSize.tall,
            ),
            DashboardWidgetItem(
              widgetId: DashboardWidgets.capture,
              size: DashboardWidgetSize.large,
            ),
          ],
        ),
      ],
    );
    pageMetrics().cpuHistory
      ..clear()
      ..addAll([for (var i = 0; i < 20; i++) 20 + i.toDouble()]);

    await _mount(tester, width: 1200);

    final cpuCard = find.byKey(
      const ValueKey('dashboard-widget-metric_cpu'),
    );
    expect(
      find.descendant(
        of: cpuCard,
        matching: find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_SparklineChart',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text('强大的数据采集和流量处理中心'), findsOneWidget);
    expect(find.text('进入'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('拖拽悬停时目标卡片保持原位，只更新插入指示', (tester) async {
    await _mount(tester, editing: true);

    final cpu = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final memoryPosition = find.byKey(
      const ValueKey('dashboard-position-metric_memory'),
    );
    final memory = find.byKey(
      const ValueKey('dashboard-widget-metric_memory'),
    );
    final initialMemoryTopLeft = tester.getTopLeft(memoryPosition);
    final memoryRect = tester.getRect(memory);
    final gesture = await tester.startGesture(tester.getCenter(cpu));
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveTo(
      memoryRect.center + Offset(memoryRect.width * 0.2, 0),
    );
    await tester.pump(const Duration(milliseconds: 180));

    expect(tester.getTopLeft(memoryPosition), initialMemoryTopLeft);
    expect(
      find.byKey(const ValueKey('dashboard-drop-indicator-metric_memory')),
      findsOneWidget,
    );

    // 在目标边缘来回小幅移动时，卡片几何位置也不能随之反复跳动。
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(Offset(i.isEven ? 2 : -2, 0));
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getTopLeft(memoryPosition), initialMemoryTopLeft);
    }

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('右上角不再显示编辑布局按钮', (tester) async {
    await _mount(tester);

    expect(find.text('编辑布局'), findsNothing);
    expect(find.text('完成'), findsNothing);

    await unmountPage(tester);
  });

  testWidgets('长按后移动超过 20px 自动进入编辑并启动拖拽', (tester) async {
    await _mount(tester);

    final cpu = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final gesture = await tester.startGesture(tester.getCenter(cpu));
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('完成'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dashboard-remove-metric_cpu')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('dashboard-drag-feedback-metric_cpu')),
      findsOneWidget,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('长按卡片可打开尺寸子菜单并持久化七种尺寸之一', (tester) async {
    await _mount(tester);

    await tester.longPress(
      find.byKey(const ValueKey('dashboard-widget-metric_cpu')),
    );
    await _settleMenu(tester);
    expect(find.text('尺寸'), findsOneWidget);
    expect(find.text('移动到分区'), findsOneWidget);

    await tester.tap(find.text('尺寸').last);
    await _settleMenu(tester);
    for (final size in DashboardWidgetSize.values) {
      expect(find.text(size.label), findsWidgets);
    }

    await tester.tap(find.text('宽').last);
    await _settleMenu(tester);

    final item = getIt<DashboardLayoutService>().document!.itemById(
      DashboardWidgets.cpu,
    );
    expect(item!.size, DashboardWidgetSize.wide);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });
}

class _DisconnectableMetricsService extends SystemMetricsService {
  rust_sys.SystemResourceSnapshot? _snapshot;
  bool _disconnected = false;

  @override
  rust_sys.SystemResourceSnapshot? get lastSnapshot => _snapshot;

  @override
  bool get hasError => _disconnected;

  void publish({required double cpu, required int memoryMb}) {
    _snapshot = rust_sys.SystemResourceSnapshot(
      cpuUsagePercent: cpu,
      memoryUsedMb: BigInt.from(memoryMb),
      memoryTotalMb: BigInt.from(16384),
      rxKbps: 10,
      txKbps: 20,
    );
    _disconnected = false;
    notifyListeners();
  }

  void disconnect() {
    _disconnected = true;
    notifyListeners();
  }
}

Future<void> _mount(
  WidgetTester tester, {
  bool editing = false,
  ValueNotifier<bool>? tickerMode,
  double width = 1280,
}) async {
  Widget page = const DashboardScreen();
  if (tickerMode != null) {
    page = ValueListenableBuilder<bool>(
      valueListenable: tickerMode,
      builder: (context, enabled, child) =>
          TickerMode(enabled: enabled, child: child!),
      child: page,
    );
  }
  await pumpAppPage(
    tester,
    page,
    size: Size(width, 1000),
    withTopBar: true,
  );
  await advance(tester, steps: 12);
  if (editing) {
    final card = find.byKey(const ValueKey('dashboard-widget-metric_cpu'));
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 550));
    await gesture.moveBy(const Offset(24, 0));
    await tester.pump();
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }
}

Future<void> _waitForRemoteFetch(
  FakeDashboardLayoutRemote remote,
  int minimum,
) async {
  for (var i = 0; i < 100; i++) {
    final count = remote.fetchCounts['node-a'] ?? 0;
    if (count >= minimum) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('等待节点布局请求超时：$remote.fetchCounts');
}

Future<void> _openSectionMenu(WidgetTester tester, String sectionId) async {
  await tester.tap(find.byKey(ValueKey('dashboard-section-menu-$sectionId')));
  await tester.pumpAndSettle();
}

Future<void> _settleMenu(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}
