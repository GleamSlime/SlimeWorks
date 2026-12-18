import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/sentry_settings_service.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_filter_bar.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_list.dart';
import 'package:slime_works/pages/sentry_log/sentry_log_screen.dart';
import 'package:slime_works/view_models/sentry_log/sentry_log_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';

import 'helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  testWidgets('远程模式打开日志中心并切换设备日志不抛 GetX/GetIt 异常', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();

    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(
      const NodeEndpoint(
        id: 'remote-a',
        name: '不可达测试节点',
        apiBaseUrl: 'http://127.0.0.1:9',
      ),
    );
    nodes.activeNodeId.value = 'remote-a';

    final debugSettings = DebugLogSettings(preferences: preferences);
    await debugSettings.init();
    final debugLogs = DebugLogService(
      nodeSettings: nodes,
      settings: debugSettings,
    );
    final sentrySettings = SentrySettingsService();

    GetIt.instance.registerSingleton<NodeSettingsService>(nodes);
    GetIt.instance.registerSingleton<DebugLogService>(debugLogs);
    GetIt.instance.registerSingleton<SentrySettingsService>(sentrySettings);
    await sentrySettings.init();
    registerPageServices();
    getIt<DesktopScreenProvider>().isMobile.value = true;
    addTearDown(() async {
      await debugLogs.queue.dispose(flushRemaining: false);
      await debugLogs.dispose();
    });

    await pumpAppPage(
      tester,
      const SentryLogScreen(),
      size: const Size(390, 844),
      designSize: const Size(375, 815),
    );
    await advance(tester);
    expect(find.byType(SentryLogFilterBar), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('统计'));
    await tester.pump();
    await advance(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('日志列表'));
    await tester.pump();
    await advance(tester);

    await tester.tap(find.text('设备日志'));
    await tester.pump();
    await advance(tester);

    expect(find.text('设备日志'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('应用日志'));
    await tester.pump();
    await advance(tester);
    expect(find.text('应用日志'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('日志筛选栏支持自定义时间范围、最近 1 小时与清除', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    registerPageServices();
    GetIt.instance.registerSingleton<SentrySettingsService>(SentrySettingsService());
    final viewModel = SentryLogViewModel();
    var changes = 0;

    await pumpAppPage(
      tester,
      Scaffold(
        body: SentryLogFilterBar(
          viewModel: viewModel,
          onFilterChanged: () => changes++,
        ),
      ),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pump();

    expect(find.byTooltip('自定义起止时间'), findsOneWidget);
    expect(find.byTooltip('筛选最近 1 小时'), findsOneWidget);
    expect(find.byTooltip('清除时间范围'), findsOneWidget);

    await tester.tap(find.byTooltip('筛选最近 1 小时'));
    await tester.pump();
    expect(changes, 1);
    expect(viewModel.startTime.value, isNotNull);
    expect(viewModel.endTime.value, isNotNull);
    expect(
      viewModel.endTime.value!.difference(viewModel.startTime.value!),
      const Duration(hours: 1),
    );
    expect(find.textContaining(' ~ '), findsOneWidget);

    await tester.tap(find.byTooltip('清除时间范围'));
    await tester.pump();
    expect(changes, 2);
    expect(viewModel.startTime.value, isNull);
    expect(viewModel.endTime.value, isNull);
    expect(find.textContaining(' ~ '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面日志筛选栏的输入框图标不被撑成 48px', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    registerPageServices();
    GetIt.instance.registerSingleton<SentrySettingsService>(SentrySettingsService());
    final viewModel = SentryLogViewModel();
    viewModel.searchQuery.value = 'test';
    viewModel.selectedEnvironment.value = 'production';

    await pumpAppPage(
      tester,
      Scaffold(
        body: SentryLogFilterBar(
          viewModel: viewModel,
          onFilterChanged: () {},
        ),
      ),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pump();

    final icons = tester.widgetList<DrawIcon>(find.byType(DrawIcon)).toList();
    expect(icons.length, greaterThanOrEqualTo(5));
    for (final icon in icons) {
      final painter = find
          .descendant(of: find.byWidget(icon), matching: find.byType(CustomPaint))
          .first;
      final size = tester.getSize(painter);
      final expected = icon.size ?? 20;
      expect(size.width, closeTo(expected, 0.01), reason: icon.icon.name);
      expect(size.height, closeTo(expected, 0.01), reason: icon.icon.name);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('事件卡片可切换书签并反馈标记状态', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    registerPageServices();
    GetIt.instance.registerSingleton<SentrySettingsService>(
      SentrySettingsService(),
    );
    final viewModel = SentryLogViewModel();
    viewModel.events.value = [
      {
        'event_id': 'bookmark-event-1',
        'message': '需要重点关注的异常',
        'timestamp': DateTime.now().toIso8601String(),
        'level': 'error',
        'platform': 'flutter',
        'environment': 'production',
      },
    ];
    viewModel.totalEvents.value = 1;

    await pumpAppPage(
      tester,
      Scaffold(body: SentryLogList(viewModel: viewModel)),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await advance(tester, steps: 40);

    expect(find.byTooltip('标记重要日志'), findsOneWidget);
    await tester.tap(find.byTooltip('标记重要日志'));
    await tester.pump();
    expect(viewModel.isBookmarked('bookmark-event-1'), isTrue);
    expect(find.byTooltip('取消标记重要日志'), findsOneWidget);

    await tester.tap(find.byTooltip('取消标记重要日志'));
    await tester.pump();
    expect(viewModel.isBookmarked('bookmark-event-1'), isFalse);
    expect(viewModel.events, isNotEmpty);
    expect(tester.takeException(), isNull);
  });
}
