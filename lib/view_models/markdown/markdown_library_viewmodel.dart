import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';

import '../../core/services/markdown_library_service.dart';
import '../../core/services/node/node_settings_service.dart';
import '../../core/utils/app_error.dart';
import '../../core/viewmodels/base_viewmodel.dart';
import '../../pages/markdown/models/markdown_models.dart';

class MarkdownLibraryViewModel extends BaseViewModel {
  MarkdownLibraryViewModel({MarkdownLibraryService? service})
    : _service = service ?? GetIt.instance<MarkdownLibraryService>();

  final MarkdownLibraryService _service;
  final Rx<MarkdownTree> tree = MarkdownTree.empty.obs;
  final RxString currentFolderId = ''.obs;
  final RxString query = ''.obs;
  final RxBool busy = false.obs;

  /// 读错误与写错误共用非遮挡提示；首屏是否整页失败由 hasData 决定。
  final Rxn<Object> loadError = Rxn<Object>();
  final RxString inlineError = ''.obs;

  /// 需要密码的目录；由页面弹出密码框，不在 VM 中保存密码。
  final Rx<MarkdownFolder?> pendingUnlockFolder = Rx<MarkdownFolder?>(null);
  Timer? _pollTimer;
  Worker? _nodeWorker;
  AppLifecycleListener? _appLifecycle;
  bool _loading = false;

  /// 只要曾成功拿到目录树，刷新失败就保留它，而不是把整个库替换成错误页。
  bool get hasTreeData =>
      tree.value.folders.isNotEmpty || tree.value.documents.isNotEmpty;

  List<MarkdownFolder> get childFolders =>
      tree.value.folders
          .where((folder) => folder.parentId == currentFolderId.value)
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  List<MarkdownDocument> get childDocuments =>
      tree.value.documents
          .where((document) => document.folderId == currentFolderId.value)
          .where((document) {
            final keyword = query.value.trim().toLowerCase();
            return keyword.isEmpty ||
                document.displayTitle.toLowerCase().contains(keyword);
          })
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<MarkdownFolder> get breadcrumbs {
    final result = <MarkdownFolder>[];
    var id = currentFolderId.value;
    final visited = <String>{};
    while (id.isNotEmpty && visited.add(id)) {
      final folder = tree.value.folders
          .where((item) => item.id == id)
          .firstOrNull;
      if (folder == null) break;
      result.insert(0, folder);
      id = folder.parentId;
    }
    return result;
  }

