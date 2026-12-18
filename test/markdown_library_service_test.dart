import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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
  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> params,
  ) async {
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

  test('图片分块写入临时文件供引擎读取，回调结束后删除明文副本', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final requestedOffsets = <int>[];
    final imageBytes = List<int>.generate(1500, (i) => i % 251);
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        expect(action, NodeActionsForTest.downloadChunk);
        final offset = params['offset'] as int;
        final length = params['length'] as int;
        requestedOffsets.add(offset);
        final end = (offset + (length < 768 ? length : 768)).clamp(
          0,
          imageBytes.length,
        );
        final bytes = offset >= imageBytes.length
            ? <int>[]
            : imageBytes.sublist(offset, end);
        return _success({
          'content_base64': base64Encode(bytes),
          'offset': offset,
          'next_offset': offset + bytes.length,
          'eof': end >= imageBytes.length,
        });
      },
    );
    String? temporaryPath;

    await service.withImageFile(
      documentId: 'd1',
      ref: 'a.png',
      read: (file) async {
        temporaryPath = file.path;
        expect(await file.readAsBytes(), imageBytes);
      },
    );

    expect(requestedOffsets, [0, 768]);
    expect(temporaryPath, isNotNull);
    expect(File(temporaryPath!).existsSync(), isFalse);
  });

  test('图片下载失败时也删除已写入的临时明文分片', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        if (params['offset'] == 0) {
          return _success({
            'content_base64': base64Encode(List<int>.filled(128, 7)),
            'offset': 0,
            'next_offset': 128,
            'eof': false,
          });
        }
        throw const MarkdownException('markdown_network_error');
      },
    );
    final temporaryRoot = Directory.systemTemp;
    Future<int> leftoverDirectories() async {
      final entries = await temporaryRoot
          .list()
          .where(
            (entry) =>
                p.basename(entry.path).startsWith('slime-markdown-image'),
          )
          .toList();
      return entries.length;
    }

    final before = await leftoverDirectories();
    await expectLater(
      service.withImageFile(
        documentId: 'd1',
        ref: 'a.png',
        read: (file) async {},
      ),
      throwsA(isA<MarkdownException>()),
    );
    expect(await leftoverDirectories(), before);
  });

  test('切节点后旧节点迟到响应必须丢弃', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('a'));
    nodes.remoteNodes.add(_endpoint('b'));
    nodes.activeNodeId.value = 'a';
    final completer = Completer<Map<String, dynamic>>();
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) =>
          completer.future,
    );

    final future = service.getTree();
    nodes.activeNodeId.value = 'b';
    completer.complete(<String, dynamic>{
      'success': true,
      'data': <String, dynamic>{'revision': 9, 'folders': [], 'documents': []},
    });

    await expectLater(
      future,
      throwsA(
        isA<MarkdownException>().having(
          (error) => error.code,
          'code',
          'markdown_node_changed',
        ),
      ),
    );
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
      throwsA(
        isA<MarkdownException>().having(
          (error) => error.code,
          'code',
          'markdown_not_found',
        ),
      ),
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

    final result = await service.saveDocument(
      id: 'd1',
      content: '本地',
      baseVersion: 3,
    );
    expect(result.saved, isFalse);
    expect(result.conflict?.content, '外部');
    final params = backend.calls.single;
    expect(params, 'markdown_save_document');
  });

  test('附件上传返回起止进度，取消后中止节点会话且不上报完成', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final requests = <(String, Map<String, dynamic>)>[];
    final temp = await Directory.systemTemp.createTemp('markdown-cancel-upload');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/sample.bin');
    final bytes = List<int>.generate(2000, (i) => i % 251);
    await file.writeAsBytes(bytes);
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        requests.add((action, Map<String, dynamic>.from(params)));
        if (action == NodeActionsForTest.uploadStart) {
          return _success({'upload_id': 'u1', 'chunk_size': 768});
        }
        return _success({});
      },
    );
    final cancelToken = MarkdownTransferCancelToken();
    final progress = <(int, int)>[];

    await expectLater(
      service.uploadAttachmentFile(
        documentId: 'd1',
        filePath: file.path,
        fileName: 'sample.bin',
        onProgress: (sent, total) {
          progress.add((sent, total));
          if (sent >= 768) cancelToken.cancel();
        },
        cancelToken: cancelToken,
      ),
      throwsA(
        isA<MarkdownException>().having(
          (error) => error.code,
          'code',
          'markdown_transfer_cancelled',
        ),
      ),
    );

    expect(progress.first, (0, bytes.length));
    expect(progress, contains((768, bytes.length)));
    final actions = requests.map((entry) => entry.$1).toList();
    expect(actions, contains(NodeActionsForTest.uploadAbort));
    expect(actions, isNot(contains(NodeActionsForTest.uploadComplete)));
  });

  test('附件按块上传并有进度，失败时中止会话', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final requests = <(String, Map<String, dynamic>)>[];
    var failChunks = false;
    final temp = await Directory.systemTemp.createTemp('markdown-chunk-test');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/sample.bin');
    final bytes = List<int>.generate(2000, (i) => i % 251);
    await file.writeAsBytes(bytes);
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        requests.add((action, Map<String, dynamic>.from(params)));
        if (failChunks && action == NodeActionsForTest.uploadChunk) {
          throw const MarkdownException('markdown_upload_failed');
        }
        if (action == NodeActionsForTest.uploadStart) {
          return _success({'upload_id': 'u1', 'chunk_size': 768});
        }
        if (action == NodeActionsForTest.uploadComplete) {
          return _success({
            'ref': 'asset.bin',
            'markdown': '[sample.bin](assets/asset.bin)',
            'file_name': 'sample.bin',
            'size': bytes.length,
            'is_image': false,
          });
        }
        return _success({});
      },
    );
    final progress = <int>[];

    final uploaded = await service.uploadAttachmentFile(
      documentId: 'd1',
      filePath: file.path,
      fileName: 'sample.bin',
      onProgress: (sent, total) => progress.add(sent),
    );

    expect(uploaded.isImage, isFalse);
    expect(progress.last, bytes.length);
    final chunks = requests
        .where((entry) => entry.$1 == NodeActionsForTest.uploadChunk)
        .toList();
    expect(chunks.length, 3);
    expect(chunks.map((e) => e.$2['offset']), [0, 768, 1536]);
    expect(
      chunks.any((e) => (e.$2['content_base64'] as String).length > 1100),
      isFalse,
    );

    requests.clear();
    failChunks = true;
    await expectLater(
      service.uploadAttachmentFile(
        documentId: 'd1',
        filePath: file.path,
        fileName: 'sample.bin',
      ),
      throwsA(isA<MarkdownException>()),
    );
    expect(
      requests.last.$1,
      NodeActionsForTest.uploadAbort,
      reason: '上传失败必须通知节点清理会话',
    );
  });

  test('vault 状态直接返回和嵌套 folder 均可解析，解密清除旧 vault_id', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    var call = 0;
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        call++;
        return _success(switch (call) {
          1 => {
            'id': 'f1',
            'vault_id': 'v1',
            'encrypted': true,
            'locked': false,
          },
          2 => {
            'folder': {'id': 'f1', 'vault_id': 'v1', 'locked': true},
          },
          _ => {
            'id': 'f1',
            'vault_id': 'v1',
            'encrypted': false,
            'locked': false,
          },
        });
      },
    );

    final encrypted = await service.unlockFolder(id: 'f1', password: 'pw');
    expect(encrypted.vaultId, 'v1');
    expect(encrypted.locked, isFalse);
    final nested = await service.encryptFolder(id: 'f1', password: 'pw');
    expect(nested.vaultId, 'v1');
    expect(nested.locked, isTrue);
    final decrypted = await service.decryptFolder(id: 'f1', password: 'pw');
    expect(decrypted.encrypted, isFalse);
    expect(decrypted.vaultId, isEmpty);
  });

  test('附件按偏移分块下载并校验连续性，失败不保留残缺文件', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final temp = await Directory.systemTemp.createTemp(
      'markdown-download-test',
    );
    addTearDown(() => temp.delete(recursive: true));
    final bytes = List<int>.generate(1500, (i) => i % 199);
    var corruptOffset = false;
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        expect(action, NodeActionsForTest.downloadChunk);
        final offset = markdownInt(params['offset']);
        if (corruptOffset && offset == 800) {
          return _success({
            'content_base64': base64Encode(bytes.sublist(800)),
            'offset': 801,
            'next_offset': 1500,
            'size': bytes.length,
            'eof': true,
          });
        }
        final end = offset + 800 > bytes.length ? bytes.length : offset + 800;
        return _success({
          'content_base64': base64Encode(bytes.sublist(offset, end)),
          'offset': offset,
          'next_offset': end,
          'size': bytes.length,
          'eof': end == bytes.length,
        });
      },
    );
    final destination = '${temp.path}/downloaded.bin';

    final file = await service.downloadAttachmentFile(
      documentId: 'd1',
      ref: 'asset.bin',
      destinationPath: destination,
    );
    expect(await file.readAsBytes(), bytes);

    corruptOffset = true;
    await expectLater(
      service.downloadAttachmentFile(
        documentId: 'd1',
        ref: 'asset.bin',
        destinationPath: destination,
      ),
      throwsA(isA<MarkdownException>()),
    );
    expect(File(destination).existsSync(), isFalse);
  });

  test('附件下载回调真实进度，取消后停止请求并删除残缺文件', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a'));
    nodes.activeNodeId.value = 'node-a';
    final temp = await Directory.systemTemp.createTemp(
      'markdown-cancel-download',
    );
    addTearDown(() => temp.delete(recursive: true));
    final bytes = List<int>.generate(1500, (i) => i % 199);
    var requests = 0;
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        requests++;
        final offset = markdownInt(params['offset']);
        final end = offset + 800 > bytes.length ? bytes.length : offset + 800;
        return _success({
          'content_base64': base64Encode(bytes.sublist(offset, end)),
          'offset': offset,
          'next_offset': end,
          'size': bytes.length,
          'eof': end == bytes.length,
        });
      },
    );
    final destination = '${temp.path}/cancelled.bin';
    final cancelToken = MarkdownTransferCancelToken();
    final progress = <(int, int)>[];

    await expectLater(
      service.downloadAttachmentFile(
        documentId: 'd1',
        ref: 'asset.bin',
        destinationPath: destination,
        onProgress: (received, total) {
          progress.add((received, total));
          if (received >= 800) cancelToken.cancel();
        },
        cancelToken: cancelToken,
      ),
      throwsA(
        isA<MarkdownException>().having(
          (error) => error.code,
          'code',
          'markdown_transfer_cancelled',
        ),
      ),
    );

    expect(progress, [(800, bytes.length)]);
    expect(requests, 1);
    expect(File(destination).existsSync(), isFalse);
  });

  test('下载会话中途切换节点立即停止，不向新节点请求下一块', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('a'));
    nodes.remoteNodes.add(_endpoint('b'));
    nodes.activeNodeId.value = 'a';
    final temp = await Directory.systemTemp.createTemp(
      'markdown-download-node-switch',
    );
    addTearDown(() => temp.delete(recursive: true));
    final requestedNodes = <String>[];
    var calls = 0;
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        requestedNodes.add(nodeId);
        calls++;
        final offset = markdownInt(params['offset']);
        if (calls == 1) {
          // 模拟第一块响应期间用户切到节点 B。
          nodes.activeNodeId.value = 'b';
        }
        return _success({
          'content_base64': base64Encode([1, 2, 3]),
          'offset': offset,
          'next_offset': offset + 3,
          'size': 12,
          'eof': false,
        });
      },
    );

    await expectLater(
      service.downloadAttachmentFile(
        documentId: 'd1',
        ref: 'asset.bin',
        destinationPath: '${temp.path}/partial.bin',
      ),
      throwsA(isA<MarkdownException>()),
    );
    expect(requestedNodes, ['a']);
    expect(calls, 1);
    expect(File('${temp.path}/partial.bin').existsSync(), isFalse);
  });
}

Map<String, dynamic> _success(Map<String, dynamic> data) => {
  'success': true,
  'data': data,
};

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
  static const uploadStart = 'markdown_upload_start';
  static const uploadChunk = 'markdown_upload_chunk';
  static const uploadComplete = 'markdown_upload_complete';
  static const uploadAbort = 'markdown_upload_abort';
  static const downloadChunk = 'markdown_download_chunk';
}
