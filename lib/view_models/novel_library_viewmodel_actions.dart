part of 'novel_library_viewmodel.dart';

/// 多选批量操作、拖拽排序、内容搜索
extension NovelLibraryActions on NovelLibraryViewModel {
  /// 顶栏「当前书籍」计数：本机与远程合并，根目录统计全书库、文件夹内统计其子树，
  /// 并按当前标签、收藏与搜索条件过滤，不受根目录只列直属书籍的视图限制。
  int get filteredBookCount {
    final query = searchQuery.value;
    final filterTags = selectedFilterTags.toSet();
    final favoritesOnly = showFavoritesOnly.value;
    List<NovelMetadata> results;
    if (query.isNotEmpty && searchByContent.value) {
      results = contentSearchResults.toList();
    } else {
      results = query.isNotEmpty
          ? searchNovelsByTitle(query)
          : scopeNovelsToCurrentFolder([...novels, ...remoteNovels]);
    }
    return _filterByTagsAndFavorites(results, filterTags, favoritesOnly).length;
  }

  // ─────────────────────────────────────────
  // 多选批量操作
  // ─────────────────────────────────────────

  /// 删除所有已选项目（书籍直接删除，文件夹只删除文件夹本身，书籍移至根目录）
  ///
  /// ★ 远程夹必须发到节点：合成 id 灌进本机 FFI 要么报错要么什么都没删，而旧实现
  /// 无论成败最后都统一提示「已删除 N 个项目」—— 批量删远程夹时用户看到的假成功。
  /// 现在按远程/本机分流，并逐项收集失败原因，有失败就明确告诉用户失败了几项。
  Future<void> deleteSelected() async {
    final ids = selectedIds.toList();
    final folderIds = ids.where((id) => folders.any((f) => f.id == id)).toList();
    final remoteFolderIds = ids.where((id) => isRemoteFolderId(id)).toList();
    final novelIds = ids.where((id) => novels.any((n) => n.id == id) || isRemoteNovel(id)).toList();

    // 逐项收集失败：单项失败不该让整批中断，但也不能把失败算成成功
    final failures = <String>[];
    for (final fid in [...folderIds, ...remoteFolderIds]) {
      try {
        if (isRemoteFolderId(fid)) {
          final nodeId = getRemoteFolderNodeId(fid);
          final rawId = getRemoteFolderRawId(fid);
          if (nodeId == null || rawId == null) {
            throw StateError('远程节点映射不存在');
          }
          await nodeSettingsService.deleteNodeNovelFolder(nodeId: nodeId, folderId: rawId);
        } else {
          rust_api.deleteFolder(folderId: fid);
        }
      } catch (e) {
        failures.add('$fid: $e');
      }
    }
    for (final nid in novelIds) {
      try {
        await deleteNovel(nid);
        // deleteNovel 自身吞异常并只弹提示，这里回查数据是否真的没了
        // （远程书删除失败时列表不会被刷新掉）
        if (isRemoteNovel(nid) && remoteNovels.any((n) => n.id == nid)) {
          failures.add('$nid: 删除未生效');
        }
      } catch (e) {
        failures.add('$nid: $e');
      }
    }

    exitSelection();
    await loadData();
    await refreshRemoteNovels();
    if (failures.isEmpty) {
      showSnack('成功', '已删除 ${ids.length} 个项目');
    } else {
      // 让用户看见失败：不吞成「已删除 N 个项目」
      showSnack(
        '部分失败',
        '成功 ${ids.length - failures.length} 项，失败 ${failures.length} 项：${failures.first}',
      );
    }
  }

  /// 批量收藏/取消收藏已选中的书籍
  Future<void> favoriteSelected() async {
    final novelIds = selectedIds
        .where((id) => novels.any((n) => n.id == id) || isRemoteNovel(id))
        .toList();
    if (novelIds.isEmpty) return;
    try {
      final allFavorited = novelIds.every((id) {
        final local = novels.firstWhereOrNull((n) => n.id == id);
        if (local != null) return local.isFavorite;
        final remote = remoteNovels.firstWhereOrNull((n) => n.id == id);
        return remote?.isFavorite ?? false;
      });
      for (final id in novelIds) {
        await toggleFavorite(id);
      }
      exitSelection();
      await loadNovels();
      await refreshRemoteNovels();
      showSnack('成功', allFavorited ? '已取消收藏' : '已添加到收藏');
    } catch (e) {
      showSnack('错误', '收藏操作失败: $e');
    }
  }

