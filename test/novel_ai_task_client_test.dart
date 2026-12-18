import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_detection_service.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

NovelAiTaskSnapshot _task(
  String id,
  String nodeId, {
  String status = 'running',
  int completedBooks = 1,
  int completedSamples = 2,
}) {
  return NovelAiTaskSnapshot(
    id: id,
    status: status,
    totalBooks: 2,
    completedBooks: completedBooks,
    failedBooks: 0,
    totalSamples: 6,
    completedSamples: completedSamples,
    currentTitle: '$nodeId 当前书籍',
    modelLabel: 'test-model',
    items: const [],
  );
}

class _TaskNodeSettingsService extends NodeSettingsService {
  final delayedFirstList = Completer<List<NovelAiTaskSnapshot>>();
  final delayedScan = Completer<Map<String, dynamic>>();
  bool delayFirstList = false;
  bool failNextList = false;
  int listCalls = 0;
  int getCalls = 0;
  int scanCalls = 0;
  int createCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  bool? lastCreateIgnoredCache;
  NovelAiTaskSnapshot? nextGetSnapshot;
  List<NovelAiTaskSnapshot>? listResult;

  @override
  bool get isRemoteMode => activeNodeId.value.isNotEmpty;

  @override
  Future<List<NovelAiTaskSnapshot>> listNodeNovelAiTasks({
    required String nodeId,
  }) async {
    listCalls++;
    if (failNextList) {
      failNextList = false;
      throw StateError('节点暂时离线');
    }
    if (delayFirstList && listCalls == 1) return delayedFirstList.future;
    return listResult ?? [_task('task-$nodeId', nodeId)];
  }

  @override
  Future<NovelAiTaskSnapshot> getNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async {
    getCalls++;
    return nextGetSnapshot ?? _task(taskId, nodeId);
  }

  @override
  Future<NovelAiTaskSnapshot> createNodeNovelAiTask({
    required String nodeId,
    required List<String> novelIds,
    required Map<String, dynamic> model,
    bool ignoreCache = false,
  }) async {
    createCalls++;
    lastCreateIgnoredCache = ignoreCache;
    return _task('created-$nodeId', nodeId);
  }

  @override
  Future<Map<String, dynamic>> scanNodeNovelFolder({
    required String nodeId,
    required String folderPath,
    String? targetFolderId,
    bool preserveDirectoryStructure = true,
  }) {
    scanCalls++;
    return delayedScan.future;
  }

  @override
  Future<NovelAiTaskSnapshot> pauseNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async {
    pauseCalls++;
    return _task(taskId, nodeId, status: 'paused');
  }

  @override
  Future<NovelAiTaskSnapshot> resumeNodeNovelAiTask({
    required String nodeId,
    required String taskId,
  }) async {
    resumeCalls++;
    return _task(taskId, nodeId);
  }
}

class _VisibilityHostPage extends BasePage<NovelLibraryViewModel> {
  const _VisibilityHostPage({required this.hostViewModel});

  final NovelLibraryViewModel hostViewModel;

  @override
  State<_VisibilityHostPage> createState() => _VisibilityHostPageState();
}

