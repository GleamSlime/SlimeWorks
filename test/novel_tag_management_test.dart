import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/models/novel_tag_rule.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_tag_repository.dart';
import 'package:slime_works/pages/collection/library/library_tag_management_screen.dart';
import 'package:slime_works/view_models/tag_management_controller.dart';

import 'helpers/page_golden.dart';

const NovelTagRule _rule = NovelTagRule(
  id: 'r1',
  name: '星辰',
  regex: r'星.{0,2}辰',
  keywords: <String>['星辰', '魔法'],
);

TagScanStatus _status({
  String jobId = 'job-1',
  String ruleId = 'r1',
  String state = 'running',
  int total = 4,
  int completed = 0,
  int matched = 0,
  int added = 0,
  int removed = 0,
}) => TagScanStatus(
  jobId: jobId,
  ruleId: ruleId,
  tagName: '星辰',
  state: state,
  total: total,
  completed: completed,
  matched: matched,
  added: added,
  removed: removed,
  failed: 0,
  currentTitle: completed > 0 ? '正在扫描的书' : '',
  error: null,
  startedAt: 1,
  finishedAt: state == 'running' ? null : 2,
);

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: '等待条件超时');
}

class _FakeTagRepository implements NovelTagRepository {
  _FakeTagRepository({List<NovelTagRule>? rules})
    : ruleList = List<NovelTagRule>.of(rules ?? <NovelTagRule>[_rule]);

  List<NovelTagRule> ruleList;
  int listCalls = 0;
  int saveCalls = 0;
  int deleteCalls = 0;
  int startCalls = 0;
  final List<String?> fetchJobIds = <String?>[];
  TagScanStatus? startStatus;
  Future<TagScanStatus?> Function(String? jobId)? fetchHandler;

  @override
  Future<List<NovelTagRule>> listRules() async {
    listCalls++;
    return List<NovelTagRule>.of(ruleList);
  }

  @override
  Future<NovelTagRule> saveRule(NovelTagRule rule) async {
    saveCalls++;
    final saved = rule.id.isEmpty
        ? NovelTagRule(
            id: 'new-tag',
            name: rule.name,
            regex: rule.regex,
            keywords: rule.keywords,
          )
        : rule;
    final index = ruleList.indexWhere((item) => item.id == saved.id);
    if (index >= 0) {
      ruleList[index] = saved;
    } else {
      ruleList.add(saved);
    }
    return saved;
  }

  @override
  Future<int> deleteRule(String ruleId) async {
    deleteCalls++;
    ruleList.removeWhere((rule) => rule.id == ruleId);
    return 1;
  }

  @override
  Future<TagScanStatus> startScan(String ruleId) async {
    startCalls++;
    return startStatus ?? _status(ruleId: ruleId, total: 4);
  }

  @override
  Future<TagScanStatus?> fetchScanStatus({String? jobId}) async {
    fetchJobIds.add(jobId);
    final handler = fetchHandler;
    if (handler != null) return handler(jobId);
    return null;
  }
}

class _FakeNodeSettingsService extends NodeSettingsService {
  _FakeNodeSettingsService(this.responses) {
    activeNodeId.value = 'node-a';
  }

  final Map<String, Map<String, dynamic>> responses;
  final List<Map<String, dynamic>> calls = <Map<String, dynamic>>[];

  @override
  bool get isRemoteMode => true;

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    calls.add(<String, dynamic>{
      'nodeId': nodeId,
      'action': action,
      'params': params,
    });
    return responses[action] ?? <String, dynamic>{'data': null};
  }
}

