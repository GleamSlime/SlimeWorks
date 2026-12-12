import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 远程布局同步状态。本机模式固定为 [local]；缓存只用于等待远端响应，不代表权威数据。
enum DashboardSyncStatus {
  local,
  loading,
  synced,
  saving,
  dirty,
  error,
  unsupported,
}

/// 远程节点布局数据源，便于测试注入，也把节点 action 协议集中在一处。
abstract class DashboardLayoutRemoteDataSource {
  Future<DashboardLayoutDocument> fetch(String nodeId);

  Future<DashboardLayoutDocument> save(
    String nodeId,
    DashboardLayoutDocument document,
  );
}

/// 通过现有节点通用 action 读写布局。
class NodeDashboardLayoutRemoteDataSource
    implements DashboardLayoutRemoteDataSource {
  NodeDashboardLayoutRemoteDataSource(this._service);

  final NodeSettingsService _service;

  @override
  Future<DashboardLayoutDocument> fetch(String nodeId) async {
    final response = await _service.callNodeAction(
      nodeId: nodeId,
      action: 'get_dashboard_layout',
    );
    return _documentFromResponse(response);
  }

  @override
  Future<DashboardLayoutDocument> save(
    String nodeId,
    DashboardLayoutDocument document,
  ) async {
    final response = await _service.callNodeAction(
      nodeId: nodeId,
      action: 'save_dashboard_layout',
      params: <String, dynamic>{'document': document.toJson()},
    );
    return _documentFromResponse(response);
  }

  static DashboardLayoutDocument _documentFromResponse(
    Map<String, dynamic> response,
  ) {
    final data = response['data'];
    Object? raw;
    if (data is Map && data['document'] != null) {
      raw = data['document'];
    } else if (response['document'] != null) {
      raw = response['document'];
    } else if (data is Map && data['sections'] != null) {
      // 兼容节点直接把文档放在 data 中的实现。
      raw = data;
    } else if (response['sections'] != null) {
      raw = response;
    }
    if (raw is String) raw = jsonDecode(raw);
    if (raw == null) {
      throw const FormatException('节点未返回有效的概览布局文档');
    }
    return DashboardLayoutDocument.fromJson(raw);
  }
}

/// 概览布局：本机使用 v2 JSON，远程按节点隔离缓存并串行保存草稿。
class DashboardLayoutService extends GetxService {
  static const String storageKey = 'dashboard_widget_ids_v1';
  static const String layoutV2Key = 'dashboard_layout_v2';
  static const String nodeCachePrefix = 'dashboard_layout_v2_node_';

  /// 远程节点缓存 key；每个节点只读写自己的副本。
  static String nodeCacheKey(String nodeId) => '$nodeCachePrefix$nodeId';

  /// 兼容可能的调用方命名，语义与 [nodeCacheKey] 相同。
  static String remoteCacheKey(String nodeId) => nodeCacheKey(nodeId);

  static const Duration defaultPollInterval = Duration(seconds: 5);
  static const Duration _saveDebounce = Duration(milliseconds: 400);

  DashboardLayoutService({
    DashboardLayoutRemoteDataSource? remote,
    String Function()? activeNodeIdReader,
    SharedPreferences? prefs,
    Duration pollInterval = defaultPollInterval,
  }) : _injectedRemote = remote,
       _activeNodeIdReader = activeNodeIdReader,
       _injectedPrefs = prefs,
       _pollInterval = pollInterval;

  final DashboardLayoutRemoteDataSource? _injectedRemote;
  final String Function()? _activeNodeIdReader;
  final SharedPreferences? _injectedPrefs;
  final Duration _pollInterval;

  final Rx<DashboardLayoutDocument?> documentRx = Rx<DashboardLayoutDocument?>(
    null,
  );
  final RxBool isReady = false.obs;
  final Rx<DashboardSyncStatus> syncStatus = DashboardSyncStatus.local.obs;
  final RxString syncError = ''.obs;

  Future<DashboardLayoutService>? _initializing;
  SharedPreferences? _prefs;
  NodeSettingsService? _nodeSettings;
  DashboardLayoutRemoteDataSource? _remote;

  Future<void> _localWriteQueue = Future<void>.value();
  DashboardLayoutDocument? _localDocument;

