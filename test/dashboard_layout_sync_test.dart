import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

DashboardWidgetItem item(String id) => DashboardWidgetItem(widgetId: id);

DashboardLayoutDocument layoutDocument(
  List<String> ids, {
  int revision = 0,
  String sectionId = 'section_main',
}) {
  return DashboardLayoutDocument(
    revision: revision,
    sections: [
      DashboardSection(
        id: sectionId,
        title: '主要',
        items: [for (final id in ids) item(id)],
      ),
    ],
  );
}

class FakeDashboardLayoutRemote extends DashboardLayoutRemoteDataSource {
  final Map<String, DashboardLayoutDocument> documents = {};
  final Map<String, int> fetchCounts = {};
  final Map<String, int> saveCounts = {};
  final List<String> savedNodeIds = [];
  final List<DashboardLayoutDocument> savedDocuments = [];

  Future<DashboardLayoutDocument> Function(String nodeId)? fetchHook;
  Future<DashboardLayoutDocument> Function(
    String nodeId,
    DashboardLayoutDocument document,
  )?
  saveHook;

  @override
  Future<DashboardLayoutDocument> fetch(String nodeId) async {
    fetchCounts[nodeId] = (fetchCounts[nodeId] ?? 0) + 1;
    final hook = fetchHook;
    if (hook != null) return hook(nodeId);
    final document = documents[nodeId];
    if (document == null) throw StateError('测试节点没有布局: $nodeId');
    return document;
  }

