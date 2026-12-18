part of 'novel_library_viewmodel.dart';

/// 最近阅读的独立加载、缓存恢复与轻量节点刷新。
///
/// 「最近阅读」不等待全库分页列表：优先展示本地缓存，再由节点
/// `list_recent_novels` 增量刷新，避免十万本全量拉取期间一直空态。
mixin _NovelRecentReadingMixin on BaseViewModel {
  NodeSettingsService get nodeSettingsService;
  RxList<NovelMetadata> get novels;
  RxList<NovelMetadata> get remoteNovels;
  RxMap<String, String> get remoteNovelNodeId;
  RxMap<String, String> get remoteNovelNodeName;
  RxMap<String, String> get remoteNovelRawId;

  NovelMetadata _buildRemoteNovelModel(
    Map<String, dynamic> payload,
    String syntheticId, [
    NodeEndpoint? node,
  ]);

  final cachedRecentReading = <NovelMetadata>[].obs;
  final remoteRecentReading = <NovelMetadata>[].obs;
  final recentReadingLoading = false.obs;

  /// 全库快照是否已加载完成（本机读完或远程全量刷新成功）。
  bool librarySnapshotLoaded = false;

  /// 远程最近阅读接口是否至少成功过一轮（成功后缓存不再是唯一来源）。
  bool _recentRefreshCompleted = false;
  Future<void>? _recentCacheRestoreFuture;
  Future<void>? _backgroundRemoteRecentRefresh;
  int _recentRefreshGeneration = 0;
  static const _recentReadingCacheKey = 'library_recent_reading_cache_v1';

  /// 当前内存中的最近阅读（不含磁盘缓存），按 last_read_at 降序。
  List<NovelMetadata> _liveReadingHistory() {
    final byId = <String, NovelMetadata>{};
    void add(NovelMetadata novel) {
      if (novel.lastReadAt == null) return;
      final existing = byId[novel.id];
      if (existing == null ||
          (novel.lastReadAt?.toInt() ?? 0) >=
              (existing.lastReadAt?.toInt() ?? 0)) {
        byId[novel.id] = novel;
      }
    }

    for (final novel in remoteRecentReading) {
      add(novel);
    }
    for (final novel in novels) {
      add(novel);
    }
    for (final novel in remoteNovels) {
      add(novel);
    }
    final list = byId.values.toList()
      ..sort(
        (a, b) => _recentMillis(b).compareTo(_recentMillis(a)),
      );
    return list;
  }

  int _recentMillis(NovelMetadata novel) =>
      libraryEpochMillis(novel.lastReadAt?.toInt() ?? 0);

  /// 按 id 在当前内存列表中查找实时元数据（含最近阅读缓存）。
  NovelMetadata? novelById(String novelId) {
    for (final list in [
      novels,
      remoteNovels,
      remoteRecentReading,
      cachedRecentReading,
    ]) {
      for (final novel in list) {
        if (novel.id == novelId) return novel;
      }
    }
    return null;
  }

  /// 阅读器退出后立即把进度与最后阅读时间写回内存列表并持久化缓存，
  /// 返回首页时「最近阅读」无需等全量刷新即可立即置顶。
  void applyReadingProgress({
    required String novelId,
    required double progress,
    int? lastReadAt,
  }) {
    final normalized = progress.clamp(0.0, 1.0);
    final timestamp =
        lastReadAt ?? DateTime.now().millisecondsSinceEpoch;
    var updated = false;
    for (final list in [
      novels,
      remoteNovels,
      remoteRecentReading,
      cachedRecentReading,
    ]) {
      final index = list.indexWhere((n) => n.id == novelId);
      if (index < 0) continue;
      final old = list[index];
      list[index] = NovelMetadata(
        id: old.id,
        title: old.title,
        author: old.author,
        filePath: old.filePath,
        format: old.format,
        fileSize: old.fileSize,
        modifiedAt: old.modifiedAt,
        addedAt: old.addedAt,
        progress: normalized,
        lastReadAt: timestamp,
        coverPath: old.coverPath,
        folderId: old.folderId,
        customOrder: old.customOrder,
        isFavorite: old.isFavorite,
        tags: old.tags,
        notes: old.notes,
      );
      updated = true;
    }
    if (updated) unawaited(_persistRecentReadingCache());
  }

  /// 阅读器返回后用当前实时进度补一次乐观写回。
  void applyReturnedReadingProgress(NovelMetadata metadata) {
    final live = novelById(metadata.id);
    applyReadingProgress(
      novelId: metadata.id,
      progress: live?.progress ?? metadata.progress,
      lastReadAt: live?.lastReadAt?.toInt(),
    );
  }

  /// 全部最近阅读书籍（跨本机/远程，按最后阅读时间降序，不裁剪数量）。
  List<NovelMetadata> get allReadingHistory {
    final live = _liveReadingHistory();
    final useCache =
        live.isEmpty && !librarySnapshotLoaded && !_recentRefreshCompleted;
    if (!useCache) return live;
    return cachedRecentReading.where((n) => n.lastReadAt != null).toList()
      ..sort(
        (a, b) => _recentMillis(b).compareTo(_recentMillis(a)),
      );
  }

  /// 最近阅读的书（跨本机/远程，按最后阅读时间降序，裁剪到上限）。
  /// 全库/远程最近列表未就绪时回退本地缓存，确保尽早有内容可展示。
  List<NovelMetadata> get readingHistory {
    final source = allReadingHistory;
    if (source.length <= NovelLibraryViewModel.readingHistoryLimit) {
      return source;
    }
    return source.sublist(0, NovelLibraryViewModel.readingHistoryLimit);
  }

  /// 页面壳层先恢复最近阅读缓存并决定是否展示骨架，
  /// 不等待 `onInitAsync` 的全量/远程加载完成。
  Future<void> prepareForPageShell() async {
    if (isInitialized) return;
    if (cachedRecentReading.isNotEmpty) {
      recentReadingLoading.value = false;
      return;
    }
    recentReadingLoading.value = true;
    unawaited(
      restoreRecentReadingCache().then((_) {
        if (!isClosed && cachedRecentReading.isNotEmpty) {
          recentReadingLoading.value = false;
        }
      }),
    );
  }

  /// 从 SharedPreferences 恢复最近阅读快照（幂等，失败静默）。
  Future<void> restoreRecentReadingCache() =>
      _recentCacheRestoreFuture ??= _restoreRecentReadingCache();

  Future<void> _restoreRecentReadingCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentReadingCacheKey);
      if (raw == null || raw.isEmpty || isClosed) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final restored = <NovelMetadata>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          restored.add(
            _novelFromRecentCache(Map<String, dynamic>.from(item)),
          );
        } catch (_) {}
      }
      if (restored.isEmpty || isClosed) return;
      restored.sort(
        (a, b) => _recentMillis(b).compareTo(_recentMillis(a)),
      );
      cachedRecentReading.assignAll(
        restored.take(NovelLibraryViewModel.readingHistoryLimit),
      );
    } catch (_) {}
  }

  Future<void> _persistRecentReadingCache() async {
    try {
      final payload = _liveReadingHistory()
          .take(NovelLibraryViewModel.readingHistoryLimit)
          .map(_novelToRecentCache)
          .toList();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_recentReadingCacheKey, jsonEncode(payload));
    } catch (_) {}
  }

  NovelMetadata _novelFromRecentCache(Map<String, dynamic> json) {
    int asInt(Object? raw) =>
        raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}') ?? 0;
    return NovelMetadata(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '未命名书籍').toString(),
      author: json['author']?.toString(),
      filePath: (json['file_path'] ?? '').toString(),
      format: _parseNovelFormat(json['format']),
      fileSize:
          BigInt.tryParse((json['file_size'] ?? '0').toString()) ?? BigInt.zero,
      modifiedAt: asInt(json['modified_at']),
      addedAt: asInt(json['added_at']),
      progress: (json['progress'] is num)
          ? (json['progress'] as num).toDouble()
          : 0,
      lastReadAt: json['last_read_at'] == null
          ? null
          : asInt(json['last_read_at']),
      coverPath: json['cover_path']?.toString(),
      folderId: json['folder_id']?.toString(),
      customOrder: json['custom_order'] == null
          ? null
          : asInt(json['custom_order']),
      isFavorite: json['is_favorite'] == true,
      tags: (json['tags'] as List? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toList(),
      notes: json['notes']?.toString(),
    );
  }

  Map<String, dynamic> _novelToRecentCache(NovelMetadata novel) => {
    'id': novel.id,
    'title': novel.title,
    'author': novel.author,
    'file_path': novel.filePath,
    'format': novel.format.name,
    'file_size': novel.fileSize.toString(),
    'modified_at': novel.modifiedAt.toInt(),
    'added_at': novel.addedAt.toInt(),
    'progress': novel.progress,
    'last_read_at': novel.lastReadAt?.toInt(),
    'cover_path': novel.coverPath,
    'folder_id': novel.folderId,
    'custom_order': novel.customOrder,
    'is_favorite': novel.isFavorite,
    'tags': novel.tags,
    'notes': novel.notes,
  };

  /// 独立刷新节点的最近阅读列表（轻量 action，不读全库/章节数/封面）。
  Future<void> refreshRemoteRecentReading() async {
    if (!nodeSettingsService.isRemoteMode) return;
    final generation = ++_recentRefreshGeneration;
    final nodes = nodeSettingsService.dataRemoteNodes;
    if (nodes.isEmpty) {
      if (generation == _recentRefreshGeneration && !isClosed) {
        remoteRecentReading.clear();
        _recentRefreshCompleted = true;
        recentReadingLoading.value = false;
      }
      return;
    }
    final collected = <NovelMetadata>[];
    final nodeIdMap = <String, String>{};
    final nodeNameMap = <String, String>{};
    final rawIdMap = <String, String>{};
    var successCount = 0;
    await Future.wait(
      nodes.map((node) async {
        try {
          final payloads = await nodeSettingsService.fetchNodeRecentNovels(
            node,
          );
          successCount++;
          for (final payload in payloads) {
            final remoteId = (payload['id'] ?? '').toString();
            if (remoteId.isEmpty) continue;
            final syntheticId = 'remote:${node.id}:$remoteId';
            collected.add(
              _buildRemoteNovelModel(payload, syntheticId, node),
            );
            nodeIdMap[syntheticId] = node.id;
            nodeNameMap[syntheticId] = node.name;
            rawIdMap[syntheticId] = remoteId;
          }
        } catch (e) {
          _logger.log('拉取远程最近阅读失败: ${node.name} -> $e', name: '书库');
        }
      }),
    );
    if (generation != _recentRefreshGeneration || isClosed) return;
    if (successCount > 0) {
      collected.sort(
        (a, b) => _recentMillis(b).compareTo(_recentMillis(a)),
      );
      remoteRecentReading.assignAll(collected);
      // 补齐节点映射，保证全量列表未到货前也能直接点开最近阅读。
      remoteNovelNodeId.addAll(nodeIdMap);
      remoteNovelNodeName.addAll(nodeNameMap);
      remoteNovelRawId.addAll(rawIdMap);
      _recentRefreshCompleted = true;
      unawaited(_persistRecentReadingCache());
    }
    recentReadingLoading.value = false;
  }
}
