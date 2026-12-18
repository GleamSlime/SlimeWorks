import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/task_dock.dart';
import 'package:slime_works/core/feedback/task_dock_route_observer.dart';

void main() {
  group('taskDockVisibleForLocation', () {
    test('只在书库及其子页面显示任务坞', () {
      expect(taskDockVisibleForLocation('/collection/library'), isTrue);
      expect(taskDockVisibleForLocation('/collection/library/search'), isTrue);
      expect(taskDockVisibleForLocation('/collection/library/tags'), isTrue);
      expect(
        taskDockVisibleForLocation('/collection/library/book-detail'),
        isTrue,
      );
      expect(taskDockVisibleForLocation('/collection/library/cached'), isTrue);
      expect(taskDockVisibleForLocation('/novel-library'), isTrue);
    });

    test('其他页面隐藏任务坞，不影响全局底栏既有隐藏规则', () {
      expect(taskDockVisibleForLocation('/dashboard'), isFalse);
      expect(taskDockVisibleForLocation('/music'), isFalse);
      expect(taskDockVisibleForLocation('/markdown/document'), isFalse);
      expect(taskDockVisibleForLocation('/manga/read/comic-1/2'), isFalse);
      expect(taskDockVisibleForLocation('/novel-reader'), isFalse);
      expect(taskDockVisibleForLocation(''), isFalse);

      // 既有底栏隐藏规则不变：阅读器、音乐、文档仍隐藏底栏。
      expect(shellFullscreenRouteForLocation('/manga/read/comic-1/2'), isTrue);
      expect(shellFullscreenRouteForLocation('/novel-reader/book-1'), isTrue);
      expect(shellFullscreenRouteForLocation('/music'), isTrue);
      expect(shellFullscreenRouteForLocation('/markdown/document'), isTrue);
      expect(shellFullscreenRouteForLocation('/dashboard'), isFalse);
    });
  });

  testWidgets('非书库页面隐藏，进入书库显示，离开时播放退场动画后移除', (tester) async {
    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'parse-route',
        title: '后台任务',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '处理中',
        progress: 0.5,
      ),
    );
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(body: Text('dashboard')),
        ),
        GoRoute(
          path: '/music',
          builder: (_, _) => const Scaffold(body: Text('music')),
        ),
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('library')),
        ),
      ],
    );
    addTearDown(() {
      router.dispose();
      tasks.dispose();
      feedback.dispose();
    });

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => Stack(
          fit: StackFit.expand,
          children: [
            child ?? const SizedBox.shrink(),
            TaskDock(center: tasks, router: router),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    router.go('/collection/library');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    // 离开书库先进入退场动画，不能立即从树里消失。
    router.go('/dashboard');
    await tester.pump();
    expect(find.byKey(const ValueKey('task-dock-visible')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-visible')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    router.go('/collection/library');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    router.go('/music');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);
  });

  testWidgets('书库上根 Navigator 推入阅读器时隐藏，返回后恢复', (tester) async {
    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'parse-root',
        title: '后台任务',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '处理中',
        progress: 0.5,
      ),
    );
    final rootNavigator = GlobalKey<NavigatorState>();
    final observer = TaskDockRouteObserver();
    final router = GoRouter(
      navigatorKey: rootNavigator,
      observers: [observer],
      initialLocation: '/collection/library',
      routes: [
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('library')),
        ),
      ],
    );
    addTearDown(() {
      router.dispose();
      tasks.dispose();
      feedback.dispose();
    });

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => Stack(
          fit: StackFit.expand,
          children: [
            child ?? const SizedBox.shrink(),
            TaskDock(center: tasks, router: router, routeObserver: observer),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('unnamed page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('unnamed page'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);
    rootNavigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/novel-reader'),
        builder: (_) => const Scaffold(body: Text('root novel reader')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('root novel reader'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('ordinary page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('ordinary page'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);
    rootNavigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/manga/read/comic-1/2'),
        builder: (_) => const Scaffold(body: Text('root manga reader')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('root manga reader'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    rootNavigator.currentState!.popUntil((route) => route.isFirst);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);
  });

  testWidgets('根 Navigator 更换后不继承旧阅读器状态', (tester) async {
    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'parse-root-replace',
        title: '后台任务',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        progress: 0.5,
      ),
    );
    final observer = TaskDockRouteObserver();
    final firstRoot = GlobalKey<NavigatorState>();
    final firstRouter = GoRouter(
      navigatorKey: firstRoot,
      observers: [observer],
      initialLocation: '/collection/library',
      routes: [
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('first')),
        ),
      ],
    );
    addTearDown(() {
      firstRouter.dispose();
      tasks.dispose();
      feedback.dispose();
    });

    Widget app(GoRouter router) => MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          child ?? const SizedBox.shrink(),
          TaskDock(center: tasks, router: router, routeObserver: observer),
        ],
      ),
    );

    await tester.pumpWidget(app(firstRouter));
    firstRoot.currentState!.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/novel-reader'),
        builder: (_) => const Scaffold(body: Text('old reader')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    final secondRoot = GlobalKey<NavigatorState>();
    final secondRouter = GoRouter(
      navigatorKey: secondRoot,
      observers: [observer],
      initialLocation: '/collection/library',
      routes: [
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('second')),
        ),
      ],
    );
    addTearDown(secondRouter.dispose);

    await tester.pumpWidget(app(secondRouter));
    await tester.pump();
    expect(find.text('second'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);
  });
}
