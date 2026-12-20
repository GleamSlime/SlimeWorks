import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';

import 'helpers/page_golden.dart';

void main() {
  group('底部导航显隐规则', () {
    test('四个 nav 根页显示，其余路由与二级页面统一隐藏', () {
      for (final destination in kMobileNavDestinations) {
        expect(
          mobileBottomNavVisibleForLocation(destination.location),
          isTrue,
          reason: destination.location,
        );
      }
      for (final location in <String>[
        '/dashboard/detail',
        '/collection/library/search',
        '/collection/library/book/1',
        '/collection/picture/viewer',
        '/settings/about/lab',
        '/music',
        '/markdown/document/doc-1',
        '/ledger',
        '/mijia',
        '/manga',
        '/manga/comic/123',
        '/game/library',
        '/game/detail/9',
        '/about',
        '/device-wake',
        '/novel-library',
        '/novel-reader/book-1',
        '/manga/read/comic-1/1',
      ]) {
        expect(
          mobileBottomNavVisibleForLocation(location),
          isFalse,
          reason: location,
        );
      }
    });

    test('设置从侧栏进入按二级页隐藏，其他根页仍保持显示', () {
      expect(
        mobileBottomNavVisibleForLocation(
          '/settings',
          extra: kSidebarNavigationExtra,
        ),
        isFalse,
      );
      expect(
        mobileBottomNavVisibleForLocation(
          '/dashboard',
          extra: kSidebarNavigationExtra,
        ),
        isTrue,
      );
      expect(
        mobileBottomNavVisibleForLocation(
          '/collection/library',
          extra: kSidebarNavigationExtra,
        ),
        isTrue,
      );
      expect(
        mobileBottomNavVisibleForLocation(
          '/collection/picture',
          extra: kSidebarNavigationExtra,
        ),
        isTrue,
      );
    });

    test('根页路径归一化尾斜杠，子路径仍不命中', () {
      expect(isMobileNavRootLocation('/dashboard/'), isTrue);
      expect(isMobileNavRootLocation('/settings/'), isTrue);
      expect(isMobileNavRootLocation('/settings/about'), isFalse);
      expect(isMobileNavRootLocation('/dashboard/'), isTrue);
    });
  });

  group('移动端底部导航路由显隐', () {
    testWidgets('四个根页显示，侧栏页面与二级路由隐藏', (tester) async {
      final router = await _pumpMobileShell(tester);

      for (final destination in kMobileNavDestinations) {
        router.go(destination.location);
        await tester.pumpAndSettle();
        expect(
          find.byType(MobileBottomNav),
          findsOneWidget,
          reason: destination.location,
        );
        final nav = tester.widget<MobileBottomNav>(
          find.byType(MobileBottomNav),
        );
        expect(nav.location, destination.location);
      }

      for (final location in <String>[
        '/device-wake',
        '/ledger',
        '/mijia',
        '/manga',
        '/game/library',
        '/collection/library/search',
      ]) {
        router.go(location);
        await tester.pumpAndSettle();
        expect(
          find.byType(MobileBottomNav),
          findsNothing,
          reason: location,
        );
      }

      router.go('/settings', extra: kSidebarNavigationExtra);
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);

      router.go('/dashboard');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsOneWidget);
    });

    testWidgets('GoRouter 在嵌套 Navigator 中 push 详情隐藏，返回恢复', (tester) async {
      final router = await _pumpMobileShell(
        tester,
        initialLocation: '/collection/library',
      );
      expect(find.byType(MobileBottomNav), findsOneWidget);

      final push = router.push('/collection/library/book/42');
      await tester.pumpAndSettle();
      expect(find.text('书籍详情 42'), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsNothing);

      await tester.tap(find.byKey(const ValueKey('pop-book-detail')));
      await tester.pumpAndSettle();
      await push;
      expect(find.byKey(const ValueKey('page:/collection/library')), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        tester.widget<MobileBottomNav>(find.byType(MobileBottomNav)).location,
        '/collection/library',
      );
    });

    testWidgets('嵌套 Navigator 命令式 push 详情隐藏，返回恢复', (tester) async {
      final router = await _pumpMobileShell(tester);
      expect(find.byType(MobileBottomNav), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('push-nested-detail')));
      await tester.pumpAndSettle();
      expect(find.text('嵌套详情'), findsOneWidget);
      expect(router.state.uri.path, '/dashboard');
      expect(find.byType(MobileBottomNav), findsNothing);

      await tester.tap(find.byKey(const ValueKey('pop-nested-detail')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page:/dashboard')), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        tester.widget<MobileBottomNav>(find.byType(MobileBottomNav)).location,
        '/dashboard',
      );
    });

    testWidgets('根 Navigator 命令式 push 详情隐藏，返回恢复', (tester) async {
      final router = await _pumpMobileShell(tester, withRootObserver: true);
      expect(find.byType(MobileBottomNav), findsOneWidget);

      final pageContext = tester.element(
        find.byKey(const ValueKey('page:/dashboard')),
      );
      Navigator.of(pageContext, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          builder: (detailContext) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('pop-root-detail'),
                onPressed: () => Navigator.of(detailContext).pop(),
                child: const Text('根导航详情返回'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('根导航详情返回'), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsNothing);

      await tester.tap(find.byKey(const ValueKey('pop-root-detail')));
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(router.state.uri.path, '/dashboard');
    });

    testWidgets('隐藏与恢复使用过渡动画而不是硬切', (tester) async {
      final router = await _pumpMobileShell(tester);
      expect(find.byType(MobileBottomNav), findsOneWidget);

      router.go('/device-wake');
      await tester.pump();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileBottomNav),
          matching: find.byType(SizeTransition),
        ),
        findsWidgets,
      );
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);

      router.go('/dashboard');
      await tester.pump();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsOneWidget);
    });

    testWidgets('reduceMotion 下无动画但可见状态正确', (tester) async {
      final router = await _pumpMobileShell(tester, reduceMotion: true);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileBottomNav),
          matching: find.byType(SizeTransition),
        ),
        findsNothing,
      );

      router.go('/device-wake');
      await tester.pump();
      expect(find.byType(MobileBottomNav), findsNothing);
      await tester.pumpAndSettle();

      router.go('/collection/library');
      await tester.pump();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileBottomNav),
          matching: find.byType(SizeTransition),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
    });
  });
}

