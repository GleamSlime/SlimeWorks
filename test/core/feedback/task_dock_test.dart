import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/task_center.dart';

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

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('最小态显示圆形空心进度环与居中 N/N，点击进入列表态', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    center.upsert(_task('a', AppTaskStatus.done));
    center.upsert(_task('b', AppTaskStatus.failed));

    await tester.pumpWidget(_app(center));
    await settle(tester);

    final trigger = find.byKey(const ValueKey('task-dock-trigger'));
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('task-dock-progress-ring')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('task-dock-count')), findsOneWidget);
    expect(find.text('2/2'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-peek')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    final minimalSize = tester.getSize(trigger);
    expect(minimalSize.width, lessThan(80));
    expect(minimalSize.height, lessThan(80));

    await tester.tap(trigger);
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('task-dock-list-trigger')),
      findsOneWidget,
    );
    final listSizes = tester.widgetList<AnimatedSize>(
      find.ancestor(
        of: find.byKey(const ValueKey('task-dock-list')),
        matching: find.byType(AnimatedSize),
      ),
    );
    expect(listSizes, isNotEmpty);
    expect(listSizes.every((size) => size.clipBehavior == Clip.none), isTrue);
    expect(find.text('任务中心'), findsOneWidget);
    expect(find.text('失败项已保留，可查看日志后处理'), findsOneWidget);
    expect(find.text('任务 A'), findsOneWidget);
    expect(find.text('任务 B'), findsOneWidget);

    await tester.tap(find.text('移除').last);
    await settle(tester);
    expect(center.visibleTasks.single.id, 'a');
    expect(find.text('任务 B'), findsNothing);
    await drainTimers(tester);
  });

  testWidgets('桌面 hover 进入中间态，点击进入列表态，移出后列表保持', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    center.upsert(_task('hover', AppTaskStatus.running));

    await tester.pumpWidget(_app(center));
    await settle(tester);
    final trigger = find.byKey(const ValueKey('task-dock-trigger'));
    final minimalWidth = tester.getSize(trigger).width;
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(trigger));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final midWidth = tester.getSize(trigger).width;
    expect(midWidth, greaterThan(minimalWidth));
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-peek')), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    final peekWidth = tester.getSize(trigger).width;
    expect(peekWidth, greaterThan(midWidth));

    await tester.tap(trigger);
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('task-dock-list-trigger')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('task-dock-peek')), findsNothing);

    // 列表态固定展开，鼠标移出仍保持。
    await gesture.moveTo(const Offset(4, 4));
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);

    await tester.tap(trigger);
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsOneWidget);
    await drainTimers(tester);
  });

  testWidgets('桌面 hover 离开后延时回到最小态', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    center.upsert(_task('leave', AppTaskStatus.running));

    await tester.pumpWidget(_app(center));
    await settle(tester);
    final trigger = find.byKey(const ValueKey('task-dock-trigger'));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(trigger));
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-peek')), findsOneWidget);

    await gesture.moveTo(const Offset(4, 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('task-dock-peek')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('task-dock-peek')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsOneWidget);
    await drainTimers(tester);
  });

  testWidgets('移动端长按按住进入中间态，松手回最小态，点击进入列表态', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? cancelled;
    center.upsert(
      _task('mobile', AppTaskStatus.running, canCancel: true, indeterminate: true),
    );

    await tester.pumpWidget(_app(center, onCancel: (id) => cancelled = id));
    await settle(tester);
    final trigger = find.byKey(const ValueKey('task-dock-trigger'));

    final gesture = await tester.startGesture(tester.getCenter(trigger));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('task-dock-peek')), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    await gesture.up();
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsOneWidget);
    expect(find.byKey(const ValueKey('task-dock-peek')), findsNothing);

    await tester.tap(trigger);
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);
    expect(find.text('任务中心'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-sheet-handle')), findsNothing);
    await tester.tap(find.text('取消'));
    expect(cancelled, 'mobile');

    await tester.tap(trigger);
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    expect(find.byKey(const ValueKey('task-dock-minimal')), findsOneWidget);
    await drainTimers(tester);
  });

  testWidgets('暂停中的任务显示继续按钮并回调任务动作', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await settle(tester);
    // paused 仍属于未结束任务：完成组数为 0/1，不能按 1/1 断言。
    expect(find.text('0/1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await settle(tester);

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
    addTearDown(tester.view.reset);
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
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await settle(tester);

    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(retried, 1);
    expect(center.visibleTasks.single.status, AppTaskStatus.failed);
    await drainTimers(tester);
  });

  testWidgets('列表态逐文件明细支持单文件取消', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await settle(tester);
    expect(find.text('任务中心'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await settle(tester);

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
    await drainTimers(tester);
  });

  testWidgets('窄屏任务坞避开底部导航并保留安全区', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);
    center.upsert(_task('mobile', AppTaskStatus.running, indeterminate: true));

    await tester.pumpWidget(_app(center));
    await settle(tester);
    final rect = tester.getRect(find.byKey(const ValueKey('task-dock-trigger')));
    // 底部主导航高 56，安全区 34；任务坞底边应留在二者之上。
    expect(rect.bottom, lessThanOrEqualTo(812 - 34 - 56));
    await drainTimers(tester);
  });

  testWidgets('弹窗打开后关闭仍保留任务坞固定展开状态', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    FeedbackStore.overrideForTest(feedback);
    addTearDown(() => FeedbackStore.overrideForTest(null));
    center.upsert(_task('pinned', AppTaskStatus.running, indeterminate: true));

    await tester.pumpWidget(_app(center));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('task-dock-trigger')));
    await settle(tester);
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);
    expect(find.text('任务中心'), findsOneWidget);

    feedback.setModalOpen(true);
    await tester.pump();
    expect(find.byKey(const ValueKey('task-dock-list')), findsNothing);
    expect(find.text('任务中心'), findsNothing);

    feedback.setModalOpen(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const ValueKey('task-dock-list')), findsOneWidget);
    expect(find.text('任务中心'), findsOneWidget);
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
}) {
  final router = GoRouter(
    initialLocation: '/collection/library',
    routes: [
      GoRoute(
        path: '/collection/library',
        builder: (_, _) => const Scaffold(body: SizedBox.expand()),
      ),
      GoRoute(
        path: '/dashboard',
        builder: (_, _) => const Scaffold(body: Text('dashboard')),
      ),
    ],
  );
  addTearDown(router.dispose);
  return MaterialApp.router(
    routerConfig: router,
    builder: (context, child) => FeedbackPortal(
      taskCenter: center,
      onTaskCancel: onCancel,
      taskDockRouter: router,
      child: child ?? const SizedBox.shrink(),
    ),
  );
}