  @override
  Future<DashboardLayoutDocument> save(
    String nodeId,
    DashboardLayoutDocument document,
  ) async {
    saveCounts[nodeId] = (saveCounts[nodeId] ?? 0) + 1;
    savedNodeIds.add(nodeId);
    savedDocuments.add(document);
    final hook = saveHook;
    if (hook != null) return hook(nodeId, document);

    // 与节点实现一致：以节点当前 revision 为基准递增，并保存客户端分区。
    final currentRevision = documents[nodeId]?.revision ?? 0;
    final saved = DashboardLayoutDocument(
      revision: currentRevision > document.revision
          ? currentRevision + 1
          : document.revision + 1,
      updatedAt: '2026-12-09T10:00:00Z',
      sections: document.sections,
    );
    documents[nodeId] = saved;
    return saved;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late String activeNodeId;
  late FakeDashboardLayoutRemote remote;
  late List<DashboardLayoutService> services;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    activeNodeId = '';
    remote = FakeDashboardLayoutRemote();
    services = [];
  });

  tearDown(() {
    for (final service in services) {
      service.stopSync();
    }
  });

  DashboardLayoutService createService({
    Duration pollInterval = const Duration(milliseconds: 20),
    SharedPreferences? preferences,
  }) {
    final service = DashboardLayoutService(
      remote: remote,
      activeNodeIdReader: () => activeNodeId,
      prefs: preferences ?? prefs,
      pollInterval: pollInterval,
    );
    services.add(service);
    return service;
  }

  List<String> idsOf(DashboardLayoutService service) => service.widgetIds;

  Future<void> waitUntil(bool Function() condition) async {
    for (var index = 0; index < 100; index++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('等待条件超时');
  }

  test('本机布局只读写 v2，不调用远程数据源', () async {
    final service = createService();
    await service.ensureInitialized();
    await service.remove(DashboardWidgets.cpu);
    await service.flushPendingSaves();

    expect(remote.fetchCounts, isEmpty);
    expect(remote.saveCounts, isEmpty);
    expect(service.syncStatus.value, DashboardSyncStatus.local);
    expect(idsOf(service), isNot(contains(DashboardWidgets.cpu)));
    expect(prefs.getString(DashboardLayoutService.layoutV2Key), isNotNull);
  });

  test('旧 v1 空列表迁移为一个空分区且保持空布局', () async {
    SharedPreferences.setMockInitialValues({
      DashboardLayoutService.storageKey: <String>[],
    });
    prefs = await SharedPreferences.getInstance();
    final service = createService();
    await service.ensureInitialized();

    expect(service.sections, hasLength(1));
    expect(service.sections.single.items, isEmpty);
    expect(service.widgetIds, isEmpty);
    expect(prefs.getString(DashboardLayoutService.layoutV2Key), isNotNull);
  });

  test('远程先显示节点缓存并标记 loading，fetch 后应用并写对应缓存', () async {
    const nodeId = 'node-a';
    final cached = layoutDocument([DashboardWidgets.memory], revision: 3);
    await prefs.setString(
      DashboardLayoutService.nodeCacheKey(nodeId),
      jsonEncode(cached.toJson()),
    );
    final fetched = layoutDocument([DashboardWidgets.cpu], revision: 4);
    final completer = Completer<DashboardLayoutDocument>();
    remote.fetchHook = (_) => completer.future;
    activeNodeId = nodeId;

    final service = createService();
    final initialization = service.ensureInitialized();
    await waitUntil(() => service.isReady.value);

    expect(idsOf(service), [DashboardWidgets.memory]);
    expect(service.syncStatus.value, DashboardSyncStatus.loading);

    completer.complete(fetched);
    await initialization;

    expect(idsOf(service), [DashboardWidgets.cpu]);
    expect(service.document!.revision, 4);
    expect(service.syncStatus.value, DashboardSyncStatus.synced);
    final cachedJson =
        jsonDecode(
              prefs.getString(DashboardLayoutService.nodeCacheKey(nodeId))!,
            )
            as Map<String, dynamic>;
    expect(cachedJson['revision'], 4);
  });

  test('A 的迟到响应在切到 B 后丢弃，B 的刷新与保存只使用 B', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    remote.documents['B'] = layoutDocument([
      DashboardWidgets.memory,
    ], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    final staleCompleter = Completer<DashboardLayoutDocument>();
    remote.fetchHook = (_) => staleCompleter.future;
    final staleRefresh = service.refreshFromRemote();
    await waitUntil(() => remote.fetchCounts['A'] == 2);

    activeNodeId = 'B';
    remote.fetchHook = null;
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.memory]);

    staleCompleter.complete(
      layoutDocument([DashboardWidgets.tx], revision: 99),
    );
    await staleRefresh;
    expect(idsOf(service), [DashboardWidgets.memory]);
    expect(service.document!.revision, 1);

    final bDocument = service.document!.addWidget(
      'section_main',
      item(DashboardWidgets.ledger),
    );
    await service.updateDocument(bDocument, source: service.mutationContext!);
    await service.flushPendingSaves();

    expect(remote.savedNodeIds, everyElement('B'));
    expect(
      remote.savedDocuments.single.sections
          .expand((s) => s.items)
          .map((i) => i.widgetId),
      [DashboardWidgets.memory, DashboardWidgets.ledger],
    );
  });

  test('节点从未保存时播种默认布局，不把空壳当成用户空布局', () async {
    activeNodeId = 'fresh';
    remote.documents['fresh'] = layoutDocument([], revision: 0);
    final saved = Completer<void>();
    remote.saveHook = (nodeId, document) async {
      await saved.future;
      final savedDocument = layoutDocument(
        document.sections
            .expand((s) => s.items.map((i) => i.widgetId))
            .toList(),
        revision: 1,
      );
      remote.documents[nodeId] = savedDocument;
      return savedDocument;
    };
    final service = createService();
    final initialized = service.ensureInitialized();
    await waitUntil(() => remote.saveCounts['fresh'] == 1);

    expect(service.widgetIds, contains(DashboardWidgets.cpu));
    expect(service.dirty, isTrue);
    saved.complete();
    await initialized;
    await service.flushPendingSaves();
    expect(remote.saveCounts['fresh'], 1);
    expect(service.dirty, isFalse);
    expect(
      remote.savedDocuments.single.sections
          .expand((section) => section.items)
          .toList(),
      isNotEmpty,
    );
  });

  test('首次连接空节点不会把本机自定义布局复制到远程', () async {
    await prefs.setString(
      DashboardLayoutService.layoutV2Key,
      jsonEncode(
        layoutDocument([DashboardWidgets.clock], revision: 9).toJson(),
      ),
    );
    activeNodeId = 'fresh-independent';
    remote.documents['fresh-independent'] = layoutDocument([], revision: 0);
    final service = createService();
    await service.ensureInitialized();
    await service.flushPendingSaves();

    expect(service.widgetIds, isNot(contains(DashboardWidgets.clock)));
    expect(service.widgetIds, contains(DashboardWidgets.cpu));
    final defaultSectionIds = DashboardLayoutDocument.migrateV1(
      DashboardWidgetCatalog.defaultIds,
      kindOf: (id) => DashboardWidgetCatalog.byId[id]?.kind,
    ).sections.map((section) => section.id);
    expect(
      remote.savedDocuments.single.sections.map((section) => section.id),
      defaultSectionIds,
    );
  });

  test('revision>=1 的已保存空布局不会被默认组件重新填满', () async {
    activeNodeId = 'empty';
    remote.documents['empty'] = layoutDocument([], revision: 1);
    final service = createService();
    await service.ensureInitialized();
    await service.refreshFromRemote();

    expect(service.widgetIds, isEmpty);
    expect(service.dirty, isFalse);
    expect(remote.saveCounts['empty'], isNull);
  });

  test('首次播种保存失败保留默认草稿，恢复后 retrySync 可写入', () async {
    activeNodeId = 'fresh-retry';
    remote.documents['fresh-retry'] = layoutDocument([], revision: 0);
    var fail = true;
    remote.saveHook = (nodeId, document) async {
      if (fail) throw StateError('节点暂不可写');
      final savedDocument = DashboardLayoutDocument(
        revision: 1,
        updatedAt: '2026-12-10T00:00:00Z',
        sections: document.sections,
      );
      remote.documents[nodeId] = savedDocument;
      return savedDocument;
    };
    final service = createService();
    await service.ensureInitialized();
    await waitUntil(() => service.dirty);
    await service.flushPendingSaves();

    expect(service.dirty, isTrue);
    expect(service.syncStatus.value, DashboardSyncStatus.error);
    expect(service.widgetIds, contains(DashboardWidgets.cpu));

    fail = false;
    await service.retrySync();
    expect(service.dirty, isFalse);
    expect(service.widgetIds, contains(DashboardWidgets.cpu));
  });

  test('两台客户端通过同一节点轮询收敛组件新增与尺寸修改', () async {
    activeNodeId = 'shared';
    remote.documents['shared'] = layoutDocument([
      DashboardWidgets.cpu,
    ], revision: 1);
    final deviceA = createService(preferences: _MemoryPreferences());
    final deviceB = createService(preferences: _MemoryPreferences());
    await deviceA.ensureInitialized();
    await deviceB.ensureInitialized();
    await deviceA.startSync();
    await deviceB.startSync();

    await deviceA.add(DashboardWidgets.clock);
    await deviceA.flushPendingSaves();
    await waitUntil(() => idsOf(deviceB).contains(DashboardWidgets.clock));
    expect(deviceB.document!.revision, greaterThan(1));

    await deviceB.resizeWidget(DashboardWidgets.cpu, DashboardWidgetSize.large);
    await deviceB.flushPendingSaves();
    await waitUntil(
      () =>
          deviceA.document?.itemById(DashboardWidgets.cpu)?.size ==
          DashboardWidgetSize.large,
    );
    expect(remote.saveCounts['shared'], 2);
    expect(deviceA.dirty, isFalse);
    expect(deviceB.dirty, isFalse);
  });

  test('A→B→本机连续切换后使用本机文档，再回 B 仍读取 B 缓存', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    remote.documents['B'] = layoutDocument([
      DashboardWidgets.memory,
    ], revision: 1);
    await prefs.setString(
      DashboardLayoutService.layoutV2Key,
      jsonEncode(
        layoutDocument([DashboardWidgets.ledger], revision: 7).toJson(),
      ),
    );
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    activeNodeId = 'B';
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.memory]);

    activeNodeId = '';
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.ledger]);
    expect(service.syncStatus.value, DashboardSyncStatus.local);

    activeNodeId = 'B';
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.memory]);
    expect(remote.savedNodeIds, isEmpty);
  });

  test('切换节点前来不及 debounce 的 A 草稿仍保存到 A，不写入 B', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    remote.documents['B'] = layoutDocument([
      DashboardWidgets.memory,
    ], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    await service.remove(DashboardWidgets.cpu);
    activeNodeId = 'B';
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.memory]);

    await service.flushPendingSaves();

    expect(remote.savedNodeIds, contains('A'));
    final aSaveIndex = remote.savedNodeIds.lastIndexOf('A');
    expect(
      remote.savedDocuments[aSaveIndex].sections.expand(
        (section) => section.items,
      ),
      isEmpty,
    );
    expect(idsOf(service), [DashboardWidgets.memory]);
  });

  test('dirty 时不应用轮询版本，保存成功后更新 revision 并解除 dirty', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    await service.remove(DashboardWidgets.cpu);
    remote.documents['A'] = layoutDocument([DashboardWidgets.tx], revision: 9);
    await service.refreshFromRemote();

    expect(service.syncStatus.value, DashboardSyncStatus.dirty);
    expect(service.widgetIds, isEmpty);
    expect(service.pendingRemoteDocument, isNotNull);

    await service.flushPendingSaves();

    expect(service.widgetIds, isEmpty);
    expect(service.document!.revision, 10);
    expect(service.dirty, isFalse);
    expect(service.syncStatus.value, DashboardSyncStatus.synced);
    expect(remote.saveCounts['A'], 1);
    final cached =
        jsonDecode(prefs.getString(DashboardLayoutService.nodeCacheKey('A'))!)
            as Map<String, dynamic>;
    expect(cached['revision'], 10);
  });

  test('保存失败保留草稿、dirty 和错误，retrySync 可成功', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    var fail = true;
    remote.saveHook = (nodeId, document) async {
      if (fail) throw StateError('网络断开');
      final saved = layoutDocument(
        document.sections
            .expand((section) => section.items)
            .map((i) => i.widgetId)
            .toList(),
        revision: 2,
      );
      remote.documents[nodeId] = saved;
      return saved;
    };

    await service.remove(DashboardWidgets.cpu);
    await service.flushPendingSaves();

    expect(service.widgetIds, isEmpty);
    expect(service.dirty, isTrue);
    expect(service.syncStatus.value, DashboardSyncStatus.error);
    expect(service.syncError.value, contains('旧节点'));

    fail = false;
    await service.retrySync();

    expect(service.dirty, isFalse);
    expect(service.syncStatus.value, DashboardSyncStatus.synced);
    expect(service.syncError.value, isEmpty);
    expect(remote.saveCounts['A'], 2);
  });

  test('旧节点不支持布局时标记 unsupported，不读取本机布局冒充远程', () async {
    SharedPreferences.setMockInitialValues({
      DashboardLayoutService.layoutV2Key: jsonEncode(
        layoutDocument([
          DashboardWidgets.game,
        ], sectionId: 'local_custom').toJson(),
      ),
    });
    prefs = await SharedPreferences.getInstance();
    activeNodeId = 'legacy';
    remote.fetchHook = (_) async {
      throw StateError('未知 action: get_dashboard_layout');
    };
    final service = createService();

    await service.ensureInitialized();
    await service.refreshFromRemote();

    expect(service.syncStatus.value, DashboardSyncStatus.unsupported);
    expect(service.syncError.value, contains('版本较旧'));
    // 本机唯一的 feature_tools 自定义布局绝不能被当成远程文档；
    // 远程无缓存时只允许使用与本机存储无关的内置默认模板。
    expect(service.widgetIds, isNot(contains(DashboardWidgets.game)));
    expect(
      service.document!.sections.any((section) => section.id == 'local_custom'),
      isFalse,
    );
    expect(prefs.getString(DashboardLayoutService.layoutV2Key), isNotNull);
  });

  test('初始化等待期间 stopSync 后，恢复的 startSync 不会再启动轮询', () async {
    activeNodeId = 'A';
    final initialFetch = Completer<DashboardLayoutDocument>();
    remote.fetchHook = (_) => initialFetch.future;
    final service = createService();

    final starting = service.startSync();
    await waitUntil(() => remote.fetchCounts['A'] == 1);
    service.stopSync();
    initialFetch.complete(
      layoutDocument([DashboardWidgets.cpu], revision: 1),
    );
    await starting;
    remote.fetchHook = null;

    // stop 使本次启动失效：除初始化自身的一次拉取外，不应再立即刷新或定时轮询。
    expect(remote.fetchCounts['A'], 1);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(remote.fetchCounts['A'], 1);
  });

  test('startSync 周期轮询，stopSync 后不再发起请求', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    final thirdFetch = Completer<void>();
    remote.fetchHook = (nodeId) async {
      final count = remote.fetchCounts[nodeId] ?? 0;
      if (count >= 3 && !thirdFetch.isCompleted) thirdFetch.complete();
      return remote.documents[nodeId]!;
    };

    await service.startSync();
    await thirdFetch.future.timeout(const Duration(seconds: 2));
    service.stopSync();
    final stoppedCount = remote.fetchCounts['A']!;
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(remote.fetchCounts['A'], stoppedCount);
  });

  test('保存严格串行，保存中的连续编辑会继续保存最新草稿', () async {
    remote.documents['A'] = layoutDocument([
      DashboardWidgets.cpu,
      DashboardWidgets.memory,
    ], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    final firstSave = Completer<DashboardLayoutDocument>();
    final secondSave = Completer<DashboardLayoutDocument>();
    final saveCompleters = [firstSave, secondSave];
    var activeSaves = 0;
    var maxActiveSaves = 0;
    remote.saveHook = (nodeId, document) async {
      final index = remote.saveCounts[nodeId]! - 1;
      activeSaves++;
      maxActiveSaves = activeSaves > maxActiveSaves
          ? activeSaves
          : maxActiveSaves;
      final saved = await saveCompleters[index].future;
      activeSaves--;
      return saved;
    };

    final firstDocument = service.document!.removeWidget(DashboardWidgets.cpu);
    unawaited(
      service.updateDocument(
        firstDocument,
        immediate: true,
        source: service.mutationContext!,
      ),
    );
    await waitUntil(() => remote.saveCounts['A'] == 1);

    final secondDocument = firstDocument.removeWidget(DashboardWidgets.memory);
    unawaited(
      service.updateDocument(
        secondDocument,
        immediate: true,
        source: service.mutationContext!,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(remote.saveCounts['A'], 1, reason: '第一次保存未结束时不能并发');

    firstSave.complete(layoutDocument([DashboardWidgets.memory], revision: 2));
    await waitUntil(() => remote.saveCounts['A'] == 2);
    secondSave.complete(layoutDocument([], revision: 3));
    await service.flushPendingSaves();

    expect(maxActiveSaves, 1);
    expect(service.widgetIds, isEmpty);
    expect(remote.savedDocuments[1].sections.single.items, isEmpty);
    expect(service.document!.revision, 3);
  });

  test('交互期间只暂存较新远端文档，endInteraction 后应用', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    service.beginInteraction();
    remote.documents['A'] = layoutDocument([DashboardWidgets.tx], revision: 2);
    await service.refreshFromRemote();

    expect(service.widgetIds, [DashboardWidgets.cpu]);
    expect(service.pendingRemoteDocument!.revision, 2);

    service.endInteraction();
    await waitUntil(() => service.widgetIds.contains(DashboardWidgets.tx));
    expect(service.pendingRemoteDocument, isNull);
  });

  test('A 响应在缓存写入 await 期间切到 B，返回后不得覆盖 B', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    remote.documents['B'] = layoutDocument([
      DashboardWidgets.memory,
    ], revision: 1);
    activeNodeId = 'A';
    final cachePrefs = _BlockingCachePrefs();
    final service = createService(preferences: cachePrefs);
    final staleRefresh = service.ensureInitialized();
    await waitUntil(() => cachePrefs.writeCalls > 0);

    activeNodeId = 'B';
    await service.refreshFromRemote();
    expect(idsOf(service), [DashboardWidgets.memory]);

    cachePrefs.releaseWrite();
    await staleRefresh;
    expect(idsOf(service), [DashboardWidgets.memory]);
    expect(service.document!.revision, 1);
  });

  test('旧节点来源的文档在切换后提交会被拒绝，不保存到新节点', () async {
    remote.documents['A'] = layoutDocument([DashboardWidgets.cpu], revision: 1);
    remote.documents['B'] = layoutDocument([
      DashboardWidgets.memory,
    ], revision: 1);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    final staleSource = service.mutationContext!;
    final staleDocument = service.document!.removeWidget(DashboardWidgets.cpu);
    activeNodeId = 'B';
    await service.refreshFromRemote();

    final committed = await service.updateDocument(
      staleDocument,
      source: staleSource,
    );
    expect(committed, isFalse);
    expect(idsOf(service), [DashboardWidgets.memory]);
    expect(remote.savedNodeIds, isEmpty);
    expect(service.dirty, isFalse);
  });

  test('远程未知组件保留在完整文档中，不导致整份读取或缓存失败', () async {
    const futureWidget = 'widget_from_future_version';
    remote.documents['A'] = layoutDocument([
      DashboardWidgets.cpu,
      futureWidget,
    ], revision: 4);
    activeNodeId = 'A';
    final service = createService();
    await service.ensureInitialized();

    expect(
      service.widgetIds,
      containsAll([DashboardWidgets.cpu, futureWidget]),
    );
    final cached = prefs.getString(DashboardLayoutService.nodeCacheKey('A'));
    expect(cached, contains(futureWidget));
  });

  test('损坏 v2 记录错误并回退默认，且不立即覆盖原值', () async {
    const corrupted = '{not-json';
    await prefs.setString(DashboardLayoutService.layoutV2Key, corrupted);
    final service = createService();
    await service.ensureInitialized();

    expect(service.widgetIds, DashboardWidgetCatalog.defaultIds);
    expect(prefs.getString(DashboardLayoutService.layoutV2Key), corrupted);
  });
}

/// 两台测试设备使用各自独立的本地缓存，不共享 SharedPreferences 单例。
class _MemoryPreferences implements SharedPreferences {
  final Map<String, Object> values = {};

  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  String? getString(String key) => values[key] as String?;

  @override
  Object? get(String key) => values[key];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 只阻塞远程布局缓存写入，用来制造真实的 await 竞态窗口。
class _BlockingCachePrefs implements SharedPreferences {
  final Map<String, Object> _values = {};
  final Completer<void> _release = Completer<void>();
  int writeCalls = 0;
  bool _blocked = false;

  void releaseWrite() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<bool> setString(String key, String value) async {
    writeCalls++;
    if (!_blocked) {
      _blocked = true;
      await _release.future;
    }
    _values[key] = value;
    return true;
  }

  @override
  String? getString(String key) => _values[key] as String?;

  @override
  Object? get(String key) => _values[key];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
