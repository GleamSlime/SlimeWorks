import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:slime_rust/rust/api/markdown.dart' as rust;
import 'node/node_actions.dart';
import 'node/node_settings_service.dart';
import '../../pages/markdown/models/markdown_backup_models.dart';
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

Map<String, dynamic> _folderData(Map<String, dynamic> data) {
  final nested = data['folder'];
  if (nested is Map) return markdownMap(nested);
  // v2 加解密 action 直接返回 vault 状态，并以 id/folder_id 标识根文件夹。
  return data;
}

abstract interface class MarkdownBackupApi {
  Future<MarkdownBackupConfig> getBackupConfig();
  Future<MarkdownBackupStatus> getBackupStatus();
  Future<MarkdownBackupConfig> saveBackupConfig(MarkdownBackupConfig config);
  Future<void> setBackupSecret({
    required String kind,
    required String value,
    String? vaultId,
  });
  Future<void> clearBackupSecret({required String kind, String? vaultId});
  Future<void> testBackupSmtp();
  Future<MarkdownBackupStatus> runBackup({
    bool force = false,
    String? scheduledDate,
  });
}

class MarkdownLibraryService implements MarkdownBackupApi {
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

  /// 仅记录“本次客户端进程已经为该 vault 验证过密码”。
  /// 节点可能仍持有 DEK，但 App 重启后集合为空，必须重新验证；绝不持久化。
  final Set<String> _sessionUnlockedVaults = <String>{};

  int get generation => _generation;
  String get nodeId => _nodes.isRemoteMode ? _nodes.activeNodeId.value : '';
  bool get isRemote => nodeId.isNotEmpty;

  bool isVaultUnlocked(String vaultId) =>
      vaultId.isEmpty || _sessionUnlockedVaults.contains(vaultId);

  void markVaultUnlocked(String vaultId) {
    if (vaultId.isNotEmpty) _sessionUnlockedVaults.add(vaultId);
  }

  void lockVaultSession(String vaultId) {
    if (vaultId.isNotEmpty) _sessionUnlockedVaults.remove(vaultId);
  }

  void resetGeneration() {
    _generation++;
    _sessionUnlockedVaults.clear();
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
    T Function(Map<String, dynamic> data) parse, {
    int? sessionGeneration,
    String? sessionNode,
    bool allowStaleSession = false,
  }) async {
    final generation = sessionGeneration ?? _generation;
    final requestedNode = sessionNode ?? nodeId;
    try {
      // 分块会话在发送下一块前也要检查，不能只在响应后发现节点已切换。
      if (!allowStaleSession) checkGeneration(generation, requestedNode);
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
      if (!allowStaleSession) checkGeneration(generation, requestedNode);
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

  Future<MarkdownTree> getTree() =>
      _run(NodeActions.markdownGetTree, const {}, MarkdownTree.fromJson);

  Future<MarkdownFolder> createFolder({
    required String parentId,
    required String name,
  }) => _run(NodeActions.markdownCreateFolder, {
    'parent_id': parentId,
    'name': name,
  }, (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])));