  List<MarkdownFolder> folderOptions({String? excludingId}) {
    final excluded = <String>{};
    if (excludingId != null) {
      excluded.add(excludingId);
      var changed = true;
      while (changed) {
        changed = false;
        for (final folder in tree.value.folders) {
          if (folder.parentId.isNotEmpty &&
              excluded.contains(folder.parentId) &&
              excluded.add(folder.id)) {
            changed = true;
          }
        }
      }
    }
    return tree.value.folders
        .where((folder) => !excluded.contains(folder.id))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  bool _pageVisible = true;

  /// 15 秒文档库同步轮询只在页面可见时存在；切走销毁，切回立即刷新一次。
  @override
  void onPageVisibilityChanged(bool visible) {
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    _syncPollTimer();
    if (visible) unawaited(reload(silent: true));
  }

  void _syncPollTimer() {
    if (_pageVisible) {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
        if (!busy.value) reload(silent: true);
      });
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  @override
  Future<void> onInitAsync() async {
    final nodes = GetIt.instance<NodeSettingsService>();
    _nodeWorker = ever(nodes.activeNodeId, (_) {
      _service.resetGeneration();
      currentFolderId.value = '';
      reload();
    });
    _syncPollTimer();
    _appLifecycle = AppLifecycleListener(onResume: () => reload(silent: true));
    await reload();
    super.onInitAsync();
  }

  Future<void> reload({bool silent = false}) async {
    if (_loading) return;
    _loading = true;
    if (!silent) {
      busy.value = true;
      setLoading(true);
    }
    try {
      final next = await _service.getTree();
      tree.value = next;
      for (final folder in next.folders) {
        if (folder.locked && folder.vaultId.isNotEmpty) {
          _service.lockVaultSession(folder.vaultId);
        }
      }
      if (currentFolderId.value.isNotEmpty) {
        final current = next.folders
            .where((folder) => folder.id == currentFolderId.value)
            .firstOrNull;
        if (current == null) {
          currentFolderId.value = '';
        } else {
          final vaultId = vaultIdForFolder(current);
          if (vaultId.isNotEmpty && !_service.isVaultUnlocked(vaultId)) {
            currentFolderId.value = current.parentId;
          }
        }
      }
      loadError.value = null;
      inlineError.value = '';
      clearError();
    } catch (error) {
      if (error is MarkdownException && error.code == 'markdown_node_changed') {
        return;
      }
      final message = _message(error, fallback: '文档库加载失败，请稍后重试');
      loadError.value = message;
      inlineError.value = message;
    } finally {
      _loading = false;
      busy.value = false;
      if (!silent) setLoading(false);
    }
  }

  /// 仅在密码验证成功或目标属于明文目录后调用。
  void _openAuthorizedFolder(String id) {
    currentFolderId.value = id;
    query.value = '';
  }

  String vaultIdForFolder(MarkdownFolder folder) {
    if (folder.vaultId.isNotEmpty) return folder.vaultId;
    final byId = {for (final item in tree.value.folders) item.id: item};
    var current = folder;
    final visited = <String>{};
    while (current.parentId.isNotEmpty && visited.add(current.id)) {
      final parent = byId[current.parentId];
      if (parent == null) break;
      if (parent.vaultId.isNotEmpty) return parent.vaultId;
      current = parent;
    }
    return '';
  }

  bool isVaultUnlocked(String vaultId) => _service.isVaultUnlocked(vaultId);

  /// 返回 true 表示可以立即打开；false 表示需要弹窗，目标已暂存。
  Future<bool> requestOpenFolder(String id) async {
    if (id.isEmpty) {
      pendingUnlockFolder.value = null;
      _openAuthorizedFolder('');
      return true;
    }
    final folder = tree.value.folders
        .where((item) => item.id == id)
        .firstOrNull;
    if (folder == null) return false;
    final vaultId = vaultIdForFolder(folder);
    if (vaultId.isEmpty || _service.isVaultUnlocked(vaultId)) {
      pendingUnlockFolder.value = null;
      _openAuthorizedFolder(id);
      return true;
    }
    pendingUnlockFolder.value = folder;
    return false;
  }

  Future<bool> unlockAndOpen(
    String folderId,
    String password, {
    ValueChanged<String>? onError,
  }) async {
    final folder = tree.value.folders
        .where((item) => item.id == folderId)
        .firstOrNull;
    if (folder == null) return false;
    try {
      await _service.unlockFolder(id: folder.id, password: password);
      pendingUnlockFolder.value = null;
      _openAuthorizedFolder(folder.id);
      await reload(silent: true);
      return true;
    } catch (error) {
      pendingUnlockFolder.value = folder;
      onError?.call(_message(error));
      return false;
    }
  }

  void cancelPendingUnlock() => pendingUnlockFolder.value = null;

  Future<bool> goRoot() => requestOpenFolder('');

  Future<void> goToFolder(String id) => requestOpenFolder(id);

  Future<MarkdownFolder?> createFolder(String name) => _write(
    () => _service.createFolder(parentId: currentFolderId.value, name: name),
  );

  Future<MarkdownDocumentContent?> createDocument(String title) => _write(
    () =>
        _service.createDocument(folderId: currentFolderId.value, title: title),
  );

  Future<bool> renameFolder(MarkdownFolder folder, String name) =>
      _mutate(() => _service.renameFolder(id: folder.id, name: name));

  Future<bool> moveFolder(MarkdownFolder folder, String parentId) =>
      _mutate(() => _service.moveFolder(id: folder.id, parentId: parentId));

  Future<bool> deleteFolder(MarkdownFolder folder) => _mutate(() async {
    await _service.deleteFolder(folder.id);
    if (currentFolderId.value == folder.id) {
      currentFolderId.value = folder.parentId;
    }
  });

  Future<bool> encryptFolder(MarkdownFolder folder, String password) =>
      _mutate(() => _service.encryptFolder(id: folder.id, password: password));

  Future<bool> decryptFolder(MarkdownFolder folder, String password) =>
      _mutate(() => _service.decryptFolder(id: folder.id, password: password));

  Future<bool> unlockFolder(
    MarkdownFolder folder,
    String password, {
    ValueChanged<String>? onError,
  }) async {
    try {
      await _service.unlockFolder(id: folder.id, password: password);
      await reload(silent: true);
      return true;
    } catch (error) {
      onError?.call(_message(error));
      return false;
    }
  }

  Future<bool> lockFolder(MarkdownFolder folder) async {
    final vaultId = vaultIdForFolder(folder);
    final success = await _mutate(() => _service.lockFolder(folder.id));
    if (success && vaultId.isNotEmpty) {
      _service.lockVaultSession(vaultId);
      if (_isInsideFolder(currentFolderId.value, folder.id)) {
        _openAuthorizedFolder(folder.parentId);
      }
    }
    return success;
  }

  bool _isInsideFolder(String folderId, String ancestorId) {
    if (folderId.isEmpty) return false;
    if (folderId == ancestorId) return true;
    final byId = {for (final item in tree.value.folders) item.id: item};
    var current = byId[folderId];
    final visited = <String>{};
    while (current != null && visited.add(current.id)) {
      if (current.parentId == ancestorId) return true;
      current = byId[current.parentId];
    }
    return false;
  }

  Future<bool> renameDocument(MarkdownDocument document, String title) =>
      _mutate(() => _service.renameDocument(id: document.id, title: title));

  Future<bool> moveDocument(MarkdownDocument document, String folderId) =>
      _mutate(() => _service.moveDocument(id: document.id, folderId: folderId));

  Future<bool> deleteDocument(MarkdownDocument document) =>
      _mutate(() => _service.deleteDocument(document.id));

  Future<bool> _mutate(Future<void> Function() action) async {
    var completed = false;
    final result = await _write(() async {
      await action();
      completed = true;
    });
    return result != null || completed;
  }

  Future<T?> _write<T>(Future<T> Function() action) async {
    if (busy.value) return null;
    busy.value = true;
    try {
      final result = await action();
      await reload(silent: true);
      return result;
    } catch (error) {
      _showError(error);
      return null;
    } finally {
      busy.value = false;
    }
  }

  void _showError(Object error) {
    final message = _message(error);
    inlineError.value = message;
    // 写操作只在用户主动触发的 _write 中执行，这里绝不自动重试。
    setError(message);
  }

  String _message(Object error, {String? fallback}) {
    final exception = error is MarkdownException
        ? error
        : MarkdownException.from(error);
    return switch (exception.code) {
      'markdown_duplicate_name' => '同一目录下已有同名文件或文件夹',
      'markdown_invalid_name' => '名称无效，请避开 / \\、保留名和末尾句点',
      'markdown_not_found' => '文件或文件夹不存在，可能已被其他客户端删除',
      'markdown_invalid_parent' => '不能移动到自身或自己的子文件夹',
      'markdown_path_escape' => '路径不合法',
      'markdown_payload_too_large' => '正文超过 5 MiB 或附件超过节点允许的大小',
      'markdown_unsupported_media' => '仅 PNG、JPEG、GIF、WebP 可作为图片内嵌，其他格式可作为附件上传',
      'markdown_vault_locked' => '文件夹已锁定，请先输入密码解锁',
      'markdown_wrong_password' => '密码错误，未改动任何文件',
      'markdown_vault_not_encrypted' => '该文件夹尚未加密',
      'markdown_vault_already_encrypted' => '该文件夹已加密，请先解锁或解密',
      'markdown_vault_key_required' => '请先解锁相关加密文件夹',
      'markdown_vault_cross_move_denied' => '不同加密文件夹之间的移动需要先解锁两个文件夹',
      'markdown_upload_expired' => '上传会话已过期，请重新选择文件',
      'markdown_invalid_upload_chunk' => '附件分块无效或顺序不连续，请重新上传',
      'markdown_corrupt_metadata' => '文档库索引损坏，为避免覆盖已停止写入，请检查数据目录',
      'markdown_node_changed' => '节点已切换，请重试',
      _ => AppError.from(error, fallback: fallback ?? '操作未完成，请稍后重试').message,
    };
  }

  @override
  void onClose() {
    _pollTimer?.cancel();
    _appLifecycle?.dispose();
    _nodeWorker?.dispose();
    super.onClose();
  }
}
