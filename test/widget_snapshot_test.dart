import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_transport.dart';
import 'package:slime_works/core/services/widget/widget_bridge.dart';
import 'package:slime_works/core/services/widget/widget_snapshot.dart';
import 'package:slime_works/core/services/widget/widget_snapshot_coordinator.dart';

void main() {
  group('Widget deep link', () {
    test('三类组件链接映射到现有路由', () {
      expect(
        WidgetDeepLink.parse(Uri.parse('slimeworks://widget/power'))?.location,
        '/power-stats',
      );
      expect(
        WidgetDeepLink.parse(
          Uri.parse('slimeworks-macos://widget/power'),
        )?.location,
        '/power-stats',
      );
      expect(
        WidgetDeepLink.parse(
          Uri.parse('slimeworks://widget/mijia/overview'),
        )?.location,
        '/mijia',
      );
      expect(
        WidgetDeepLink.parse(
          Uri.parse(
            'slimeworks://widget/mijia/device?did=plug%2F42%20%E4%B8%AD',
          ),
        )?.location,
        '/mijia/stats?did=plug%2F42%20%E4%B8%AD',
      );
    });

    test('拒绝任意路径、外部 scheme、缺少 did 和超长 did', () {
      final invalid = [
        'https://widget/power',
        'slimeworks-macos://widget/other',
        'slimeworks://widget/other',
        'slimeworks://widget/power/extra',
        'slimeworks://widget/mijia/device',
        'slimeworks://widget/mijia/device?did=',
        'slimeworks://widget/mijia/device?did=${'a' * 257}',
        'slimeworks://widget/%2e%2e/dashboard',
      ];
      for (final raw in invalid) {
        expect(WidgetDeepLink.parse(Uri.parse(raw)), isNull, reason: raw);
      }
    });
  });

  group('Widget snapshot privacy', () {
    final payload = <String, dynamic>{
      'schema_version': 1,
      'kind': 'mijia',
      'generated_at': 1765432100,
      'state': 'ok',
      'data': <String, dynamic>{
        'current_power_w': 123.4,
        'today_kwh': 5.6,
        'devices': [
          {'did': 'secret-id', 'name': '卧室插座', 'today_kwh': 2.3},
        ],
        'trend': [
          {'timestamp': 1, 'avg_power': 100.0},
        ],
      },
    };

    test('隐私模式移除可识别数据但保留渲染所需结构', () {
      final hidden = buildPrivateWidgetSnapshot(payload);
      final data = hidden['data'] as Map<String, dynamic>;

      expect(hidden['privacy_hidden'], isTrue);
      expect(hidden['state'], 'ok');
      expect(data.containsKey('current_power_w'), isFalse);
      expect(data.containsKey('today_kwh'), isFalse);
      expect(data['trend'], isEmpty);
      expect(data['devices'], isEmpty);
      expect(jsonEncode(hidden), isNot(contains('卧室插座')));
      expect(jsonEncode(hidden), isNot(contains('secret-id')));
      expect(jsonEncode(hidden), isNot(contains('123.4')));
      expect((payload['data'] as Map)['current_power_w'], 123.4);
    });

    test('Widget 快照不写入可能包含住址的表计名称', () {
      final withMeter = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
      (withMeter['data'] as Map<String, dynamic>)['meter_name'] =
          '幸福小区 1 栋 203';

      final sanitized = sanitizeWidgetSnapshot(withMeter);

      expect(jsonEncode(sanitized), isNot(contains('meter_name')));
      expect(jsonEncode(sanitized), isNot(contains('幸福小区')));
      expect(sanitized['data']['current_power_w'], 123.4);
    });

    test('正常快照不写入节点授权字段', () {
      final withSecrets =
          jsonDecode(jsonEncode(payload)) as Map<String, dynamic>
            ..['auth_code'] = 'plain'
            ..['auth_digest'] = 'replayable'
            ..['data']['node'] = {'authCode': 'plain'};
      final sanitized = sanitizeWidgetSnapshot(withSecrets);
      final encoded = jsonEncode(sanitized);

      expect(encoded, isNot(contains('auth_code')));
      expect(encoded, isNot(contains('auth_digest')));
      expect(encoded, isNot(contains('authCode')));
      expect(encoded, isNot(contains('plain')));
      expect(sanitized['data']['current_power_w'], 123.4);
    });
  });

  group('Widget response envelope', () {
    test('兼容远程 data 包裹与字段平铺', () {
      final wrapped = normalizeWidgetSnapshotResponse({
        'success': true,
        'data': {
          'schema_version': 1,
          'kind': 'power',
          'generated_at': 1,
          'state': 'ok',
          'data': {'balance_yuan': 12},
        },
      });
      expect(wrapped['kind'], 'power');
      expect(wrapped['data']['balance_yuan'], 12);

      final flat = normalizeWidgetSnapshotResponse({
        'success': true,
        'schema_version': 1,
        'kind': 'power',
        'generated_at': 1,
        'state': 'ok',
        'data': <String, dynamic>{},
      });
      expect(flat['schema_version'], 1);
      expect(flat['success'], isTrue);
    });
  });

  group('WidgetSnapshotCoordinator', () {
    late _FakeNodes nodes;
    late _FakeSelection power;
    late _FakeSelection mijia;
    late _FakePrivacy prefs;
    late _RecordingBridge bridge;
    late _FakeFetcher fetcher;
    late DateTime now;

    setUp(() {
      nodes = _FakeNodes();
      power = _FakeSelection();
      mijia = _FakeSelection();
      prefs = _FakePrivacy();
      bridge = _RecordingBridge();
      fetcher = _FakeFetcher();
      now = DateTime.fromMillisecondsSinceEpoch(1000000);
    });

    tearDown(() {
      prefs.dispose();
    });

    WidgetSnapshotCoordinator create() => WidgetSnapshotCoordinator(
      nodes: nodes,
      power: power,
      mijia: mijia,
      prefs: prefs,
      bridge: bridge,
      fetcher: fetcher,
      clock: () => now,
      isIOS: false,
    );

    test('节点切换先 clear 再同步新节点摘要并丢弃旧快照', () async {
      fetcher.enqueue(_snapshot('power', value: 1));
      fetcher.enqueue(_snapshot('mijia', value: 1));
      final coordinator = create();
      await coordinator.refresh('power');
      bridge.clear();

      nodes.activeNodeId = 'node-b';
      await coordinator.handleNodeChange();
      fetcher.enqueue(_snapshot('power', value: 2));
      fetcher.enqueue(_snapshot('mijia', value: 2));
      await coordinator.refreshAll(immediate: true);

      expect(bridge.clearCount, 1);
      expect(bridge.credentials.map((c) => c.nodeId), everyElement('node-b'));
      expect(
        bridge.credentials.map((c) => c.digest),
        everyElement(NodeAuth.digest('auth-b')),
      );
      expect(
        bridge.credentials.every((c) => c.digest == NodeAuth.digest('auth-b')),
        isTrue,
      );
      expect(bridge.clearBeforeLastCredential, isTrue);
      expect(bridge.updates.last.nodes['power']!['id'], 'node-b');
      expect(
        bridge.updates.last.nodes['power']!['candidate_base_urls'],
        containsAll(['http://b.example', 'http://b-lan.example']),
      );
      expect(bridge.updates.last.privacyHidden, isFalse);
      expect(
        jsonEncode(bridge.updates.last.power),
        isNot(contains('"value":1')),
      );
      await coordinator.dispose();
    });

    test('本机模式下电力与米家可使用不同节点，互不覆盖配置', () async {
      nodes.activeNodeId = '';
      power.selectedNodeId = 'node-a';
      mijia.selectedNodeId = 'node-b';
      final coordinator = create();
      fetcher.enqueue(_snapshot('power'));
      fetcher.enqueue(_snapshot('mijia'));

      await coordinator.start();

      final update = bridge.updates.last;
      expect(update.nodes['power']!['id'], 'node-a');
      expect(update.nodes['mijia']!['id'], 'node-b');
      final accounts = bridge.credentials.map((c) => c.nodeId).toSet();
      expect(accounts, {'node-a', 'node-b', 'local'});
      expect(fetcher.requestsByNode['power:'], 'node-a');
      expect(fetcher.requestsByNode['mijia:'], 'node-b');
      await coordinator.dispose();
    });

    test('书库快照推送、节点切换清空并重载五类组件', () async {
      nodes.activeNodeId = 'node-a';
      power.selectedNodeId = 'node-a';
      mijia.selectedNodeId = 'node-a';
      fetcher.enqueue(_snapshot('power'));
      fetcher.enqueue(_snapshot('mijia'));
      fetcher.enqueue(_librarySnapshot('节点A书'));
      final coordinator = create();
      await coordinator.start();

      expect(fetcher.requestsByNode['library:'], 'node-a');
      expect(bridge.updates.last.library?['kind'], 'library');
      expect(jsonEncode(bridge.updates.last.library), contains('节点A书'));
      expect(
        bridge.reloads,
        containsAll([
          WidgetReloadKind.libraryFavorites,
          WidgetReloadKind.libraryLongest,
          WidgetReloadKind.libraryRecent,
          WidgetReloadKind.libraryContinue,
          WidgetReloadKind.libraryRecentImports,
        ]),
      );
      bridge.clear();

      nodes.activeNodeId = 'node-b';
      fetcher.enqueue(_snapshot('power'));
      fetcher.enqueue(_snapshot('mijia'));
      fetcher.enqueue(_librarySnapshot('节点B书'));
      await coordinator.handleNodeChange();

      expect(bridge.clearCount, 1);
      expect(fetcher.requestsByNode['library:'], 'node-b');
      expect(jsonEncode(bridge.updates.last.library), contains('节点B书'));
      expect(jsonEncode(bridge.updates.last.library), isNot(contains('节点A书')));
      await coordinator.dispose();
    });

    test('隐私切换后书库快照中的书名与作者被遮盖', () async {
      nodes.activeNodeId = '';
      fetcher.enqueue(_librarySnapshot('隐私书'));
      final coordinator = create();
      await coordinator.refresh('library');
      expect(jsonEncode(bridge.updates.last.library), contains('隐私书'));

      prefs.privacyHidden = true;
      await coordinator.handlePrivacyChanged();
      final encoded = jsonEncode(bridge.updates.last.library);
      expect(bridge.updates.last.privacyHidden, isTrue);
      expect(encoded, isNot(contains('隐私书')));
      expect(encoded, isNot(contains('作者甲')));
      await coordinator.dispose();
    });

    test('启动发现 App 未运行期间节点变化时先清空旧快照', () async {
      bridge.previousNodeIds = {'power': 'old-node', 'mijia': 'node-a'};
      fetcher.enqueue(_snapshot('power'));
      fetcher.enqueue(_snapshot('mijia'));
      final coordinator = create();

      await coordinator.start();

      expect(bridge.clearCount, 1);
      expect(bridge.updates.last.power?['data']['value'], isNull);
      await coordinator.dispose();
    });

    test('隐私切换立即推送脱敏快照并隐藏节点名称', () async {
      fetcher.enqueue(_snapshot('mijia', name: '卧室插座', did: 'secret'));
      final coordinator = create();
      await coordinator.refresh('mijia');

      prefs.privacyHidden = true;
      await coordinator.handlePrivacyChanged();

      final update = bridge.updates.last;
      expect(update.privacyHidden, isTrue);
      expect(update.nodes['mijia']!['name'], '');
      expect(update.nodes['power']!['base_url'], '');
      final encoded = jsonEncode(update.mijia);
      expect(encoded, contains('privacy_hidden'));
      expect(encoded, isNot(contains('卧室插座')));
      expect(encoded, isNot(contains('secret')));
      await coordinator.dispose();
    });

    test('请求失败保留上次数据并只标记受控的 stale 错误', () async {
      fetcher.enqueue(_snapshot('power', value: 42));
      final coordinator = create();
      await coordinator.refresh('power');
      fetcher.enqueueError(
        WidgetSnapshotFetchException.unauthorized(
          '401 https://user:secret@example/node Authorization: Bearer x',
        ),
      );

      await coordinator.refresh('power');

      final snapshot = bridge.updates.last.power!;
      expect(snapshot['data']['value'], 42);
      expect(snapshot['stale'], isTrue);
      expect(snapshot['refresh_error'], 'unauthorized');
      expect(jsonEncode(snapshot), isNot(contains('secret')));
      expect(jsonEncode(snapshot), isNot(contains('Authorization')));
      await coordinator.dispose();
    });

    test('本机模式删除页面记忆节点后清空快照且不回退本机', () async {
      nodes.activeNodeId = '';
      power.selectedNodeId = 'node-a';
      mijia.selectedNodeId = 'node-a';
      fetcher.enqueue(_snapshot('power', value: 42));
      fetcher.enqueue(_snapshot('mijia', value: 42));
      final coordinator = create();
      await coordinator.start();
      bridge.clear();
      fetcher.enqueueError(const WidgetSnapshotFetchException.offline());
      fetcher.enqueueError(const WidgetSnapshotFetchException.offline());

      nodes.nodes.remove('node-a');
      await coordinator.handleRemoteNodesChanged();

      expect(bridge.clearCount, 1);
      final update = bridge.updates.last;
      expect(update.nodes['power']!['id'], 'node-a');
      expect(update.nodes['mijia']!['id'], 'node-a');
      expect(update.power?['data'], isNot(contains('value')));
      expect(update.mijia?['data'], isNot(contains('value')));
      expect(update.power?['refresh_error'], 'offline');
      expect(fetcher.requestsByNode['power:'], 'node-a');
      await coordinator.dispose();
    });

    test('删除节点后才返回的在途旧响应不能重新写入', () async {
      final pending = Completer<Map<String, dynamic>>();
      fetcher.pending = pending;
      final coordinator = create();
      fetcher.started = Completer<void>();
      final started = fetcher.started!;
      final request = coordinator.refresh('power', immediate: true);
      await started.future;

      nodes.nodes.remove('node-a');
      fetcher.enqueueError(const WidgetSnapshotFetchException.offline());
      fetcher.enqueueError(const WidgetSnapshotFetchException.offline());
      await coordinator.handleRemoteNodesChanged();
      pending.complete(_snapshot('power', value: 99));
      await request;
      await Future<void>.delayed(Duration.zero);

      expect(
        bridge.updates.every((update) => update.power?['data']['value'] != 99),
        isTrue,
      );
      await coordinator.dispose();
    });

    test('30 秒轮询不重复触发原生 reload，1 分钟后再次请求', () async {
      fetcher.enqueue(_snapshot('power'));
      final coordinator = create();
      await coordinator.refresh('power');
      expect(bridge.reloads.single, WidgetReloadKind.power);

      now = now.add(const Duration(seconds: 30));
      fetcher.enqueue(_snapshot('power'));
      await coordinator.refresh('power');
      expect(bridge.reloads.length, 1);

      now = now.add(const Duration(seconds: 60));
      fetcher.enqueue(_snapshot('power'));
      await coordinator.refresh('power');
      expect(bridge.reloads.length, 2);
      await coordinator.dispose();
    });

    test('App 回到前台全量刷新三类快照', () async {
      nodes.activeNodeId = 'node-a';
      fetcher.enqueue(_snapshot('power', value: 1));
      fetcher.enqueue(_snapshot('mijia', value: 1));
      fetcher.enqueue(_librarySnapshot('前台书'));
      final coordinator = create();
      await coordinator.start();
      expect(fetcher.fetchCounts, {'power': 1, 'mijia': 1, 'library': 1});

      fetcher.enqueue(_snapshot('power', value: 2));
      fetcher.enqueue(_snapshot('mijia', value: 2));
      fetcher.enqueue(_librarySnapshot('前台刷新书'));
      await coordinator.handleAppResumed();

      expect(fetcher.fetchCounts, {'power': 2, 'mijia': 2, 'library': 2});
      expect(bridge.updates.last.power?['data']['value'], 2);
      expect(bridge.updates.last.mijia?['data']['value'], 2);
      expect(jsonEncode(bridge.updates.last.library), contains('前台刷新书'));
      await coordinator.dispose();
    });

    test('iOS 本机模式不发布 loopback 后台地址', () async {
      final iosCoordinator = WidgetSnapshotCoordinator(
        nodes: nodes
          ..activeNodeId = ''
          ..localAuthCode = 'local-code',
        power: power..selectedNodeId = '',
        mijia: mijia..selectedNodeId = '',
        prefs: prefs,
        bridge: bridge,
        fetcher: fetcher,
        clock: () => now,
        isIOS: true,
      );
      fetcher.enqueue(_snapshot('power'));
      await iosCoordinator.refresh('power');

      final node = bridge.updates.last.nodes['power']!;
      expect(node['is_local'], isTrue);
      expect(node['base_url'], '');
      expect(node['candidate_base_urls'], isEmpty);
      await iosCoordinator.dispose();
    });
  });

  test('MethodChannel bridge 发送约定参数且 missing plugin 安全降级', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(WidgetBridgeContract.channel);
    final calls = <MethodCall>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final bridge = MethodChannelWidgetBridge(channel);
    await bridge.updateSnapshots(
      power: const {'kind': 'power'},
      mijia: null,
      nodes: const {
        'power': {
          'id': 'n1',
          'name': '节点',
          'base_url': 'http://127.0.0.1:1',
          'candidate_base_urls': ['http://127.0.0.1:1'],
          'is_local': false,
        },
        'mijia': {
          'id': 'n1',
          'name': '节点',
          'base_url': 'http://127.0.0.1:1',
          'candidate_base_urls': ['http://127.0.0.1:1'],
          'is_local': false,
        },
      },
      privacyHidden: true,
    );
    await bridge.updateDeviceSnapshot(
      did: 'room/1 & up',
      nodeId: 'local',
      snapshot: const {'kind': 'mijia', 'state': 'ok'},
    );
    await bridge.syncNodeCredential(nodeId: 'n1', digest: 'digest');
    await bridge.reloadKind(WidgetReloadKind.mijiaOverview);

    expect(calls[0].method, 'updateSnapshots');
    expect(calls[0].arguments['privacy_hidden'], isTrue);
    expect(calls[0].arguments['nodes']['power']['id'], 'n1');
    expect(calls[1].method, 'updateDeviceSnapshot');
    expect(calls[1].arguments['key'], 'mijia.device.room/1 & up');
    expect(calls[1].arguments['node_id'], 'local');
    expect(calls[2].arguments, {'node_id': 'n1', 'digest': 'digest'});
    expect(calls[3].arguments, {'kind': 'MijiaOverviewWidget'});

    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    final missing = MethodChannelWidgetBridge(channel);
    await missing.clearSnapshots();
    expect(await missing.getInitialDeepLink(), isNull);
  });
}

