import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/aliyun_ddns_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/settings/components/aliyun_settings_tab.dart';

import 'helpers/page_golden.dart';

void main() {
  tearDown(() async {
    await GetIt.instance.reset();
  });

  testWidgets('阿里云设置页的 Obx 均有实际响应式依赖', (tester) async {
    SharedPreferences.setMockInitialValues({});
    registerPageServices();
    GetIt.instance.unregister<NodeSettingsService>();
    GetIt.instance.registerSingleton<NodeSettingsService>(_ReadyNodeService());
    GetIt.instance.registerSingleton<AliyunDdnsService>(_ReadyAliyunService());

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 900),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: AliyunSettingsTab()),
          );
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('阿里云数据节点'), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _ReadyAliyunService extends AliyunDdnsService {
  @override
  Future<void> ensureInitialized() async {}
}

class _ReadyNodeService extends NodeSettingsService {
  @override
  Future<void> init({bool startLocalServer = true}) async {}
}