  String? _currentNodeId;
  Future<void>? _activationFuture;
  int _generation = 0;
  final Map<String, int> _nodeGenerations = <String, int>{};
  final Map<String, _RemoteDraft> _drafts = <String, _RemoteDraft>{};
  final Map<String, _SyncIssue> _issues = <String, _SyncIssue>{};
  final Set<String> _loadingNodes = <String>{};
  final Map<String, int> _authoritativeGenerations = <String, int>{};
  final Map<String, _PendingRemoteDocument> _pendingRemote =
      <String, _PendingRemoteDocument>{};

  final Map<String, int> _fetchSequences = <String, int>{};
  int _interactionCount = 0;

  Timer? _pollTimer;
  bool _pollTickRunning = false;

  /// 每次 start/stop 都递增；await 后序号过期的启动不得重新注册轮询。
  int _syncStartSequence = 0;

  final Map<String, Timer> _saveTimers = <String, Timer>{};
  final LinkedHashSet<String> _requestedSaves = LinkedHashSet<String>();
  bool _saveDrainQueued = false;
  Future<void> _saveChain = Future<void>.value();

  DashboardLayoutDocument? get document => documentRx.value;

  /// UI 构造一次变更时对应的节点与代次；等待异步激活后据此拒绝过期操作。
  DashboardLayoutMutationContext? get mutationContext {
    final nodeId = _currentNodeId;
    if (nodeId == null) return null;
    final generation = _nodeGenerations[nodeId];
    if (generation == null) return null;
    return DashboardLayoutMutationContext(nodeId, generation);
  }

  List<DashboardSection> get sections =>
      documentRx.value?.sections ?? const <DashboardSection>[];

  /// 旧页面使用的扁平 id 视图，顺序为分区顺序及分区内顺序。
  List<String> get widgetIds => List<String>.unmodifiable(
    documentRx.value?.sections.expand(
          (section) => section.items.map((item) => item.widgetId),
        ) ??
        const <String>[],
  );

  bool get dirty {
    final nodeId = _currentNodeId;
    if (nodeId == null || nodeId.isEmpty) return false;
    return _drafts[nodeId]?.dirty ?? false;
  }

  bool get saving => _drafts[_currentNodeId]?.saving ?? false;

  DashboardLayoutDocument? get pendingRemoteDocument {
    final nodeId = _currentNodeId;
    if (nodeId == null) return null;
    final pending = _pendingRemote[nodeId];
    if (pending == null || pending.generation != _nodeGenerations[nodeId]) {
      return null;
    }
    return pending.document;
  }

  Future<DashboardLayoutService> ensureInitialized() async {
    if (isReady.value) return this;
    final pending = _initializing;
    if (pending != null) return pending;
    final future = _load();
    _initializing = future;
    try {
      return await future;
    } catch (_) {
      // 初始化失败后允许用户重试，不能一直复用同一个失败 Future。
      if (identical(_initializing, future)) _initializing = null;
      rethrow;
    }
  }

  Future<DashboardLayoutService> _load() async {
    _prefs = _injectedPrefs ?? await SharedPreferences.getInstance();
    final nodeId = _readActiveNodeId();
    await _activateNode(nodeId);
    isReady.value = true;

    // 本机没有远端可拉取；远程则在缓存/默认草稿显示后继续请求权威版本。
    if (nodeId.isNotEmpty) {
      await _fetchRemote(
        nodeId: nodeId,
        generation: _generation,
        initial: true,
      );
    }
    return this;
  }

  String _readActiveNodeId() {
    final reader = _activeNodeIdReader;
    if (reader != null) return reader();

    // 无参构造的旧本地单测没有注册 GetIt；只有确实注册了节点服务才取用。
    if (_nodeSettings == null) {
      final getIt = GetIt.instance;
      if (!getIt.isRegistered<NodeSettingsService>()) return '';
      _nodeSettings = getIt<NodeSettingsService>();
    }
    return _nodeSettings!.activeNodeId.value;
  }

  DashboardLayoutRemoteDataSource get _remoteDataSource {
    final injected = _injectedRemote;
    if (injected != null) return injected;
    final service = _nodeSettings ??= GetIt.instance<NodeSettingsService>();
    return _remote ??= NodeDashboardLayoutRemoteDataSource(service);
  }

  Future<void> _prepareActiveNode() async {
    final activation = _activationFuture;
    if (activation != null) await activation;
    // 等待期间用户可能再次切换，必须重新读取，不能沿用等待前的节点。
    final nodeId = _readActiveNodeId();
    if (nodeId == _currentNodeId) return;
    await _activateNode(nodeId);
  }

