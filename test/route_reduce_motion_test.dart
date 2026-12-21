import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';

void main() {
  testWidgets('减弱动态效果时页面转场不使用缩放', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 200),
      value: 0.5,
    );
    addTearDown(controller.dispose);

    Future<void> pump({required bool reduceMotion}) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(reduceMotion: reduceMotion),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) => AppRoutes.defaultTransitionsBuilder(
                context,
                controller,
                kAlwaysDismissedAnimation,
                const Text('page'),
              ),
            ),
          ),
        ),
      );
    }

    await pump(reduceMotion: false);
    expect(find.byType(Transform), findsOneWidget);
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(FadeTransition), findsOneWidget);

    await pump(reduceMotion: true);
    expect(find.byType(Transform), findsNothing);
    expect(find.byType(FadeTransition), findsOneWidget);
    expect(find.text('page'), findsOneWidget);

    controller.value = 1;
    await pump(reduceMotion: false);
    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('底部 tab 切换不使用页面转场，普通导航保留原动画', (tester) async {
    final pages = <String, Page<dynamic>>{};
    late GoRouter router;

    Page<dynamic> buildPage(
      BuildContext context,
      GoRouterState state,
      String label,
    ) {
      final page = AppRoutes.buildPage(context, state, Text(label));
      pages[state.uri.path] = page;
      return page;
    }

    router = GoRouter(
      initialLocation: '/a',
      routes: [
        ShellRoute(
          builder: (context, state, child) => child,
          routes: [
            GoRoute(
              path: '/a',
              pageBuilder: (context, state) => buildPage(context, state, 'A'),
            ),
            GoRoute(
              path: '/b',
              pageBuilder: (context, state) => buildPage(context, state, 'B'),
            ),
            GoRoute(
              path: '/c',
              pageBuilder: (context, state) => buildPage(context, state, 'C'),
            ),
            GoRoute(
              path: '/detail',
              pageBuilder: (context, state) => buildPage(context, state, '详情'),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    router.go('/b', extra: kMobileTabNavigationExtra);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('A'), findsNothing);
    expect(find.text('B'), findsOneWidget);
    await tester.pumpAndSettle();
    final tabPage = pages['/b']!;
    expect(tabPage, isA<NoTransitionPage<dynamic>>());

    router.go('/c');
    await tester.pumpAndSettle();
    expect(pages['/c']!, isNot(isA<NoTransitionPage<dynamic>>()));

    router.push('/detail');
    await tester.pumpAndSettle();
    expect(pages['/detail']!, isNot(isA<NoTransitionPage<dynamic>>()));
  });

  testWidgets('iOS 的 tab 页也优先使用无动画 Page', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    late GoRouter router;
    final pages = <Page<dynamic>>[];
    router = GoRouter(
      initialLocation: '/a',
      routes: [
        GoRoute(
          path: '/a',
          pageBuilder: (context, state) {
            final page = AppRoutes.buildPage(context, state, const Text('A'));
            pages.add(page);
            return page;
          },
        ),
        GoRoute(
          path: '/b',
          pageBuilder: (context, state) {
            final page = AppRoutes.buildPage(context, state, const Text('B'));
            pages.add(page);
            return page;
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    router.go('/b', extra: kMobileTabNavigationExtra);
    await tester.pumpAndSettle();
    expect(pages.last, isA<NoTransitionPage<dynamic>>());
  });

  test('液态玻璃导航保持原生紧凑尺寸，不回退到降级字号', () {
    expect(NativeGlass.tabBarIconSize, 10);
    expect(NativeGlass.tabBarLabelFontSize, 9);
    expect(NativeGlass.tabBarIconSize, lessThan(AppTheme.metrics.iconSize20));
    expect(NativeGlass.tabBarLabelFontSize, lessThan(AppTheme.metrics.fontSize12));
  });

  test('fadeUp 退场使用 slow 的相邻低档 base', () {
    final route = AppPageTransitions.fadeUp(
      const SizedBox(),
      settings: const RouteSettings(name: '/test'),
    );

    expect(route.transitionDuration, AppMotion.slow);
    expect(route.reverseTransitionDuration, AppMotion.base);
  });
}
