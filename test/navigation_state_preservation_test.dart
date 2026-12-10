import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/routes/app_routes.dart';

void main() {
  testWidgets('切换导航后返回，页面 State 与输入内容保留', (tester) async {
    late GoRouter router;
    final shell = ShellRoute(
      builder: (context, state, child) => child,
      routes: [
        GoRoute(path: '/a', builder: (context, state) => const _InputPage()),
        GoRoute(
          path: '/b',
          builder: (context, state) => const Scaffold(body: Text('B 页面')),
        ),
      ],
    );
    router = GoRouter(initialLocation: '/a', routes: AppRoutes.preserveNavigationState([shell]));
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final inputState = tester.state<_InputPageState>(find.byType(_InputPage));
    await tester.enterText(find.byType(TextField), '未提交的搜索词');

    router.go('/b');
    await tester.pumpAndSettle();
    expect(find.text('B 页面'), findsOneWidget);

    router.go('/a');
    await tester.pumpAndSettle();
    expect(find.byType(_InputPage), findsOneWidget);
    expect(tester.state<_InputPageState>(find.byType(_InputPage)), same(inputState));
    expect(find.text('未提交的搜索词'), findsOneWidget);
  });

  test('真实 typed 路由完整转入状态分支，不丢失也不复制页面', () {
    final original = $appRoutes.whereType<ShellRoute>().single;
    final transformed = AppRoutes.preserveNavigationState($appRoutes);
    final shell = transformed.whereType<StatefulShellRoute>().single;
    final routes = shell.branches.expand((branch) => branch.routes).toSet();
    final router = GoRouter(initialLocation: '/dashboard', routes: transformed, redirect: (context, state) => null);
    addTearDown(router.dispose);
    expect(router.routeInformationProvider.value.uri.path, '/dashboard');

    expect(
      routes.map((route) => (route as GoRoute).path).toSet(),
      original.routes.map((route) => (route as GoRoute).path).toSet(),
    );
    expect(routes.length, original.routes.length);
    expect(transformed.whereType<ShellRoute>(), isEmpty);

    for (final route in routes.whereType<GoRoute>()) {
      final location = route.path.replaceAll(RegExp(r':[^/]+'), '1');
      final match = router.configuration.findMatch(Uri.parse(location));
      expect(match.isError, isFalse, reason: '无法解析 $location');
      expect(
        match.routes.whereType<GoRoute>().map((r) => r.path),
        contains(route.path),
        reason: '$location 未命中原始声明 ${route.path}',
      );
    }
  });

  testWidgets('底部设置 tab 覆盖侧栏来源，恢复底栏归属', (tester) async {
    late GoRouter router;
    final shell = ShellRoute(
      builder: (context, state, child) => child,
      routes: [
        GoRoute(path: '/dashboard', builder: (context, state) => const Text('概览')),
        GoRoute(path: '/settings', builder: (context, state) => const Text('设置')),
      ],
    );
    router = GoRouter(
      initialLocation: '/dashboard',
      routes: AppRoutes.preserveNavigationState([shell]),
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.go('/settings', extra: kSidebarNavigationExtra);
    await tester.pumpAndSettle();
    router.go('/dashboard');
    await tester.pumpAndSettle();

    final context = tester.element(find.text('概览'));
    navigateMobileTab(context, 3, router: router);
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
    expect(router.state.extra, kMobileTabNavigationExtra);
    expect(
      mobileBottomNavVisibleForLocation(
        router.state.uri.path,
        extra: router.state.extra,
      ),
      isTrue,
    );
  });

  testWidgets('push 到同级模块页面后仍可返回来源页', (tester) async {
    late GoRouter router;
    final shell = ShellRoute(
      builder: (context, state, child) => child,
      routes: [
        GoRoute(path: '/manga', builder: (context, state) => const Text('漫画首页')),
        GoRoute(path: '/manga/downloads', builder: (context, state) => const Text('下载管理')),
      ],
    );
    router = GoRouter(initialLocation: '/manga', routes: AppRoutes.preserveNavigationState([shell]));
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.push('/manga/downloads');
    await tester.pumpAndSettle();

    expect(find.text('下载管理'), findsOneWidget);
    expect(router.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('漫画首页'), findsOneWidget);
  });

  testWidgets('push 到参数化详情后仍可返回来源页', (tester) async {
    late GoRouter router;
    final shell = ShellRoute(
      builder: (context, state, child) => child,
      routes: [
        GoRoute(path: '/manga', builder: (context, state) => const Text('漫画首页')),
        GoRoute(path: '/manga/comic/:id', builder: (context, state) => const Text('漫画详情')),
      ],
    );
    router = GoRouter(initialLocation: '/manga', routes: AppRoutes.preserveNavigationState([shell]));
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.push('/manga/comic/1');
    await tester.pumpAndSettle();

    expect(find.text('漫画详情'), findsOneWidget);
    expect(router.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('漫画首页'), findsOneWidget);
  });
}

class _InputPage extends StatefulWidget {
  const _InputPage();

  @override
  State<_InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<_InputPage> {
  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: TextField());
  }
}
