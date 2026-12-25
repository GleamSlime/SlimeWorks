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
    test('除沉浸阅读/全屏查看器外，所有普通页面均显示任务坞', () {
      expect(taskDockVisibleForLocation('/collection/library'), isTrue);
      expect(taskDockVisibleForLocation('/collection/library/search'), isTrue);
      expect(taskDockVisibleForLocation('/collection/library/cached'), isTrue);
      expect(taskDockVisibleForLocation('/novel-library'), isTrue);
      expect(taskDockVisibleForLocation('/dashboard'), isTrue);
      expect(taskDockVisibleForLocation('/collection/picture'), isTrue);
      expect(taskDockVisibleForLocation('/music'), isTrue);
      expect(taskDockVisibleForLocation('/markdown/document'), isTrue);
    });

    test('沉浸阅读器与全屏查看器隐藏任务坞，不影响全局底栏既有隐藏规则', () {
      expect(taskDockVisibleForLocation('/novel-reader'), isFalse);
      expect(taskDockVisibleForLocation('/novel-reader/book-1'), isFalse);
      expect(taskDockVisibleForLocation('/manga/read/comic-1/2'), isFalse);
      expect(taskDockVisibleForLocation('/media-viewer'), isFalse);
      expect(taskDockVisibleForLocation('/manga-image-viewer'), isFalse);
      expect(taskDockVisibleForLocation(''), isFalse);

      // 既有底栏隐藏规则不变：阅读器、音乐、文档仍隐藏底栏。
      expect(shellFullscreenRouteForLocation('/manga/read/comic-1/2'), isTrue);
      expect(shellFullscreenRouteForLocation('/novel-reader/book-1'), isTrue);
      expect(shellFullscreenRouteForLocation('/music'), isTrue);
      expect(shellFullscreenRouteForLocation('/markdown/document'), isTrue);
      expect(shellFullscreenRouteForLocation('/dashboard'), isFalse);
    });

    test('书库路由判定只匹配书库前缀', () {
      expect(isLibraryRouteForTaskDock('/collection/library'), isTrue);
      expect(isLibraryRouteForTaskDock('/collection/library/search'), isTrue);
      expect(isLibraryRouteForTaskDock('/novel-library'), isTrue);
      expect(isLibraryRouteForTaskDock('/collection/picture'), isFalse);
      expect(isLibraryRouteForTaskDock('/dashboard'), isFalse);
    });
  });

  testWidgets('普通任务在其他页面正常显示，进入沉浸阅读器再隐藏并恢复', (tester) async {
    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'subtitle-task',
        title: '识别字幕',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.running,
        detail: '处理中',
        progress: 0.5,
      ),
    );
    final router = GoRouter(
      initialLocation: '/collection/picture',
      routes: [
        GoRoute(
          path: '/collection/picture',
          builder: (_, _) => const Scaffold(body: Text('picture')),
        ),
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(body: Text('dashboard')),
        ),
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('library')),
        ),
        GoRoute(
          path: '/novel-reader/book-1',
          builder: (_, _) => const Scaffold(body: Text('reader')),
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
    await tester.pump(const Duration(milliseconds: 300));
    // 媒体库页直接可见任务坞，不需要切到书库。
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    router.go('/dashboard');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    router.go('/collection/library');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    // 沉浸阅读路由才隐藏任务坞。
    router.go('/novel-reader/book-1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-visible')), findsNothing);
  });

  testWidgets('书库专属任务只在书库显示，其他页面过滤且不占计数', (tester) async {
    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'library-parse',
        title: '书库 AI 解析',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '解析中',
        progress: 0.4,
        libraryOnly: true,
        autoRemove: false,
      ),
    );
    final router = GoRouter(
      initialLocation: '/collection/library',
      routes: [
        GoRoute(
          path: '/collection/library',
          builder: (_, _) => const Scaffold(body: Text('library')),
        ),
        GoRoute(
          path: '/collection/picture',
          builder: (_, _) => const Scaffold(body: Text('picture')),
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
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    // 离开书库后书库专属任务被过滤，没有其他任务时任务坞整体隐藏。
    router.go('/collection/picture');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-visible')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    // 其他页面新建普通任务后立即显示，且计数只统计当前页面可见任务。
    tasks.upsert(
      const AppTask(
        id: 'subtitle-2',
        title: '识别字幕',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.running,
        detail: '处理中',
        progress: 0.2,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);
    expect(find.text('0/1'), findsOneWidget);

    // 回到书库后两个任务都可见，计数包含书库专属任务。
    router.go('/collection/library');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('0/2'), findsOneWidget);
  });

  testWidgets('书库上根 Navigator 推入沉浸路由时隐藏，普通路由与返回后恢复', (tester) async {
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

    // 普通根路由（含无名字的详情页）不再隐藏任务坞。
    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('unnamed page')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('unnamed page'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);
    rootNavigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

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
    rootNavigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    rootNavigator.currentState!.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/media-viewer'),
        builder: (_) => const Scaffold(body: Text('media viewer')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('media viewer'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);
    rootNavigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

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