Map<String, dynamic> _snapshot(
  String kind, {
  Object? value,
  String? name,
  String? did,
}) {
  return {
    'schema_version': 1,
    'kind': kind,
    'generated_at': 1,
    'state': 'ok',
    'data': {
      'value': ?value,
      if (name != null)
        'devices': [
          {'did': did, 'name': name},
        ],
    },
  };
}

Map<String, dynamic> _librarySnapshot(String title) {
  final book = <String, dynamic>{
    'id': 'book-1',
    'title': title,
    'author': '作者甲',
    'format': 'txt',
    'progress': 0.4,
    'last_read_at': 100,
    'added_at': 50,
    'reading_seconds': 3600,
    'is_favorite': true,
  };
  return <String, dynamic>{
    'schema_version': 1,
    'kind': 'library',
    'generated_at': 200,
    'state': 'ok',
    'data': {
      'library': {
        'count': 1,
        'favorites': [book],
        'longest_reading': [book],
        'recent_reading': [book],
        'continue_reading': [book],
        'recent_imports': [book],
      },
    },
  };
}

class _FakeNodes implements WidgetNodeState {
  @override
  String activeNodeId = 'node-a';
  @override
  int localNodePort = 17888;
  @override
  String localNodeName = '本机';
  @override
  String localAuthCode = '';

