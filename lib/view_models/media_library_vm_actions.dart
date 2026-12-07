part of 'media_library_viewmodel.dart';

/// 文件操作、远程映射查询、通用辅助与解析工具。
/// 通过 extension 挂载到 [MediaLibraryViewModel]，共享同一库私有成员。
extension MediaLibraryActionsExt on MediaLibraryViewModel {
  /// 在资源管理器中显示该文件所在文件夹（通过 Rust FFI 跨平台调用）。
  Future<void> openItemInFolder(media_api.MediaItem item) async {
    try {
      await media_api.openInFileManager(filePath: item.filePath);
    } catch (e) {
      showSnack('错误', '打开文件夹失败: $e');
    }
  }

  /// 删除物理文件并通过 Rust 重新导入集合目录以同步数据库。
  ///
  /// 返回是否删除成功：查看器需要据此决定是否切到下一项，不能把失败当成功。
  Future<bool> deleteItemFile(media_api.MediaItem item) async {
    try {
      media_api.deleteMediaItemFile(itemFilePath: item.filePath);
    } catch (e) {
      showSnack('错误', '删除文件失败: $e');
      return false;
    }
    // 先同步移除当前列表中的条目，查看器/网格立刻响应；后续重新扫描再校准。
    currentItems.removeWhere((it) => it.id == item.id);
    await loadCollections();
    await loadCurrentCollectionItems();
    showSnack('成功', '文件已删除');
    return true;
  }

  /// 删除远程节点上的媒体文件（保留集合记录，仅删除节点本地磁盘上的物理文件）。
  ///
  /// 成功返回 true；失败时保留条目，查看器停在原视频并显示错误。
  Future<bool> deleteRemoteItemLocalFile(media_api.MediaItem item) async {
    final collectionId = currentCollectionId.value ?? item.collectionId;
    final nodeId = getRemoteNodeId(collectionId);
    final rawCollectionId = getRemoteRawCollectionId(collectionId);
    if (nodeId == null || rawCollectionId == null) {
      showSnack('错误', '找不到对应的远程节点信息');
      return false;
    }
    try {
      await nodeSettingsService.callNodeAction(
        nodeId: nodeId,
        action: 'delete_media_item_local_file',
        params: {'item_id': item.id, 'collection_id': rawCollectionId},
      );
      currentItems.removeWhere((it) => it.id == item.id);
      await loadCurrentCollectionItems();
      showSnack('成功', '节点本地文件已删除');
      return true;
    } catch (e) {
      showSnack('错误', '删除节点文件失败: $e');
      return false;
    }
  }

  bool isRemoteCollection(String collectionId) =>
      remoteCollectionNodeId.containsKey(collectionId);

  bool isRemoteFolder(String folderId) =>
      remoteFolderNodeId.containsKey(folderId);

  String? getRemoteNodeId(String collectionId) =>
      remoteCollectionNodeId[collectionId];

  String? getRemoteNodeName(String collectionId) =>
      remoteCollectionNodeName[collectionId];

  String? getRemoteRawCollectionId(String collectionId) =>
      remoteCollectionRawId[collectionId];

  String? getRemoteFolderNodeId(String folderId) =>
      remoteFolderNodeId[folderId];

  String? getRemoteFolderNodeName(String folderId) =>
      remoteFolderNodeName[folderId];

  String? getRemoteRawFolderId(String folderId) => remoteFolderRawId[folderId];

  List<NodeEndpoint> get enabledRemoteNodes =>
      nodeSettingsService.enabledRemoteNodes;