  Future<void> _activateNode(String nodeId) {
    final future = _doActivateNode(nodeId);
    _activationFuture = future;
    return future.whenComplete(() {
      if (identical(_activationFuture, future)) _activationFuture = null;
    });
  }

  Future<void> _doActivateNode(String nodeId) async {
    _currentNodeId = nodeId;
    _generation++;
    final generation = _generation;
    _nodeGenerations[nodeId] = generation;
    _syncErrorForCurrent();

    if (nodeId.isEmpty) {
      if (_localDocument == null) {
        final loaded = await _readLocalDocumentOnStartup();
        if (!_isCurrent(nodeId, generation)) return;
        _localDocument = loaded.document;
        if (loaded.shouldPersist) {
          await _persistLocalDocument(loaded.document);
        }
      }
      if (!_isCurrent(nodeId, generation)) return;
      _applyDocument(_localDocument!);
      _updateStatusForCurrent();
      return;
    }

    _loadingNodes.add(nodeId);
    final draft = _drafts[nodeId];
    DashboardLayoutDocument? initial = draft?.pending;
    if (initial == null) {
      final cached = await _readNodeCache(nodeId);
      if (!_isCurrent(nodeId, generation)) return;
      initial = cached ?? _defaultDocument();
    }
    if (!_isCurrent(nodeId, generation)) return;
    _applyDocument(initial);
    _updateStatusForCurrent();
  }

  Future<_LocalLoadResult> _readLocalDocumentOnStartup() async {
    final rawV2 = _prefs?.get(layoutV2Key);
    if (rawV2 != null) {
      try {
        return _LocalLoadResult(_parseDocument(rawV2), shouldPersist: false);
      } catch (error) {
        // 损坏值只记录并回退；启动时不立即覆盖，便于排查或人工恢复。
        debugPrint('概览布局 v2 损坏，回退默认布局：$error');
        return _LocalLoadResult(_defaultDocument(), shouldPersist: false);
      }
    }

    final rawV1 = _prefs?.get(storageKey);
    if (rawV1 is List) {
      final ids = rawV1.map((raw) => raw?.toString() ?? '');
      return _LocalLoadResult(
        DashboardLayoutDocument.migrateV1(ids, kindOf: _kindOf),
        shouldPersist: true,
      );
    }
    return _LocalLoadResult(_defaultDocument(), shouldPersist: true);
  }

  Future<DashboardLayoutDocument?> _readNodeCache(String nodeId) async {
    final raw = _prefs?.get(nodeCacheKey(nodeId));
    if (raw == null) return null;
    try {
      return _parseDocument(raw);
    } catch (error) {
      debugPrint('节点 $nodeId 的概览布局缓存损坏，已忽略：$error');
      return null;
    }
  }

  DashboardLayoutDocument _parseDocument(Object? raw) {
    Object? json = raw;
    if (json is String) json = jsonDecode(json);
    // 未知组件也必须保留在文档中，只在渲染时过滤；否则旧客户端一次普通
    // 编辑就会把新版本组件从完整布局里永久删除。
    return DashboardLayoutDocument.fromJson(json);
  }

  static DashboardWidgetKind? _kindOf(String id) =>
      DashboardWidgetCatalog.byId[id]?.kind;

  static DashboardLayoutDocument _defaultDocument() {
    return DashboardLayoutDocument.migrateV1(
      DashboardWidgetCatalog.defaultIds,
      kindOf: _kindOf,
    );
  }

  void _applyDocument(DashboardLayoutDocument document) {
    documentRx.value = document;
  }

  bool contains(String id) => document?.itemById(id) != null;

  Future<void> add(String id) async {
    await _mutateDocument((current) {
      // 必须在节点切换处理之后再判重，不能拿上一个节点的视图决定本次操作。
      if (!DashboardWidgetCatalog.byId.containsKey(id) ||
          current.itemById(id) != null) {
        return null;
      }
      final kind = _kindOf(id);
      final preferredSectionId = switch (kind) {
        DashboardWidgetKind.metric => 'section_metric',
        DashboardWidgetKind.insight => 'section_insight',
        DashboardWidgetKind.feature => 'section_feature',
        null => null,
      };
      final section =
          current.sectionById(preferredSectionId ?? '') ??
          current.sections.first;
      return current.addWidget(section.id, DashboardWidgetItem(widgetId: id));
    });
  }

