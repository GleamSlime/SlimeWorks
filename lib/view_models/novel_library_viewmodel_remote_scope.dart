part of 'novel_library_viewmodel.dart';

/// 远程书架刷新与按文件夹懒加载。
extension NovelLibraryRemoteScopeOps on NovelLibraryViewModel {
  (NodeEndpoint, String)? _currentRemoteNovelScope() {
    final fid = currentFolderId.value;
    if (fid == null || !isRemoteFolderId(fid)) return null;
    final parsed = parseRemoteFolderSyntheticId(fid);
    if (parsed == null) return null;
    final node = nodeSettingsService.dataRemoteNodes
        .firstWhereOrNull((n) => n.id == parsed.$1);
    if (node == null) return null;
    return (node, parsed.$2);
  }

  static String _remoteScopeKey(String nodeId, String scope) =>
      '$nodeId\u0001$scope';

  static List<Map<String, dynamic>> _filterRemoteScopePayloads(
    List<Map<String, dynamic>> payloads,
    String scope,
  ) {
    return payloads
        .where((payload) => (payload['folder_id']?.toString() ?? '') == scope)
        .toList();
  }

  Future<void> refreshRemoteNovels() async {
    // 代际号防过期覆盖：mutation 防抖刷新与用户操作后的显式刷新可能交叠，
    // 只有最新一轮的结果才允许写入 Rx
    final generation = ++_remoteRefreshGeneration;
    isLoadingRemoteNovels.value = true;
    final previousRemoteIds = remoteNovelNodeId.keys.toSet();
    // 节点侧文件夹列表（新节点）：同轮内与书籍一起收集，取不到时保持空表
    final nextFolderRows = <String, Map<String, dynamic>>{};
    final nodes = nodeSettingsService.dataRemoteNodes;
    final validNodeIds = nodes.map((node) => node.id).toSet();
    final nextScopePayloads = <String, List<Map<String, dynamic>>>{
      for (final entry in _remoteScopePayloads.entries)
        if (validNodeIds.contains(entry.key.split('\u0001').first))
          entry.key: entry.value,
    };
    final nextLegacyNodes = _remoteLegacyFullNodes
        .where(validNodeIds.contains)
        .toSet();
    final currentScope = _currentRemoteNovelScope();
    final failures = <String>[];
    var succeededNodes = 0;

    // 审计 #3：节点间由串行 for-await 改并发（失败熔断由 _callNode 内部负责）
    await Future.wait(
      nodes.map((node) async {
        try {
          // 首屏只取根目录直属书籍；当前正在浏览某远程文件夹时，顺带刷新该夹。
          // 文件夹列表与书籍列表互不依赖：并行取，文件夹失败不影响书架显示
          //（旧节点没有该 action 会报「不支持的动作」，此时退回归结到书籍反推）
          final scopes = <String>[''];
          if (!_remoteLegacyFullNodes.contains(node.id)) {
            final prefix = '${node.id}\u0001';
            for (final key in _remoteScopePayloads.keys) {
              if (!key.startsWith(prefix)) continue;
              final cachedScope = key.substring(prefix.length);
              if (cachedScope.isNotEmpty && !scopes.contains(cachedScope)) {
                scopes.add(cachedScope);
              }
            }
            if (currentScope != null &&
                currentScope.$1.id == node.id &&
                currentScope.$2.isNotEmpty &&
                !scopes.contains(currentScope.$2)) {
              scopes.add(currentScope.$2);
            }
          }
          final results = await Future.wait<Object>([
            for (final scope in scopes)
              nodeSettingsService.fetchNodeNovels(node, folderId: scope),
            fetchRemoteFolderRowsOrEmpty(node),
          ]);
          final folderRows = results.last as List<Map<String, dynamic>>;
          final rootPayloads = results[0] as List<Map<String, dynamic>>;
          // 旧节点会忽略 folder_id 仍返回全部书籍：记录并沿用全量缓存。
          final legacyRoot = rootPayloads.any((payload) {
            final folderId = payload['folder_id'];
            return folderId is String && folderId.isNotEmpty;
          });
          if (legacyRoot) {
            nextLegacyNodes.add(node.id);
            nextScopePayloads.removeWhere(
              (key, _) =>
                  key.startsWith('${node.id}\u0001') &&
                  key != _remoteScopeKey(node.id, ''),
            );
            nextScopePayloads[_remoteScopeKey(node.id, '')] = rootPayloads;
          } else {
            nextLegacyNodes.remove(node.id);
            nextScopePayloads[_remoteScopeKey(node.id, '')] =
                _filterRemoteScopePayloads(rootPayloads, '');
            for (var i = 1; i < scopes.length; i++) {
              final payloads = results[i] as List<Map<String, dynamic>>;
              nextScopePayloads[_remoteScopeKey(node.id, scopes[i])] =
                  _filterRemoteScopePayloads(payloads, scopes[i]);
            }
          }
          _logger.log(
            '[RemoteDebug] 节点 ${node.name} 返回书籍数: ${rootPayloads.length}, 文件夹数: ${folderRows.length}',
            name: '书库',
          );
          for (final row in folderRows) {
            final rawFolderId = (row['id'] ?? '').toString();
            if (rawFolderId.isEmpty) continue;
            nextFolderRows[_buildRemoteFolderSyntheticId(
                  node.id,
                  rawFolderId,
                )] =
                row;
          }
          succeededNodes++;
        } catch (e, st) {
          _logger.log('拉取远程节点书籍失败: ${node.name} -> $e', name: '书库');
          // 让用户看见：节点离线/地址错/授权码错，不该只表现成「空书库」
          failures.add('${node.name}: $e');
          // 同时把现场上报到节点：用户报「没数据」时，节点侧能直接查到
          // 当时请求了哪个地址、返回了什么（限流在 reporter 内部处理）。
          // ★ 必须容错：上报是旁路能力，未注册（单测/精简环境）时不能反过来
          // 把取数流程炸掉——那会让"取数失败"变成"抛异常"。
          if (getIt.isRegistered<NodeLogReporter>()) {
            unawaited(
              getIt<NodeLogReporter>().reportFailure(
                'novel-list-fetch',
                error: e,
                stackTrace: st,
                extra: <String, Object?>{
                  'node': node.name,
                  'baseUrl': node.apiBaseUrl,
                  'lanUrl': node.lanApiBaseUrl ?? '',
                },
              ),
            );
          }
        }
      }),
    );

    if (generation != _remoteRefreshGeneration || isClosed) {
      // 已有更新一轮在跑/完成，本轮结果作废
      return;
    }
    isLoadingRemoteNovels.value = false;

    final allRemote = <NovelMetadata>[];
    final nodeIdMap = <String, String>{};
    final nodeNameMap = <String, String>{};
    final rawIdMap = <String, String>{};
    final remoteFolderNames = <String, String>{};
    final remoteChapterCounts = <String, int>{};
    final nodeById = <String, NodeEndpoint>{
      for (final node in nodes) node.id: node,
    };
    final seenRemoteIds = <String>{};
    for (final entry in nextScopePayloads.entries) {
      final sep = entry.key.indexOf('\u0001');
      final nodeId = entry.key.substring(0, sep);
      final node = nodeById[nodeId];
      if (node == null) continue;
      for (final payload in entry.value) {
        final remoteId = (payload['id'] ?? '').toString();
        if (remoteId.isEmpty) continue;
        final syntheticId = 'remote:${node.id}:$remoteId';
        if (!seenRemoteIds.add(syntheticId)) continue;
        final model = _buildRemoteNovelModel(payload, syntheticId, node);
        allRemote.add(model);
        nodeIdMap[syntheticId] = node.id;
        nodeNameMap[syntheticId] = node.name;
        rawIdMap[syntheticId] = remoteId;

        final folderIdRaw = payload['folder_id'];
        final folderId = folderIdRaw?.toString();
        if (folderId != null && folderId.isNotEmpty) {
          final syntheticFolderId = _buildRemoteFolderSyntheticId(
            node.id,
            folderId,
          );
          final folderName =
              payload['folder_name']?.toString() ??
              payload['folder_title']?.toString() ??
              '远程目录';
          remoteFolderNames[syntheticFolderId] = folderName;
        }

        final chapterCount = _parseChapterCount(payload);
        if (chapterCount != null) {
          remoteChapterCounts[syntheticId] = chapterCount;
        }
      }
    }

    // 节点文件夹列表里的名字是权威值（书籍 payload 的 folder_name 可能过期，
    // 重命名后仍带旧名）；先以书籍反推名为底，再用文件夹列表覆盖。
    nextFolderRows.forEach((syntheticId, row) {
      final name = row['name']?.toString() ?? '';
      if (name.isNotEmpty) {
        remoteFolderNames[syntheticId] = name;
      }
    });

    // 全部节点都失败、且一条书都没拿到 → 远程模式下把原因摆在界面上；
    // 本机模式由 visibleRemoteErrorMessage 过滤，不展示节点断开提示。
    // 但只有「本来就没数据可显示」时才清空：从阅读器返回会触发后台刷新，
    // 节点短暂超时就把用户眼前的书架抹掉会表现成「书全没了只剩文件夹」。
    final allFailed = failures.isNotEmpty && succeededNodes == 0;
    remoteErrorMessage.value = allFailed ? failures.first : '';
    if (allFailed && remoteNovelNodeId.isNotEmpty) {
      _logger.log('拉取远程节点全部失败，保留上一轮书籍列表', name: '书库');
      return;
    }
    _remoteScopePayloads
      ..clear()
      ..addAll(nextScopePayloads);
    _remoteLegacyFullNodes
      ..clear()
      ..addAll(nextLegacyNodes);
    remoteNovels.assignAll(allRemote);
    remoteNovelNodeId.assignAll(nodeIdMap);
    remoteNovelNodeName.assignAll(nodeNameMap);
    remoteNovelRawId.assignAll(rawIdMap);
    remoteFolderDisplayNames.assignAll(remoteFolderNames);
    remoteFolderRows.assignAll(nextFolderRows);
    librarySnapshotLoaded = true;
    unawaited(_persistRecentReadingCache());
    // 清理已从书库消失的远程封面登记与磁盘缓存
    NovelCoverCacheService.instance.pruneRemoteRefs(nodeIdMap.keys.toSet());
    _logger.log(
      '[RemoteDebug] 汇总: remoteNovels=${allRemote.length}, remoteFolders=${remoteFolderNames.length}',
      name: '书库',
    );

    chapterCountMap.removeWhere(
      (novelId, _) =>
          previousRemoteIds.contains(novelId) &&
          !nodeIdMap.containsKey(novelId),
    );
    chapterCountMap.addAll(remoteChapterCounts);
    // 节点只读 chapter_counts.json，自己不补：缺数的书让节点分批解析回填，
    // 否则远程卡片永远显示「章节 --」。
    if (nodeSettingsService.isRemoteMode) {
      unawaited(ensureChapterCounts());
    }
  }