  final Map<String, WidgetNodeEndpoint> nodes = {
    'node-a': const WidgetNodeEndpoint(
      id: 'node-a',
      name: 'A',
      apiBaseUrl: 'http://a.example',
      lanApiBaseUrl: 'http://a-lan.example',
      authCode: 'auth-a',
    ),
    'node-b': const WidgetNodeEndpoint(
      id: 'node-b',
      name: 'B',
      apiBaseUrl: 'http://b.example',
      lanApiBaseUrl: 'http://b-lan.example',
      authCode: 'auth-b',
    ),
  };

  @override
  WidgetNodeEndpoint? get activeNode => nodeById(activeNodeId);

  @override
  WidgetNodeEndpoint? nodeById(String id) => nodes[id];

  @override
  String effectiveBaseUrl(String id) => nodes[id]?.apiBaseUrl ?? '';
}

class _FakeSelection implements WidgetSelectionState {
  @override
  String selectedNodeId = 'node-a';
}

class _FakePrivacy implements WidgetPrivacyState {
  @override
  bool privacyHidden = false;

  void dispose() {}
}

class _RecordingBridge implements WidgetBridge {
  final List<_UpdateCall> updates = [];
  final List<_CredentialCall> credentials = [];
  final List<({String did, String nodeId, Map<String, dynamic> snapshot})>
  deviceUpdates = [];
  final List<WidgetReloadKind?> reloads = [];
  Map<String, String>? previousNodeIds;
  int clearCount = 0;
  bool clearBeforeLastCredential = false;
  final List<String> _events = [];

