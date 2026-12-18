import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/extract_task_adapter.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/services/extract_service.dart';

class _FakeExtractService extends ExtractService {
  int cancelCalls = 0;

  @override
  void cancelExtract() {
    cancelCalls++;
  }
}

void main() {
  late _FakeExtractService service;
  late FeedbackCenter feedback;
  late TaskCenter center;
  late RxString activeNodeId;
  late ExtractTaskAdapter adapter;

  setUp(() {
    service = _FakeExtractService();
    feedback = FeedbackCenter();
    center = TaskCenter(feedback: feedback, successRetention: const Duration(milliseconds: 30));
    activeNodeId = ''.obs;
    adapter = ExtractTaskAdapter(service: service, center: center, activeNodeId: activeNodeId);
  });

  tearDown(() {
    adapter.dispose();
    center.dispose();
    feedback.dispose();
  });

  test('解压进度映射为处理任务，取消调用原服务', () async {
    service.isExtracting.value = true;
    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.extracting,
      totalArchives: 3,
      currentArchiveIndex: 1,
      totalProgress: 0.4,
    );
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.id, ExtractTaskAdapter.groupId);
    expect(task.kind, AppTaskKind.processing);
    expect(task.status, AppTaskStatus.running);
    expect(task.detail, '已处理 1/3 个压缩包');
    expect(task.progress, 0.4);
    expect(task.canCancel, isTrue);
    expect(task.route, '/tools');

    await adapter.cancel('extract');
    expect(service.cancelCalls, 1);
    await adapter.cancel('ncm-decrypt');
    await adapter.cancel('extract-other');
    expect(service.cancelCalls, 1);
  });

  test('完成摘要按保留期清理，失败与取消终态文案安全', () async {
    service.isExtracting.value = true;
    service.progress.value = const ExtractProgressInfo(status: ExtractStatus.scanning);
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.indeterminate, isTrue);

    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.completed,
      totalArchives: 2,
      currentArchiveIndex: 2,
      totalProgress: 1,
    );
    service.isExtracting.value = false;
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.done);
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(center.visibleTasks, isEmpty);

    service.isExtracting.value = true;
    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.extracting,
      totalArchives: 1,
      currentArchiveIndex: 0,
      totalProgress: 0.2,
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.running);

    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.failed,
      totalArchives: 1,
      currentArchiveIndex: 0,
    );
    service.isExtracting.value = false;
    await Future<void>.delayed(Duration.zero);
    final failed = center.visibleTasks.single;
    expect(failed.status, AppTaskStatus.failed);
    expect(failed.detail, '解压失败，可在工具中查看结果');
    expect(failed.detail, isNot(contains('/')));

    // 失败记录不随成功保留期自动消失。
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(center.visibleTasks.single.status, AppTaskStatus.failed);

    service.progress.value = const ExtractProgressInfo(status: ExtractStatus.cancelled);
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.cancelled);
  });

  test('远程节点模式隐藏本机解压任务，切回本机恢复，dispose 后停止监听', () async {
    service.isExtracting.value = true;
    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.extracting,
      totalArchives: 1,
      totalProgress: 0.5,
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, hasLength(1));

    activeNodeId.value = 'node-1';
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);

    service.progress.value = const ExtractProgressInfo(status: ExtractStatus.failed);
    service.isExtracting.value = false;
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);

    activeNodeId.value = '';
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.failed);

    adapter.dispose();
    expect(center.visibleTasks, isEmpty);
    service.isExtracting.value = true;
    service.progress.value = const ExtractProgressInfo(
      status: ExtractStatus.extracting,
      totalArchives: 1,
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);
  });
}