  /// 进入远程文件夹时按需拉取该文件夹直属书籍，并合并进当前远程书架。
  Future<void> _ensureRemoteNovelFolderLoaded(String folderId) async {
    if (isClosed || !isRemoteFolderId(folderId)) return;
    final parsed = parseRemoteFolderSyntheticId(folderId);
    if (parsed == null || parsed.$2.isEmpty) return;
    final nodeId = parsed.$1;
    final scope = parsed.$2;
    if (_remoteLegacyFullNodes.contains(nodeId)) return;
    final key = _remoteScopeKey(nodeId, scope);
    if (_remoteScopePayloads.containsKey(key) ||
        _remoteScopeLoadingKeys.contains(key)) {
      return;
    }
    final node = nodeSettingsService.dataRemoteNodes
        .firstWhereOrNull((n) => n.id == nodeId);
    if (node == null) return;
    _remoteScopeLoadingKeys.add(key);
    final generation = _remoteRefreshGeneration;
    try {
      final raw = await nodeSettingsService.fetchNodeNovels(
        node,
        folderId: scope,
      );
      if (isClosed || generation != _remoteRefreshGeneration) return;
      final payloads = _filterRemoteScopePayloads(raw, scope);
      _remoteScopePayloads[key] = payloads;
      _mergeRemoteScopeIntoState(node, payloads);
    } catch (e) {
      _logger.log('拉取远程文件夹书籍失败: ${node.name}/$scope -> $e', name: '书库');
    } finally {
      _remoteScopeLoadingKeys.remove(key);
    }
  }

