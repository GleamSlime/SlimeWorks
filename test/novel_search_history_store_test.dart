import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_search_history_store.dart';

class _FakeNodeSettingsService extends NodeSettingsService {
  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];
  final List<String> items = <String>[];

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    calls.add(<String, Object?>{
      'nodeId': nodeId,
      'action': action,
      'params': params,
      'silent': silent,
    });
    if (action == NodeActions.getNovelSearchHistory) {
      return <String, dynamic>{
        'data': <String, dynamic>{'items': List<String>.from(items)},
      };
    }
    if (action == NodeActions.addNovelSearchHistory) {
      final keyword = (params['keyword'] as String).trim();
      items.remove(keyword);
      items.insert(0, keyword);
      if (items.length > NovelSearchHistoryStore.limit) {
        items.removeRange(NovelSearchHistoryStore.limit, items.length);
      }
      return <String, dynamic>{
        'data': <String, dynamic>{'items': List<String>.from(items)},
      };
    }
    if (action == NodeActions.clearNovelSearchHistory) {
      items.clear();
      return <String, dynamic>{
        'data': <String, dynamic>{'items': <String>[]},
      };
    }
    throw StateError('unexpected action: $action');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('本机模式读写 SharedPreferences 并按上限去重', () async {
    final service = _FakeNodeSettingsService();
    final store = NovelSearchHistoryStore(nodeService: service);

    await store.add('  关键词一  ');
    await store.add('关键词二');
    await store.add('关键词一');

    expect(service.calls, isEmpty);
    expect(await store.load(), <String>['关键词一', '关键词二']);

    final prefs = await SharedPreferences.getInstance();
    expect(
      jsonDecode(prefs.getString(NovelSearchHistoryStore.prefsKey)!),
      <String>['关键词一', '关键词二'],
    );

    await store.clear();
    expect(await store.load(), isEmpty);
    expect(prefs.getString(NovelSearchHistoryStore.prefsKey), isNull);
  });

  test('远程节点模式读写节点 action，不写入本机偏好', () async {
    final service = _FakeNodeSettingsService();
    final store = NovelSearchHistoryStore(nodeService: service);

    final added = await store.add('节点关键词', remoteNodeId: 'node-a');
    expect(added, <String>['节点关键词']);
    expect(await store.load(remoteNodeId: 'node-a'), <String>['节点关键词']);
    await store.clear(remoteNodeId: 'node-a');
    expect(await store.load(remoteNodeId: 'node-a'), isEmpty);

    expect(service.calls.map((call) => call['action']), <String>[
      NodeActions.addNovelSearchHistory,
      NodeActions.getNovelSearchHistory,
      NodeActions.clearNovelSearchHistory,
      NodeActions.getNovelSearchHistory,
    ]);
    expect(service.calls.every((call) => call['nodeId'] == 'node-a'), isTrue);
    expect(service.calls.every((call) => call['silent'] == true), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(NovelSearchHistoryStore.prefsKey), isNull);
  });
}