  Future<void> remove(String id) async {
    await _mutateDocument((current) {
      if (current.itemById(id) == null) return null;
      return current.removeWidget(id);
    });
  }

  /// 旧版扁平排序入口；各分区组件数量保持不变，完整尺寸与配置随 id 保留。
  Future<void> reorder(int oldIndex, int newIndex) async {
    final current = await _requireDocument();
    final ids = current.sections
        .expand((section) => section.items.map((item) => item.widgetId))
        .toList(growable: true);
    if (oldIndex == newIndex || oldIndex < 0 || oldIndex >= ids.length) {
      return;
    }
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    final moved = ids.removeAt(oldIndex);
    ids.insert(target.clamp(0, ids.length), moved);
    await replaceOrder(ids);
  }

  /// 只接受当前完整扁平 id 集合的重排，避免隐藏组件被误删。
  Future<void> replaceOrder(List<String> ids) async {
    await _mutateDocument((current) {
      final currentIds = current.sections
          .expand((section) => section.items.map((item) => item.widgetId))
          .toList(growable: false);
      final incoming = ids.toSet();
      if (currentIds.length != ids.length ||
          !currentIds.every(incoming.contains) ||
          incoming.length != ids.length) {
        return null;
      }

      final itemById = {
        for (final section in current.sections)
          for (final item in section.items) item.widgetId: item,
      };
      var offset = 0;
      final sections = <DashboardSection>[];
      for (final section in current.sections) {
        final count = section.items.length;
        sections.add(
          section.copyWith(
            items: [
              for (var index = offset; index < offset + count; index++)
                itemById[ids[index]]!,
            ],
          ),
        );
        offset += count;
      }
      return DashboardLayoutDocument(
        revision: current.revision,
        updatedAt: current.updatedAt,
        sections: sections,
      );
    });
  }

  Future<void> reset() async {
    await _mutateDocument((_) => _defaultDocument());
  }

  Future<void> renameSection(String id, String title) async {
    await _mutateDocument((current) => current.renameSection(id, title));
  }

  Future<void> addSection(String title) async {
    await _mutateDocument((current) => current.addSection(title));
  }

  Future<void> removeSection(String id, {String? moveItemsTo}) async {
    await _mutateDocument(
      (current) => current.removeSection(id, moveItemsTo: moveItemsTo),
    );
  }

  Future<void> moveWidget(
    String widgetId, {
    required String toSectionId,
    required int targetIndex,
  }) async {
    await _mutateDocument(
      (current) => current.moveWidget(
        widgetId,
        toSectionId: toSectionId,
        targetIndex: targetIndex,
      ),
    );
  }

  Future<void> resizeWidget(String widgetId, DashboardWidgetSize size) async {
    await _mutateDocument((current) => current.resizeWidget(widgetId, size));
  }

  /// 服务内 CRUD 的统一来源校验：调用时记录节点，等待激活后若已切走则放弃。
  Future<bool> _mutateDocument(
    DashboardLayoutDocument? Function(DashboardLayoutDocument current) build,
  ) async {
    final invokedSource = mutationContext;
    final current = await _requireDocument();
    if (invokedSource != null && !isMutationCurrent(invokedSource)) {
      return false;
    }
    final next = build(current);
    if (next == null) return false;
    return updateDocument(next, source: invokedSource ?? mutationContext!);
  }

  Future<DashboardLayoutDocument> _requireDocument() async {
    await ensureInitialized();
    await _prepareActiveNode();
    final current = documentRx.value;
    if (current == null) throw StateError('概览布局尚未初始化');
    return current;
  }

  /// UI 的统一修改入口。远程模式只更新草稿并防抖保存，不冒充已同步。
  Future<bool> updateDocument(
    DashboardLayoutDocument next, {
    required DashboardLayoutMutationContext source,
    bool immediate = false,
  }) async {
    final current = await _requireDocument();
    final nodeId = _currentNodeId!;
    if (!isMutationCurrent(source)) {
      return false;
    }
    final unchanged = listEquals(current.sections, next.sections);
    final existingDraft = _drafts[nodeId];
    if (unchanged && (!immediate || existingDraft?.dirty != true)) return false;

    if (nodeId.isEmpty) {
      _localDocument = next;
      _applyDocument(next);
      _updateStatusForCurrent();
      await _persistLocalDocument(next);
      return true;
    }

    final draft = _drafts.putIfAbsent(nodeId, _RemoteDraft.new);
    draft.version++;
    draft.pending = next;
    draft.dirty = true;
    draft.failed = false;
    _issues.remove(nodeId);
    _applyDocument(next);
    _updateStatusForCurrent();

    _saveTimers.remove(nodeId)?.cancel();
    if (immediate) {
      _requestSave(nodeId);
      await _saveChain;
      return true;
    }
    _saveTimers[nodeId] = Timer(_saveDebounce, () {
      _saveTimers.remove(nodeId);
      _requestSave(nodeId);
    });
    return true;
  }