  @override
  Future<void> updateSnapshots({
    required Map<String, dynamic>? power,
    required Map<String, dynamic>? mijia,
    Map<String, dynamic>? library,
    required Map<String, Map<String, dynamic>> nodes,
    required bool privacyHidden,
  }) async {
    // MethodChannel 会立即序列化；测试桥接也保存快照副本，避免后续 stale
    // 标记原地修改同一 Map 时污染历史推送记录。
    updates.add(
      _UpdateCall(
        power == null ? null : _jsonMap(power),
        mijia == null ? null : _jsonMap(mijia),
        library == null ? null : _jsonMap(library),
        nodes.map((key, value) => MapEntry(key, _jsonMap(value))),
        privacyHidden,
      ),
    );
    _events.add('update');
  }

  @override
  Future<Map<String, String>?> getNodeIds() async => previousNodeIds;

  @override
  Future<void> updateDeviceSnapshot({
    required String did,
    required String nodeId,
    required Map<String, dynamic> snapshot,
  }) async {
    deviceUpdates.add((did: did, nodeId: nodeId, snapshot: snapshot));
  }

  @override
  Future<void> clearSnapshots() async {
    clearCount++;
    _events.add('clear');
  }

  @override
  Future<void> syncNodeCredential({
    required String nodeId,
    required String digest,
  }) async {
    credentials.add(_CredentialCall(nodeId, digest));
    clearBeforeLastCredential =
        _events.contains('clear') &&
        _events.lastIndexOf('clear') < _events.length;
    _events.add('credential');
  }