Future<GoRouter> _pumpMobileShell(
  WidgetTester tester, {
  String initialLocation = '/dashboard',
  bool withRootObserver = false,
  bool reduceMotion = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  Get.reset();
  registerPageServices();
  GetIt.instance<DesktopScreenProvider>().setWidth(375);
  final sidebar = SidebarController();
  Get.put<SidebarController>(sidebar, permanent: true);
  sidebar.initMobileMode();
  addTearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  final router = GoRouter(
    initialLocation: initialLocation,
    observers: withRootObserver
        ? <NavigatorObserver>[MobileNavRouteObserver()]
        : null,
    routes: AppRoutes.preserveNavigationState([
      ShellRoute(
        builder: (context, state, child) => MobileLayout(child: child),
        routes: _testRoutes(),
      ),
    ]),
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    MaterialApp.router(
      theme: ThemeData(useMaterial3: true),
      routerConfig: router,
      builder: (context, child) {
        if (!reduceMotion) return child!;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(reduceMotion: true),
          child: child!,
        );
      },
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

List<GoRoute> _testRoutes() {
  GoRoute root(String path, String label) {
    return GoRoute(
      path: path,
      builder: (context, state) => Scaffold(
        body: Center(
          child: path == '/dashboard'
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, key: ValueKey('page:$path')),
                    TextButton(
                      key: const ValueKey('push-nested-detail'),
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (detailContext) => Scaffold(
                            body: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('嵌套详情'),
                                  TextButton(
                                    key: const ValueKey('pop-nested-detail'),
                                    onPressed: () =>
                                        Navigator.of(detailContext).pop(),
                                    child: const Text('返回'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      child: const Text('打开嵌套详情'),
                    ),
                  ],
                )
              : Text(label, key: ValueKey('page:$path')),
        ),
      ),
    );
  }

  return <GoRoute>[
    root('/dashboard', '概览'),
    root('/collection/library', '书库'),
    root('/collection/picture', '媒体'),
    root('/settings', '设置'),
    root('/device-wake', '设备唤醒'),
    root('/ledger', '流水账'),
    root('/mijia', '米家'),
    root('/manga', 'Manga'),
    root('/game/library', '游戏库'),
    root('/collection/library/search', '搜索书籍'),
    GoRoute(
      path: '/collection/library/book/:bookId',
      builder: (context, state) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('书籍详情 ${state.pathParameters['bookId']}'),
              TextButton(
                key: const ValueKey('pop-book-detail'),
                onPressed: () => context.pop(),
                child: const Text('返回书库'),
              ),
            ],
          ),
        ),
      ),
    ),
  ];
}
