import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/task_dock.dart';

void main() {
  group('taskDockVisibleForLocation', () {
    test('漫画阅读器与书库阅读器隐藏任务坞', () {
      expect(taskDockVisibleForLocation('/manga/read'), isFalse);
      expect(taskDockVisibleForLocation('/manga/read/comic-1/2'), isFalse);
      expect(taskDockVisibleForLocation('/novel-reader'), isFalse);
      expect(taskDockVisibleForLocation('/novel-reader/book-1'), isFalse);
    });

    test('其他页面保持显示，不影响全局底栏既有隐藏规则', () {
      expect(taskDockVisibleForLocation('/dashboard'), isTrue);
      expect(taskDockVisibleForLocation('/collection/library'), isTrue);
      expect(taskDockVisibleForLocation('/music'), isTrue);
      expect(taskDockVisibleForLocation('/markdown/document'), isTrue);
      expect(taskDockVisibleForLocation(''), isTrue);

      // 既有底栏隐藏规则不变：阅读器、音乐、文档仍隐藏底栏。
      expect(shellFullscreenRouteForLocation('/manga/read/comic-1/2'), isTrue);
      expect(shellFullscreenRouteForLocation('/novel-reader/book-1'), isTrue);
      expect(shellFullscreenRouteForLocation('/music'), isTrue);
      expect(shellFullscreenRouteForLocation('/markdown/document'), isTrue);
      expect(shellFullscreenRouteForLocation('/dashboard'), isFalse);
    });
  });

  testWidgets('TaskDock 进入阅读器隐藏，离开后恢复', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final feedback = FeedbackCenter();
    final tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    tasks.upsert(
      const AppTask(
        id: 'parse-1',
        title: 'AI 解析中',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '1/4 本',
        progress: 0.25,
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
          path: '/novel-reader',
          builder: (_, _) => const Scaffold(body: Text('novel-reader')),
        ),
        GoRoute(
          path: '/manga/read/:comicId/:epsOrder',
          builder: (_, _) => const Scaffold(body: Text('manga-reader')),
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
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    router.go('/manga/read/c1/2');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    router.go('/novel-reader');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsNothing);

    router.go('/dashboard');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);

    router.go('/music');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('task-dock-trigger')), findsOneWidget);
  });
}
