import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:slime_rust/rust/api/markdown.dart' as rust;
import 'node/node_actions.dart';
import 'node/node_settings_service.dart';
import '../../pages/markdown/models/markdown_models.dart';

abstract interface class MarkdownBackend {
  Future<void> init(String root);
  Future<Map<String, dynamic>> call(String action, Map<String, dynamic> params);
}

class FfiMarkdownBackend implements MarkdownBackend {
  bool _initialized = false;

  @override
  Future<void> init(String root) async {
    if (_initialized) return;
    rust.markdownInit(root: root);
    _initialized = true;
  }

  @override
  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> params,
  ) async {
    final raw = await rust.markdownCall(
      action: action,
      paramsJson: jsonEncode(params),
    );
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.map((k, v) => MapEntry('$k', v));
    throw const MarkdownException('文档库返回格式错误');
  }
}

class MarkdownLibraryService {
  MarkdownLibraryService({
    required NodeSettingsService nodeSettings,
    MarkdownBackend? backend,
    Future<Map<String, dynamic>> Function({
      required String nodeId,
      required String action,
      Map<String, dynamic> params,
    })?
    nodeCall,
    String? localRoot,
  }) : _nodes = nodeSettings,
       _backend = backend ?? FfiMarkdownBackend(),
       _nodeCall = nodeCall,
       _localRoot = localRoot;

  final NodeSettingsService _nodes;
  final MarkdownBackend _backend;
  final String? _localRoot;
  final Future<Map<String, dynamic>> Function({
    required String nodeId,
    required String action,
    Map<String, dynamic> params,
  })?
  _nodeCall;

  bool _localInitialized = false;
  int _generation = 0;

  int get generation => _generation;
  String get nodeId => _nodes.isRemoteMode ? _nodes.activeNodeId.value : '';
  bool get isRemote => nodeId.isNotEmpty;

  void resetGeneration() {
    _generation++;
  }

  void checkGeneration(int generation, String requestedNode) {
    if (generation != _generation || requestedNode != nodeId) {
      throw const MarkdownException(
        '节点已切换，已丢弃过期响应',
        code: 'markdown_node_changed',
      );
    }
  }

  Future<T> _run<T>(
    String action,
    Map<String, dynamic> params,
    T Function(Map<String, dynamic> data) parse,
  ) async {
    final generation = _generation;
    final requestedNode = nodeId;
    try {
      final Map<String, dynamic> data;
      if (requestedNode.isNotEmpty) {
        final caller =
            _nodeCall ??
            ({
              required String nodeId,
              required String action,
              Map<String, dynamic> params = const {},
            }) => _nodes.callNodeAction(
              nodeId: nodeId,
              action: action,
              params: params,
            );
        final response = await caller(
          nodeId: requestedNode,
          action: action,
          params: params,
        );
        final success = response['success'];
        if (success == false) {
          throw MarkdownException.from(
            response['error']?.toString() ?? 'markdown_node_error: 节点请求失败',
          );
        }
        data = markdownMap(response['data']);
      } else {
        await _ensureLocalReady();
        data = await _backend.call(action, params);
      }
      checkGeneration(generation, requestedNode);
      return parse(data);
    } catch (error) {
      if (error is MarkdownException) rethrow;
      throw MarkdownException.from(error);
    }
  }

  Future<void> _ensureLocalReady() async {
    if (_localInitialized) return;
    final root =
        _localRoot ??
        '${(await getApplicationSupportDirectory()).path}/markdown';
    await _backend.init(root);
    _localInitialized = true;
  }

  Future<MarkdownTree> getTree() => _run(
    NodeActions.markdownGetTree,
    const {},
    MarkdownTree.fromJson,
  );

  Future<MarkdownFolder> createFolder({
    required String parentId,
    required String name,
  }) => _run(
    NodeActions.markdownCreateFolder,
    {'parent_id': parentId, 'name': name},
    (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])),
  );

  Future<MarkdownFolder> renameFolder({required String id, required String name}) =>
      _run(
        NodeActions.markdownRenameFolder,
        {'id': id, 'name': name},
        (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])),
      );

  Future<MarkdownFolder> moveFolder({
    required String id,
    required String parentId,
  }) => _run(
    NodeActions.markdownMoveFolder,
    {'id': id, 'parent_id': parentId},
    (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])),
  );

  Future<void> deleteFolder(String id) => _run(
    NodeActions.markdownDeleteFolder,
    {'id': id},
    (_) {},
  );

  Future<MarkdownDocumentContent> createDocument({
    required String folderId,
    required String title,
  }) => _run(
    NodeActions.markdownCreateDocument,
    {'folder_id': folderId, 'title': title},
    MarkdownDocumentContent.fromJson,
  );

  Future<MarkdownDocumentContent> getDocument(String id) => _run(
    NodeActions.markdownGetDocument,
    {'id': id},
    MarkdownDocumentContent.fromJson,
  );

  Future<MarkdownSaveResult> saveDocument({
    required String id,
    required String content,
    required int baseVersion,
  }) => _run(
    NodeActions.markdownSaveDocument,
    {'id': id, 'content': content, 'base_version': baseVersion},
    MarkdownSaveResult.fromJson,
  );

  Future<MarkdownDocument> renameDocument({
    required String id,
    required String title,
  }) => _run(
    NodeActions.markdownRenameDocument,
    {'id': id, 'title': title},
    (data) => MarkdownDocument.fromJson(markdownMap(data['document'])),
  );

  Future<MarkdownDocument> moveDocument({
    required String id,
    required String folderId,
  }) => _run(
    NodeActions.markdownMoveDocument,
    {'id': id, 'folder_id': folderId},
    (data) => MarkdownDocument.fromJson(markdownMap(data['document'])),
  );

  Future<void> deleteDocument(String id) => _run(
    NodeActions.markdownDeleteDocument,
    {'id': id},
    (_) {},
  );

  Future<MarkdownImageUpload> uploadImage({
    required String documentId,
    required List<int> bytes,
    required String fileName,
  }) => _run(
    NodeActions.markdownUploadImage,
    {
      'document_id': documentId,
      'file_name': fileName,
      'content_base64': base64Encode(bytes),
    },
    MarkdownImageUpload.fromJson,
  );

  Future<Uint8List> getImage({required String documentId, required String ref}) =>
      _run(
        NodeActions.markdownGetImage,
        {'document_id': documentId, 'ref': ref},
        (data) => base64Decode(data['content_base64']?.toString() ?? ''),
      );

  Future<MarkdownDocumentContent> copyDocument({
    required String sourceId,
    required String title,
    required String folderId,
    required String content,
  }) => _run(
    NodeActions.markdownCopyDocument,
    {
      'source_id': sourceId,
      'title': title,
      'folder_id': folderId,
      'content': content,
    },
    MarkdownDocumentContent.fromJson,
  );
}