  /// 页面在弹窗/手势恢复后先判断来源，避免拿旧组件 ID 操作新节点文档。
  bool isMutationCurrent(DashboardLayoutMutationContext source) =>
      _currentNodeId == source.nodeId &&
      _isCurrent(source.nodeId, source.generation);

  Future<void> _persistLocalDocument(DashboardLayoutDocument document) {
    final payload = jsonEncode(document.toJson());
    final write = _localWriteQueue.catchError((_) {}).then((_) async {
      await _prefs?.setString(layoutV2Key, payload);
    });
    _localWriteQueue = write;
    return write;
  }

  Future<void> _writeNodeCache(
    String nodeId,
    DashboardLayoutDocument document,
  ) async {
    try {
      await _prefs?.setString(
        nodeCacheKey(nodeId),
        jsonEncode(document.toJson()),
      );
    } catch (error) {
      // 节点缓存只用于下次启动先渲染；缓存失败不能把已成功的远端保存改判失败。
      debugPrint('节点 $nodeId 的概览布局缓存写入失败：$error');
    }
  }

  /// 立即保存所有节点当前待写草稿；失败会保留草稿并通过状态暴露。
  Future<void> flushPendingSaves() async {
    await ensureInitialized();
    await _prepareActiveNode();
    for (final timer in _saveTimers.values) {
      timer.cancel();
    }
    _saveTimers.clear();

    // 保存期间可能继续产生编辑；等待到请求队列清空为止。失败草稿不会自动重试，
    // 因此首轮之后不再重复安排 failed 草稿，由 retrySync 显式重试。
    var includeFailed = true;
    while (true) {
      for (final entry in _drafts.entries) {
        final draft = entry.value;
        if (draft.dirty &&
            draft.pending != null &&
            (includeFailed || !draft.failed)) {
          _requestedSaves.add(entry.key);
        }
      }
      includeFailed = false;
      _kickSaveQueue();
      final chain = _saveChain;
      await chain;
      final hasNewDraft = _drafts.values.any(
        (draft) => draft.dirty && !draft.failed,
      );
      if (_requestedSaves.isEmpty &&
          !hasNewDraft &&
          identical(chain, _saveChain)) {
        break;
      }
    }
  }

  void _requestSave(String nodeId) {
    final draft = _drafts[nodeId];
    if (draft == null || !draft.dirty || draft.pending == null) return;
    _requestedSaves.add(nodeId);
    _kickSaveQueue();
  }

  void _kickSaveQueue() {
    if (_saveDrainQueued) return;
    _saveDrainQueued = true;
    _saveChain = _saveChain.catchError((_) {}).then((_) async {
      _saveDrainQueued = false;
      await _drainSaveQueue();
    });
  }

  Future<void> _drainSaveQueue() async {
    while (_requestedSaves.isNotEmpty) {
      final nodeId = _requestedSaves.first;
      _requestedSaves.remove(nodeId);
      final draft = _drafts[nodeId];
      if (draft == null || !draft.dirty || draft.pending == null) continue;
      await _saveOne(nodeId, draft);
    }
  }