class _VisibilityHostPageState
    extends BasePageState<NovelLibraryViewModel, _VisibilityHostPage> {
  @override
  bool get showAppBar => false;

  @override
  bool get enableNetworkMonitoring => false;

  @override
  NovelLibraryViewModel createViewModel() => widget.hostViewModel;

  @override
  Future<void> onPageInit() async {}

  @override
  Widget buildLoadingSkeleton(BuildContext context) => const SizedBox.shrink();

  @override
  Widget buildContent(BuildContext context) => const Text('library');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await getIt.reset();
  });

  test('任务快照只读取公开进度字段', () {
    final snapshot = NovelAiTaskSnapshot.fromJson(<String, dynamic>{
      'task': <String, dynamic>{
        'id': 'task-1',
        'status': 'running',
        'total_books': 2,
        'completed_books': 1,
        'failed_books': 0,
        'total_samples': 6,
        'completed_samples': 2,
        'current_title': '当前书籍',
        'model_label': 'model-a',
        'api_key': 'secret',
        'model': <String, dynamic>{'api_key': 'secret'},
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'novel_id': 'novel-1',
            'title': '书籍',
            'status': 'running',
            'total_samples': 3,
            'completed_samples': 2,
            'file_path': '/private/book.txt',
            'samples': <String>['private excerpt'],
          },
        ],
      },
    });

    expect(snapshot.id, 'task-1');
    expect(snapshot.items.single.completedSamples, 2);
    expect(snapshot.progress, closeTo(5 / 6, 0.0001));
    expect(snapshot.toString(), isNot(contains('secret')));
    expect(snapshot.toString(), isNot(contains('private excerpt')));
  });

  test('摘要快照优先使用 current_item 计算当前书内进度', () {
    final snapshot = NovelAiTaskSnapshot.fromJson(<String, dynamic>{
      'id': 'task-summary',
      'status': 'running',
      'total_books': 2,
      'completed_books': 1,
      'failed_books': 0,
      'total_samples': 6,
      'completed_samples': 2,
      'current_title': '当前书',
      'model_label': 'model-a',
      'current_item': <String, dynamic>{
        'novel_id': 'novel-current',
        'title': '当前书',
        'status': 'running',
        'total_samples': 3,
        'completed_samples': 2,
      },
      'items': <Map<String, dynamic>>[
        <String, dynamic>{
          'novel_id': 'novel-current',
          'title': '当前书',
          'status': 'running',
          'total_samples': 3,
          'completed_samples': 2,
        },
      ],
    });

    expect(snapshot.currentItem?.novelId, 'novel-current');
    expect(snapshot.runningItem?.completedSamples, 2);
    expect(snapshot.progress, closeTo(5 / 6, 0.0001));
  });

  test('旧节点只有全量 items 时回退查找 running 条目', () {
    final snapshot = NovelAiTaskSnapshot.fromJson(<String, dynamic>{
      'id': 'task-legacy',
      'status': 'running',
      'total_books': 2,
      'completed_books': 1,
      'failed_books': 0,
      'total_samples': 6,
      'completed_samples': 2,
      'current_title': '旁白',
      'model_label': 'model-a',
      'items': <Map<String, dynamic>>[
        <String, dynamic>{
          'novel_id': 'novel-done',
          'title': '已完成',
          'status': 'succeeded',
          'total_samples': 3,
          'completed_samples': 3,
        },
        <String, dynamic>{
          'novel_id': 'novel-running',
          'title': '进行中',
          'status': 'running',
          'total_samples': 3,
          'completed_samples': 2,
        },
      ],
    });

    expect(snapshot.currentItem, isNull);
    expect(snapshot.runningItem?.novelId, 'novel-running');
    expect(snapshot.progress, closeTo(5 / 6, 0.0001));
  });

  test('items 缺失或为空时进度回退到按书计数', () {
    for (final payload in <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'task-no-items',
        'status': 'running',
        'total_books': 4,
        'completed_books': 2,
        'failed_books': 1,
        'total_samples': 12,
        'completed_samples': 4,
        'current_title': '当前书',
        'model_label': 'model-a',
      },
      <String, dynamic>{
        'id': 'task-empty-items',
        'status': 'running',
        'total_books': 4,
        'completed_books': 2,
        'failed_books': 1,
        'total_samples': 12,
        'completed_samples': 4,
        'current_title': '当前书',
        'model_label': 'model-a',
        'items': const <Map<String, dynamic>>[],
      },
    ]) {
      final snapshot = NovelAiTaskSnapshot.fromJson(payload);
      expect(snapshot.currentItem, isNull);
      expect(snapshot.items, isEmpty);
      expect(snapshot.runningItem, isNull);
      expect(snapshot.progress, closeTo(3 / 4, 0.0001));
    }
  });

  test('切换远程节点会读取对应任务并忽略旧节点迟到响应', () async {
    final service = _TaskNodeSettingsService()..delayFirstList = true;
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);

    final firstRefresh = viewModel.refreshNovelAiTasks();
    service.activeNodeId.value = 'node-b';
    await Future<void>.delayed(Duration.zero);

    expect(viewModel.activeNovelAiTask.value?.id, 'task-node-b');
    expect(viewModel.detectionSampleCompleted.value, 2);
    expect(viewModel.scanStatusText.value, contains('node-b'));

    service.delayedFirstList.complete([_task('task-node-a', 'node-a')]);
    await firstRefresh;
    expect(viewModel.activeNovelAiTask.value?.id, 'task-node-b');
  });

  testWidgets('页面不可见时停止书库 AI 任务轮询，重新可见后恢复', (tester) async {
    final service = _TaskNodeSettingsService();
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(() {
      if (!viewModel.isClosed) viewModel.onClose();
    });

    await viewModel.refreshNovelAiTasks();
    expect(viewModel.isDetecting.value, isTrue);
    expect(viewModel.isNovelAiTaskPolling, isTrue);
    final callsBeforeHide = service.getCalls;

    final visible = ValueNotifier<bool>(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, value, _) => TickerMode(
            enabled: value,
            child: _VisibilityHostPage(hostViewModel: viewModel),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(viewModel.isNovelAiTaskPolling, isTrue);

    visible.value = false;
    await tester.pump();
    expect(viewModel.isNovelAiTaskPolling, isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(service.getCalls, callsBeforeHide);

    visible.value = true;
    await tester.pump();
    await tester.pump();
    expect(viewModel.isNovelAiTaskPolling, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(service.getCalls, greaterThan(callsBeforeHide));
  });

  testWidgets('远程任务列表失败后会按退避周期重试', (tester) async {
    final service = _TaskNodeSettingsService()..failNextList = true;
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);

    await viewModel.refreshNovelAiTasks();
    expect(service.listCalls, 1);
    expect(viewModel.activeNovelAiTask.value, isNull);
    expect(viewModel.scanStatusText.value, contains('正在重试'));

    // 首次列表失败按 5、15、30、60 秒退避，不能再沿用旧的 3 秒轮询假设。
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(service.listCalls, 2);
    expect(viewModel.activeNovelAiTask.value?.id, 'task-node-a');
    expect(viewModel.isDetecting.value, isTrue);
  });

  test('启动恢复只选择活跃或暂停任务，不应用历史终态', () async {
    final service = _TaskNodeSettingsService();
    service.activeNodeId.value = 'node-a';
    service.listResult = [_task('done-task', 'node-a', status: 'succeeded')];
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);

    await viewModel.refreshNovelAiTasks(restoreOnly: true);
    expect(viewModel.activeNovelAiTask.value, isNull);
    expect(viewModel.isDetecting.value, isFalse);
    expect(viewModel.isAiTaskPaused.value, isFalse);
    expect(viewModel.scanStatusText.value, isEmpty);

    service.listResult = [_task('paused-task', 'node-a', status: 'paused')];
    await viewModel.refreshNovelAiTasks(restoreOnly: true);
    expect(viewModel.activeNovelAiTask.value?.id, 'paused-task');
    expect(viewModel.isAiTaskPaused.value, isTrue);

    service.listResult = [_task('active-task', 'node-a')];
    await viewModel.refreshNovelAiTasks(restoreOnly: true);
    expect(viewModel.activeNovelAiTask.value?.id, 'active-task');
    expect(viewModel.isDetecting.value, isTrue);
  });

  testWidgets('暂停后保留任务并显示继续入口，继续后恢复轮询', (tester) async {
    final service = _TaskNodeSettingsService();
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);

    await viewModel.refreshNovelAiTasks();
    expect(viewModel.isDetecting.value, isTrue);

    await viewModel.pauseActiveNovelAiTask();
    expect(service.pauseCalls, 1);
    expect(viewModel.isDetecting.value, isFalse);
    expect(viewModel.isAiTaskPaused.value, isTrue);
    expect(viewModel.activeNovelAiTask.value?.status, 'paused');
    expect(viewModel.scanStatusText.value, contains('暂停'));

    await viewModel.resumeActiveNovelAiTask();
    expect(service.resumeCalls, 1);
    expect(viewModel.isAiTaskPaused.value, isFalse);
    expect(viewModel.isDetecting.value, isTrue);
  });

  testWidgets('远程轮询把节点返回的样本进度应用到界面状态', (tester) async {
    final service = _TaskNodeSettingsService();
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);

    await viewModel.refreshNovelAiTasks();
    expect(viewModel.detectionSampleCompleted.value, 2);
    service.nextGetSnapshot = _task(
      'task-node-a',
      'node-a',
      status: 'succeeded',
      completedBooks: 2,
      completedSamples: 6,
    );

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(service.getCalls, 1);
    expect(viewModel.detectionSampleCompleted.value, 6);
    expect(viewModel.isDetecting.value, isFalse);
  });

  test('远程扫描中切换节点不会把旧导入结果送到新节点', () async {
    final service = _TaskNodeSettingsService();
    service.remoteNodes.addAll(const [
      NodeEndpoint(id: 'node-a', name: 'A', apiBaseUrl: 'http://127.0.0.1:1'),
      NodeEndpoint(id: 'node-b', name: 'B', apiBaseUrl: 'http://127.0.0.1:2'),
    ]);
    service.activeNodeId.value = 'node-a';
    getIt.registerSingleton<NodeSettingsService>(service);
    final viewModel = NovelLibraryViewModel()..onInit();
    addTearDown(viewModel.onClose);
    final model = OllamaModelOption(
      model: OllamaModel(name: 'test-model'),
      server: OllamaServer(url: 'http://127.0.0.1:11434'),
    );

    final scanning = viewModel.scanFolder(
      remoteFolderPath: '/books',
      detectionModel: model,
    );
    await Future<void>.delayed(Duration.zero);
    expect(service.scanCalls, 1);
    service.activeNodeId.value = 'node-b';
    service.delayedScan.complete(<String, dynamic>{
      'data': <String, dynamic>{
        'ids': <String>['same-id'],
        'imported': 1,
      },
    });
    await scanning;

    expect(service.createCalls, 0);
    expect(viewModel.activeNovelAiTask.value?.id, 'task-node-b');
  });
}
