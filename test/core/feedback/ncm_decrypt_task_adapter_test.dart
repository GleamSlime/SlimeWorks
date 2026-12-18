import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/ncm_decrypt_task_adapter.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';

class _FakeNcmDecryptService extends NcmDecryptService {
  int cancelCalls = 0;

  @override
  void cancelDecrypt() {
    cancelCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeNcmDecryptService service;
  late FeedbackCenter feedback;
  late TaskCenter center;
  late RxString activeNodeId;
  late NcmDecryptTaskAdapter adapter;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    service = _FakeNcmDecryptService();
    feedback = FeedbackCenter();
    center = TaskCenter(feedback: feedback, successRetention: const Duration(milliseconds: 30));
    activeNodeId = ''.obs;
    adapter = NcmDecryptTaskAdapter(service: service, center: center, activeNodeId: activeNodeId);
  });

  tearDown(() async {
    adapter.dispose();
    center.dispose();
    feedback.dispose();
    await service.historyReady;
  });

  test('NCM 解密映射为处理任务，取消与远程模式行为正确', () async {
    await service.historyReady;
    service.isDecrypting.value = true;
    service.progress.value = const NcmDecryptProgressInfo(
      status: NcmDecryptStatus.decrypting,
      totalFiles: 4,
      currentFileIndex: 2,
      totalProgress: 0.5,
    );
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.id, NcmDecryptTaskAdapter.groupId);
    expect(task.kind, AppTaskKind.processing);
    expect(task.status, AppTaskStatus.running);
    expect(task.detail, '已处理 2/4 个文件');
    expect(task.canCancel, isTrue);
    expect(task.route, '/ncm-decrypt');

    await adapter.cancel('ncm-decrypt');
    expect(service.cancelCalls, 1);
    await adapter.cancel('extract');
    expect(service.cancelCalls, 1);

    activeNodeId.value = 'node-1';
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);

    activeNodeId.value = '';
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.running);

    service.progress.value = const NcmDecryptProgressInfo(status: NcmDecryptStatus.cancelled);
    service.isDecrypting.value = false;
    await Future<void>.delayed(Duration.zero);
    final cancelled = center.visibleTasks.single;
    expect(cancelled.status, AppTaskStatus.cancelled);
    expect(cancelled.detail, '已取消，源文件未被删除');

    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(center.visibleTasks, isEmpty);
  });

  test('NCM 失败保留通用文案且 dispose 后停止监听', () async {
    await service.historyReady;
    service.isDecrypting.value = true;
    service.progress.value = const NcmDecryptProgressInfo(status: NcmDecryptStatus.scanning);
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.indeterminate, isTrue);

    service.progress.value = const NcmDecryptProgressInfo(status: NcmDecryptStatus.failed);
    service.isDecrypting.value = false;
    await Future<void>.delayed(Duration.zero);
    final failed = center.visibleTasks.single;
    expect(failed.status, AppTaskStatus.failed);
    expect(failed.detail, '解密失败，可在工具中查看结果');

    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(center.visibleTasks.single.status, AppTaskStatus.failed);

    adapter.dispose();
    expect(center.visibleTasks, isEmpty);
    service.progress.value = const NcmDecryptProgressInfo(
      status: NcmDecryptStatus.decrypting,
      totalFiles: 1,
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);
  });
}
