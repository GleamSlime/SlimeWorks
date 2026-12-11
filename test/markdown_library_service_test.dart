import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';

class FakeMarkdownBackend implements MarkdownBackend {
  final calls = <String>[];
  final completers = <Completer<Map<String, dynamic>>>[];
  Map<String, dynamic> nextResult = <String, dynamic>{};
  Object? nextError;
  String? initializedRoot;

  @override
  Future<void> init(String root) async {
    initializedRoot = root;
  }

  @override
  Future<Map<String, dynamic>> call(String action, Map<String, dynamic> params) async {
    calls.add(action);
    if (nextError != null) throw nextError!;
    if (completers.isNotEmpty) {
      final index = calls.length - 1;
      if (index < completers.length) return completers[index].future;
    }
    return nextResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('远程调用使用全局节点和统一 action，并解包 data', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final requested = <String, dynamic>{};
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        requested['nodeId'] = nodeId;
        requested['action'] = action;
        requested['params'] = params;
        return <String, dynamic>{
          'success': true,
          'data': <String, dynamic>{
            'revision': '2',
            'folders': <dynamic>[],
            'documents': <dynamic>[],
          },
        };
      },
    );

    final tree = await service.getTree();
    expect(requested['nodeId'], 'node-a');
    expect(requested['action'], NodeActionsForTest.getTree);
    expect((requested['params'] as Map), isEmpty);
    expect(tree.revision, 2);
  });

  test('切节点后旧节点迟到响应必须丢弃', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('a'));
    nodes.remoteNodes.add(_endpoint('b'));
    nodes.activeNodeId.value = 'a';
    final completer = Completer<Map<String, dynamic>>();
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) => completer.future,
    );

    final future = service.getTree();
    nodes.activeNodeId.value = 'b';
    completer.complete(<String, dynamic>{
      'success': true,
      'data': <String, dynamic>{'revision': 9, 'folders': [], 'documents': []},
    });

    await expectLater(future, throwsA(isA<MarkdownException>().having(
      (error) => error.code,
      'code',
      'markdown_node_changed',
    )));
  });

  test('本机首次调用初始化独立文档目录，错误保留稳定 code', () async {
    final nodes = NodeSettingsService();
    final backend = FakeMarkdownBackend();
    backend.nextError = Exception('markdown_not_found: 文档不存在');
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      backend: backend,
      localRoot: '/tmp/test-markdown-root',
    );

    await expectLater(
      service.getDocument('missing'),
      throwsA(isA<MarkdownException>().having(
        (error) => error.code,
        'code',
        'markdown_not_found',
      )),
    );
    expect(backend.initializedRoot, '/tmp/test-markdown-root');
    expect(backend.calls, contains('markdown_get_document'));
  });

  test('保存冲突作为结构化结果返回而不是异常或成功', () async {
    final nodes = NodeSettingsService();
    final backend = FakeMarkdownBackend();
    backend.nextResult = <String, dynamic>{
      'saved': false,
      'conflict': <String, dynamic>{
        'document': <String, dynamic>{'id': 'd1', 'version': 4},
        'content': '外部',
      },
    };
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      backend: backend,
      localRoot: '/tmp/test-markdown-root',
    );

    final result = await service.saveDocument(id: 'd1', content: '本地', baseVersion: 3);
    expect(result.saved, isFalse);
    expect(result.conflict?.content, '外部');
    final params = backend.calls.single;
    expect(params, 'markdown_save_document');
  });
}

NodeEndpoint _endpoint(String id) => NodeEndpoint(
  id: id,
  name: id,
  apiBaseUrl: 'http://127.0.0.1:1',
  enabled: true,
  supportsMove: true,
  supportsCoverUpdate: true,
);

abstract final class NodeActionsForTest {
  static const getTree = 'markdown_get_tree';
}