  Future<void> _saveOne(String nodeId, _RemoteDraft draft) async {
    final capturedDocument = draft.pending!;
    final capturedVersion = draft.version;
    final capturedGeneration = _nodeGenerations[nodeId] ?? 0;
    draft.saving = true;
    draft.failed = false;
    _issues.remove(nodeId);
    _updateStatusForCurrent();

    try {
      final saved = await _remoteDataSource.save(nodeId, capturedDocument);
      draft.saving = false;

      if (draft.version != capturedVersion) {
        // 保存期间又有新编辑：旧响应只提供 revision/updatedAt，绝不能覆盖新分区。
        final latest = draft.pending!;
        final withMetadata = DashboardLayoutDocument(
          revision: saved.revision,
          updatedAt: saved.updatedAt,
          sections: latest.sections,
        );
        draft.pending = withMetadata;
        if (_isCurrent(nodeId, capturedGeneration)) {
          _applyDocument(withMetadata);
        }
        _requestedSaves.add(nodeId);
        _updateStatusForCurrent();
        await _writeNodeCache(nodeId, withMetadata);
        return;
      }

      draft.dirty = false;
      draft.failed = false;
      draft.pending = null;
      _issues.remove(nodeId);
      // 在任何 await 之前同步应用；随后写缓存期间产生的新编辑会保留自己的文档。
      if (_isCurrent(nodeId, capturedGeneration)) {
        _applyDocument(saved);
        final pending = _pendingRemote[nodeId];
        if (pending != null && pending.document.revision <= saved.revision) {
          _pendingRemote.remove(nodeId);
        }
      }
      _updateStatusForCurrent();
      await _writeNodeCache(nodeId, saved);

      // 保存成功后拉取一次，收敛保存期间其他客户端写入的更高 revision。
      // 不阻塞保存队列：flushPendingSaves 只应等待真正的写入，不被额外读取拖住。
      if (_currentNodeId == nodeId && draft.version == capturedVersion) {
        final latestGeneration = _nodeGenerations[nodeId] ?? capturedGeneration;
        unawaited(
          _fetchRemote(
            nodeId: nodeId,
            generation: latestGeneration,
            initial: false,
          ),
        );
      }
    } catch (error) {
      draft.saving = false;
      draft.failed = true;
      _setIssue(nodeId, error);
    }
  }

  bool _isUninitializedRemoteDocument(DashboardLayoutDocument document) =>
      document.revision == 0 && document.updatedAt == null;

  /// 新节点首次接入时只复用该节点自己的缓存，否则使用默认组件。
  /// 不读取本机自定义布局：本机与各远程节点的布局必须保持独立，也不能把
  /// “本机迁移结果”当成远程权威文档。v1 迁移只发生在本机模式启动路径。
  Future<DashboardLayoutDocument> _initialRemoteSeed(String nodeId) async {
    final cached = await _readNodeCache(nodeId);
    if (cached != null && !_isUninitializedRemoteDocument(cached)) {
      return cached;
    }
    return _defaultDocument();
  }

  bool _isCurrent(String nodeId, int generation) =>
      _currentNodeId == nodeId && _nodeGenerations[nodeId] == generation;

  /// 手动刷新或重试；nodeId 在 await 前后不一致时响应整体丢弃。
  Future<void> refreshFromRemote() async {
    if (!isReady.value) {
      if (_initializing != null) {
        await _initializing;
      } else {
        await ensureInitialized();
      }
    }
    await _prepareActiveNode();
    final nodeId = _currentNodeId;
    if (nodeId == null || nodeId.isEmpty) {
      _updateStatusForCurrent();
      return;
    }
    await _fetchRemote(
      nodeId: nodeId,
      generation: _nodeGenerations[nodeId]!,
      initial: _loadingNodes.contains(nodeId),
    );
  }