void main() {
  test('controller only polls while active and stops after scan completes', () async {
    final repo = _FakeTagRepository();
    final completedCalls = <TagScanStatus>[];
    final controller = TagManagementController(
      repository: repo,
      pollInterval: const Duration(milliseconds: 10),
      onScanCompleted: completedCalls.add,
    );

    await controller.activate();
    expect(controller.isActive, isTrue);
    expect(repo.listCalls, 1);
    expect(repo.fetchJobIds, <String?>[null], reason: '打开页面只探测一次当前任务');
    expect(controller.rules.map((rule) => rule.name), <String>['星辰']);

    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(repo.fetchJobIds.length, 1, reason: '没有扫描任务时不启动轮询');

    repo.startStatus = _status(total: 4, completed: 0);
    var pollCount = 0;
    repo.fetchHandler = (jobId) async {
      if (jobId == null) return null;
      pollCount++;
      if (pollCount == 1) {
        return _status(total: 4, completed: 2, matched: 1, added: 1);
      }
      return _status(
        state: 'completed',
        total: 4,
        completed: 4,
        matched: 1,
        added: 1,
      );
    };

    final started = await controller.startScan('r1');
    expect(started, isTrue);
    expect(controller.isScanning, isTrue);
    expect(controller.scanningRuleId, 'r1');

    await _waitFor(() => controller.scanStatus.value?.isCompleted ?? false);
    expect(controller.scanStatus.value?.completed, 4);
    expect(controller.scanStatus.value?.total, 4);
    expect(controller.isScanning, isFalse);
    expect(completedCalls.length, 1);
    expect(completedCalls.single.added, 1);

    final fetchCountAfterComplete = repo.fetchJobIds.length;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(repo.fetchJobIds.length, fetchCountAfterComplete, reason: '任务完成后停止轮询');

    controller.dispose();
  });

  test('deactivate stops polling immediately and discards in-flight result', () async {
    final repo = _FakeTagRepository();
    final controller = TagManagementController(
      repository: repo,
      pollInterval: const Duration(milliseconds: 10),
    );
    await controller.activate();
    repo.startStatus = _status(total: 5);
    final pending = Completer<TagScanStatus?>();
    repo.fetchHandler = (jobId) {
      if (jobId == null) return Future<TagScanStatus?>.value();
      return pending.future;
    };

    await controller.startScan('r1');
    await _waitFor(() => repo.fetchJobIds.length >= 2);
    final beforePause = repo.fetchJobIds.length;

    controller.deactivate();
    expect(controller.isActive, isFalse);
    pending.complete(
      _status(state: 'completed', total: 5, completed: 5, matched: 2, added: 2),
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(
      controller.scanStatus.value?.state,
      'running',
      reason: '离开页面后在途响应必须丢弃',
    );

    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(repo.fetchJobIds.length, beforePause, reason: '离开页面后不得继续轮询');
    expect(await controller.startScan('r1'), isFalse, reason: '页面未激活时禁止启动扫描');
    expect(repo.startCalls, 1);

    controller.dispose();
  });

  test('node switch cancels timer, clears old status and reloads rules', () async {
    final repo = _FakeTagRepository();
    final scope = ''.obs;
    final controller = TagManagementController(
      repository: repo,
      nodeScope: scope,
      pollInterval: const Duration(milliseconds: 10),
    );
    await controller.activate();
    repo.startStatus = _status(jobId: 'old-job', total: 3);
    repo.fetchHandler = (jobId) async {
      if (jobId == null) return null;
      return _status(jobId: 'old-job', total: 3, completed: 1);
    };
    await controller.startScan('r1');
    await _waitFor(
      () => repo.fetchJobIds.where((id) => id == 'old-job').isNotEmpty,
    );
    final oldJobPolls = repo.fetchJobIds
        .where((id) => id == 'old-job')
        .length;

    repo.ruleList = const <NovelTagRule>[
      NovelTagRule(id: 'r2', name: '节点二标签', regex: '江湖', keywords: <String>[]),
    ];
    scope.value = 'node-b';

    expect(controller.scanStatus.value, isNull, reason: '切换节点立即清空旧任务状态');
    await _waitFor(() => controller.rules.any((rule) => rule.id == 'r2'));
    expect(repo.listCalls, greaterThanOrEqualTo(2));
    expect(repo.fetchJobIds.last, isNull, reason: '按新节点恢复任务状态');

    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      repo.fetchJobIds.where((id) => id == 'old-job').length,
      oldJobPolls,
      reason: '旧节点任务的轮询必须立即停止',
    );
    controller.dispose();
    scope.close();
  });

  test('dispose stops polling and unbinds node scope listener', () async {
    final repo = _FakeTagRepository();
    final scope = ''.obs;
    final controller = TagManagementController(
      repository: repo,
      nodeScope: scope,
      pollInterval: const Duration(milliseconds: 10),
    );
    await controller.activate();
    repo.startStatus = _status(jobId: 'job-dispose', total: 2);
    repo.fetchHandler = (jobId) async =>
        jobId == null ? null : _status(jobId: 'job-dispose', total: 2, completed: 1);
    await controller.startScan('r1');
    await _waitFor(() => repo.fetchJobIds.length >= 2);

    controller.dispose();
    final fetchCount = repo.fetchJobIds.length;
    final listCount = repo.listCalls;
    scope.value = 'node-c';
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(repo.fetchJobIds.length, fetchCount);
    expect(repo.listCalls, listCount, reason: '销毁后节点切换不应再触发请求');
    scope.close();
  });

  testWidgets('widget page shows N/N progress and stops polling when disposed', (
    tester,
  ) async {
    final repo = _FakeTagRepository();
    final controller = TagManagementController(
      repository: repo,
      pollInterval: const Duration(milliseconds: 20),
    );
    repo.startStatus = _status(total: 5, completed: 0);
    var poll = 0;
    repo.fetchHandler = (jobId) async {
      if (jobId == null) return null;
      poll++;
      if (poll == 1) {
        return _status(total: 5, completed: 2, matched: 1, added: 1);
      }
      return _status(
        state: 'completed',
        total: 5,
        completed: 5,
        matched: 3,
        added: 3,
        removed: 1,
      );
    };

    await pumpAppPage(
      tester,
      LibraryTagManagementScreen(controller: controller),
    );
    await tester.pumpAndSettle();
    expect(controller.isActive, isTrue);
    expect(find.text('星辰'), findsWidgets);
    expect(find.text('书库标签规则'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tag-rule-scan-r1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(controller.scanStatus.value?.completed, 0);
    expect(find.textContaining('0/5'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 25));
    await tester.pump();
    expect(find.textContaining('2/5'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 25));
    await tester.pump();
    expect(find.textContaining('5/5'), findsOneWidget);
    expect(find.text('扫描完成'), findsOneWidget);

    final fetchCount = repo.fetchJobIds.length;
    // 卸载页面触发 dispose：定时器取消、控制器失活
    await tester.pumpWidget(const SizedBox.shrink());
    expect(controller.isActive, isFalse);
    await tester.pump(const Duration(milliseconds: 60));
    expect(repo.fetchJobIds.length, fetchCount, reason: '页面销毁后不得继续轮询');
  });

  test('node repository routes tag actions to remote node without body payload', () async {
    final service = _FakeNodeSettingsService(<String, Map<String, dynamic>>{
      NodeActions.listNovelTagRules: <String, dynamic>{
        'data': <dynamic>[
          <String, dynamic>{
            'id': 'r1',
            'name': '星辰',
            'regex': '星.*辰',
            'keywords': <String>['星辰'],
          },
        ],
      },
      NodeActions.saveNovelTagRule: <String, dynamic>{
        'data': <String, dynamic>{
          'id': 'r1',
          'name': '星辰',
          'regex': '星.*辰',
          'keywords': <String>['星辰'],
        },
      },
      NodeActions.deleteNovelTagRule: <String, dynamic>{
        'data': <String, dynamic>{'ok': true, 'removed_books': 3},
      },
      NodeActions.startNovelTagScan: <String, dynamic>{
        'data': <String, dynamic>{
          'job_id': 'job-1',
          'rule_id': 'r1',
          'tag_name': '星辰',
          'state': 'running',
          'total': 100,
          'completed': 0,
          'matched': 0,
          'added': 0,
          'removed': 0,
          'failed': 0,
          'current_title': '',
          'error': null,
          'started_at': 1,
          'finished_at': null,
        },
      },
      NodeActions.getNovelTagScanStatus: <String, dynamic>{
        'data': <String, dynamic>{
          'job_id': 'job-1',
          'rule_id': 'r1',
          'tag_name': '星辰',
          'state': 'running',
          'total': 100,
          'completed': 40,
          'matched': 5,
          'added': 5,
          'removed': 0,
          'failed': 0,
          'current_title': '某本书',
          'error': null,
          'started_at': 1,
          'finished_at': null,
        },
      },
    });
    final repository = NodeAwareNovelTagRepository(nodeService: service);

    final rules = await repository.listRules();
    expect(rules.single.name, '星辰');
    expect(rules.single.keywords, <String>['星辰']);

    final saved = await repository.saveRule(_rule);
    expect(saved.id, 'r1');
    final removed = await repository.deleteRule('r1');
    expect(removed, 3);

    final started = await repository.startScan('r1');
    expect(started.jobId, 'job-1');
    expect(started.total, 100);
    expect(started.isRunning, isTrue);

    final polled = await repository.fetchScanStatus(jobId: 'job-1');
    expect(polled?.completed, 40);
    expect(polled?.total, 100);

    expect(service.calls.map((call) => call['action']).toList(), <String>[
      NodeActions.listNovelTagRules,
      NodeActions.saveNovelTagRule,
      NodeActions.deleteNovelTagRule,
      NodeActions.startNovelTagScan,
      NodeActions.getNovelTagScanStatus,
    ]);
    for (final call in service.calls) {
      expect(call['nodeId'], 'node-a');
      // 请求参数只携带规则/进度信息，绝不包含全库正文
      expect(call['params'].toString().contains('正文内容'), isFalse);
    }
    final saveParams =
        service.calls[1]['params'] as Map<String, dynamic>;
    expect((saveParams['rule'] as Map<String, dynamic>)['name'], '星辰');
    final statusParams =
        service.calls[4]['params'] as Map<String, dynamic>;
    expect(statusParams['job_id'], 'job-1');

    // 节点返回 null 时表示没有任务
    service.responses[NodeActions.getNovelTagScanStatus] = <String, dynamic>{
      'data': null,
    };
    expect(await repository.fetchScanStatus(), isNull);
  });
}