  /// 批量移动已选中书籍到指定文件夹（folderId 为 null 则移回根目录）
  ///
  /// 远程书（含选中远程夹作为目标）一律经节点：合成 id 灌进本机 FFI 是静默失败。
  /// 走 `moveNovelToFolder`（它已按 isRemoteNovel 分流），目标夹是远程时先剥成 rawId。
  Future<void> moveSelectedToFolder(String? folderId) async {
    final novelIds = selectedIds
        .where((id) => novels.any((n) => n.id == id) || isRemoteNovel(id))
        .toList();
    if (novelIds.isEmpty) return;

    // 目标夹：远程夹要先换算成节点侧 rawId（合成 id 传给节点是无效 id）
    String? targetFolderId = folderId;
    if (folderId != null && isRemoteFolderId(folderId)) {
      final rawId = getRemoteFolderRawId(folderId);
      if (rawId == null) {
        showSnack('错误', '移动书籍失败: 无效的远程文件夹 ID');
        return;
      }
      targetFolderId = rawId;
    }

    final failures = <String>[];
    for (final id in novelIds) {
      try {
        // ★ 必须写 this.：本文件顶部无前缀 import 了 novel_api_seam，
        //   它的顶层 moveNovelToFolder 会遮蔽 VM 上的同名 extension 方法。
        await this.moveNovelToFolder(id, targetFolderId);
        // moveNovelToFolder 内部吞异常只弹提示，这里回查数据确认这次移动真的生效
        final remote = remoteNovels.firstWhereOrNull((n) => n.id == id);
        if (remote != null && remote.folderId != targetFolderId) {
          failures.add('$id: 移动未生效');
        }
      } catch (e) {
        failures.add('$id: $e');
      }
    }
    exitSelection();
    await loadNovels();
    await refreshRemoteNovels();
    if (failures.isEmpty) {
      showSnack('成功', '已移动 ${novelIds.length} 本书籍');
    } else {
      showSnack('部分失败', '成功 ${novelIds.length - failures.length} 本，失败 ${failures.length} 本');
    }
  }

  // ─────────────────────────────────────────
  // 拖拽排序
  // ─────────────────────────────────────────

  /// 将 [oldIndex] 的 item 移动到 [newIndex]（同类型之间才生效）
  Future<void> reorderItems(int oldIndex, int newIndex) async {
    final items = filteredItems;
    _logger.log('reorderItems start: $oldIndex -> $newIndex, items=${items.length}', name: '书库');
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= items.length) return;
    if (newIndex < 0 || newIndex >= items.length) return;

    final moved = items[oldIndex];
    final target = items[newIndex];