  Future<void> _fetchRemote({
    required String nodeId,
    required int generation,
    required bool initial,
  }) async {
    if (nodeId.isEmpty) return;
    final requestId = (_fetchSequences[nodeId] ?? 0) + 1;
    _fetchSequences[nodeId] = requestId;
    if (initial) _loadingNodes.add(nodeId);
    _updateStatusForCurrent();

    try {
      final fetched = await _remoteDataSource.fetch(nodeId);
      if (!_isCurrent(nodeId, generation) ||
          _fetchSequences[nodeId] != requestId) {
        return;
      }

      await _writeNodeCache(nodeId, fetched);
      // 写 SharedPreferences 也会让出事件循环；期间用户可能已经切换节点。
      // 必须重新校验，否则 A 的迟到响应仍可能在 await 之后覆盖 B 的文档。
      if (!_isCurrent(nodeId, generation) ||
          _fetchSequences[nodeId] != requestId) {
        return;
      }
      final draft = _drafts[nodeId];
      // 节点从未保存时返回 revision=0/updatedAt=null 的空壳。它不是用户主动
      // 保存的空布局：首台设备应播种默认/旧版迁移内容，否则所有组件会消失。
      // revision>=1 的空文档是有效用户选择，绝不能自动填回默认组件。
      if (_isUninitializedRemoteDocument(fetched) &&
          draft?.dirty != true &&
          draft?.saving != true) {
        final seed = await _initialRemoteSeed(nodeId);
        if (!_isCurrent(nodeId, generation) ||
            _fetchSequences[nodeId] != requestId) {
          return;
        }
        _authoritativeGenerations[nodeId] = generation;
        final seedDraft = _drafts.putIfAbsent(nodeId, _RemoteDraft.new);
        seedDraft.version++;
        seedDraft.pending = seed;
        seedDraft.dirty = true;
        seedDraft.failed = false;
        _applyDocument(seed);
        _pendingRemote.remove(nodeId);
        _loadingNodes.remove(nodeId);
        _updateStatusForCurrent();
        _requestSave(nodeId);
        return;
      }
      final hasDraft = draft?.dirty ?? false;
      final currentRevision = documentRx.value?.revision ?? 0;
      final hasAuthoritative = _authoritativeGenerations[nodeId] == generation;
      final shouldApply =
          !hasAuthoritative || fetched.revision > currentRevision;
      _authoritativeGenerations[nodeId] = generation;

      if (hasDraft || _interactionCount > 0 || draft?.saving == true) {
        if (shouldApply) {
          _pendingRemote[nodeId] = _PendingRemoteDocument(fetched, generation);
        }
      } else if (shouldApply) {
        _applyDocument(fetched);
        _pendingRemote.remove(nodeId);
      }

      _loadingNodes.remove(nodeId);
      if (draft?.failed != true) _issues.remove(nodeId);
      _updateStatusForCurrent();
    } catch (error) {
      if (!_isCurrent(nodeId, generation) ||
          _fetchSequences[nodeId] != requestId) {
        return;
      }
      _loadingNodes.remove(nodeId);
      _setIssue(nodeId, error);
    }
  }

  Future<void> retrySync() async {
    await ensureInitialized();
    await _prepareActiveNode();
    final nodeId = _currentNodeId;
    if (nodeId == null || nodeId.isEmpty) {
      _updateStatusForCurrent();
      return;
    }

    final draft = _drafts[nodeId];
    if (draft?.dirty == true) {
      _saveTimers.remove(nodeId)?.cancel();
      _requestedSaves.add(nodeId);
      _kickSaveQueue();
      await _saveChain;
    }
    final stillDirty = _drafts[nodeId]?.dirty ?? false;
    final stillFailed = _drafts[nodeId]?.failed ?? false;
    if (!stillDirty || !stillFailed) {
      await refreshFromRemote();
    } else {
      _updateStatusForCurrent();
    }
  }

