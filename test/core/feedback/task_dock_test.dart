import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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

  testWidgets('失败任务显示重试动作并回调，失败记录保留', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var retried = 0;
    center.upsert(
      AppTask(
        id: 'manga-1',
        title: '测试漫画 · 第1话',
        kind: AppTaskKind.download,
        status: AppTaskStatus.failed,
        detail: '下载失败，可在下载管理中重试',
        canRetry: true,
        onRetry: () => retried++,
      ),
    );

    await tester.pumpWidget(_app(center));
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await tester.pumpAndSettle();

    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(retried, 1);
    expect(center.visibleTasks.single.status, AppTaskStatus.failed);
    await drainTimers(tester);
  });

  testWidgets('hover 展开、点击固定后移出仍保持，逐文件明细支持单文件取消', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var cancelled = <String>[];
    center.upsert(
      AppTask(
        id: 'compression-dir1',
        title: '压缩 · 媒体',
        kind: AppTaskKind.processing,
        status: AppTaskStatus.running,
        detail: '运行 1 · 排队 0 · 预计剩余 00:30',
        progress: 0.42,
        doneItems: 0,
        totalItems: 2,
        canCancel: true,
        autoRemove: false,
        items: [
          AppTaskItem(
            id: 'job1',
            title: 'movie.mp4',
            detail: '42% · 已用 00:10 · 预计剩余 00:30',
            progress: 0.42,
            canCancel: true,
            onCancel: () => cancelled.add('job1'),
          ),
        ],
      ),
    );

    await tester.pumpWidget(_app(center));
    expect(find.text('任务中心'), findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    final trigger = find.byKey(const ValueKey('task-dock-trigger'));
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
    }

    // hover 展开并显示逐文件进度
    await gesture.moveTo(tester.getCenter(trigger));
    await settle();
    expect(find.text('任务中心'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-item-job1')), findsOneWidget);
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.text('42% · 已用 00:10 · 预计剩余 00:30'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('task-item-job1')),
        matching: find.text('取消'),
      ),
    );
    expect(cancelled, ['job1']);

    // 点击触发条固定后，鼠标移出仍保持展开
    await tester.tap(trigger);
    await settle();
    await gesture.moveTo(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    expect(find.text('任务中心'), findsOneWidget);

    // 再次点击取消固定，鼠标移出后面板收起
    await gesture.moveTo(tester.getCenter(trigger));
    await settle();
    await tester.tap(trigger);
    await settle();
    await gesture.moveTo(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    expect(find.text('任务中心'), findsNothing);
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
