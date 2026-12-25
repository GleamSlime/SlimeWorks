import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/page_state_lifecycle.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('冷启动恢复路由和滚动位置，回前台清除存活进程快照', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/b',
        scrollOffsets: const {'/b#main': 260},
        savedAt: DateTime.now(),
      ),
    );
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const _ScrollPage(label: 'A')),
        GoRoute(path: '/b', builder: (_, _) => const _ScrollPage(label: 'B')),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/b');
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(scrollable.position.pixels, closeTo(260, 1));
    final lifecycle = tester.state<PageStateLifecycleState>(
      find.byType(PageStateLifecycle),
    );
    expect(lifecycle.consumeFiltersForPage('b'), isTrue);
    expect(lifecycle.consumeFiltersForPage('b'), isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(await restoration.read(), isNotNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(await restoration.read(), isNull);
  });

  testWidgets('冷启动不恢复需要 extra 的阅读器路由', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(location: '/novel-reader', savedAt: DateTime.now()),
    );
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/novel-reader', builder: (_, _) => const SizedBox()),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/dashboard');
    expect(await restoration.read(), isNull);
  });

  testWidgets('停留在需要 extra 的阅读器页面时后台快照不被覆盖', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(location: '/b', savedAt: DateTime.now()),
    );
    final router = GoRouter(
      initialLocation: '/novel-reader',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/b', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/novel-reader', builder: (_, _) => const SizedBox()),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect((await restoration.read())?.location, '/b');
  });

  testWidgets('旧路由实例销毁不会误删当前路由的筛选 provider', (tester) async {
    final restoration = PageStateRestoration();
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        GoRoute(path: '/a', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/b', builder: (_, _) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    final lifecycle = tester.state<PageStateLifecycleState>(
      find.byType(PageStateLifecycle),
    );
    final oldRegistration = lifecycle.registerFilters(
      'ledger_records',
      () => {'sort': 'a'},
    );

    router.go('/b');
    await tester.pumpAndSettle();
    final currentRegistration = lifecycle.registerFilters(
      'ledger_records',
      () => {'sort': 'b'},
    );
    lifecycle.unregisterFilters(oldRegistration);
    await lifecycle.saveSnapshot();
    expect(
      (await restoration.read())?.filters,
      {'ledger_records.sort': 'b'},
    );

    lifecycle.unregisterFilters(currentRegistration);
    await lifecycle.saveSnapshot();
    expect((await restoration.read())?.filters, isEmpty);
  });

  testWidgets('内存滚动位置最多保留四十项，回前台后清空', (tester) async {
    final restoration = PageStateRestoration();
    final router = GoRouter(
      initialLocation: '/a',
      routes: [GoRoute(path: '/a', builder: (_, _) => const SizedBox())],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    final lifecycle = tester.state<PageStateLifecycleState>(
      find.byType(PageStateLifecycle),
    );
    for (var i = 0; i < 41; i++) {
      lifecycle.updateScroll('scroll-$i', i.toDouble());
    }
    await lifecycle.saveSnapshot();
    var snapshot = await restoration.read();
    expect(snapshot?.scrollOffsets, hasLength(40));
    expect(snapshot?.scrollOffsets.containsKey('scroll-0'), isFalse);
    expect(snapshot?.scrollOffsets.containsKey('scroll-1'), isTrue);
    expect(snapshot?.scrollOffsets.containsKey('scroll-40'), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await lifecycle.saveSnapshot();
    snapshot = await restoration.read();
    expect(snapshot?.scrollOffsets, isEmpty);
  });

  testWidgets('inactive 短暂中断不清快照，只有真正 resumed 才清理', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(location: '/b', savedAt: DateTime.now()),
    );
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/b', builder: (_, _) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await restoration.save(
      PageStateSnapshot(location: '/b', savedAt: DateTime.now()),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(await restoration.read(), isNotNull);
  });

  testWidgets('快速后台回前台时，慢保存不能晚于清理落盘', (tester) async {
    final restoration = _BlockedFirstSaveRestoration();
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    restoration.allowSave.complete();
    await tester.pumpAndSettle();
    await tester.pump();
    await tester.pump();

    expect(await restoration.read(), isNull);
  });

  testWidgets('恢复回调执行前滚动实例销毁时不再操作旧位置', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/b',
        scrollOffsets: const {'/b#main': 300},
        savedAt: DateTime.now(),
      ),
    );
    final showList = ValueNotifier(false);
    addTearDown(showList.dispose);
    late StateSetter setLifecycleState;
    var lifecycleEnabled = true;
    final router = GoRouter(
      initialLocation: '/b',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(
          path: '/b',
          builder: (_, _) => ValueListenableBuilder<bool>(
            valueListenable: showList,
            builder: (_, visible, _) =>
                visible ? const _ScrollPage(label: 'B') : const SizedBox(),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setLifecycleState = setState;
            return PageStateLifecycle(
              router: router,
              restoration: restoration,
              enabled: lifecycleEnabled,
              isRouteSupported: (_) => true,
              child: Router.withConfig(config: router),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final lifecycle = tester.state<PageStateLifecycleState>(
      find.byType(PageStateLifecycle),
    );
    expect(lifecycle.coldStartSnapshot, isNotNull);

    // 列表出现时先关闭恢复监听，避免布局阶段立即消费这次偏移。
    lifecycleEnabled = false;
    setLifecycleState(() {});
    showList.value = true;
    await tester.pump();
    lifecycleEnabled = true;
    setLifecycleState(() {});
    await tester.pump();
    expect(lifecycle.restoredMainOffset, isNotNull);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final notificationContext = position.context.notificationContext!;
    ScrollMetricsNotification(
      metrics: position,
      context: notificationContext,
    ).dispatch(notificationContext);

    showList.value = false;
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('嵌套纵向列表不抢占主滚动恢复位置', (tester) async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/b',
        scrollOffsets: const {'/b#main': 300},
        savedAt: DateTime.now(),
      ),
    );
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const SizedBox()),
        GoRoute(path: '/b', builder: (_, _) => const _NestedScrollPage()),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: Router.withConfig(config: router),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final outer = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('outer-scroll')),
        matching: find.byType(Scrollable),
      ).first,
    );
    final inner = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(const Key('inner-scroll')),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(outer.position.pixels, closeTo(300, 1));
    expect(inner.position.pixels, 0);
  });
}

class _BlockedFirstSaveRestoration extends PageStateRestoration {
  final allowSave = Completer<void>();
  bool blocked = true;

  @override
  Future<void> save(
    PageStateSnapshot snapshot, {
    Set<String> allowedFilterKeys = const {},
  }) async {
    if (blocked) {
      blocked = false;
      await allowSave.future;
    }
    await super.save(snapshot, allowedFilterKeys: allowedFilterKeys);
  }
}

class _NestedScrollPage extends StatelessWidget {
  const _NestedScrollPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        key: const Key('outer-scroll'),
        children: [
          const SizedBox(height: 120),
          SizedBox(
            height: 220,
            child: ListView.builder(
              key: const Key('inner-scroll'),
              itemCount: 30,
              itemExtent: 50,
              itemBuilder: (context, index) => Text('inner-$index'),
            ),
          ),
          ...List.generate(
            60,
            (index) => SizedBox(height: 60, child: Text('outer-$index')),
          ),
        ],
      ),
    );
  }
}

class _ScrollPage extends StatelessWidget {
  const _ScrollPage({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView.builder(
        itemCount: 100,
        itemExtent: 60,
        itemBuilder: (context, index) => Text('$label-$index'),
      ),
    );
  }
}