  /// 进入页面调用：立即刷新并按注入间隔轮询，默认 5 秒。
  Future<void> startSync() async {
    final sequence = ++_syncStartSequence;
    await ensureInitialized();
    if (sequence != _syncStartSequence) return;
    await _prepareActiveNode();
    if (sequence != _syncStartSequence) return;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      if (_pollTickRunning) return;
      _pollTickRunning = true;
      unawaited(
        refreshFromRemote().whenComplete(() {
          _pollTickRunning = false;
        }),
      );
    });
    await refreshFromRemote();
  }

  void stopSync() {
    _syncStartSequence++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _pollTickRunning = false;
  }

  void beginInteraction() {
    _interactionCount++;
  }

  void endInteraction() {
    if (_interactionCount > 0) _interactionCount--;
    if (_interactionCount == 0 && !dirty && !saving) {
      unawaited(applyPendingRemote());
    }
  }

  /// 无草稿、无保存且无拖拽时才应用暂存的远端版本。
  Future<void> applyPendingRemote() async {
    final nodeId = _currentNodeId;
    if (nodeId == null || dirty || saving || _interactionCount > 0) return;
    final pending = _pendingRemote[nodeId];
    if (pending == null ||
        pending.generation != _nodeGenerations[nodeId] ||
        !_isCurrent(nodeId, pending.generation)) {
      _pendingRemote.remove(nodeId);
      return;
    }
    _applyDocument(pending.document);
    _pendingRemote.remove(nodeId);
    _updateStatusForCurrent();
  }

  void _setIssue(String nodeId, Object error) {
    final unsupported = _looksUnsupported(error);
    final message = unsupported
        ? '当前节点版本较旧，暂不支持概览布局同步'
        : '概览布局同步失败，旧节点可能不支持该操作：$error';
    _issues[nodeId] = _SyncIssue(
      status: unsupported
          ? DashboardSyncStatus.unsupported
          : DashboardSyncStatus.error,
      message: message,
    );
    if (_currentNodeId == nodeId) _updateStatusForCurrent();
    debugPrint(message);
  }

  bool _looksUnsupported(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('unknown action') ||
        text.contains('unsupported') ||
        text.contains('not supported') ||
        text.contains('404') ||
        text.contains('未知 action') ||
        text.contains('不支持');
  }

  void _syncErrorForCurrent() {
    final nodeId = _currentNodeId;
    final issue = nodeId == null ? null : _issues[nodeId];
    syncError.value = issue?.message ?? '';
  }

  void _updateStatusForCurrent() {
    final nodeId = _currentNodeId;
    if (nodeId == null || nodeId.isEmpty) {
      syncStatus.value = DashboardSyncStatus.local;
      syncError.value = '';
      return;
    }

    final draft = _drafts[nodeId];
    final issue = _issues[nodeId];
    if (draft?.saving == true) {
      syncStatus.value = DashboardSyncStatus.saving;
    } else if (issue != null) {
      syncStatus.value = issue.status;
    } else if (draft?.dirty == true) {
      syncStatus.value = DashboardSyncStatus.dirty;
    } else if (_loadingNodes.contains(nodeId)) {
      syncStatus.value = DashboardSyncStatus.loading;
    } else {
      syncStatus.value = DashboardSyncStatus.synced;
    }
    syncError.value = issue?.message ?? '';
  }

  /// 远程不可用、无权限或当前平台不支持时，只从本次渲染中过滤，不改用户布局。
  static bool isAvailable(
    DashboardWidgetDefinition definition, {
    required bool remoteMode,
  }) {
    final route = definition.route;
    if (route == null) return true;
    return RouteAccessPolicy.canShow(
      route,
      remoteMode: remoteMode,
      mobilePlatform: Platform.isAndroid || Platform.isIOS,
    );
  }

  /// 运行时条件不满足时只隐藏渲染，用户添加的组件与顺序仍保留。
  static bool isRenderable(
    DashboardWidgetDefinition definition, {
    required bool remoteMode,
    required bool localNodeEnabled,
  }) {
    // 远程模式统计的是当前所选节点，与本机节点开关无关；
    // 只有本机模式且本机服务未启用时，才没有可解释的节点请求数据源。
    if (definition.id == DashboardWidgets.nodeRequests &&
        !remoteMode &&
        !localNodeEnabled) {
      return false;
    }
    return isAvailable(definition, remoteMode: remoteMode);
  }

  /// 分区内拖动：把可见顺序映射回完整布局，隐藏项的位置保持不变。
  static List<String> reorderVisibleIds({
    required List<String> allIds,
    required List<String> visibleIds,
    required int oldIndex,
    required int newIndex,
  }) {
    if (oldIndex < 0 ||
        oldIndex >= visibleIds.length ||
        newIndex < 0 ||
        newIndex > visibleIds.length) {
      return allIds;
    }
    final reorderedVisible = List<String>.from(visibleIds);
    final moved = reorderedVisible.removeAt(oldIndex);
    reorderedVisible.insert(newIndex, moved);

    final visibleQueue = List<String>.from(reorderedVisible);
    var visibleIndex = 0;
    return [
      for (final id in allIds)
        if (visibleIds.contains(id)) visibleQueue[visibleIndex++] else id,
    ];
  }

  @override
  void onClose() {
    stopSync();
    super.onClose();
  }
}

/// 一次 UI 文档变更的来源节点；generation 在节点每次激活时递增。
@immutable
class DashboardLayoutMutationContext {
  const DashboardLayoutMutationContext(this.nodeId, this.generation);

  final String nodeId;
  final int generation;
}

class _RemoteDraft {
  DashboardLayoutDocument? pending;
  int version = 0;
  bool dirty = false;
  bool saving = false;
  bool failed = false;
}

class _SyncIssue {
  const _SyncIssue({required this.status, required this.message});

  final DashboardSyncStatus status;
  final String message;
}

class _PendingRemoteDocument {
  const _PendingRemoteDocument(this.document, this.generation);

  final DashboardLayoutDocument document;
  final int generation;
}

class _LocalLoadResult {
  const _LocalLoadResult(this.document, {required this.shouldPersist});

  final DashboardLayoutDocument document;
  final bool shouldPersist;
}
