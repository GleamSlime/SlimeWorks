import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/novel_import_task_adapter.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_detection_service.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

NovelAiTaskSnapshot _snapshot({
  String id = 'task-1',
  String status = 'running',
  int totalBooks = 4,
  int completedBooks = 1,
  int totalSamples = 6,
  int completedSamples = 2,
  String modelLabel = 'model-a',
}) {
  return NovelAiTaskSnapshot(
    id: id,
    status: status,
    totalBooks: totalBooks,
    completedBooks: completedBooks,
    failedBooks: 0,
    totalSamples: totalSamples,
    completedSamples: completedSamples,
    currentTitle: '当前书籍',
    modelLabel: modelLabel,
    items: const [],
  );
}

class _StubNodeSettingsService extends NodeSettingsService {
  bool remote = false;
  int pauseCalls = 0;
  int resumeCalls = 0;
  NovelAiTaskSnapshot? current;

  @override
  bool get isRemoteMode => remote;

  @override
  Future<List<NovelAiTaskSnapshot>> listNodeNovelAiTasks({
    required String nodeId,
  }) async => current == null ? const [] : [current!];

  @override
  Future<NovelAiTaskSnapshot> pauseNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async {
    pauseCalls++;
    current = _snapshot(id: taskId, status: 'paused');
    return current!;
  }

  @override
  Future<NovelAiTaskSnapshot> resumeNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async {
    resumeCalls++;
    current = _snapshot(id: taskId, status: 'running');
    return current!;
  }

  @override
  Future<NovelAiTaskSnapshot> getNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async => current ?? _snapshot(id: taskId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _StubNodeSettingsService nodeSettings;
  late FeedbackCenter feedback;
  late TaskCenter center;
  late NovelLibraryViewModel viewModel;
  late NovelImportTaskAdapter adapter;

  setUp(() {
    feedback = FeedbackCenter();
    center = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    nodeSettings = _StubNodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeSettings);
    viewModel = NovelLibraryViewModel();
    adapter = NovelImportTaskAdapter(center: center);
  });

  tearDown(() async {
    adapter.dispose();
    viewModel.onClose();
    center.dispose();
    feedback.dispose();
    await getIt.reset();
  });

  test('扫描阶段映射为不确定进度任务', () {
    viewModel.isScanning.value = true;
    viewModel.scanStatusText.value = '扫描中...';
    viewModel.scanProgressText.value = '3/10';
    adapter.attach(viewModel);

    final task = center.visibleTasks.single;
    expect(task.id, NovelImportTaskAdapter.groupId);
    expect(task.title, '扫描中...');
    expect(task.detail, '3/10');
    expect(task.status, AppTaskStatus.running);
    expect(task.indeterminate, isTrue);
    expect(task.progress, isNull);
    expect(task.doneItems, 0);
    expect(task.totalItems, 0);
    expect(task.onTogglePause, isNull);
    expect(task.autoRemove, isFalse);
  });

  test('AI 解析映射进度、样本与模型，并暴露暂停动作', () async {
    viewModel.isDetecting.value = true;
    viewModel.scanStatusText.value = 'AI 正在解析：书名';
    viewModel.detectionCompleted.value = 1;
    viewModel.detectionTotal.value = 4;
    viewModel.detectionSampleCompleted.value = 2;
    viewModel.detectionSampleTotal.value = 6;
    viewModel.activeNovelAiTask.value = _snapshot();
    adapter.attach(viewModel);

    final task = center.visibleTasks.single;
    expect(task.title, 'AI 正在解析：书名');
    expect(task.kind, AppTaskKind.scan);
    expect(task.detail, '1/4 本 · 样本 2/6 · model-a');
    expect(task.progress, closeTo(0.25, 0.0001));
    expect(task.doneItems, 1);
    expect(task.totalItems, 4);
    expect(task.onTogglePause, isNotNull);

    viewModel.isDetecting.value = false;
    viewModel.isAiTaskPaused.value = true;
    viewModel.activeNovelAiTask.value = _snapshot(status: 'paused');
    viewModel.scanStatusText.value = 'AI 解析已暂停';
    await Future<void>.delayed(Duration.zero);

    final paused = center.visibleTasks.single;
    expect(paused.status, AppTaskStatus.paused);
    expect(paused.title, 'AI 解析已暂停');
    expect(paused.onTogglePause, isNotNull);

    viewModel.isAiTaskPaused.value = false;
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);
  });

  test('隐私模式隐藏状态文本，但失败状态仍可见', () async {
    final privacy = true.obs;
    final privateAdapter = NovelImportTaskAdapter(
      center: center,
      privacyMode: privacy,
    );
    addTearDown(privateAdapter.dispose);
    viewModel.isDetecting.value = true;
    viewModel.activeNovelAiTask.value = _snapshot();
    viewModel.scanStatusText.value = 'AI 正在解析：私密书名';
    privateAdapter.attach(viewModel);
    await Future<void>.delayed(Duration.zero);

    expect(center.visibleTasks.single.title, kPrivacyHiddenText);

    viewModel.scanStatusText.value = '扫描失败';
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.title, '扫描失败');
  });

  test('解绑后移除任务组', () {
    viewModel.isScanning.value = true;
    viewModel.scanStatusText.value = '导入中...';
    adapter.attach(viewModel);
    expect(center.visibleTasks, hasLength(1));

    adapter.detach(viewModel);
    expect(center.visibleTasks, isEmpty);
  });

  testWidgets('暂停/继续动作沿用原 ViewModel 的任务控制', (tester) async {
    nodeSettings
      ..remote = true
      ..activeNodeId.value = 'node-a'
      ..current = _snapshot(status: 'running');
    await viewModel.refreshNovelAiTasks();
    adapter.attach(viewModel);

    expect(viewModel.isDetecting.value, isTrue);
    expect(center.visibleTasks.single.status, AppTaskStatus.running);

    await adapter.togglePause(NovelImportTaskAdapter.groupId);
    await tester.pump();
    expect(nodeSettings.pauseCalls, 1);
    expect(viewModel.isAiTaskPaused.value, isTrue);
    expect(center.visibleTasks.single.status, AppTaskStatus.paused);

    await adapter.togglePause(NovelImportTaskAdapter.groupId);
    await tester.pump();
    expect(nodeSettings.resumeCalls, 1);
    expect(viewModel.isDetecting.value, isTrue);
    expect(center.visibleTasks.single.status, AppTaskStatus.running);

    // 恢复运行后会启动 1s 轮询；测试结束前再次暂停以取消定时器，
    // 否则 testWidgets 的 fake_async 会因残留 Timer 判定失败。
    await adapter.togglePause(NovelImportTaskAdapter.groupId);
    await tester.pump();
  });
}
