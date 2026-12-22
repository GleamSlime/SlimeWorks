import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/view_models/markdown/markdown_backup_scheduler.dart';

void main() {
  final dec14 = DateTime(2026, 12, 14);

  late NodeSettingsService nodes;
  late FakeBackupApi api;
  late DateTime now;
  late int generationResets;

  setUp(() {
    nodes = NodeSettingsService();
    api = FakeBackupApi(nodes);
    now = dec14;
    generationResets = 0;
  });

  MarkdownBackupScheduler createScheduler() => MarkdownBackupScheduler(
    api: api,
    nodes: nodes,
    resetNodeGeneration: () => generationResets++,
    now: () => now,
  );

  test('计划前已武装，相邻轮询跨点只自动运行一次并传当天日期', () async {
    now = DateTime(2026, 12, 14, 19, 59, 20);
    final scheduler = createScheduler();
    await scheduler.checkNow();
    expect(api.runs, isEmpty);

    now = DateTime(2026, 12, 14, 20, 0, 20);
    api.status = const MarkdownBackupStatus(lastScheduledDate: '');
    await scheduler.checkNow();
    expect(api.runs, ['2026-12-14']);
    expect(api.lastForce, isFalse);

    await scheduler.checkNow();
    expect(api.runs, hasLength(1), reason: '当天不能重复触发');
    scheduler.dispose();
  });

  test('未到点、启动时已过点和晚上启动均不补发', () async {
    now = DateTime(2026, 12, 14, 19, 0);
    var scheduler = createScheduler();
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 19, 30);
    await scheduler.checkNow();
    expect(api.runs, isEmpty);
    scheduler.dispose();

    now = DateTime(2026, 12, 14, 20, 0, 1);
    scheduler = createScheduler();
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 20, 0, 30);
    await scheduler.checkNow();
    expect(api.runs, isEmpty, reason: '启动前已过点，当天不补发');
    scheduler.dispose();

    now = DateTime(2026, 12, 14, 21, 0);
    scheduler = createScheduler();
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 21, 0, 45);
    await scheduler.checkNow();
    expect(api.runs, isEmpty);
    scheduler.dispose();
  });

  test('长休眠或长离线超过相邻窗口，恢复后当天不补发', () async {
    now = DateTime(2026, 12, 14, 19, 58, 30);
    final scheduler = createScheduler();
    await scheduler.checkNow();

    now = DateTime(2026, 12, 14, 20, 3, 40);
    await scheduler.checkNow(force: true);
    expect(api.runs, isEmpty);

    now = DateTime(2026, 12, 14, 20, 4, 20);
    await scheduler.checkNow(force: true);
    expect(api.runs, isEmpty, reason: '错过后不能因后续轮询反复尝试补发');
    scheduler.dispose();
  });

  test('计划前发起的状态请求即使跨点较久，返回后仍允许触发', () async {
    now = DateTime(2026, 12, 14, 19, 58);
    final scheduler = createScheduler();
    await scheduler.checkNow();

    final pending = Completer<MarkdownBackupStatus>();
    api.statusCompleter = pending;
    now = DateTime(2026, 12, 14, 19, 59, 50);
    final request = scheduler.checkNow();
    await Future<void>.delayed(Duration.zero);
    now = DateTime(2026, 12, 14, 20, 6);
    pending.complete(const MarkdownBackupStatus());
    await request;

    expect(api.runs, ['2026-12-14']);
    scheduler.dispose();
  });

  test('00:00 跨日使用新日期触发，不受“当天 00:00 已过”影响', () async {
    now = DateTime(2026, 12, 13, 23, 59, 30);
    api.config = const MarkdownBackupConfig(dailyTime: '00:00', enabled: true);
    final scheduler = createScheduler();
    await scheduler.checkNow();

    now = DateTime(2026, 12, 14, 0, 0, 15);
    await scheduler.checkNow();
    expect(api.runs, ['2026-12-14']);
    scheduler.dispose();
  });

  test('计划时间修改后旧武装时点失效，不会按旧时间误触发', () async {
    now = DateTime(2026, 12, 14, 19, 59, 20);
    final scheduler = createScheduler();
    await scheduler.checkNow();

    api.config = const MarkdownBackupConfig(enabled: true, dailyTime: '21:00');
    now = DateTime(2026, 12, 14, 20, 0, 20);
    await scheduler.checkNow();
    expect(api.runs, isEmpty);

    now = DateTime(2026, 12, 14, 20, 59, 20);
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 21, 0, 20);
    await scheduler.checkNow();
    expect(api.runs, ['2026-12-14']);
    scheduler.dispose();
  });

  test('节点已记录的 lastScheduledDate 阻止重复运行', () async {
    now = DateTime(2026, 12, 14, 19, 59, 30);
    api.status = const MarkdownBackupStatus(lastScheduledDate: '2026-12-14');
    final scheduler = createScheduler();
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 20, 0, 20);
    await scheduler.checkNow();
    expect(api.runs, isEmpty);
    scheduler.dispose();
  });

  test('run 请求失败后当天不自动重试', () async {
    now = DateTime(2026, 12, 14, 19, 59, 30);
    final scheduler = createScheduler();
    await scheduler.checkNow();
    api.runError = const MarkdownException('发送失败');
    now = DateTime(2026, 12, 14, 20, 0, 20);
    await scheduler.checkNow();
    now = DateTime(2026, 12, 14, 20, 1, 5);
    await scheduler.checkNow(force: true);
    expect(api.runs, ['2026-12-14']);
    scheduler.dispose();
  });

  test('状态读取失败按 1 分钟起步指数退避，成功后复位', () async {
    fakeAsync((async) {
      final start = DateTime(2026, 12, 14, 19, 0);
      now = start;
      api.statusError = const MarkdownException('offline');
      final scheduler = createScheduler();
      unawaited(scheduler.checkNow(force: true));
      async.elapse(Duration.zero);
      expect(api.statusReads, 1);

      now = start.add(const Duration(seconds: 45));
      unawaited(scheduler.checkNow());
      async.elapse(Duration.zero);
      expect(api.statusReads, 1, reason: '首次失败后一分钟内不重复读');

      now = start.add(const Duration(seconds: 61));
      unawaited(scheduler.checkNow());
      async.elapse(Duration.zero);
      expect(api.statusReads, 2);

      now = start.add(const Duration(minutes: 2));
      unawaited(scheduler.checkNow(force: true));
      async.elapse(Duration.zero);
      expect(api.statusReads, 3, reason: '显式恢复检查可立即探测');

      api.statusError = null;
      unawaited(scheduler.checkNow(force: true));
      async.elapse(Duration.zero);
      expect(api.statusReads, 4);
      scheduler.dispose();
    });
  });

  test('旧节点 unsupported 只挂起当前节点，切换后重新探测', () async {
    nodes.activeNodeId.value = 'a';
    var unsupportedA = true;
    api.statusHandler = () {
      if (nodes.activeNodeId.value == 'a' && unsupportedA) {
        throw const MarkdownException(
          '当前节点不支持邮件备份，请升级',
          code: 'markdown_backup_unsupported',
        );
      }
      return const MarkdownBackupStatus();
    };
    final scheduler = createScheduler();
    await scheduler.checkNow();
    expect(scheduler.unsupported, isTrue);
    final readsBeforeRetry = api.statusReads;
    await scheduler.checkNow(force: true);
    expect(api.statusReads, readsBeforeRetry, reason: '旧节点不应反复自动重试');

    nodes.activeNodeId.value = 'b';
    await Future<void>.delayed(Duration.zero);
    expect(generationResets, 1);
    expect(scheduler.unsupported, isFalse);
    expect(scheduler.suspended, isFalse);

    unsupportedA = false;
    nodes.activeNodeId.value = 'a';
    await Future<void>.delayed(Duration.zero);
    expect(scheduler.unsupported, isFalse);
    expect(generationResets, 2);
    scheduler.dispose();
  });

  test('切节点重置退避和去重，旧节点迟到响应不能武装新节点', () async {
    nodes.activeNodeId.value = 'a';
    now = DateTime(2026, 12, 14, 19, 59, 20);
    final oldCompleter = Completer<MarkdownBackupConfig>();
    api.configCompleter = oldCompleter;
    final scheduler = createScheduler();
    final oldCheck = scheduler.checkNow();
    await Future<void>.delayed(Duration.zero);

    api.configCompleter = null;
    nodes.activeNodeId.value = 'b';
    await Future<void>.delayed(Duration.zero);
    expect(generationResets, 1);
    await scheduler.checkNow(force: true);

    oldCompleter.complete(const MarkdownBackupConfig(enabled: true));
    await oldCheck;
    now = DateTime(2026, 12, 14, 20, 0, 20);
    await scheduler.checkNow();
    expect(api.runs, ['2026-12-14']);
    expect(api.runNodes, ['b']);
    scheduler.dispose();
  });

  test('空闲不轮询状态，只在计划时点触发一次，dispose 后不再请求', () {
    fakeAsync((async) {
      final start = DateTime(2026, 12, 14, 19, 59, 20);
      now = start;
      final scheduler = createScheduler();
      scheduler.start();
      async.elapse(Duration.zero);
      expect(api.statusReads, 1, reason: '启动只查询一次');

      now = start.add(const Duration(seconds: 20));
      async.elapse(const Duration(seconds: 20));
      expect(api.statusReads, 1, reason: '计划前空闲不轮询 markdown_backup_status');
      expect(api.runs, isEmpty);

      now = start.add(const Duration(seconds: 45));
      async.elapse(const Duration(seconds: 25));
      expect(api.runs, ['2026-12-14']);
      final calls = api.statusReads;

      scheduler.dispose();
      now = start.add(const Duration(minutes: 3));
      async.elapse(const Duration(minutes: 3));
      expect(api.statusReads, calls);
    });
  });
}