  void showSnack(String title, String message) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = navigatorKey.currentContext;
      if (context == null) {
        return;
      }
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) {
        return;
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$title：$message'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    });
  }

  media_api.MediaCollection? _findFirstCollectionForFolder(
    String folderId, {
    Set<String>? visited,
  }) {
    final seen = visited ?? <String>{};
    if (!seen.add(folderId)) {
      return null;
    }

    // 使用 _applySortOrder 应用自定义排序，保证文件夹封面与用户拖拽顺序一致
    final directCollections = mergedCollections
        .where((collection) => collection.folderId == folderId)
        .toList(growable: false);
    final ordered = _applySortOrder(List.of(directCollections), folderId);
    if (ordered.isNotEmpty) {
      return ordered.first;
    }

    final children = mergedFolders.where(
      (folder) => folder.parentId == folderId,
    );
    for (final child in children) {
      final collection = _findFirstCollectionForFolder(child.id, visited: seen);
      if (collection != null) {
        return collection;
      }
    }
    return null;
  }

  /// 在文件夹整棵子树里找**第一个真正有封面可用**的集合（供文件夹卡片取图）。
  ///
  /// 与 [_findFirstCollectionForFolder] 的区别：后者只按顺序取第一个集合，
  /// 如果它封面还在生成或已失效（视频没抽到帧、图片被外部删掉），文件夹卡就
  /// 整片空着——哪怕同一棵树下别的子文件夹里有现成封面。
  /// 这里保持同样的遍历顺序，但跳过当前没有可用封面的集合。
  media_api.MediaCollection? _findFirstCoveredCollectionForFolder(
    String folderId, {
    Set<String>? visited,
  }) {
    final seen = visited ?? <String>{};
    if (!seen.add(folderId)) return null;
    final directCollections = mergedCollections
        .where((collection) => collection.folderId == folderId)
        .toList(growable: false);
    for (final collection in _applySortOrder(List.of(directCollections), folderId)) {
      if (_collectionHasUsableCover(collection)) return collection;
    }
    for (final child in mergedFolders.where((f) => f.parentId == folderId)) {
      final found = _findFirstCoveredCollectionForFolder(child.id, visited: seen);
      if (found != null) return found;
    }
    return null;
  }

  /// 该集合当前是否有可直接显示的封面（远程 URL / 已缓存缩略图 / 图片源文件）。
  ///
  /// 纯判定、不触发任何生成：文件夹封面只是"顺带展示"，不该因此点起一堆任务。
  /// ★ build 期间被逐文件夹卡调用，**绝不做磁盘 IO**：旧版对图片封面
  /// existsSync，SMB/外置卷每卡一趟网络往返，一屏文件夹卡重建就是几十次
  /// 同步 stat 卡死 UI。存在性交给 _prewarmCollectionCoverLoss 的后台批量
  /// 结论（_lostCollections）：未证实丢失就按可用出图，丢失结论落地后
  /// _notifyCoverChanged 会重建换图。
  bool _collectionHasUsableCover(media_api.MediaCollection collection) {
    final coverPath = collection.coverPath;
    if (coverPath == null || coverPath.isEmpty) return false;
    if (isRemoteCollection(collection.id)) return true;
    if (_collectionVideoThumbnails.containsKey(collection.id)) return true;
    if (_collectionCoverFailed.contains(collection.id)) return false;
    final lower = coverPath.toLowerCase();
    const imageExts = ['.jpg', '.jpeg', '.png', '.webp', '.bmp', '.gif', '.heic', '.avif'];
    if (imageExts.any(lower.endsWith)) {
      // 后台批量检查已证实丢失才跳过；未检查/未丢失都先按可用展示
      return _lostCollections[collection.id] != true;
    }
    // 视频/音频封面依赖异步提取：当前没缓存就先跳过，让文件夹卡继续往下一层找
    return false;
  }

  String _buildRemoteCollectionId(String nodeId, String rawId) {
    return '${MediaLibraryViewModel._remoteCollectionPrefix}$nodeId:$rawId';
  }

  String _buildRemoteFolderId(String nodeId, String rawId) {
    return '${MediaLibraryViewModel._remoteFolderPrefix}$nodeId:$rawId';
  }

  String? _resolveRemoteTargetFolderId(String nodeId) {
    final folderId = effectiveFolderId;
    if (folderId == null || !isRemoteFolder(folderId)) {
      return null;
    }
    if (getRemoteFolderNodeId(folderId) != nodeId) {
      return null;
    }
    return getRemoteRawFolderId(folderId);
  }

  int _parseIntLike(Object? value) {
    if (value == null) {
      return 0;
    }
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    final normalized = value.toString().trim();
    if (normalized.isEmpty) {
      return 0;
    }
    return int.tryParse(normalized) ?? num.tryParse(normalized)?.toInt() ?? 0;
  }

  int? _parseNullableIntLike(Object? value) {
    if (value == null) {
      return null;
    }
    final normalized = value.toString().trim();
    if (normalized.isEmpty || normalized.toLowerCase() == 'null') {
      return null;
    }
    return _parseIntLike(value);
  }

  BigInt _parseBigIntLike(Object? value) {
    if (value == null) {
      return BigInt.zero;
    }
    if (value is BigInt) {
      return value;
    }
    if (value is int) {
      return BigInt.from(value);
    }
    if (value is num) {
      return BigInt.from(value.toInt());
    }
    final normalized = value.toString().trim();
    if (normalized.isEmpty) {
      return BigInt.zero;
    }
    return BigInt.tryParse(normalized) ??
        BigInt.from(num.tryParse(normalized)?.toInt() ?? 0);
  }

  String? _stringOrNull(Object? value) {
    if (value == null) {
      return null;
    }
    final normalized = value.toString().trim();
    if (normalized.isEmpty || normalized.toLowerCase() == 'null') {
      return null;
    }
    return normalized;
  }

  // ── 资源标签 ──────────────────────────────────────────────────────────────

  /// 该条目当前的标签列表（无标签返回空表）。
  List<String> itemTagsOf(media_api.MediaItem item) =>
      itemTags[item.filePath] ?? const <String>[];

  /// 已知标签全集：标签编辑弹窗据此给出「贴已有标签」的候选。
  List<String> get knownItemTags {
    final all = <String>{};
    for (final tags in itemTags.values) {
      all.addAll(tags);
    }
    final list = all.toList();
    list.sort((a, b) => a.compareTo(b));
    return list;
  }

  /// 标签候选：详情页跟随当前文件名搜索；浏览层使用全资源库标签。
  /// 已选标签即使刚被全部移除也保留在候选里，方便用户取消该条件。
  List<String> get availableItemTags {
    final tags = <String>{};
    if (isInDetail) {
      for (final item in _searchFilteredCurrentItems) {
        tags.addAll(itemTags[item.filePath] ?? const <String>[]);
      }
    } else {
      tags.addAll(itemTags.values.expand((values) => values));
      // 浏览层打开面板时主动拉取本地全量标签；远程按节点补齐。
      _ensureAllLocalItemTagsLoaded();
      unawaited(ensureAllRemoteItemTagsLoaded());
    }
    tags.addAll(selectedTagFilters);
    final list = tags.toList();
    list.sort((a, b) => a.compareTo(b));
    return list;
  }

  /// 浏览层：当前选中标签命中的集合 id。
  ///
  /// 本地/远程标签表本身就是全量的；还需要集合的文件路径快照才能判断某个
  /// 集合是否包含命中资源。路径未就绪时后台加载，到货后由 [libraryTagVersion]
  /// 驱动网格重算，本轮只展示已确认命中的集合。
  Set<String> get tagMatchedCollectionIds {
    if (debugTagMatchedCollectionIds != null) {
      return debugTagMatchedCollectionIds!;
    }
    final selected = selectedTagFilters.toSet();
    if (selected.isEmpty) return const <String>{};
    // 注册响应式依赖：标签、模式或任一路径到货后重新计算。
    itemTags.length;
    tagFilterMode.value;
    libraryTagVersion.value;
    final matchAll = tagFilterMode.value == MediaTagFilterMode.all;
    final matched = <String>{};
    for (final collection in mergedCollections) {
      final paths = isRemoteCollection(collection.id)
          ? (_remoteCollectionItemPaths[collection.id] ?? const <String>[])
          : _getCollectionItemPaths(collection.id);
      if (paths.isEmpty && collection.itemCount > BigInt.zero) {
        if (isRemoteCollection(collection.id)) {
          _requestRemoteItemPaths(collection.id);
        } else {
          requestCollectionItemPaths(collection.id);
        }
        continue;
      }
      final hit = paths.any((path) {
        final tags = itemTags[path] ?? const <String>[];
        return matchAll
            ? selected.every(tags.contains)
            : selected.any(tags.contains);
      });
      if (hit) matched.add(collection.id);
    }
    if (isRemoteCollection(currentCollectionId.value ?? '') == false) {
      _ensureAllLocalItemTagsLoaded();
    }
    _kickRemotePathPump();
    return matched;
  }

  /// 本地标签表是全库数据，只需在浏览层首次打开标签面板时请求一次。
  Future<void> _ensureAllLocalItemTagsLoaded() async {
    if (_allLocalItemTagsRequested) return;
    _allLocalItemTagsRequested = true;
    try {
      final entries = await media_api.getAllMediaItemTags();
      if (entries.isEmpty) return;
      itemTags.addEntries(entries.map((e) => MapEntry(e.$1, e.$2)));
      libraryTagVersion.value++;
    } catch (_) {
      _allLocalItemTagsRequested = false;
    }
  }

  /// 远程标签表按节点取一次，并合并到公共路径索引。
  Future<void> ensureAllRemoteItemTagsLoaded() async {
    for (final nodeId in remoteFolderNodeId.values.toSet()) {
      if (!_allRemoteItemTagsRequestedNodes.add(nodeId)) continue;
      try {
        final response = await nodeSettingsService.callNodeAction(
          nodeId: nodeId,
          action: 'get_media_item_tags',
          silent: true,
        );
        final raw = response['data']?['entries'] ?? response['entries'];
        if (raw is! List) continue;
        final entries = <(String, List<String>)>[];
        for (final entry in raw) {
          if (entry is! List || entry.length < 2) continue;
          final path = entry[0]?.toString() ?? '';
          final tagsRaw = entry[1];
          if (path.isEmpty || tagsRaw is! List) continue;
          entries.add((path, tagsRaw.map((t) => t.toString()).toList()));
        }
        itemTags.addEntries(entries.map((e) => MapEntry(e.$1, e.$2)));
        libraryTagVersion.value++;
      } catch (_) {
        _allRemoteItemTagsRequestedNodes.remove(nodeId);
      }
    }
  }

  /// 测试直接注入集合命中结果，避免构造完整路径缓存。
  void debugSetTagMatchedCollectionIdsForTest(Set<String> ids) {
    debugTagMatchedCollectionIds = ids;
    libraryTagVersion.value++;
  }

  /// 切换一个标签的选中状态；多选叠加，或/和含义见 [tagFilterMode]。
  void toggleTagFilter(String tag) {
    if (!selectedTagFilters.remove(tag)) selectedTagFilters.add(tag);
    // RxSet 的增删在部分 GetX 版本不会通知到读取 .toSet() 的 getter，显式刷新。
    selectedTagFilters.refresh();
  }

  /// 清空标签条件，但保留「或 / 和」偏好，方便继续选择。
  void clearTagFilters() {
    selectedTagFilters.clear();
    selectedTagFilters.refresh();
  }

  /// 切换集合时作废旧标签条件：不同集合的标签体系可能完全不同。
  void _resetTagFiltersForCollection() {
    clearTagFilters();
  }

  /// 拉取整张资源标签表（进入集合后调用）。
  Future<void> ensureItemTagsLoaded() async {
    final collectionId = currentCollectionId.value;
    if (collectionId == null) return;
    final generation = ++_itemTagsGeneration;
    List<(String, List<String>)> entries;
    try {
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        if (nodeId == null) return;
        if (_itemTagsUnsupportedNodes.contains(nodeId)) return;
        final response = await nodeSettingsService.callNodeAction(
          nodeId: nodeId,
          action: 'get_media_item_tags',
          // 标签是可选增强：旧节点没有这个 action，失败不能影响节点在线状态
          silent: true,
        );
        final raw = response['data']?['entries'] ?? response['entries'];
        entries = <(String, List<String>)>[];
        if (raw is List) {
          for (final entry in raw) {
            if (entry is! List || entry.length < 2) continue;
            final path = entry[0]?.toString() ?? '';
            final tagsRaw = entry[1];
            if (path.isEmpty || tagsRaw is! List) continue;
            entries.add((
              path,
              tagsRaw.map((t) => t.toString()).where((t) => t.isNotEmpty).toList(),
            ));
          }
        }
      } else {
        entries = await media_api.getAllMediaItemTags();
      }
    } catch (e) {
      // 旧节点不支持就本会话不再探测；网络抖动也一并跳过，标签不值得反复重试
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        if (nodeId != null) _itemTagsUnsupportedNodes.add(nodeId);
      }
      _logger.info('[ItemTags] 加载资源标签失败（可选功能，已跳过）: $e');
      return;
    }
    if (generation != _itemTagsGeneration ||
        currentCollectionId.value != collectionId) {
      return;
    }
    itemTags
      ..clear()
      ..addEntries(entries.map((e) => MapEntry(e.$1, e.$2)));
    // 标签比条目晚到：刷新条目表让卡片重新读取左上角标签
    currentItems.refresh();
  }

  /// 保存单个资源的标签并更新本地缓存。
  Future<void> setItemTags(
    media_api.MediaItem item,
    List<String> tags,
  ) async {
    final cleaned = <String>[];
    for (final tag in tags) {
      final value = tag.trim();
      if (value.isEmpty || cleaned.contains(value)) continue;
      cleaned.add(value);
    }
    try {
      final collectionId = currentCollectionId.value ?? item.collectionId;
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        final rawId = getRemoteRawCollectionId(collectionId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体集合映射不存在');
        }
        await nodeSettingsService.callNodeAction(
          nodeId: nodeId,
          action: 'set_media_item_tags',
          params: {
            'item_id': item.id,
            'collection_id': rawId,
            'tags': cleaned,
          },
          silent: true,
        );
      } else {
        await media_api.setMediaItemTags(
          filePath: item.filePath,
          tags: cleaned,
        );
      }
      if (cleaned.isEmpty) {
        itemTags.remove(item.filePath);
      } else {
        itemTags[item.filePath] = cleaned;
      }
      itemTags.refresh();
      // 列表的 itemBuilder 不在 Obx 依赖收集窗口里，靠条目表刷新把新标签带回卡片
      currentItems.refresh();
    } catch (e) {
      showSnack('错误', '保存标签失败: $e');
    }
  }

  /// 截取视频当前画面作为封面；成功返回 true。
  Future<bool> captureVideoFrameAsCover(
    media_api.MediaItem item, {
    required int positionMs,
  }) async {
    final collectionId = currentCollectionId.value ?? item.collectionId;
    final isRemote = isRemoteCollection(collectionId);
    var width = isRemote
        ? mediaPrefs.effectiveRemoteCoverWidth
        : mediaPrefs.localPreviewWidth.value;
    if (width <= 0) width = 480;
    try {
      if (isRemote) {
        final nodeId = getRemoteNodeId(collectionId);
        final rawId = getRemoteRawCollectionId(collectionId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体集合映射不存在');
        }
        await nodeSettingsService.callNodeAction(
          nodeId: nodeId,
          action: 'capture_media_item_cover',
          params: {
            'item_id': item.id,
            'collection_id': rawId,
            'position_ms': positionMs,
            'width': width,
          },
        );
        // 封面 URL 带版本参数：版本推进才能绕过 NetworkImage 的旧图缓存
        _remoteCoverEpoch.value += 1;
        _notifyCoverChanged();
      } else {
        final path = await media_api.captureVideoCoverAt(
          filePath: item.filePath,
          positionMs: BigInt.from(positionMs),
          width: width,
        );
        if (path == null || path.isEmpty) {
          throw StateError('节点未生成画面');
        }
        await _invalidateLocalCoverCache(item.filePath);
        _notifyCoverChanged();
      }
      return true;
    } catch (e) {
      showSnack('错误', '截取画面作为封面失败: $e');
      return false;
    }
  }
}