  Future<MarkdownFolder> renameFolder({
    required String id,
    required String name,
  }) => _run(NodeActions.markdownRenameFolder, {
    'id': id,
    'name': name,
  }, (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])));

  Future<MarkdownFolder> moveFolder({
    required String id,
    required String parentId,
  }) => _run(NodeActions.markdownMoveFolder, {
    'id': id,
    'parent_id': parentId,
  }, (data) => MarkdownFolder.fromJson(markdownMap(data['folder'])));

  Future<void> deleteFolder(String id) =>
      _run(NodeActions.markdownDeleteFolder, {'id': id}, (_) {});

  Future<MarkdownDocumentContent> createDocument({
    required String folderId,
    required String title,
  }) => _run(NodeActions.markdownCreateDocument, {
    'folder_id': folderId,
    'title': title,
  }, MarkdownDocumentContent.fromJson);

  Future<MarkdownDocumentContent> getDocument(String id) => _run(
    NodeActions.markdownGetDocument,
    {'id': id},
    MarkdownDocumentContent.fromJson,
  );

  Future<MarkdownSaveResult> saveDocument({
    required String id,
    required String content,
    required int baseVersion,
  }) => _run(NodeActions.markdownSaveDocument, {
    'id': id,
    'content': content,
    'base_version': baseVersion,
  }, MarkdownSaveResult.fromJson);

  Future<MarkdownDocument> renameDocument({
    required String id,
    required String title,
  }) => _run(NodeActions.markdownRenameDocument, {
    'id': id,
    'title': title,
  }, (data) => MarkdownDocument.fromJson(markdownMap(data['document'])));

  Future<MarkdownDocument> moveDocument({
    required String id,
    required String folderId,
  }) => _run(NodeActions.markdownMoveDocument, {
    'id': id,
    'folder_id': folderId,
  }, (data) => MarkdownDocument.fromJson(markdownMap(data['document'])));

  Future<void> deleteDocument(String id) =>
      _run(NodeActions.markdownDeleteDocument, {'id': id}, (_) {});

  Future<MarkdownImageUpload> uploadImage({
    required String documentId,
    required List<int> bytes,
    required String fileName,
    void Function(int sent, int total)? onProgress,
    MarkdownTransferCancelToken? cancelToken,
  }) async {
    // 剪贴板/键盘图片本来就在内存中，但传输仍统一走分块会话，避免第二套上传契约。
    final directory = await Directory.systemTemp.createTemp(
      'markdown-clipboard-upload',
    );
    final file = File(p.join(directory.path, 'clipboard-upload.bin'));
    try {
      await file.writeAsBytes(bytes, flush: true);
      return await uploadAttachmentFile(
        documentId: documentId,
        filePath: file.path,
        fileName: fileName,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } finally {
      await directory.delete(recursive: true);
    }
  }

  /// 图片不经过整图 BytesBuilder：每块直接写入临时文件，交给引擎后立即删除。
  /// 临时目录由系统隔离，文件名随机；即使下载失败也不能遗留解密图片。
  Future<T> withImageFile<T>({
    required String documentId,
    required String ref,
    required Future<T> Function(File file) read,
  }) async {
    final directory = await Directory.systemTemp.createTemp(
      'slime-markdown-image',
    );
    final file = File(p.join(directory.path, 'image.bin'));
    IOSink? sink;
    try {
      sink = file.openWrite();
      final sessionGeneration = _generation;
      final sessionNode = nodeId;
      var offset = 0;
      while (true) {
        final chunk = await _run(
          NodeActions.markdownDownloadChunk,
          {
            'document_id': documentId,
            'ref': ref,
            'offset': offset,
            'length': 768 * 1024,
          },
          MarkdownAssetChunk.fromJson,
          sessionGeneration: sessionGeneration,
          sessionNode: sessionNode,
        );
        if (chunk.offset != offset ||
            chunk.nextOffset != offset + chunk.bytes.length ||
            (chunk.bytes.isEmpty && !chunk.eof)) {
          throw const MarkdownException('图片分块偏移不连续');
        }
        sink.add(chunk.bytes);
        offset = chunk.nextOffset;
        if (chunk.eof) break;
      }
      await sink.flush();
      await sink.close();
      sink = null;
      return await read(file);
    } finally {
      await sink?.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }

  Future<MarkdownFolder> encryptFolder({
    required String id,
    required String password,
  }) async {
    final folder = await _run(NodeActions.markdownEncryptFolder, {
      'id': id,
      'password': password,
    }, (data) => MarkdownFolder.fromJson(_folderData(data)));
    markVaultUnlocked(folder.vaultId);
    return folder;
  }

  Future<MarkdownFolder> decryptFolder({
    required String id,
    required String password,
  }) async {
    final folder = await _run(NodeActions.markdownDecryptFolder, {
      'id': id,
      'password': password,
    }, (data) => MarkdownFolder.fromJson(_folderData(data)));
    lockVaultSession(folder.vaultId);
    return folder;
  }

  Future<MarkdownFolder> unlockFolder({
    required String id,
    required String password,
  }) async {
    final folder = await _run(NodeActions.markdownUnlockFolder, {
      'id': id,
      'password': password,
    }, (data) => MarkdownFolder.fromJson(_folderData(data)));
    markVaultUnlocked(folder.vaultId);
    return folder;
  }

  Future<void> lockFolder(String id) async {
    await _run(NodeActions.markdownLockFolder, {'id': id}, (_) {});
    // 调用方 VM 同时知道文件夹的 vaultId；这里不依赖返回值清理共享会话。
  }

  Future<MarkdownImageUpload> uploadAttachmentFile({
    required String documentId,
    required String filePath,
    required String fileName,
    void Function(int sent, int total)? onProgress,
    MarkdownTransferCancelToken? cancelToken,
  }) async {
    final file = File(filePath);
    final length = await file.length();
    final sessionGeneration = _generation;
    final sessionNode = nodeId;
    cancelToken?.throwIfCancelled();
    final started = await _run(NodeActions.markdownUploadStart, {
      'document_id': documentId,
      'file_name': fileName,
      'size': length,
    }, (data) => data);
    final uploadId = started['upload_id']?.toString() ?? '';
    if (uploadId.isEmpty) {
      throw const MarkdownException('节点未返回上传会话');
    }
    final chunkSize = markdownInt(started['chunk_size']) > 0
        ? markdownInt(started['chunk_size'])
        : 768 * 1024;
    final safeChunkSize = chunkSize > 768 * 1024 ? 768 * 1024 : chunkSize;
    var offset = 0;
    var index = 0;
    try {
      cancelToken?.throwIfCancelled();
      onProgress?.call(0, length);
      final reader = file.openRead();
      await for (final block in reader) {
        for (var start = 0; start < block.length; start += safeChunkSize) {
          cancelToken?.throwIfCancelled();
          final end = start + safeChunkSize > block.length
              ? block.length
              : start + safeChunkSize;
          final bytes = Uint8List.fromList(block.sublist(start, end));
          await _run(
            NodeActions.markdownUploadChunk,
            {
              'upload_id': uploadId,
              'index': index,
              'offset': offset,
              'content_base64': base64Encode(bytes),
            },
            (data) => data,
            sessionGeneration: sessionGeneration,
            sessionNode: sessionNode,
          );
          offset += bytes.length;
          index++;
          onProgress?.call(offset, length);
          cancelToken?.throwIfCancelled();
        }
      }
      cancelToken?.throwIfCancelled();
      return await _run(
        NodeActions.markdownUploadComplete,
        {'upload_id': uploadId},
        MarkdownImageUpload.fromJson,
        sessionGeneration: sessionGeneration,
        sessionNode: sessionNode,
      );
    } catch (_) {
      try {
        // abort 明确发回会话所属节点，不能因当前选中了新节点而误中止新会话。
        await _run(
          NodeActions.markdownUploadAbort,
          {'upload_id': uploadId},
          (_) {},
          sessionGeneration: sessionGeneration,
          sessionNode: sessionNode,
          allowStaleSession: true,
        );
      } catch (_) {
        // 会话有过期清理；保留原始上传错误。
      }
      rethrow;
    }
  }

  Future<File> downloadAttachmentFile({
    required String documentId,
    required String ref,
    required String destinationPath,
    void Function(int received, int total)? onProgress,
    MarkdownTransferCancelToken? cancelToken,
  }) async {
    final file = File(destinationPath);
    await file.parent.create(recursive: true);
    final sink = file.openWrite();
    final sessionGeneration = _generation;
    final sessionNode = nodeId;
    var offset = 0;
    var total = 0;
    try {
      while (true) {
        cancelToken?.throwIfCancelled();
        final chunk = await _run(
          NodeActions.markdownDownloadChunk,
          {
            'document_id': documentId,
            'ref': ref,
            'offset': offset,
            'length': 768 * 1024,
          },
          MarkdownAssetChunk.fromJson,
          sessionGeneration: sessionGeneration,
          sessionNode: sessionNode,
        );
        cancelToken?.throwIfCancelled();
        if (chunk.offset != offset ||
            chunk.nextOffset != offset + chunk.bytes.length ||
            (chunk.bytes.isEmpty && !chunk.eof)) {
          throw const MarkdownException('附件分块偏移不连续，已中止下载');
        }
        sink.add(chunk.bytes);
        offset = chunk.nextOffset;
        total = chunk.size;
        onProgress?.call(offset, total);
        if (chunk.eof) break;
      }
      cancelToken?.throwIfCancelled();
      await sink.flush();
      await sink.close();
      if (total > 0 && offset != total) {
        throw const MarkdownException('附件下载长度不完整');
      }
      return file;
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
  }

  Future<String> attachmentSha256(String filePath) async {
    final digest = await sha256.bind(File(filePath).openRead()).first;
    return digest.toString();
  }

  Future<MarkdownDocumentContent> copyDocument({
    required String sourceId,
    required String title,
    required String folderId,
    required String content,
  }) => _run(NodeActions.markdownCopyDocument, {
    'source_id': sourceId,
    'title': title,
    'folder_id': folderId,
    'content': content,
  }, MarkdownDocumentContent.fromJson);

  Future<T> _backupRun<T>(
    String action,
    Map<String, dynamic> params,
    T Function(Map<String, dynamic> data) parse,
  ) async {
    try {
      return await _run(action, params, parse);
    } catch (error) {
      final exception = MarkdownException.from(error);
      final unsupported = NodeActions.isExpectedUnsupported(
        action,
        '${exception.code} ${exception.message}',
      );
      if (unsupported) {
        throw const MarkdownException(
          '当前节点不支持邮件备份，请升级节点后重试',
          code: 'markdown_backup_unsupported',
        );
      }
      if (error is NodeInsecureTransportException ||
          exception.code == 'markdown_backup_insecure_transport') {
        throw const MarkdownException(
          '当前节点不是可信 HTTPS 或本机回环地址，不能提交授权码或密码',
          code: 'markdown_backup_insecure_transport',
        );
      }
      rethrow;
    }
  }

  @override
  Future<MarkdownBackupConfig> getBackupConfig() => _backupRun(
    MarkdownBackupActions.getConfig,
    const {},
    MarkdownBackupConfig.fromJson,
  );

  @override
  Future<MarkdownBackupStatus> getBackupStatus() => _backupRun(
    MarkdownBackupActions.getStatus,
    const {},
    MarkdownBackupStatus.fromJson,
  );

  /// 备份配置保存后的外部通知（应用级调度器据此重新武装，避免靠轮询发现配置变化）。
  void Function()? onBackupConfigSaved;

  @override
  Future<MarkdownBackupConfig> saveBackupConfig(
    MarkdownBackupConfig config,
  ) async {
    final saved = await _backupRun(
      MarkdownBackupActions.saveConfig,
      config.toSaveJson(),
      (data) {
        // 旧实现可能只回 saved:true；此时保留刚提交的非敏感表单，不把界面清空。
        if (data.containsKey('daily_time') ||
            data.containsKey('config') ||
            data.containsKey('smtp_host')) {
          return MarkdownBackupConfig.fromJson(data);
        }
        return config;
      },
    );
    onBackupConfigSaved?.call();
    return saved;
  }

  void _ensureSecretTransportAllowed() {
    if (!isRemote) return;
    final endpoint = _nodes.activeNode;
    final baseUrl = endpoint?.effectiveApiBaseUrl ?? '';
    final uri = Uri.tryParse(baseUrl);
    final host = uri?.host ?? '';
    final loopback =
        host == 'localhost' ||
        InternetAddress.tryParse(host)?.isLoopback == true;
    if (uri?.scheme == 'https' || (uri?.scheme == 'http' && loopback)) {
      return;
    }
    throw const MarkdownException(
      '当前远程节点使用普通明文 HTTP，不能提交授权码或密码；请改用可信 HTTPS 节点',
      code: 'markdown_backup_insecure_transport',
    );
  }

  @override
  Future<void> setBackupSecret({
    required String kind,
    required String value,
    String? vaultId,
  }) async {
    _ensureSecretTransportAllowed();
    await _backupRun(MarkdownBackupActions.setSecret, {
      'kind': kind,
      'value': value,
      if (vaultId != null && vaultId.isNotEmpty) 'vault_id': vaultId,
    }, (_) {});
  }

  @override
  Future<void> clearBackupSecret({required String kind, String? vaultId}) =>
      _backupRun(MarkdownBackupActions.clearSecret, {
        'kind': kind,
        if (vaultId != null && vaultId.isNotEmpty) 'vault_id': vaultId,
      }, (_) {});

  @override
  Future<void> testBackupSmtp() =>
      _backupRun(MarkdownBackupActions.testSmtp, const {}, (_) {});

  @override
  Future<MarkdownBackupStatus> runBackup({
    bool force = false,
    String? scheduledDate,
  }) => _backupRun(MarkdownBackupActions.run, {
    'force': force,
    if (scheduledDate != null && scheduledDate.isNotEmpty)
      'scheduled_date': scheduledDate,
  }, MarkdownBackupStatus.fromJson);
}
