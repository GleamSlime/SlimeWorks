import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/feedback/system_notification_service.dart';

class _FakeSender implements SystemNotificationSender {
  final requests = <SystemNotificationRequest>[];
  int? launchedId;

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

void main() {
  late _FakeSender sender;
  late SharedPreferences prefs;
  late SystemNotificationService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sender = _FakeSender();
    service = SystemNotificationService(
      sender: sender,
      platform: SupportedNotificationPlatform.macOS,
      prefs: prefs,
    );
    await service.init();
  });

  test('前台默认不发系统通知，后台重要事件才发送', () async {
    service.setAppForeground(true);
    await service.notifyTaskFinished(
      taskId: 'a',
      title: '字幕 A 已完成',
      failed: false,
    );
    expect(sender.requests, isEmpty);

    service.setAppForeground(false);
    await service.notifyTaskFinished(
      taskId: 'a',
      title: '字幕 A 已完成',
      failed: false,
    );
    expect(
      sender.requests.single.category,
      SystemNotificationCategory.taskComplete,
    );
  });

  test('任务完成、失败与节点异常按分类发送', () async {
    service.setAppForeground(false);
    await service.notifyTaskFinished(
      taskId: 'ok',
      title: '后台任务已完成',
      failed: false,
    );
    await service.notifyTaskFinished(
      taskId: 'fail',
      title: '识别失败',
      failed: true,
    );
    await service.notifyNodeUnavailable(nodeId: 'n1', nodeName: '客厅节点');
    expect(sender.requests.map((r) => r.category), [
      SystemNotificationCategory.taskComplete,
      SystemNotificationCategory.taskFailure,
      SystemNotificationCategory.nodeAlert,
    ]);
    expect(sender.requests.last.body, isNot(contains('http')));
  });

  test('同实体同分类去重，关闭分类后不再发送，设置可持久化', () async {
    service.setAppForeground(false);
    await service.notifyNodeUnavailable(nodeId: 'n1', nodeName: '客厅节点');
    await service.notifyNodeUnavailable(nodeId: 'n1', nodeName: '客厅节点');
    expect(sender.requests, hasLength(1));

    await service.setCategoryEnabled(
      SystemNotificationCategory.nodeAlert,
      false,
    );
    await service.notifyNodeUnavailable(nodeId: 'n2', nodeName: '书房节点');
    expect(sender.requests, hasLength(1));
    expect(
      service.enabledCategories[SystemNotificationCategory.nodeAlert],
      isFalse,
    );

    final restored = SystemNotificationService(
      sender: _FakeSender(),
      platform: SupportedNotificationPlatform.macOS,
      prefs: prefs,
    );
    await restored.init();
    expect(
      restored.enabledCategories[SystemNotificationCategory.nodeAlert],
      isFalse,
    );
  });

  test('运行时平台不支持时静默降级，不影响应用内反馈', () async {
    final unsupported = SystemNotificationService(
      sender: sender,
      platform: SupportedNotificationPlatform.unsupported,
    );
    await unsupported.init();
    unsupported.setAppForeground(false);
    await unsupported.notifyNodeUnavailable(nodeId: 'n', nodeName: '节点');
    expect(sender.requests, isEmpty);
  });
}
