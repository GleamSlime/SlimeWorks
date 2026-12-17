import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';

import '../../core/services/markdown_library_service.dart';
import '../../core/services/node/node_settings_service.dart';
import '../../core/viewmodels/base_viewmodel.dart';
import '../../pages/markdown/models/markdown_models.dart';
import '../../pages/markdown/widgets/markdown_rich_editor.dart';

enum MarkdownEditorMode { edit, render, source }

enum MarkdownSaveStatus { idle, dirty, saving, saved, failed, conflict }

class MarkdownDocumentViewModel extends BaseViewModel {
  MarkdownDocumentViewModel({
    required this.documentId,
    MarkdownLibraryService? service,
  }) : _service = service ?? GetIt.instance<MarkdownLibraryService>() {
    // 直接创建 VM 的测试/路由不一定执行 onInitAsync，正文绑定不能依赖它。
    controller.addListener(_onTextChanged);
    controller.addListener(_onExternalControllerChanged);
    _richTextSubscription = richEditor.markdownChanges.listen(
      _onRichTextChanged,
    );
  }

  final String documentId;
  final MarkdownLibraryService _service;
  final TextEditingController controller = TextEditingController();
  final UndoHistoryController undoController = UndoHistoryController();
  final FocusNode editorFocus = FocusNode();
  final MarkdownRichEditorController richEditor =
      MarkdownRichEditorController();
  final Rx<MarkdownDocument?> document = Rx<MarkdownDocument?>(null);
  final Rx<MarkdownEditorMode> mode = MarkdownEditorMode.edit.obs;
  final Rx<MarkdownSaveStatus> saveStatus = MarkdownSaveStatus.idle.obs;
  final RxString saveError = ''.obs;
  final RxString loadError = ''.obs;
  final RxBool vaultLocked = false.obs;
  final RxBool unlocking = false.obs;
  final RxBool nodeChanged = false.obs;
  final RxBool uploadingImage = false.obs;
  final RxString uploadingImageName = ''.obs;
  final Rx<MarkdownDocumentContent?> externalVersion =
      Rx<MarkdownDocumentContent?>(null);

  Timer? _debounce;
  Timer? _pollTimer;
  Worker? _nodeWorker;
  StreamSubscription<String>? _richTextSubscription;
  AppLifecycleListener? _appLifecycle;
  int _baseVersion = 0;
  int _editGeneration = 0;
  bool _loading = false;
  bool _syncingRichText = false;
  bool _reloadRequested = false;
  Completer<void>? _loadCompleter;
  bool _saving = false;
  bool _nodeChanging = false;
  bool _disposed = false;
  bool _applyingRemote = false;
  final List<void Function(String)> _documentReplacementListeners = [];
  String _loadedContent = '';
  final Set<String> _uploadTokens = <String>{};
  final Map<String, String> _uploadLeadingBreaks = <String, String>{};
  int _uploadSequence = 0;

  bool _pageVisible = true;

  /// 15 秒外部更新轮询只在页面可见时存在；切走销毁，切回立即补一次检查。
  @override
  void onPageVisibilityChanged(bool visible) {
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    _syncPollTimer();
    if (visible && !_disposed) checkExternalUpdate();
  }

  void _syncPollTimer() {
    if (_pageVisible) {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
        checkExternalUpdate();
      });
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  bool get isDirty => controller.text != _loadedContent;
  int get baseVersion => _baseVersion;
  String get title => document.value?.displayTitle ?? '备忘录';

  @override
  Future<void> onInitAsync() async {
    final nodes = GetIt.instance<NodeSettingsService>();
    _nodeWorker = ever(nodes.activeNodeId, (_) {
      _service.resetGeneration();
      _editGeneration++;
      _debounce?.cancel();
      _nodeChanging = true;
      loadError.value = '';
      if (isDirty || _uploadTokens.isNotEmpty) {
        // 不把旧节点的未保存正文静默覆盖成新节点内容，也不能让离开页面
        // 或手动保存把旧草稿以相同版本号写到刚切换的节点。
        nodeChanged.value = true;
        return;
      }
      // 立即作废旧节点会话。即使新节点加载失败，也不能继续展示并保存旧正文。
      _invalidateDocumentSession();
      unawaited(loadDocument());
    });
    _syncPollTimer();
    _appLifecycle = AppLifecycleListener(onResume: refreshNow);
    await loadDocument();
    super.onInitAsync();
  }

