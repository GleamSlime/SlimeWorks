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
import 'package:slime_works/pages/sentry_log/sentry_log_screen.dart';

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
}