  @override
  Future<void> reloadKind(WidgetReloadKind? kind) async => reloads.add(kind);

  @override
  Future<String?> getInitialDeepLink() async => null;

  @override
  Stream<String> get deepLinks => const Stream<String>.empty();

  void clear() {
    updates.clear();
    credentials.clear();
    reloads.clear();
    clearCount = 0;
    _events.clear();
  }
}

Map<String, dynamic> _jsonMap(Map<String, dynamic> value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

class _UpdateCall {
  const _UpdateCall(
    this.power,
    this.mijia,
    this.library,
    this.nodes,
    this.privacyHidden,
  );
  final Map<String, dynamic>? power;
  final Map<String, dynamic>? mijia;
  final Map<String, dynamic>? library;
  final Map<String, Map<String, dynamic>> nodes;
  final bool privacyHidden;
}

class _CredentialCall {
  const _CredentialCall(this.nodeId, this.digest);
  final String nodeId;
  final String digest;
}

class _FakeFetcher implements WidgetSnapshotFetcher {
  final List<Object> _queue = [];
  final Map<String, String> requestsByNode = {};
  final Map<String, int> fetchCounts = {};
  Completer<void>? started;
  Completer<Map<String, dynamic>>? pending;

  void enqueue(Map<String, dynamic> snapshot) => _queue.add(snapshot);
  void enqueueError(Object error) => _queue.add(error);

  @override
  Future<Map<String, dynamic>> fetch({
    required String kind,
    required String nodeId,
    required bool local,
    String did = '',
  }) async {
    requestsByNode['$kind:$did'] = nodeId;
    fetchCounts[kind] = (fetchCounts[kind] ?? 0) + 1;
    started?.complete();
    started = null;
    final pending = this.pending;
    if (pending != null) {
      this.pending = null;
      return pending.future;
    }
    // 新增 library kind 后既有用例未显式入队时返回默认书库空态，避免误伤旧断言。
    if (_queue.isEmpty && kind == 'library') {
      return _snapshot('library');
    }
    final next = _queue.removeAt(0);
    if (next is Map<String, dynamic>) return next;
    throw next;
  }
}
