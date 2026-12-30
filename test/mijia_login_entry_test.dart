import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/mijia/mijia_screen.dart';
import 'package:slime_works/pages/mijia/mijia_stats_screen.dart';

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
    expect(find.textContaining('推荐扫码登录'), findsOneWidget);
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

  testWidgets('米家单页页签：设备/统计/日志切换，统计页签可直达', (tester) async {
    mijia.loggedIn.value = true;
    mijia.username.value = 'tester@example.com';
    mijia.lastResult.value = '抓取成功: 1 台设备';
    registerPageServices();
    GetIt.instance<DesktopScreenProvider>().isMobile.value = true;

    await pumpAppPage(
      tester,
      const MijiaScreen(),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await advance(tester);
    addTearDown(() => unmountPage(tester));

    expect(find.text('设备'), findsWidgets);
    expect(find.text('统计'), findsOneWidget);
    expect(find.text('日志'), findsOneWidget);

    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    expect(find.text('抓取日志'), findsOneWidget);

    // 米家顶栏页签悬停与选中高亮几何一致。
    final Finder statsTab = find.byKey(const ValueKey('app-pill-tab-统计'));
    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(statsTab));
    await tester.pumpAndSettle();
    Rect highlightRect() => tester.getRect(
      find.descendant(of: statsTab, matching: find.byType(AnimatedContainer)),
    );
    AnimatedContainer highlightBox() => tester.widget<AnimatedContainer>(
      find.descendant(of: statsTab, matching: find.byType(AnimatedContainer)),
    );
    final Rect hoverRect = highlightRect();
    final AnimatedContainer hoverBox = highlightBox();
    final FontWeight? hoverWeight = tester
        .widget<Text>(find.descendant(of: statsTab, matching: find.text('统计')))
        .style
        ?.fontWeight;

    await tester.tap(statsTab);
    await tester.pumpAndSettle();
    expect(find.byType(MijiaStatsScreen), findsOneWidget);
    expect(highlightRect(), hoverRect);
    final AnimatedContainer selectedBox = highlightBox();
    expect(selectedBox.padding, hoverBox.padding);
    expect(
      (selectedBox.decoration! as BoxDecoration).borderRadius,
      (hoverBox.decoration! as BoxDecoration).borderRadius,
    );
    expect(
      tester
          .widget<Text>(find.descendant(of: statsTab, matching: find.text('统计')))
          .style
          ?.fontWeight,
      hoverWeight,
    );

    await unmountPage(tester);
    await pumpAppPage(
      tester,
      const MijiaScreen(initialTab: 'stats'),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await advance(tester);
    expect(find.byType(MijiaStatsScreen), findsOneWidget);
  });

  testWidgets('登录方式切换使用公共胶囊页签并可切到扫码', (tester) async {
    mijia.loggedIn.value = false;
    mijia.username.value = '';
    mijia.lastResult.value = '';
    registerPageServices();

    await pumpAppPage(
      tester,
      const MijiaScreen(),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await advance(tester);
    addTearDown(() => unmountPage(tester));

    final Finder qrTab = find.byKey(const ValueKey('app-pill-tab-扫码'));
    expect(qrTab, findsOneWidget);
    expect(find.byKey(const ValueKey('app-pill-tab-密码')), findsOneWidget);
    await tester.tap(qrTab);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('用米家 App 扫一扫授权登录'), findsOneWidget);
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

  @override
  Future<void> qrStart() async {}

  @override
  Future<void> qrPollStatus() async {}

  @override
  Future<void> qrCancel() async {}
}
