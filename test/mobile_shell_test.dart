import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';

void main() {
  group('移动端主导航选中映射', () {
    test('四个主落点各自命中自己的 tab', () {
      expect(mobileTabIndexForLocation('/dashboard'), 0);
      expect(mobileTabIndexForLocation('/collection/library'), 1);
      expect(mobileTabIndexForLocation('/collection/picture'), 2);
      expect(mobileTabIndexForLocation('/settings'), 3);
    });

    test('模块子页跟随所属主 tab，而不是一律落回概览', () {
      expect(mobileTabIndexForLocation('/manga/comic/123'), 1);
      expect(mobileTabIndexForLocation('/novel-library'), 1);
      expect(mobileTabIndexForLocation('/music'), 2);
      expect(mobileTabIndexForLocation('/about'), 3);
    });

    test('不属于四个主分区的页面暂按概览高亮', () {
      expect(mobileTabIndexForLocation('/ledger/records'), 0);
      expect(mobileTabIndexForLocation('/game/detail/9'), 0);
    });

    test('阅读器与沉浸播放页隐藏全局底栏', () {
      expect(mobileBottomNavVisibleForLocation('/novel-reader/x'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/manga/read/x/1'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/dashboard'), isTrue);
    });

    test('只有登记过的页面可以保留页面级底栏', () {
      expect(mobilePageBottomBarAllowedForLocation('/lan-transfer'), isTrue);
      expect(mobilePageBottomBarAllowedForLocation('/ledger/records'), isFalse);
    });
  });

  testWidgets('统一外壳渲染 AppBar、页面状态条和四个 tab', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MobileChromeScaffold(
          location: '/lan-transfer',
          chrome: const ScreenChromeData(
            title: '互传',
            bottomBar: Text('附近设备'),
            bottomBarHeight: 32,
          ),
          onTabSelected: (_) {},
          child: const Text('页面正文'),
        ),
      ),
    );

    expect(find.text('互传'), findsOneWidget);
    expect(find.text('页面正文'), findsOneWidget);
    expect(find.text('附近设备'), findsOneWidget);
    expect(find.text('概览'), findsOneWidget);
    expect(find.text('书库'), findsOneWidget);
    expect(find.text('媒体'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('可返回的子页使用统一的描边返回按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MobileChromeScaffold(
                  location: '/manga/search',
                  chrome: const ScreenChromeData(title: '搜索'),
                  onTabSelected: (_) {},
                  child: const Text('搜索正文'),
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mobile-back-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('阅读器路由不挂全局底栏，正文仍在', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MobileChromeScaffold(
          location: '/manga/read/1/1',
          chrome: const ScreenChromeData(title: '阅读'),
          onTabSelected: (_) {},
          child: const Text('阅读正文'),
        ),
      ),
    );

    expect(find.text('阅读正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsNothing);
  });
}
