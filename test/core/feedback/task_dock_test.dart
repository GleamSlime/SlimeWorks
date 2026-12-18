import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/task_dock.dart';
import 'package:slime_works/core/routes/app_routes.dart' show navigatorKey;

void main() {
  late FeedbackCenter feedback;
  late TaskCenter center;

  setUp(() {
    feedback = FeedbackCenter();
    center = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
  });

  Future<void> drainTimers(WidgetTester tester) async {
    await tester.pump(const Duration(hours: 1));
    center.dispose();
    feedback.dispose();
  }

  testWidgets('缩略计数包含失败，展开后失败记录保留并可移除', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    center.upsert(_task('a', AppTaskStatus.done));
    center.upsert(_task('b', AppTaskStatus.failed));

    await tester.pumpWidget(_app(center));
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('任务已结束 · 有待处理失败'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await tester.pumpAndSettle();
    expect(find.text('失败项已保留，可查看日志后处理'), findsOneWidget);
    expect(find.text('任务 A'), findsOneWidget);
    expect(find.text('任务 B'), findsOneWidget);

    await tester.tap(find.text('移除').last);
    await tester.pumpAndSettle();
    expect(center.visibleTasks.single.id, 'a');
    expect(find.text('任务 B'), findsNothing);
    await drainTimers(tester);
  });

  testWidgets('根 Stack 中的任务坞通过根 Navigator 打开 Sheet', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    center.upsert(_task('root', AppTaskStatus.running, indeterminate: true));

    await tester.pumpWidget(
      _app(center, useRootNavigatorKey: true, dockOutsideNavigator: true),
    );
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('app-sheet-handle')), findsOneWidget);
    navigatorKey.currentState?.pop();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    center.remove('root');
    await drainTimers(tester);
  });

  testWidgets('暂停中的任务显示继续按钮并回调任务动作', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var toggled = 0;
    final task = AppTask(
      id: 'novel-import',
      title: 'AI 解析已暂停',
      kind: AppTaskKind.scan,
      status: AppTaskStatus.paused,
      detail: '1/4 本 · 样本 2/6',
      progress: 0.25,
      autoRemove: false,
      onTogglePause: () => toggled++,
    );
    center.upsert(task);

    await tester.pumpWidget(_app(center));
    // paused 仍属于未结束任务：完成组数为 0/1，不能按 1/1 断言。
    expect(find.text('0/1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('已暂停'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('task-toggle-pause-novel-import')),
    );
    expect(toggled, 1);

    center.upsert(task.copyWith(status: AppTaskStatus.running));
    await tester.pump();
    expect(find.text('暂停'), findsOneWidget);
    await drainTimers(tester);
  });

  testWidgets('窄屏任务坞避开底部导航并保留安全区', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);
    center.upsert(_task('mobile', AppTaskStatus.running, indeterminate: true));

    await tester.pumpWidget(_app(center));
    final rect = tester.getRect(
      find.byKey(const ValueKey('task-dock-trigger')),
    );
    // 底部主导航高 56，安全区 34；任务坞底边应留在二者之上。
    expect(rect.bottom, lessThanOrEqualTo(812 - 34 - 56));
    await drainTimers(tester);
  });

  testWidgets('弹窗打开后关闭仍保留任务坞固定展开状态', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final feedback = FeedbackCenter();
    FeedbackStore.overrideForTest(feedback);
    addTearDown(() {
      FeedbackStore.overrideForTest(null);
      feedback.dispose();
    });
    center.upsert(_task('pinned', AppTaskStatus.running, indeterminate: true));

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: FeedbackPortal(
          taskCenter: center,
          child: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('任务中心'), findsOneWidget);

    feedback.setModalOpen(true);
    await tester.pump();
    expect(find.text('任务中心'), findsNothing);

    feedback.setModalOpen(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('任务中心'), findsOneWidget);
    await drainTimers(tester);
  });

  testWidgets('窄屏点击任务胶囊打开底部 Sheet，取消动作传给适配器', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? cancelled;
    center.upsert(
      _task('a', AppTaskStatus.running, canCancel: true, indeterminate: true),
    );

    await tester.pumpWidget(_app(center, onCancel: (id) => cancelled = id));
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('app-sheet-handle')), findsOneWidget);
    expect(find.text('任务详情'), findsOneWidget);
    await tester.tap(find.text('取消'));
    expect(cancelled, 'a');
    await tester.tap(find.text('完成'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    center.remove('a');
    await drainTimers(tester);
  });
}

AppTask _task(
  String id,
  AppTaskStatus status, {
  bool canCancel = false,
  bool indeterminate = false,
}) {
  return AppTask(
    id: id,
    title: '任务 ${id.toUpperCase()}',
    kind: AppTaskKind.speech,
    status: status,
    canCancel: canCancel,
    indeterminate: indeterminate,
    detail: status == AppTaskStatus.failed ? '识别失败，可查看日志后重试' : null,
  );
}

Widget _app(
  TaskCenter center, {
  ValueChanged<String>? onCancel,
  bool useRootNavigatorKey = false,
  bool dockOutsideNavigator = false,
}) {
  final dock = TaskDock(center: center, onCancel: onCancel);
  return MaterialApp(
    navigatorKey: useRootNavigatorKey ? navigatorKey : null,
    builder: dockOutsideNavigator
        ? (context, child) =>
              Stack(children: [child ?? const SizedBox.shrink(), dock])
        : null,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: dockOutsideNavigator
          ? const SizedBox.expand()
          : Stack(children: [dock]),
    ),
  );
}