  Future<void> loadDocument() {
    final existing = _loadCompleter;
    if (existing != null && !existing.isCompleted) {
      _reloadRequested = true;
      return existing.future;
    }
    final completer = Completer<void>();
    _loadCompleter = completer;
    _loading = true;
    unawaited(_drainLoads(completer));
    return completer.future;
  }

  Future<void> _drainLoads(Completer<void> completer) async {
    try {
      while (!_disposed) {
        _reloadRequested = false;
        final generation = ++_editGeneration;
        try {
          final session = await _ensureDocumentSessionUnlocked();
          if (session != null) {
            if (generation == _editGeneration) {
              vaultLocked.value = true;
              loadError.value = session;
              _applyingRemote = true;
              controller.clear();
              _loadedContent = '';
              richEditor.replaceDocument('');
              _applyingRemote = false;
              document.value = null;
              _baseVersion = 0;
            }
            break;
          }
          final result = await _service.getDocument(documentId);
          if (_disposed) return;
          if (generation == _editGeneration) {
            _applyDocument(result);
            nodeChanged.value = false;
            _nodeChanging = false;
            vaultLocked.value = false;
            loadError.value = '';
            saveStatus.value = MarkdownSaveStatus.saved;
            clearError();
          }
        } catch (error) {
          if (!_isStale(error) && generation == _editGeneration) {
            final exception = MarkdownException.from(error);
            vaultLocked.value = exception.code == 'markdown_vault_locked';
            if (_nodeChanging) {
              nodeChanged.value = true;
              _invalidateDocumentSession();
            }
            final message = _message(error);
            loadError.value = message;
            if (!vaultLocked.value) setError(message);
          }
        }
        if (!_reloadRequested) break;
      }
    } finally {
      _loading = false;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<String?> _ensureDocumentSessionUnlocked() async {
    final tree = await _service.getTree();
    _documentTree = tree;
    final doc = tree.documents
        .where((item) => item.id == documentId)
        .firstOrNull;
    if (doc == null) return null;
    final vaultId = _documentVaultId(tree, doc);
    if (vaultId.isEmpty || _service.isVaultUnlocked(vaultId)) return null;
    _documentTree = tree;
    return '文件夹已锁定，请输入密码解锁';
  }

  MarkdownTree? _documentTree;

  String _documentVaultId(MarkdownTree tree, MarkdownDocument doc) {
    if (doc.vaultId.isNotEmpty) return doc.vaultId;
    final folder = tree.folders
        .where((item) => item.id == doc.folderId)
        .firstOrNull;
    return folder == null ? '' : _folderVaultId(tree, folder);
  }

  String _folderVaultId(MarkdownTree tree, MarkdownFolder start) {
    final byId = {for (final folder in tree.folders) folder.id: folder};
    var folder = start;
    final visited = <String>{};
    while (visited.add(folder.id)) {
      if (folder.vaultId.isNotEmpty) return folder.vaultId;
      final parent = byId[folder.parentId];
      if (parent == null) break;
      folder = parent;
    }
    return '';
  }

  Future<bool> unlockForEditing(String password) async {
    if (unlocking.value) return false;
    final preserveLocalDraft =
        document.value != null && controller.text != _loadedContent;
    unlocking.value = true;
    try {
      final tree = _documentTree ?? await _service.getTree();
      final doc = tree.documents
          .where((item) => item.id == documentId)
          .firstOrNull;
      final vaultId = doc == null ? '' : _documentVaultId(tree, doc);
      if (doc == null || vaultId.isEmpty) {
        throw const MarkdownException(
          '未找到文档所属的加密文件夹，请返回列表刷新后重试',
          code: 'markdown_vault_not_found',
        );
      }
      // 优先找加密域根目录；旧节点只返回当前文件夹时也可直接使用其 ID。
      final sameVault = tree.folders
          .where((item) => _folderVaultId(tree, item) == vaultId)
          .toList();
      final root = sameVault
          .where(
            (item) =>
                item.parentId.isEmpty ||
                !sameVault.any((parent) => parent.id == item.parentId),
          )
          .firstOrNull;
      final ids = <String>{
        if (root != null) root.id,
        if (doc.folderId.isNotEmpty) doc.folderId,
        vaultId,
      };
      Object? lastError;
      var unlocked = false;
      for (final id in ids) {
        try {
          await _service.unlockFolder(id: id, password: password);
          unlocked = true;
          break;
        } catch (error) {
          lastError = error;
          final code = MarkdownException.from(error).code;
          if (code != 'markdown_folder_not_found' &&
              code != 'markdown_vault_not_found') {
            rethrow;
          }
        }
      }
      if (!unlocked) throw lastError ?? const MarkdownException('未找到加密文件夹');
      if (preserveLocalDraft) {
        _nodeChanging = false;
        vaultLocked.value = false;
        loadError.value = '';
        saveError.value = '';
        saveStatus.value = MarkdownSaveStatus.dirty;
        return true;
      }
      await loadDocument();
      return !vaultLocked.value && loadError.value.isEmpty;
    } catch (error) {
      loadError.value = _message(error);
      return false;
    } finally {
      unlocking.value = false;
    }
  }

  Future<void> discardLocalDraftAndReload() async {
    _applyingRemote = true;
    controller.text = '';
    _loadedContent = '';
    _applyingRemote = false;
    nodeChanged.value = false;
    _nodeChanging = true;
    vaultLocked.value = false;
    loadError.value = '';
    document.value = null;
    _baseVersion = 0;
    _loadedContent = '';
    _editGeneration++;
    await loadDocument();
  }

  void _invalidateDocumentSession() {
    document.value = null;
    _baseVersion = 0;
    _loadedContent = '';
    _applyingRemote = true;
    controller.clear();
    richEditor.replaceDocument('');
    _applyingRemote = false;
    saveStatus.value = MarkdownSaveStatus.idle;
    externalVersion.value = null;
  }

  void _applyDocument(MarkdownDocumentContent result) {
    _applyingRemote = true;
    document.value = result.document;
    _baseVersion = result.document.version;
    _loadedContent = result.content;
    controller.value = TextEditingValue(
      text: result.content,
      selection: TextSelection.collapsed(offset: result.content.length),
    );
    _replaceRichDocument(result.content);
    _applyingRemote = false;
  }

  void _replaceRichDocument(String markdown) {
    richEditor.replaceDocument(markdown);
    for (final listener in _documentReplacementListeners) {
      listener(markdown);
    }
  }

  /// 页面在外部加载、冲突放弃或节点切换时订阅；普通输入不会触发。
  void addDocumentReplacementListener(void Function(String markdown) listener) {
    _documentReplacementListeners.add(listener);
  }

  void removeDocumentReplacementListener(
    void Function(String markdown) listener,
  ) {
    _documentReplacementListeners.remove(listener);
  }

  /// 富文本事务的唯一正文入口。[fromUser] 保留用于明确区分程序化兼容调用。
  void updateRichText(String markdown, {bool fromUser = true}) {
    if (_disposed) return;
    _syncControllerFromRichText(markdown);
  }

  void _onRichTextChanged(String markdown) => updateRichText(markdown);

  void _syncControllerFromRichText(String markdown) {
    if (controller.text == markdown) {
      _onTextChanged();
      return;
    }
    _syncingRichText = true;
    final selection = controller.selection;
    final offset = selection.isValid
        ? selection.baseOffset.clamp(0, markdown.length)
        : markdown.length;
    controller.value = TextEditingValue(
      text: markdown,
      selection: TextSelection.collapsed(offset: offset),
    );
    _syncingRichText = false;
  }

  void _onTextChanged() {
    if (_disposed || _applyingRemote) return;
    if (saveStatus.value == MarkdownSaveStatus.conflict) return;
    saveStatus.value = isDirty
        ? MarkdownSaveStatus.dirty
        : MarkdownSaveStatus.saved;
    if (isDirty && mode.value == MarkdownEditorMode.edit) {
      if (_uploadTokens.isEmpty) scheduleSave();
    }
  }

  void _onExternalControllerChanged() {
    if (_disposed ||
        _syncingRichText ||
        _applyingRemote ||
        mode.value != MarkdownEditorMode.edit) {
      return;
    }
    // 兼容旧调用方与测试：源码/程序化修改在编辑模式下也更新 Document。
    richEditor.setMarkdownFromSource(controller.text);
  }

  void scheduleSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), saveNow);
  }

  Future<bool> saveNow() async {
    _debounce?.cancel();
    if (_saving || _disposed || _nodeChanging || nodeChanged.value) {
      return false;
    }
    // 节点切换后的首次加载尚未完成时，旧 baseVersion 同样不能用于保存。
    if (_loading || document.value == null) return false;
    // 上传占位只存在于当前编辑器，成功替换为真实引用后才能保存。
    if (_uploadTokens.isNotEmpty) return false;
    if (!isDirty) {
      if (saveStatus.value != MarkdownSaveStatus.conflict) {
        saveStatus.value = MarkdownSaveStatus.saved;
      }
      return true;
    }
    if (saveStatus.value == MarkdownSaveStatus.conflict) return false;

    _saving = true;
    final generation = _editGeneration;
    final content = controller.text;
    final version = _baseVersion;
    saveStatus.value = MarkdownSaveStatus.saving;
    saveError.value = '';
    try {
      final result = await _service.saveDocument(
        id: documentId,
        content: content,
        baseVersion: version,
      );
      if (_disposed || generation != _editGeneration) return false;
      if (!result.saved && result.conflict != null) {
        externalVersion.value = result.conflict;
        saveStatus.value = MarkdownSaveStatus.conflict;
        saveError.value = '其他客户端已保存新版本，当前修改尚未覆盖';
        return false;
      }
      if (result.document != null) document.value = result.document;
      _baseVersion = result.document?.version ?? version + 1;
      _loadedContent = content;
      if (controller.text == content) {
        saveStatus.value = MarkdownSaveStatus.saved;
      } else {
        scheduleSave();
      }
      return true;
    } catch (error) {
      if (_isStale(error)) return false;
      saveStatus.value = MarkdownSaveStatus.failed;
      saveError.value = _message(error);
      return false;
    } finally {
      _saving = false;
    }
  }

  Future<void> checkExternalUpdate() async {
    if (_loading || _saving || _disposed || document.value == null) return;
    final generation = _editGeneration;
    try {
      final session = await _ensureDocumentSessionUnlocked();
      if (session != null) {
        vaultLocked.value = true;
        document.value = null;
        _invalidateDocumentSession();
        return;
      }
      final latest = await _service.getDocument(documentId);
      if (_disposed || generation != _editGeneration) return;
      if (latest.document.version <= _baseVersion) return;
      if (isDirty) {
        externalVersion.value = latest;
        if (saveStatus.value != MarkdownSaveStatus.conflict) {
          saveError.value = '节点上有新版本；先处理当前未保存内容';
        }
        return;
      }
      _applyDocument(latest);
    } catch (error) {
      if (error is MarkdownException && error.code == 'markdown_vault_locked') {
        final tree = _documentTree;
        final doc = tree?.documents
            .where((item) => item.id == documentId)
            .firstOrNull;
        if (tree != null && doc != null) {
          final vaultId = _documentVaultId(tree, doc);
          _service.lockVaultSession(vaultId);
        }
        vaultLocked.value = true;
        _nodeChanging = true;
        _debounce?.cancel();
        saveStatus.value = MarkdownSaveStatus.failed;
        saveError.value = '节点已重新锁定；当前内容仍保留在编辑器中，请返回并解锁后重试';
        return;
      }
      // 其他后台轮询错误不打断编辑，下一次可见性刷新会重试。
    }
  }

  Future<void> refreshNow() async {
    if (isDirty) {
      await saveNow();
    } else {
      await checkExternalUpdate();
    }
  }

  void setMode(MarkdownEditorMode next) {
    if (next == mode.value) return;
    if (mode.value == MarkdownEditorMode.source &&
        next == MarkdownEditorMode.edit) {
      richEditor.setMarkdownFromSource(controller.text);
    }
    mode.value = next;
    if (next == MarkdownEditorMode.edit) scheduleSave();
  }

  Future<bool> flushBeforeLeave() async {
    if (!isDirty) return true;
    return saveNow();
  }

  void useExternalVersion() {
    final external = externalVersion.value;
    if (external == null) return;
    _applyDocument(external);
    externalVersion.value = null;
    saveStatus.value = MarkdownSaveStatus.saved;
    saveError.value = '';
  }

  Future<MarkdownDocumentContent?> saveCopyOfLocal() async {
    final external = externalVersion.value;
    final current = document.value;
    if (external == null || current == null) return null;
    try {
      final copy = await _service.copyDocument(
        sourceId: documentId,
        title: '${current.displayTitle}（我的副本）',
        folderId: current.folderId,
        content: controller.text,
      );
      externalVersion.value = null;
      return copy;
    } catch (error) {
      saveError.value = _message(error);
      return null;
    }
  }

  String? insertText(
    String prefix, {
    String suffix = '',
    String placeholder = '',
    bool linePrefix = false,
  }) {
    final value = controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    final selected = value.text.substring(start, end);
    final before = linePrefix ? _lineStart(value.text, start) : '';
    final actualPrefix = before.isEmpty ? prefix : '$before$prefix';
    final text = value.text.replaceRange(
      start,
      end,
      '$actualPrefix${selected.isEmpty ? placeholder : selected}$suffix',
    );
    final cursor =
        start +
        actualPrefix.length +
        (selected.isEmpty ? placeholder.length : selected.length);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor),
    );
    editorFocus.requestFocus();
    scheduleSave();
    return null;
  }

  String _lineStart(String text, int offset) {
    final lineStart = text.lastIndexOf('\n', offset - 1) + 1;
    return lineStart == offset ? '' : '\n';
  }

  void insertPlainTextAtCursor(String text) {
    if (mode.value == MarkdownEditorMode.edit) {
      richEditor.insertPlainText(text);
      return;
    }
    final value = controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    final next = value.text.replaceRange(start, end, text);
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    scheduleSave();
  }

  void _insertUploadPlaceholder(String token) {
    final value = controller.value;
    final offset = value.selection.isValid
        ? value.selection.start
        : value.text.length;
    final leading = _blockBreakBefore(value.text, offset);
    final marker = _uploadMarker(token);
    _uploadLeadingBreaks[token] = leading;
    final insertion = '$leading$marker\n\n';
    final newText = value.text.replaceRange(offset, offset, insertion);
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: offset + insertion.length),
    );
    if (mode.value == MarkdownEditorMode.edit) {
      richEditor.replaceDocument(newText);
    }
  }

  String _blockBreakBefore(String text, int offset) {
    if (offset == 0) return '';
    if (offset >= 2 && text.substring(offset - 2, offset) == '\n\n') {
      return '';
    }
    if (text[offset - 1] == '\n') return '\n';
    return '\n\n';
  }

  String _uploadMarker(String token) => '![附件上传中…](sw-upload:$token)';

  void _replaceUploadPlaceholder(String token, String? markdown) {
    final marker = _uploadMarker(token);
    final value = controller.value;
    final markerIndex = value.text.indexOf(marker);
    if (markerIndex < 0) return;
    final leading = markdown == null ? (_uploadLeadingBreaks[token] ?? '') : '';
    final canRemoveLeading =
        leading.isNotEmpty &&
        markerIndex >= leading.length &&
        value.text.substring(markerIndex - leading.length, markerIndex) ==
            leading;
    final index = canRemoveLeading ? markerIndex - leading.length : markerIndex;
    var end = markerIndex + marker.length;
    if (markdown == null) {
      // 只移除本占位插入的段落换行；用户新增的其他正文保持不变。
      var trailing = 0;
      while (trailing < 2 &&
          end + trailing < value.text.length &&
          value.text[end + trailing] == '\n') {
        trailing++;
      }
      end += trailing;
    }
    final replacement = markdown ?? '';
    final selection = value.selection;
    final nextText = value.text.replaceRange(index, end, replacement);
    controller.value = TextEditingValue(
      text: nextText,
      selection: _selectionAfterReplace(
        selection,
        index,
        end,
        replacement.length,
      ),
    );
    if (mode.value == MarkdownEditorMode.edit) {
      richEditor.replaceDocument(nextText, preserveSelection: true);
    }
  }

  TextSelection _selectionAfterReplace(
    TextSelection selection,
    int start,
    int end,
    int replacementLength,
  ) {
    if (!selection.isValid) return selection;
    int shift(int offset) {
      if (offset < start) return offset;
      if (offset <= end) return start + replacementLength;
      return offset + replacementLength - (end - start);
    }

    return selection.copyWith(
      baseOffset: shift(selection.baseOffset),
      extentOffset: shift(selection.extentOffset),
    );
  }

  Future<bool> uploadImageBytes(
    List<int> bytes,
    String fileName, {
    String? ref,
  }) => _runUpload(
    fileName: fileName,
    upload: (documentId) => _service.uploadImage(
      documentId: documentId,
      bytes: bytes,
      fileName: fileName,
    ),
  );

  Future<bool> uploadAttachmentFile({
    required String filePath,
    required String fileName,
  }) => _runUpload(
    fileName: fileName,
    upload: (documentId) => _service.uploadAttachmentFile(
      documentId: documentId,
      filePath: filePath,
      fileName: fileName,
    ),
  );

  Future<bool> _runUpload({
    required String fileName,
    required Future<MarkdownImageUpload> Function(String documentId) upload,
  }) async {
    final current = document.value;
    if (current == null ||
        uploadingImage.value ||
        _nodeChanging ||
        nodeChanged.value ||
        _disposed) {
      return false;
    }
    final token = '${++_uploadSequence}-${current.id}';
    _uploadTokens.add(token);
    _insertUploadPlaceholder(token);
    uploadingImage.value = true;
    uploadingImageName.value = fileName;
    final generation = _editGeneration;
    try {
      final uploaded = await upload(current.id);
      if (_disposed || generation != _editGeneration) return false;
      _replaceUploadPlaceholder(token, uploaded.markdown);
      return true;
    } catch (error) {
      if (!_disposed && generation == _editGeneration) {
        _replaceUploadPlaceholder(token, null);
        saveError.value = _message(error);
      }
      return false;
    } finally {
      _uploadTokens.remove(token);
      _uploadLeadingBreaks.remove(token);
      if (!_disposed) {
        // 即使节点已切换，也要结束旧请求留下的全局上传状态。
        uploadingImage.value = false;
        uploadingImageName.value = '';
        if (generation == _editGeneration && _uploadTokens.isEmpty && isDirty) {
          scheduleSave();
        }
      }
    }
  }

  Future<bool> renameTitle(String title) async {
    final current = document.value;
    if (current == null) return false;
    try {
      final updated = await _service.renameDocument(
        id: current.id,
        title: title,
      );
      if (_disposed) return false;
      document.value = updated;
      return true;
    } catch (error) {
      if (!_disposed) saveError.value = _message(error);
      return false;
    }
  }

  void retrySave() {
    saveError.value = '';
    saveNow();
  }

  bool _isStale(Object error) =>
      error is MarkdownException && error.code == 'markdown_node_changed';

  String _message(Object error) {
    final exception = error is MarkdownException
        ? error
        : MarkdownException.from(error);
    return switch (exception.code) {
      'markdown_not_found' => '文档不存在或已被删除',
      'markdown_payload_too_large' => '正文超过 5 MiB 或附件超过节点允许的大小',
      'markdown_unsupported_media' => '仅 PNG、JPEG、GIF、WebP 可内嵌，其他格式可作为附件',
      'markdown_vault_locked' => '文件夹已锁定，请输入密码解锁',
      'markdown_wrong_password' => '密码错误，请重试',
      'markdown_vault_key_required' => '请先解锁相关文件夹',
      'markdown_version_conflict' => '文档已有新版本，请先处理冲突',
      'markdown_node_changed' => '节点已切换，请重新打开文档',
      _ => exception.message,
    };
  }

  @override
  void onClose() {
    _disposed = true;
    _debounce?.cancel();
    _pollTimer?.cancel();
    _appLifecycle?.dispose();
    _nodeWorker?.dispose();
    _richTextSubscription?.cancel();
    controller.removeListener(_onTextChanged);
    controller.removeListener(_onExternalControllerChanged);
    controller.dispose();
    undoController.dispose();
    editorFocus.dispose();
    richEditor.dispose();
    super.onClose();
  }
}
