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
