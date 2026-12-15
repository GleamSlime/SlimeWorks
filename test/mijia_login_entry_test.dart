import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/mijia/mijia_screen.dart';

import 'helpers/page_golden.dart';

void main() {
  late _FakeMijiaService mijia;

  setUp(() async {
    Get.reset();
    await GetIt.instance.reset();
    mijia = _FakeMijiaService();
    GetIt.instance.registerSingleton<MijiaService>(mijia);
    GetIt.instance.registerSingleton<NodeSettingsService>(NodeSettingsService());
  });

  tearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  testWidgets('状态仍为已登录但最近结果是令牌过期时，仍显示重新登录入口', (
    tester,
  ) async {
    mijia.loggedIn.value = true;
    mijia.username.value = 'tester@example.com';
    mijia.lastResult.value = 'SERVICETOKEN_EXPIRED';

    await pumpAppPage(
      tester,
      const MijiaScreen(),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await advance(tester);
    addTearDown(() => unmountPage(tester));

    expect(find.text('重新登录小米云'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
  });

  testWidgets('正常已登录且无过期提示时，不显示登录卡', (tester) async {
    mijia.loggedIn.value = true;
    mijia.username.value = 'tester@example.com';
    mijia.lastResult.value = '抓取成功: 1 台设备';

    await pumpAppPage(
      tester,
      const MijiaScreen(),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await advance(tester);
    addTearDown(() => unmountPage(tester));

    expect(find.text('登录小米云'), findsNothing);
    expect(find.text('重新登录小米云'), findsNothing);
    expect(find.text('采集配置'), findsOneWidget);
  });
}

class _FakeMijiaService extends MijiaService {
  @override
  bool get isLocal => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> refreshStatus({bool throwOnError = false}) async {}

  @override
  Future<void> refreshOverviews({bool throwOnError = false}) async {}

  @override
  Future<void> refreshLogs({bool throwOnError = false}) async {}
}
