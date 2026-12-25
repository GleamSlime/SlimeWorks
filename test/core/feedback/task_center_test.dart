import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/system_notification_service.dart';
import 'package:slime_works/core/feedback/task_center.dart';

void main() {
  late FeedbackCenter feedback;
  late TaskCenter tasks;

  setUp(() {
    feedback = FeedbackCenter();
    tasks = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
  });

  tearDown(() {
    tasks.dispose();
    feedback.dispose();
  });

  test('结束数包含失败，失败单独计数并保留', () {
    tasks.upsert(
      const AppTask(
        id: 'a',
        title: '字幕 A',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.running,
      ),
    );
    tasks.upsert(
      const AppTask(
        id: 'b',
        title: '字幕 B',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.running,
      ),
    );
    tasks.upsert(
      const AppTask(
        id: 'a',
        title: '字幕 A',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.done,
        progress: 1,
      ),
    );
    tasks.upsert(
      const AppTask(
        id: 'b',
        title: '字幕 B',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
        detail: '请检查识别引擎',
      ),
    );

    expect(tasks.totalGroups, 2);
    expect(tasks.finishedGroups, 2);
    expect(tasks.failedGroups, 1);
    expect(tasks.activeTasks, isEmpty);
    expect(tasks.visibleTasks.map((task) => task.id), ['a', 'b']);
    expect(feedback.history.first.title, '字幕 B 需要处理');
    expect(feedback.history.last.title, '字幕 A 已完成');
  });

  test('成功任务按保留期自动清理，手动移除不影响其他组', () async {
    final immediate = TaskCenter(
      feedback: feedback,
      successRetention: Duration.zero,
    );
    addTearDown(immediate.dispose);
    immediate.upsert(
      const AppTask(
        id: 'a',
        title: '成功任务',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.done,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(immediate.visibleTasks, isEmpty);

    final delayed = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(milliseconds: 20),
    );
    addTearDown(delayed.dispose);
    delayed.upsert(
      const AppTask(
        id: 'b',
        title: '稍后消失',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.done,
      ),
    );
    expect(delayed.visibleTasks.single.id, 'b');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(delayed.visibleTasks, isEmpty);

    delayed.upsert(
      const AppTask(
        id: 'c',
        title: '失败保留',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    delayed.remove('c');
    expect(delayed.visibleTasks, isEmpty);
    expect(delayed.totalGroups, 0);
  });

  test('取消任务计入结束但不发送完成或失败系统通知', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final sender = _RecordingSender();
    final notifications = SystemNotificationService(
      sender: sender,
      platform: SupportedNotificationPlatform.macOS,
      prefs: await SharedPreferences.getInstance(),
    );
    await notifications.init();
    notifications.setAppForeground(false);
    final withNotifications = TaskCenter(
      feedback: feedback,
      systemNotifications: notifications,
      successRetention: const Duration(hours: 1),
    );
    addTearDown(withNotifications.dispose);

    withNotifications.upsert(
      const AppTask(
        id: 'cancelled',
        title: '已取消任务',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.cancelled,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(withNotifications.finishedGroups, 1);
    expect(sender.requests, isEmpty);
  });

  test('失败与长期结束记录持久化并在重启后恢复，不重放通知', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final first = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    await first.restore();
    first.upsert(
      const AppTask(
        id: 'failed-1',
        title: '字幕失败',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
        detail: '识别引擎不可用',
      ),
    );
    first.upsert(
      const AppTask(
        id: 'long-done',
        title: '压缩完成',
        kind: AppTaskKind.processing,
        status: AppTaskStatus.done,
        autoRemove: false,
      ),
    );
    first.upsert(
      const AppTask(
        id: 'short-done',
        title: '成功摘要',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.done,
      ),
    );
    await first.flushPersistence();
    first.dispose();

    final restoredFeedback = FeedbackCenter();
    addTearDown(restoredFeedback.dispose);
    final restored = TaskCenter(
      feedback: restoredFeedback,
      successRetention: const Duration(hours: 1),
    );
    addTearDown(restored.dispose);
    await restored.restore();

    expect(restored.visibleTasks.map((task) => task.id), [
      'failed-1',
      'long-done',
    ]);
    expect(restored.failedGroups, 1);
    expect(restoredFeedback.history, isEmpty);
    expect(restoredFeedback.toasts, isEmpty);
  });

  test('重启时活动任务恢复为中断失败记录，实时上报可覆盖', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final first = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    await first.restore();
    first.upsert(
      const AppTask(
        id: 'running-1',
        title: '导入书籍',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '已处理 3/10',
        progress: .3,
        route: '/library',
      ),
    );
    first.upsert(
      const AppTask(
        id: 'done-auto',
        title: '成功摘要',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.done,
      ),
    );
    await first.flushPersistence();
    first.dispose();

    final restoredFeedback = FeedbackCenter();
    addTearDown(restoredFeedback.dispose);
    final restored = TaskCenter(
      feedback: restoredFeedback,
      successRetention: const Duration(hours: 1),
    );
    addTearDown(restored.dispose);
    await restored.restore();

    final interrupted = restored.visibleTasks.single;
    expect(interrupted.id, 'running-1');
    expect(interrupted.status, AppTaskStatus.failed);
    expect(interrupted.detail, contains('中断'));
    expect(interrupted.route, '/library');
    expect(restoredFeedback.toasts, isEmpty);
    expect(restoredFeedback.history, isEmpty);

    restored.upsert(
      const AppTask(
        id: 'running-1',
        title: '导入书籍',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '已恢复上报',
      ),
    );
    expect(restored.visibleTasks.single.status, AppTaskStatus.running);
  });

  test('已移除与已清理记录重启后仍被记住，forgetDismissed 后可重新显示', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final first = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    await first.restore();
    first.upsert(
      const AppTask(
        id: 'removed-failure',
        title: '失败 A',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    first.remove('removed-failure');
    first.upsert(
      const AppTask(
        id: 'cleared-failure',
        title: '失败 B',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    first.clearFinished();
    await first.flushPersistence();
    first.dispose();

    final restoredFeedback = FeedbackCenter();
    addTearDown(restoredFeedback.dispose);
    final restored = TaskCenter(
      feedback: restoredFeedback,
      successRetention: const Duration(hours: 1),
    );
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.visibleTasks, isEmpty);

    restored.upsert(
      const AppTask(
        id: 'removed-failure',
        title: '失败 A 再次上报',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    expect(restored.visibleTasks, isEmpty);

    restored.forgetDismissed('removed-failure');
    restored.upsert(
      const AppTask(
        id: 'removed-failure',
        title: '新一轮失败 A',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    expect(restored.visibleTasks.single.id, 'removed-failure');
  });

  test('同 id 更新不重复建组，活动任务和失败记录均有容量上限', () {
    for (var i = 0; i < TaskCenter.maxRetainedGroups + 5; i++) {
      tasks.upsert(
        AppTask(
          id: 'failure-$i',
          title: '失败 $i',
          kind: AppTaskKind.speech,
          status: AppTaskStatus.failed,
        ),
      );
    }
    expect(tasks.visibleTasks.length, TaskCenter.maxRetainedGroups);
    expect(tasks.visibleTasks.first.id, 'failure-5');

    tasks.upsert(
      const AppTask(
        id: 'failure-5',
        title: '更新后的失败',
        kind: AppTaskKind.speech,
        status: AppTaskStatus.failed,
      ),
    );
    expect(
      tasks.visibleTasks.where((task) => task.id == 'failure-5').length,
      1,
    );
  });

  test('书库专属任务标记持久化并在重启后保留', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final first = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    await first.restore();
    first.upsert(
      const AppTask(
        id: 'library-task',
        title: '书库 AI 解析',
        kind: AppTaskKind.scan,
        status: AppTaskStatus.running,
        detail: '解析中',
        libraryOnly: true,
        autoRemove: false,
      ),
    );
    await first.flushPersistence();
    first.dispose();

    final restoredFeedback = FeedbackCenter();
    addTearDown(restoredFeedback.dispose);
    final restored = TaskCenter(
      feedback: restoredFeedback,
      successRetention: const Duration(hours: 1),
    );
    addTearDown(restored.dispose);
    await restored.restore();

    expect(restored.visibleTasks.single.libraryOnly, isTrue);
    final copied = restored.visibleTasks.single.copyWith(
      status: AppTaskStatus.done,
    );
    expect(copied.libraryOnly, isTrue);
  });
}

class _RecordingSender implements SystemNotificationSender {
  final requests = <SystemNotificationRequest>[];

  @override
  Future<void> initialize({required ValueChanged<String?> onTap}) async {}

  @override
  Future<String?> launchRoute() async => null;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> show(SystemNotificationRequest request) async {
    requests.add(request);
  }
}
