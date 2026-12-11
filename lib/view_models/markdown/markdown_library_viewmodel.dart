import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';

import '../../core/services/markdown_library_service.dart';
import '../../core/services/node/node_settings_service.dart';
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
  final RxString inlineError = ''.obs;
  Timer? _pollTimer;
  Worker? _nodeWorker;
  AppLifecycleListener? _appLifecycle;
  bool _loading = false;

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

  @override
  Future<void> onInitAsync() async {
    final nodes = GetIt.instance<NodeSettingsService>();
    _nodeWorker = ever(nodes.activeNodeId, (_) {
      _service.resetGeneration();
      currentFolderId.value = '';
      reload();
    });
    _pollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!busy.value) reload(silent: true);
    });
    _appLifecycle = AppLifecycleListener(onResume: () => reload(silent: true));
    await reload();
    super.onInitAsync();
  }

  Future<void> reload({bool silent = false}) async {
    if (_loading) return;
    _loading = true;
    if (!silent) busy.value = true;
    try {
      final next = await _service.getTree();
      tree.value = next;
      if (currentFolderId.value.isNotEmpty &&
          !next.folders.any((folder) => folder.id == currentFolderId.value)) {
        currentFolderId.value = '';
      }
      inlineError.value = '';
      clearError();
    } catch (error) {
      if (error is MarkdownException && error.code == 'markdown_node_changed') {
        return;
      }
      final message = _message(error);
      inlineError.value = message;
      if (!silent) setError(message);
    } finally {
      _loading = false;
      busy.value = false;
    }
  }

  void openFolder(String id) {
    currentFolderId.value = id;
    query.value = '';
  }

  void goRoot() => openFolder('');

  void goToFolder(String id) => openFolder(id);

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
    setError(message);
  }

  String _message(Object error) {
    final exception = error is MarkdownException
        ? error
        : MarkdownException.from(error);
    return switch (exception.code) {
      'markdown_duplicate_name' => '同一目录下已有同名文件或文件夹',
      'markdown_invalid_name' => '名称无效，请避开 / \\、保留名和末尾句点',
      'markdown_not_found' => '文件或文件夹不存在，可能已被其他客户端删除',
      'markdown_invalid_parent' => '不能移动到自身或自己的子文件夹',
      'markdown_path_escape' => '路径不合法',
      'markdown_payload_too_large' => '内容或图片超过大小限制',
      'markdown_unsupported_media' => '仅支持 PNG、JPEG、GIF、WebP 图片',
      'markdown_corrupt_metadata' => '文档库索引损坏，为避免覆盖已停止写入，请检查数据目录',
      'markdown_node_changed' => '节点已切换，请重试',
      _ => exception.message,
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