  void _mergeRemoteScopeIntoState(
    NodeEndpoint node,
    List<Map<String, dynamic>> payloads,
  ) {
    final allRemote = List<NovelMetadata>.of(remoteNovels);
    final nodeIdMap = Map<String, String>.of(remoteNovelNodeId);
    final nodeNameMap = Map<String, String>.of(remoteNovelNodeName);
    final rawIdMap = Map<String, String>.of(remoteNovelRawId);
    final remoteFolderNames = Map<String, String>.of(remoteFolderDisplayNames);
    final remoteChapterCounts = <String, int>{};
    var added = false;
    for (final payload in payloads) {
      final remoteId = (payload['id'] ?? '').toString();
      if (remoteId.isEmpty) continue;
      final syntheticId = 'remote:${node.id}:$remoteId';
      if (nodeIdMap.containsKey(syntheticId)) continue;
      allRemote.add(_buildRemoteNovelModel(payload, syntheticId, node));
      nodeIdMap[syntheticId] = node.id;
      nodeNameMap[syntheticId] = node.name;
      rawIdMap[syntheticId] = remoteId;
      added = true;
      final folderIdRaw = payload['folder_id'];
      final folderId = folderIdRaw?.toString();
      if (folderId != null && folderId.isNotEmpty) {
        final syntheticFolderId = _buildRemoteFolderSyntheticId(
          node.id,
          folderId,
        );
        remoteFolderNames[syntheticFolderId] =
            payload['folder_name']?.toString() ??
            payload['folder_title']?.toString() ??
            remoteFolderNames[syntheticFolderId] ??
            '远程目录';
      }
      final chapterCount = _parseChapterCount(payload);
      if (chapterCount != null) {
        remoteChapterCounts[syntheticId] = chapterCount;
      }
    }
    if (!added) return;
    remoteNovels.assignAll(allRemote);
    remoteNovelNodeId.assignAll(nodeIdMap);
    remoteNovelNodeName.assignAll(nodeNameMap);
    remoteNovelRawId.assignAll(rawIdMap);
    remoteFolderDisplayNames.assignAll(remoteFolderNames);
    chapterCountMap.addAll(remoteChapterCounts);
  }
}