    if (moved is LibraryFolderItem && target is LibraryFolderItem) {
      final folderList = items.whereType<LibraryFolderItem>().map((f) => f.folder).toList();
      final from = folderList.indexWhere((f) => f.id == moved.id);
      final to = folderList.indexWhere((f) => f.id == target.id);
      _logger.log('reorderFolders from $from to $to', name: '书库');
      if (from == -1 || to == -1) return;
      final item = folderList.removeAt(from);
      folderList.insert(to, item);
      await _persistFolderOrder(folderList.map((f) => f.id).toList());
    } else if (moved is LibraryBookItem && target is LibraryBookItem) {
      final bookList = items.whereType<LibraryBookItem>().map((b) => b.metadata).toList();
      final from = bookList.indexWhere((b) => b.id == moved.id);
      final to = bookList.indexWhere((b) => b.id == target.id);
      _logger.log(
        'reorderBooks index from $from to $to (moved=${moved.id} target=${target.id})',
        name: '书库',
      );
      if (from == -1 || to == -1) return;
      final item = bookList.removeAt(from);
      bookList.insert(to, item);
      final orderedIds = bookList.map((b) => b.id).toList();
      // capture old orders before applying local update
      final oldOrderMap = {
        for (final n in novels) n.id: n.customOrder,
        for (final n in remoteNovels) n.id: n.customOrder,
      };
      _applyBookOrderLocally(orderedIds);
      // 拖拽排序后,切换到customOrder排序模式
      sortField.value = 'customOrder';
      _logger.log(
        'scheduling async persist of changed novel orders for ${orderedIds.length} novels',
        name: '书库',
      );
      Future<void>(() async {
        _logger.log('persist changed orders started', name: '书库');
        await _persistNovelOrdersChanged(oldOrderMap, orderedIds);
        _logger.log('persist changed orders finished', name: '书库');
      });
    }
    // 跨类型拖拽忽略
  }

  /// 根据 item id 进行重排 —— 将 movedId 插入到 targetId 的前面（前置语义）
  Future<void> reorderItemsById(String movedId, String targetId) async {
    final items = filteredItems;
    _logger.log(
      'reorderItemsById start: moved=$movedId target=$targetId, items=${items.length}',
      name: '书库',
    );
    final movedIdx = items.indexWhere((i) => i.id == movedId);
    final targetIdx = items.indexWhere((i) => i.id == targetId);
    if (movedIdx == -1 || targetIdx == -1 || movedIdx == targetIdx) return;

    if (items[movedIdx] is LibraryBookItem && items[targetIdx] is LibraryBookItem) {
      final bookList = items.whereType<LibraryBookItem>().map((b) => b.metadata).toList();
      final from = bookList.indexWhere((b) => b.id == movedId);
      final to = bookList.indexWhere((b) => b.id == targetId);
      _logger.log(
        'reorderBooksById from $from to $to (moved=$movedId target=$targetId)',
        name: '书库',
      );
      if (from == -1 || to == -1 || from == to) return;
      final movedItem = bookList.removeAt(from);
      // 用 indexWhere 找到 removeAt 后 target 的实际位置，再插入其前。
      // 避免手动计算 to-1 / to 导致的向前拖拽语义错误。
      final insertAt = bookList.indexWhere((b) => b.id == targetId);
      bookList.insert(insertAt == -1 ? bookList.length : insertAt, movedItem);
      final orderedIds = bookList.map((b) => b.id).toList();
      final oldOrderMap = {
        for (final n in novels) n.id: n.customOrder,
        for (final n in remoteNovels) n.id: n.customOrder,
      };
      _applyBookOrderLocally(orderedIds);
      // 拖拽排序后,切换到customOrder排序模式
      sortField.value = 'customOrder';
      _logger.log(
        'scheduling async persist of changed novel orders for ${orderedIds.length} novels (byId)',
        name: '书库',
      );
      Future<void>(() async {
        _logger.log('persist changed orders (byId) started', name: '书库');
        await _persistNovelOrdersChanged(oldOrderMap, orderedIds);
        _logger.log('persist changed orders (byId) finished', name: '书库');
      });
    } else if (items[movedIdx] is LibraryFolderItem && items[targetIdx] is LibraryFolderItem) {
      final folderList = items.whereType<LibraryFolderItem>().map((f) => f.folder).toList();
      final from = folderList.indexWhere((f) => f.id == movedId);
      final to = folderList.indexWhere((f) => f.id == targetId);
      if (from == -1 || to == -1 || from == to) return;
      final movedItem = folderList.removeAt(from);
      final insertAt = folderList.indexWhere((f) => f.id == targetId);
      folderList.insert(insertAt == -1 ? folderList.length : insertAt, movedItem);
      await _persistFolderOrder(folderList.map((f) => f.id).toList());
      await loadFolders();
    }
  }

  /// 持久化文件夹拖拽排序：远程夹必须发到节点，本机夹走 FFI。
  ///
  /// ★ 合成 id `remote-folder:<nodeId>:<rawId>` 灌进本机 FFI 是静默失败，
  ///   而旧实现拖完照样 `loadFolders()` 重拉本机表 —— 顺序看着「没保存」。
  ///   同一列表里混有本地夹与远程夹时，按各自的归属分别提交（顺序值互不相干）。
  Future<void> _persistFolderOrder(List<String> orderedIds) async {
    final localIds = <String>[];
    // nodeId → 该节点上按新顺序排好的 rawId 列表
    final remoteByNode = <String, List<String>>{};
    for (final id in orderedIds) {
      if (!isRemoteFolderId(id)) {
        localIds.add(id);
        continue;
      }
      final nodeId = getRemoteFolderNodeId(id);
      final rawId = getRemoteFolderRawId(id);
      if (nodeId == null || rawId == null) continue;
      (remoteByNode[nodeId] ??= <String>[]).add(rawId);
    }
    if (localIds.isNotEmpty) {
      rust_api.batchUpdateFolderOrders(folderIds: localIds);
    }
    for (final entry in remoteByNode.entries) {
      try {
        await nodeSettingsService.reorderNodeNovelFolders(
          nodeId: entry.key,
          folderIds: entry.value,
        );
      } catch (e) {
        showSnack('错误', '保存远程文件夹排序失败: $e');
      }
    }
    if (remoteByNode.isNotEmpty) {
      await refreshRemoteNovels();
    }
  }

  void _applyBookOrderLocally(List<String> orderedIds) {
    final orderMap = <String, int>{for (int i = 0; i < orderedIds.length; i++) orderedIds[i]: i};
    _logger.log('Applying local book order for ${orderedIds.length} ids', name: '书库');

    final updated = novels.map((novel) {
      final order = orderMap[novel.id];
      if (order == null) return novel;

      return NovelMetadata(
        id: novel.id,
        title: novel.title,
        author: novel.author,
        filePath: novel.filePath,
        format: novel.format,
        fileSize: novel.fileSize,
        modifiedAt: novel.modifiedAt,
        isFavorite: novel.isFavorite,
        tags: novel.tags,
        addedAt: novel.addedAt,
        progress: novel.progress,
        lastReadAt: novel.lastReadAt,
        coverPath: novel.coverPath,
        folderId: novel.folderId,
        customOrder: order,
        notes: novel.notes,
      );
    }).toList();

    novels.assignAll(updated);
    _logger.log('Local book order applied, novels updated count=${novels.length}', name: '书库');
  }

  /// 持久化书籍拖拽排序。
  ///
  /// 本机书写 FFI，远程书写回节点 action；远程 id 带节点前缀，
  /// 旧实现把它们也灌进本机 `updateNovelOrder`，对节点侧完全没效果。
  /// 同一节点内的 order 从 0 重新连续编号，不把其它节点/文件夹的序号带进去。
  Future<void> _persistNovelOrdersChanged(
    Map<String, int?> oldOrderMap,
    List<String> orderedIds,
  ) async {
    final localChanged = <MapEntry<String, int>>[];
    final remoteChanged = <String, List<MapEntry<String, int>>>{};
    final nextOrder = <String, int>{};
    var remoteCount = 0;

    for (final id in orderedIds) {
      final nodeId = getRemoteNodeId(id);
      final bucketKey = nodeId ?? '';
      final newOrder = nextOrder[bucketKey] ?? 0;
      nextOrder[bucketKey] = newOrder + 1;

      final old = oldOrderMap[id];
      if (old == newOrder) continue;

      if (nodeId == null) {
        localChanged.add(MapEntry(id, newOrder));
      } else {
        final rawId = getRemoteRawNovelId(id);
        if (rawId == null) continue;
        remoteCount++;
        (remoteChanged[nodeId] ??= <MapEntry<String, int>>[])
            .add(MapEntry(rawId, newOrder));
      }
    }

    _logger.log(
      'persist changed: local=${localChanged.length} remote=$remoteCount',
      name: '书库',
    );
    if (localChanged.isEmpty && remoteChanged.isEmpty) return;

    try {
      // update in small batches to give UI time to process events
      const batchSize = 50;
      for (int i = 0; i < localChanged.length; i += batchSize) {
        final end = (i + batchSize) < localChanged.length
            ? (i + batchSize)
            : localChanged.length;
        final batch = localChanged.sublist(i, end);
        for (final entry in batch) {
          try {
            rust_api.updateNovelOrder(novelId: entry.key, order: entry.value);
          } catch (err) {
            _logger.log(
              'updateNovelOrder failed for ${entry.key}: $err',
              name: '书库',
            );
          }
        }
        // yield to event loop
        await Future.delayed(const Duration(milliseconds: 1));
      }

      for (final nodeEntry in remoteChanged.entries) {
        for (final entry in nodeEntry.value) {
          await nodeSettingsService.updateNodeNovelOrder(
            nodeId: nodeEntry.key,
            novelId: entry.key,
            order: entry.value,
          );
        }
      }
      // 远程列表的 customOrder 以节点为准，重拉一次才能让拖拽结果立即生效。
      if (remoteChanged.isNotEmpty) {
        await refreshRemoteNovels();
      }
    } catch (e) {
      _logger.log('persistNovelOrdersChanged error: $e', name: '书库');
    }
  }

  // ─────────────────────────────────────────
  // 内容搜索
  // ─────────────────────────────────────────

  /// 本机首次内容搜索时请求后台构建侧车索引（立即返回，不阻塞搜索）。
  Future<void> _ensureLocalSearchIndexOnce() async {
    if (_localSearchIndexEnsured) return;
    _localSearchIndexEnsured = true;
    try {
      await ensureNovelSearchIndex(force: false);
    } catch (_) {
      // 索引不可用时由搜索接口自动降级扫描，不把构建失败暴露给用户
    }
  }

  /// 远程节点首次内容搜索时请求后台构建侧车索引（幂等，每个节点一次）。
  Future<void> _ensureRemoteSearchIndexOnce(NodeEndpoint node) async {
    if (!_searchIndexEnsuredNodes.add(node.id)) return;
    try {
      await nodeSettingsService.ensureNodeNovelSearchIndex(node);
    } catch (_) {
      // 旧节点未实现该 action 时继续走兼容搜索/降级
    }
  }

  /// 远程节点分页搜索：按游标翻页聚合全部命中，游标过期时从头重查一次。
  Future<List<Map<String, dynamic>>> _searchRemoteNovelPages(
    NodeEndpoint node,
    String query, {
    String? folderId,
  }) async {
    final items = <Map<String, dynamic>>[];
    final seenIds = <String>{};
    final seenCursors = <String>{};
    String? cursor;
    var restarted = false;
    while (true) {
      if (searchCancelled) break;
      final page = await nodeSettingsService.searchNodeNovelsPage(
        node,
        query,
        folderId: folderId,
        cursor: cursor,
        limit: 200,
      );
      if (page.isEmpty) {
        throw StateError('节点不支持分页搜索');
      }
      if (page['stale'] == true) {
        if (restarted) return const <Map<String, dynamic>>[];
        restarted = true;
        items.clear();
        seenIds.clear();
        seenCursors.clear();
        cursor = null;
        continue;
      }
      final rawItems = page['items'];
      if (rawItems is List) {
        for (final raw in rawItems) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final rawId = (item['id'] ?? '').toString();
          if (rawId.isEmpty || !seenIds.add(rawId)) continue;
          items.add(item);
        }
      }
      final hasMore = page['has_more'] == true;
      final next = page['next_cursor']?.toString();
      if (!hasMore || next == null || next.isEmpty) break;
      // 游标不前进时立即结束，避免异常节点导致无限翻页
      if (!seenCursors.add(next)) break;
      cursor = next;
    }
    return items;
  }

  Future<void> searchInContent(String keyword) async {
    final query = keyword.trim();
    if (query.isEmpty) {
      contentSearchResults.clear();
      return;
    }

    // 搜索范围：当前文件夹（含子文件夹）；根目录（null）搜索全书库
    final scopeFolderId = effectiveSearchFolderId;
    final isRemoteScope =
        scopeFolderId != null && isRemoteFolderId(scopeFolderId);
    final nodeScope = _resolveSearchNodeScope(scopeFolderId);
    final scopeRawFolderId = nodeScope.rawFolderId;
    final remoteFolderScope = nodeScope.remoteFolderScope;

    // 远程节点并行取：节点各自独立扫自己的书库，串行只会把总耗时相加
    // 文件夹内搜索只问该文件夹所属来源，不再广播到无关节点
    final List<NodeEndpoint> remoteNodes = scopeFolderId == null
        ? nodeSettingsService.dataRemoteNodes
        : isRemoteScope
        ? nodeSettingsService.dataRemoteNodes
              .where((node) => nodeScope.nodeIds.contains(node.id))
              .toList()
        : const <NodeEndpoint>[];
    final includeLocal = !nodeSettingsService.isRemoteMode && !isRemoteScope;
    Future<List<Map<String, dynamic>>> safeRemoteSearch(NodeEndpoint node) async {
      final targetFolderId = isRemoteScope ? scopeRawFolderId : null;
      try {
        await _ensureRemoteSearchIndexOnce(node);
        return await _searchRemoteNovelPages(
          node,
          query,
          folderId: targetFolderId,
        );
      } catch (_) {
        // 旧节点尚未实现分页搜索 action：回退旧的全量搜索协议
        try {
          return await nodeSettingsService.searchNodeNovels(
            node,
            query,
            folderId: targetFolderId,
          );
        } catch (_) {
          return const <Map<String, dynamic>>[];
        }
      }
    }

    final remoteFutures = <NodeEndpoint, Future<List<Map<String, dynamic>>>>{
      for (final node in remoteNodes) node: safeRemoteSearch(node),
    };

    try {
      searchCancelled = false;
      isSearching.value = true;
      isCancelling.value = false;
      searchProgress.value = 0.0;
      searchCompleted.value = 0;
      final localBookTotal = !includeLocal
          ? 0
          : scopeFolderId == null
          ? novels.length
          : getFolderNovelCount(scopeFolderId);
      searchTotal.value = localBookTotal + remoteFutures.length;
      contentSearchResults.clear();

      final allResults = <NovelMetadata>[];
      final seenResultIds = <String>{};
      var completed = 0;
      var total = searchTotal.value;
      var lastPublishAt = DateTime.fromMillisecondsSinceEpoch(0);

      // 大书库/多页搜索时限制列表拷贝与 UI 刷新频率，最终状态强制发布
      void publishProgress({bool force = false}) {
        final now = DateTime.now();
        if (!force &&
            now.difference(lastPublishAt) <
                const Duration(milliseconds: 80)) {
          return;
        }
        lastPublishAt = now;
        searchCompleted.value = completed;
        searchTotal.value = total;
        searchProgress.value = total > 0 ? completed / total : 0.0;
        contentSearchResults.value = List<NovelMetadata>.of(allResults);
      }

      // 远程模式下本机书库不参与搜索，只问当前节点；
      // 本地文件夹只搜本机，远程文件夹只搜对应节点
      if (includeLocal) {
        await _ensureLocalSearchIndexOnce();
      }
      final localBatches = includeLocal
          ? await searchInAllNovelsBatched(
              keyword: query,
              batchSize: BigInt.from(5),
              folderId: scopeFolderId,
            )
          : const <SearchBatchResult>[];

      for (final batch in localBatches) {
        if (searchCancelled) break;
        for (final result in batch.results) {
          if (seenResultIds.add(result.novel.id)) {
            allResults.add(result.novel);
          }
        }
        completed = batch.completed.toInt();
        // 本机实际书数以批次回报为准（含被跳过的不可读文件口径）
        total = batch.total.toInt() + remoteFutures.length;
        publishProgress();
      }

      await Future.wait(
        remoteFutures.entries.map((entry) async {
          final payloads = await entry.value;
          if (searchCancelled) return;
          final node = entry.key;
          for (final payload in payloads) {
            // 旧节点会忽略 folder_id；用客户端范围兜底剔除夹外结果
            if (remoteFolderScope != null) {
              final rawFolder = payload['folder_id']?.toString();
              if (rawFolder == null ||
                  !remoteFolderScope.contains(rawFolder)) {
                continue;
              }
            }
            final rawId = (payload['id'] ?? '').toString();
            if (rawId.isEmpty) continue;
            final syntheticId = 'remote:${node.id}:$rawId';
            if (!seenResultIds.add(syntheticId)) continue;
            allResults.add(_buildRemoteNovelModel(payload, syntheticId, node));
            remoteNovelNodeId[syntheticId] = node.id;
            remoteNovelNodeName[syntheticId] = node.name;
            remoteNovelRawId[syntheticId] = rawId;
          }
          completed += 1;
          publishProgress();
        }),
      );

      publishProgress(force: true);

      if (searchCancelled) {
        showSnack('搜索', '已取消搜索');
      } else if (allResults.isEmpty) {
        showSnack('搜索结果', '没有找到包含"$query"的书籍');
      } else {
        showSnack('搜索结果', '找到 ${allResults.length} 本包含关键词的书籍');
      }
    } catch (e) {
      showSnack('错误', '搜索失败: $e');
    } finally {
      isSearching.value = false;
      searchProgress.value = 0.0;
    }
  }

  Future<void> cancelSearch() async {
    if (isCancelling.value) return;
    isCancelling.value = true;
    searchCancelled = true;
    try {
      rust_api.cancelSearch();
      await Future.delayed(const Duration(milliseconds: 100));
    } catch (e) {
      if (kDebugMode) _logger.error('[书库] 取消搜索失败: $e');
    } finally {
      isCancelling.value = false;
    }
  }

  /// 解析搜索范围对应的远程节点与文件夹范围。
  ///
  /// 根目录/本机文件夹返回 `nodeIds` 为空且 `remoteFolderScope` 为 null；
  /// 远程文件夹返回其所属节点及客户端兜底过滤集合（节点有目录表时含子树）。
  ({Set<String> nodeIds, String? rawFolderId, Set<String>? remoteFolderScope})
  _resolveSearchNodeScope(String? scopeFolderId) {
    if (scopeFolderId == null || !isRemoteFolderId(scopeFolderId)) {
      return (
        nodeIds: const <String>{},
        rawFolderId: null,
        remoteFolderScope: null,
      );
    }
    final parsed = parseRemoteFolderSyntheticId(scopeFolderId);
    final nodeId = parsed?.$1;
    final rawFolderId = parsed?.$2;
    final hasNodeFolderRows = nodeId != null &&
        remoteFolderRows.keys.any((id) {
          final item = parseRemoteFolderSyntheticId(id);
          return item != null && item.$1 == nodeId;
        });
    _ensureFolderBooksCache();
    final remoteFolderScope =
        rawFolderId == null ? <String>{} : <String>{rawFolderId};
    // 节点有目录表时才按客户端子树兜底过滤；旧节点没有目录表，
    // 新节点则已在服务端按文件夹子树过滤，此时仅做精确夹过滤即可
    if (hasNodeFolderRows) {
      for (final synthetic in _folderScopeIds(scopeFolderId)) {
        final item = parseRemoteFolderSyntheticId(synthetic);
        if (item != null && item.$1 == nodeId) {
          remoteFolderScope.add(item.$2);
        }
      }
    }
    return (
      nodeIds: nodeId == null ? const <String>{} : <String>{nodeId},
      rawFolderId: rawFolderId,
      remoteFolderScope: remoteFolderScope,
    );
  }

  /// 把书籍列表收窄到当前文件夹及其子树；根目录（null）保持全书库。
  /// 用于书名/全文搜索：在夹内搜索不返回夹外书籍。
  List<NovelMetadata> scopeNovelsToCurrentFolder(List<NovelMetadata> source) {
    final fid = effectiveSearchFolderId;
    if (fid == null) return source;
    _ensureFolderBooksCache();
    final scope = _folderScopeIds(fid).toSet();
    return source.where((n) {
      final folderKey = _novelScopeFolderId(n);
      return folderKey != null && scope.contains(folderKey);
    }).toList();
  }

  /// 书籍所属文件夹的「范围键」：远程书用合成 id（与 _folderSubtreeCache 同口径），
  /// 本地书直接用本地 folderId；用于按当前文件夹过滤搜索结果。
  String? _novelScopeFolderId(NovelMetadata novel) {
    final folderId = novel.folderId;
    if (folderId == null || folderId.isEmpty) return null;
    if (!isRemoteNovel(novel.id)) return folderId;
    final nodeId = remoteNovelNodeId[novel.id];
    if (nodeId == null) return null;
    return _buildRemoteFolderSyntheticId(nodeId, folderId);
  }

}
