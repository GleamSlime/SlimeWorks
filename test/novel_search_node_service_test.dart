import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/node/novel_search_node_service.dart';

import 'helpers/fake_node_server.dart';

Future<NodeSettingsService> _createService() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'node_local_enabled': false,
  });
  final service = NodeSettingsService();
  await service.init();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  return service;
}

NodeEndpoint _mountNode(NodeSettingsService service, String baseUrl) {
  final node = NodeEndpoint(
    id: 'node-a',
    name: '测试节点',
    apiBaseUrl: baseUrl,
    lanApiBaseUrl: baseUrl,
    authCode: '',
  );
  service.remoteNodes.add(node);
  return node;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = null;
  });

  late FakeNodeServer server;

  setUp(() async {
    server = await FakeNodeServer.start();
  });

  tearDown(() async {
    await server.dispose();
  });

  test('searchNodeNovelsPage 组装分页参数并返回解包后的 data', () async {
    final service = await _createService();
    final node = _mountNode(service, server.baseUrl);
    server.responder = (req) => FakeNodeReply.successData(<String, dynamic>{
          'mode': 'index',
          'items': <dynamic>[],
          'has_more': false,
          'total': 0,
        });

    final page = await service.searchNodeNovelsPage(
      node,
      '星辰',
      folderId: 'folder-1',
      cursor: 'idx:1:200',
      limit: 200,
    );
    expect(page['mode'], 'index');
    final recorded = server.requests.firstWhere(
      (r) => r.action == 'search_all_novels_page',
    );
    expect(recorded.params, <String, dynamic>{
      'keyword': '星辰',
      'with_cover': false,
      'limit': 200,
      'folder_id': 'folder-1',
      'cursor': 'idx:1:200',
    });
  });

  test('ensure/get 搜索索引状态走对应 action 且 force 透传', () async {
    final service = await _createService();
    final node = _mountNode(service, server.baseUrl);
    server.responder = (req) => FakeNodeReply.successData(<String, dynamic>{
          'state': 'ready',
          'generation': 3,
          'indexed_books': 10,
        });

    final ensured = await service.ensureNodeNovelSearchIndex(node, force: true);
    expect(ensured['state'], 'ready');
    final ensureReq = server.requests.firstWhere(
      (r) => r.action == 'ensure_novel_search_index',
    );
    expect(ensureReq.params, <String, dynamic>{'force': true});

    final status = await service.getNodeNovelSearchIndexStatus(node);
    expect(status['generation'], 3);
    expect(
      server.requests.any((r) => r.action == 'get_novel_search_index_status'),
      isTrue,
    );
  });
}