class FakeBackupApi implements MarkdownBackupApi {
  FakeBackupApi(this._nodes);

  final NodeSettingsService _nodes;

  MarkdownBackupConfig config = const MarkdownBackupConfig(enabled: true);
  MarkdownBackupStatus status = const MarkdownBackupStatus();
  Object? statusError;
  Object? runError;
  Completer<MarkdownBackupConfig>? configCompleter;
  Completer<MarkdownBackupStatus>? statusCompleter;
  MarkdownBackupStatus Function()? statusHandler;
  final List<String> runs = [];
  final List<String> runNodes = [];
  bool lastForce = false;
  int statusReads = 0;

  @override
  Future<MarkdownBackupConfig> getBackupConfig() async {
    final completer = configCompleter;
    if (completer != null) return completer.future;
    return config;
  }

  @override
  Future<MarkdownBackupStatus> getBackupStatus() async {
    statusReads++;
    final handler = statusHandler;
    if (handler != null) return handler();
    final error = statusError;
    if (error != null) throw error;
    final completer = statusCompleter;
    if (completer != null) return completer.future;
    return status;
  }

  @override
  Future<MarkdownBackupStatus> runBackup({
    bool force = false,
    String? scheduledDate,
  }) async {
    runs.add(scheduledDate ?? '');
    lastForce = force;
    runNodes.add(_nodes.activeNodeId.value);
    final error = runError;
    if (error != null) throw error;
    return status;
  }

  @override
  Future<MarkdownBackupConfig> saveBackupConfig(
    MarkdownBackupConfig config,
  ) async => config;

  @override
  Future<void> setBackupSecret({
    required String kind,
    required String value,
    String? vaultId,
  }) async {}

  @override
  Future<void> clearBackupSecret({
    required String kind,
    String? vaultId,
  }) async {}

  @override
  Future<void> testBackupSmtp() async {}
}
