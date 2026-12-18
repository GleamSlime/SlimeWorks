part of 'media_library_viewmodel.dart';

/// 集合物理转移，集合/文件夹 CRUD 操作。
/// 通过 extension 挂载到 [MediaLibraryViewModel]，共享同一库私有成员。
extension CollectionsCrudExt on MediaLibraryViewModel {
  // ── 集合物理转移 ─────────────────────────────────────────────────────────

  /// 将 [folderId] 文件夹（或智能文件夹 [smartFolderId]）内的所有集合
  /// 物理迁移到用户选择的目标目录（通过 Rust FFI 执行文件操作）。
  Future<void> transferFolderCollections({String? folderId, String? smartFolderId}) async {
    // 1. 弹出文件夹选择器
    final targetRoot = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择转移目标目录');
    if (targetRoot == null || targetRoot.isEmpty) return;

    // 2. 确定集合列表
    final List<media_api.MediaCollection> toTransfer;
    final String containerName;
    if (smartFolderId != null) {
      final sf = getSmartFolder(smartFolderId);
      if (sf == null) return;
      containerName = sf.name;
      // 文件名模式的智能文件夹要逐集合读路径：这里在选中阶段就 await 补齐，
      // 不像卡片 build 那样只能后台排队（用户明确点了「转移」，等一会儿是预期的）。
      final candidates = mergedCollections
          .where((c) => sf.matchesCollection(c) && !isRemoteCollection(c.id))
          .toList(growable: false);
      if (sf.regexTarget == SmartFolderRegexTarget.fileName) {
        await Future.wait(
          candidates.map((c) => ensureCollectionItemPaths(c.id)),
        );
        toTransfer = candidates
            .where((c) => sf.matchesFileNames(_getCollectionItemPaths(c.id)))
            .toList();
      } else {
        toTransfer = candidates;
      }
    } else if (folderId != null) {
      final folder = mergedFolders.firstWhereOrNull((f) => f.id == folderId);
      if (folder == null) return;
      containerName = folder.name;
      toTransfer = mergedCollections
          .where((c) => c.folderId == folderId && !isRemoteCollection(c.id))
          .toList();
    } else {
      return;
    }

    if (toTransfer.isEmpty) {
      showSnack('提示', '该文件夹内没有可转移的本地集合');
      return;
    }

    isScanning.value = true;
    scanStatusText.value = '准备转移...';

    try {
      final sep = Platform.pathSeparator;
      final targetDir = '$targetRoot$sep$containerName';
      final collectionIds = toTransfer.map((c) => c.id).toList();

      scanStatusText.value = '转移中...';
      // 用带统计的版本：失败数要能让用户看见，只报成功数会把失败吞掉
      final outcome = await media_api.transferCollectionsWithStats(
        collectionIds: collectionIds,
        targetDir: targetDir,
      );

      await refreshAll();
      if (outcome.failCount > 0) {
        showSnack(
          '警告',
          '转移完成：成功 ${outcome.successCount} 个，失败 ${outcome.failCount} 个',
        );
      } else if (outcome.successCount > 0) {
        showSnack('成功', '成功转移 ${outcome.successCount} 个集合到: $targetRoot');
      } else {
        showSnack('提示', '未成功转移任何集合');
      }
    } catch (e) {
      showSnack('错误', '转移失败: $e');
      _logger.error('[转移] 转移异常: $e');
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }
  }

  // ── 文件夹 CRUD ──────────────────────────────────────────────────────────

  Future<void> createFolderWithName(String name, {String? targetNodeId}) async {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      return;
    }

    try {
      final activeFolderId = effectiveFolderId;
      if (activeFolderId != null && isRemoteFolder(activeFolderId)) {
        final nodeId = getRemoteFolderNodeId(activeFolderId);
        final rawParentId = getRemoteRawFolderId(activeFolderId);
        if (nodeId == null || rawParentId == null) {
          throw StateError('远程媒体文件夹映射不存在');
        }
        await nodeSettingsService.createNodeMediaFolder(
          nodeId: nodeId,
          name: normalized,
          parentId: rawParentId,
        );
        await refreshRemoteLibrary();
        return;
      }

      if (targetNodeId != null) {
        await nodeSettingsService.createNodeMediaFolder(nodeId: targetNodeId, name: normalized);
        await refreshRemoteLibrary();
        return;
      }

      if (Platform.isIOS || Platform.isAndroid) {
        throw UnsupportedError('移动端请在节点上创建文件夹');
      }

      if (activeFolderId == null) {
        media_api.createMediaFolder(name: normalized);
      } else {
        media_api.createChildMediaFolder(name: normalized, parentId: activeFolderId);
      }
      await loadFolders();
    } catch (error) {
      showSnack('错误', '创建文件夹失败: $error');
    }
  }

  Future<void> renameFolder(String folderId, String name) async {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      return;
    }

    try {
      if (isRemoteFolder(folderId)) {
        final nodeId = getRemoteFolderNodeId(folderId);
        final rawId = getRemoteRawFolderId(folderId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体文件夹映射不存在');
        }
        await nodeSettingsService.renameNodeMediaFolder(
          nodeId: nodeId,
          folderId: rawId,
          name: normalized,
        );
        await refreshRemoteLibrary();
      } else {
        media_api.renameMediaFolder(folderId: folderId, name: normalized);
        await loadFolders();
      }
    } catch (error) {
      showSnack('错误', '重命名文件夹失败: $error');
    }
  }

  /// 删除文件夹。
  ///
  /// 三种语义按数据来源分流：
  /// - 远程文件夹：走节点接口，节点侧默认把子文件夹提升到上一级；
  /// - **软链树内的文件夹**：整枝删除（只删库记录，绝不删磁盘文件）。软链镜像树
  ///   的层级是磁盘目录的映射，把子文件夹提升到上一级等于把镜像树拆成一堆散落的
  ///   空壳，重扫时又会全部重新建出来——所以这里直接删整棵子树；
  /// - 普通本地文件夹：保持原有语义（子文件夹提升到上一级，集合保留）。
  Future<void> deleteFolder(String folderId) async {
    if (!isRemoteFolder(folderId) && resolveMediaLinkRoot(folderId) != null) {
      await deleteLocalFolderSubtree(folderId);
      return;
    }
    final parentId = mergedFolders.firstWhereOrNull((folder) => folder.id == folderId)?.parentId;
    try {
      if (isRemoteFolder(folderId)) {
        final nodeId = getRemoteFolderNodeId(folderId);
        final rawId = getRemoteRawFolderId(folderId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体文件夹映射不存在');
        }
        await nodeSettingsService.deleteNodeMediaFolder(nodeId: nodeId, folderId: rawId);
        await refreshRemoteLibrary();
      } else {
        media_api.deleteMediaFolder(folderId: folderId);
        await loadFolders();
        await loadCollections();
        // 被删的可能是软链根：同步清掉登记表里的失效条目
        await pruneMissingMediaLinkRoots();
      }
      if (currentFolderId.value == folderId) {
        currentFolderId.value = parentId;
      }
    } catch (error) {
      showSnack('错误', '删除文件夹失败: $error');
    }
  }

  /// 删除文件夹及其内全部集合（仅删除库记录，不删除原始文件）。
  /// 普通本地文件夹保持原语义：子文件夹由 Rust 默认提升到上一级。
  ///
  /// 软链树内的文件夹不走这里——见 [deleteFolder] / [deleteLocalFolderSubtree]：
  /// 软链是磁盘目录的镜像树，提升子级会把镜像拆成一堆散落空壳。
  Future<void> deleteFolderWithCollections(String folderId) async {
    if (resolveMediaLinkRoot(folderId) != null) {
      await deleteLocalFolderSubtree(folderId);
      return;
    }
    final parentId =
        mergedFolders.firstWhereOrNull((folder) => folder.id == folderId)?.parentId;
    try {
      final collectionIds = mergedCollections
          .where((collection) => collection.folderId == folderId)
          .map((collection) => collection.id)
          .toList();
      for (final collectionId in collectionIds) {
        media_api.deleteMediaCollection(collectionId: collectionId);
      }
      media_api.deleteMediaFolder(folderId: folderId);
      await loadFolders();
      await loadCollections();
      // 被删的可能是软链根：同步清掉登记表里的失效条目
      await pruneMissingMediaLinkRoots();
      if (currentFolderId.value == folderId) {
        currentFolderId.value = parentId;
      }
      showSnack('完成', '已删除文件夹及 ${collectionIds.length} 个集合（未删除原文件）');
    } catch (error) {
      showSnack('错误', '删除文件夹及集合失败: $error');
    }
  }

  /// 删除本地文件夹整棵子树（含子孙文件夹与其中全部集合记录）。
  ///
  /// 只删库记录：磁盘上的原始文件一个都不动。软链本就不拷贝文件，
  /// 「删除文件夹」在语义上就是「不再把这个目录纳入库」。
  Future<void> deleteLocalFolderSubtree(String folderId) async {
    final parentId =
        mergedFolders.firstWhereOrNull((folder) => folder.id == folderId)?.parentId;
    try {
      // 子树要在删除前一次算清：删的过程中 mergedFolders 会被改写
      final subtreeIds = _folderSubtreeIds(folderId);
      final collectionIds = mergedCollections
          .where(
            (collection) =>
                collection.folderId != null &&
                subtreeIds.contains(collection.folderId),
          )
          .map((collection) => collection.id)
          .toList(growable: false);
      for (final collectionId in collectionIds) {
        media_api.deleteMediaCollection(collectionId: collectionId);
      }
      // 自深到浅删文件夹：叶子先走，才不会触发「子级提升到父级」
      final orderedFolderIds = subtreeIds.toList()
        ..sort((a, b) => _folderDepth(b).compareTo(_folderDepth(a)));
      for (final id in orderedFolderIds) {
        media_api.deleteMediaFolder(folderId: id);
      }
      await loadFolders();
      await loadCollections();
      // 被删的可能是软链根：同步清掉登记表里的失效条目
      await pruneMissingMediaLinkRoots();
      // 当前浏览层可能正落在被删的子树里（比如在子文件夹里删了祖先）
      final cur = currentFolderId.value;
      if (cur != null && subtreeIds.contains(cur)) {
        currentFolderId.value = parentId;
      }
      showSnack(
        '完成',
        '已删除文件夹及其 ${subtreeIds.length} 个子文件夹、${collectionIds.length} 个集合（未删除原文件）',
      );
    } catch (error) {
      showSnack('错误', '删除文件夹及集合失败: $error');
    }
  }

  // ── 集合扫描/导入 ────────────────────────────────────────────────────────

  /// [localTargetFolderId]：由 UI 层在调用前明确捕获的本地文件夹 ID，
  /// 避免在异步方法内部读取响应式状态时因时序问题导致丢失文件夹上下文。
  Future<void> scanFolder({
    String? folderPath,
    String? nodeId,
    String? targetRawFolderId,
    String? localTargetFolderId,
  }) async {
    try {
      isScanning.value = true;
      scanStatusText.value = '扫描中...';
      if (nodeId != null) {
        final normalized = folderPath?.trim() ?? '';
        if (normalized.isEmpty) {
          throw ArgumentError('请输入节点目录路径');
        }
        // 优先使用调用方直接传入的目标文件夹 ID（由 UI 层在打开对话框前从当前文件夹捕获），
        // 避免通过全局状态推断时因节点切换或刷新导致丢失文件夹上下文。
        final resolvedTargetRawId = targetRawFolderId ?? _resolveRemoteTargetFolderId(nodeId);
        final payloads = await nodeSettingsService.scanNodeMediaFolders(
          nodeId: nodeId,
          folderPath: normalized,
        );
        if (resolvedTargetRawId != null) {
          for (final payload in payloads) {
            final rawId = _stringOrNull(payload['id']);
            if (rawId == null || rawId.isEmpty) continue;
            await nodeSettingsService.moveNodeMediaCollectionToFolder(
              nodeId: nodeId,
              collectionId: rawId,
              folderId: resolvedTargetRawId,
            );
          }
        }
        await refreshRemoteLibrary();
        scanStatusText.value = '';
        showSnack('成功', '节点媒体目录扫描完成');
        return;
      }

      if (Platform.isIOS || Platform.isAndroid) {
        throw UnsupportedError('移动端请通过节点路径导入');
      }

      // 优先使用调用方传入的文件夹 ID，兜底读取当前响应式状态
      final targetFolderId = localTargetFolderId ?? effectiveFolderId;
      final selectedPath = await FilePicker.platform.getDirectoryPath();
      if (selectedPath == null || selectedPath.isEmpty) {
        scanStatusText.value = '';
        isScanning.value = false;
        return;
      }
      scanStatusText.value = '扫描中...';
      final imported = await media_api.scanMediaFolders(folderPath: selectedPath);
      if (imported.isEmpty) {
        await loadCollections();
        scanStatusText.value = '';
        showSnack('提示', '未发现新的媒体集合（文件夹可能已导入或无有效媒体文件）');
        return;
      }
      final emptyCollections = imported.where((c) => c.itemCount == BigInt.zero).toList();
      final validCollections = imported.where((c) => c.itemCount > BigInt.zero).toList();
      for (final empty in emptyCollections) {
        media_api.deleteMediaCollection(collectionId: empty.id);
      }
      if (validCollections.isEmpty) {
        await loadCollections();
        scanStatusText.value = '';
        showSnack('提示', '未发现有效媒体集合，图片文件过小或分辨率过低已被过滤');
        return;
      }
      if (targetFolderId != null && !isRemoteFolder(targetFolderId)) {
        for (int i = 0; i < validCollections.length; i++) {
          scanStatusText.value = '归档 ${i + 1}/${validCollections.length}...';
          media_api.moveMediaCollectionToFolder(
            collectionId: validCollections[i].id,
            folderId: targetFolderId,
          );
          if (i % 5 == 4 || i == validCollections.length - 1) {
            await Future.delayed(Duration.zero);
          }
        }
      }
      await loadCollections();
      scanStatusText.value = '';
      final skippedMsg = emptyCollections.isNotEmpty
          ? '（${emptyCollections.length} 个集合因图片过小已跳过）'
          : '';
      showSnack('成功', '扫描完成，共导入 ${validCollections.length} 个集合$skippedMsg');
    } catch (error) {
      scanStatusText.value = '';
      showSnack('错误', '扫描目录失败: $error');
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }
  }

  /// [localTargetFolderId]：由 UI 层在调用前明确捕获的本地文件夹 ID，
  /// 避免在异步方法内部读取响应式状态时因时序问题导致丢失文件夹上下文。
  /// [generateThumbnails]：导入后为全部文件生成缩略图（自动加入生成队列）。
  /// [preserveStructure]：按原始目录结构导入（按目录创建文件夹，集合仍按资源父级创建）。
  /// [softLink]：原路径软链导入——镜像全部目录层级（含空目录）并登记源路径，
  /// 支持后续「重新扫描」增量同步；与 [preserveStructure] 互斥（软链是其超集）。
  Future<void> importFolder({
    String? folderPath,
    String? nodeId,
    String? targetRawFolderId,
    String? localTargetFolderId,
    bool generateThumbnails = false,
    bool preserveStructure = false,
    bool softLink = false,
  }) async {
    try {
      isScanning.value = true;
      scanStatusText.value = '导入中...';
      if (nodeId != null) {
        final normalized = folderPath?.trim() ?? '';
        if (normalized.isEmpty) {
          throw ArgumentError('请输入节点目录路径');
        }
        // 优先使用调用方直接传入的目标文件夹 ID
        final resolvedTargetRawId = targetRawFolderId ?? _resolveRemoteTargetFolderId(nodeId);
        final payload = await nodeSettingsService.importNodeMediaFolder(
          nodeId: nodeId,
          folderPath: normalized,
          generateThumbnails: generateThumbnails,
          preserveStructure: preserveStructure,
          // 按目录结构导入时节点只回一个计数，靠它把整批集合挂到当前文件夹下
          baseFolderId: resolvedTargetRawId,
          // 节点预生成按客户端实际封面请求宽度执行，导入后即刻命中缓存
          coverWidth: mediaPrefs.effectiveRemoteCoverWidth,
        );
        final rawId = payload == null ? null : _stringOrNull(payload['id']);
        // 单集合场景再移一次：旧版节点不认识 base_folder_id，这里是兼容兜底
        if (resolvedTargetRawId != null && rawId != null && rawId.isNotEmpty) {
          await nodeSettingsService.moveNodeMediaCollectionToFolder(
            nodeId: nodeId,
            collectionId: rawId,
            folderId: resolvedTargetRawId,
          );
        }
        await refreshRemoteLibrary();
        scanStatusText.value = '';
        showSnack('成功', '节点媒体目录导入完成');
        return;
      }

      if (Platform.isIOS || Platform.isAndroid) {
        throw UnsupportedError('移动端请通过节点路径导入');
      }

      // 优先使用调用方传入的文件夹 ID，兜底读取当前响应式状态
      final targetFolderId = localTargetFolderId ?? effectiveFolderId;
      final selectedPath = await FilePicker.platform.getDirectoryPath();
      if (selectedPath == null || selectedPath.isEmpty) {
        scanStatusText.value = '';
        isScanning.value = false;
        return;
      }
      // 与拖拽导入同一套落地流程：每个子目录独立成集合，
      // preserveStructure 时按原始层级归档，否则新建同名包裹文件夹
      isScanning.value = false;
      scanStatusText.value = '';
      await importDroppedPaths(
        [selectedPath],
        generateThumbnails: generateThumbnails,
        preserveStructure: preserveStructure,
        softLink: softLink,
        targetFolderId: targetFolderId,
      );
      return;
    } catch (error) {
      scanStatusText.value = '';
      final errorMsg = error.toString();
      if (errorMsg.contains('已导入') || errorMsg.contains('already imported')) {
        showSnack('提示', '该文件夹已导入，无需重复操作');
      } else {
        showSnack('错误', '导入目录失败: $error');
      }
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }
  }

  /// 按原始目录结构归档导入的集合：以导入根目录名在 [baseFolderId] 下**新建**
  /// 同名包裹文件夹（同名允许共存，不与既有文件夹合并），再按相对层级建树移入集合。
  Future<List<media_api.MediaCollection>> _archiveImportedCollectionsByStructure({
    required String root,
    required List<media_api.MediaCollection> collections,
    String? baseFolderId,
  }) async {
    // 统一分隔符后做前缀匹配，计算相对层级段
    final rootNorm = root.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    // 每次导入独立成树：根层新建同名夹（与拖拽普通模式一致），
    // 树内层级只复用本次新建的节点，绝不落进用户既有的同名旧夹
    final rootName = rootNorm.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
    String? effectiveBase = baseFolderId;
    if (rootName.isNotEmpty) {
      effectiveBase = await _createLocalFolder(rootName, baseFolderId);
    }
    final folderCache = <String, String>{};
    final result = <media_api.MediaCollection>[];
    for (final collection in collections) {
      final pathNorm = collection.folderPath.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
      final segments = pathNorm.startsWith('$rootNorm/')
          ? pathNorm.substring(rootNorm.length + 1).split('/').where((s) => s.isNotEmpty).toList()
          : const <String>[];
      var parentId = effectiveBase;
      final acc = StringBuffer();
      for (final segment in segments) {
        if (acc.isNotEmpty) acc.write('/');
        acc.write(segment);
        final cacheKey = acc.toString();
        var folderId = folderCache[cacheKey];
        if (folderId == null) {
          // 父节点必然是本次新建的夹：同名复用只发生在本次导入树内部
          folderId = await _findOrCreateLocalFolder(segment, parentId);
          folderCache[cacheKey] = folderId;
        }
        parentId = folderId;
      }
      if (parentId != null) {
        media_api.moveMediaCollectionToFolder(collectionId: collection.id, folderId: parentId);
      }
      result.add(collection);
    }
    return result;
  }

  /// 在 [parentId]（null = 根目录）下无条件新建文件夹（同名允许共存）；返回 ID。
  Future<String> _createLocalFolder(String name, String? parentId) async {
    final folder = parentId == null
        ? media_api.createMediaFolder(name: name)
        : media_api.createChildMediaFolder(name: name, parentId: parentId);
    return folder.id;
  }

  /// 在 [parentId] 下查找同名子文件夹，不存在时创建；返回文件夹 ID。
  /// 仅供「同一棵导入树内部」的层级复用（父节点是本次新建的夹，
  /// 或软链重新扫描时重建已知镜像树）；跨次导入的根层一律走 [_createLocalFolder]。
  Future<String> _findOrCreateLocalFolder(String name, String? parentId) async {
    final siblings = parentId == null
        ? (await media_api.getAllMediaFolders()).where((f) => f.parentId == null).toList()
        : await media_api.getChildMediaFolders(parentId: parentId);
    final existing = siblings.firstWhereOrNull((f) => f.name == name);
    if (existing != null) {
      return existing.id;
    }
    return _createLocalFolder(name, parentId);
  }

  /// 为一批集合内的全部媒体文件入队缩略图生成（导入后全量生成用）。
  /// 同时入队集合自身的封面（视频抽帧/音频内嵌封面），而不是只处理逐文件缩略图——
  /// 否则集合卡封面仍要等到点进文件夹、卡片 build 时才惰性生成。
  Future<void> _enqueueBulkItemThumbnails(List<media_api.MediaCollection> collections) async {
    for (final collection in collections) {
      try {
        // 导入/批量任务不挂到当前文件夹取消组：离开该文件夹也不能中断生成
        enqueueLocalCollectionCover(collection, trackFolder: false);
        final items = await media_api.getMediaCollectionItems(collectionId: collection.id);
        for (final item in items) {
          _enqueueItemThumbnail(item.filePath);
          // 视频/音频顺带补齐振幅：预览时就不用现算，打开即有波形。
          // 不 await：导入流程不等解码（服务层闸门限 2 路，其余排队）
          unawaited(_ensureItemWaveform(item));
        }
      } catch (e) {
        _logger.error('[ImportThumb] 集合条目获取失败: ${collection.id} err=$e');
      }
    }
  }

  /// 为视频/音频条目补齐振幅缓存（导入与重扫共用）。
  ///
  /// 只补缺失的：Rust 侧 ensure 会先读资源旁 `.SlimeWorks/waveform` 缓存，
  /// 已有且源文件没变就秒回，不会重复解码。图片没有音轨，直接跳过。
  /// 后台执行不阻塞导入流程；失败只记日志，下次预览打开时还会再试。
  /// 返回的 Future 供重扫循环限速（几百个条目同时起飞会挤爆解码闸门的排队）。
  Future<void> _ensureItemWaveform(media_api.MediaItem item) async {
    if (item.kind != media_api.MediaKind.video && item.kind != media_api.MediaKind.audio) {
      return;
    }
    final service = getIt<VideoWaveformService>();
    final source = isRemoteCollection(currentCollectionId.value ?? '')
        ? buildMediaSource(item, isCover: false)
        : item.filePath;
    if (source == null || source.isEmpty || !service.supports(source)) return;
    // 已知没有音轨（GIF 转的 mp4 / 纯画面录屏）直接跳过：这类文件补波形注定
    // 失败，以前每次导入/重扫都要白跑一遍 symphonia + ffmpeg 探测，还在日志里
    // 刷一片"振幅补齐失败"。结论由 Rust 按文件身份记住，这里只问一句。
    // 远程来源不解码（节点侧算），不查这个本地标记。
    // ★ 异步查询：内部 stat 在网络卷上是往返开销，sync 会卡死 UI isolate。
    if (!VideoWaveformService.isRemoteSource(source) &&
        await media_api.videoWaveformAbsent(filePath: source)) {
      return;
    }
    final data = await service.waveformFor(source);
    if (data == null) {
      _logger.info('[Waveform] 振幅补齐失败（下次预览再试）: $source');
    }
  }

  /// 重新扫描选中（或当前打开）集合的物理目录，增量同步磁盘变动。
  ///
  /// 本地集合走 FFI（`media_api.rescanMediaFolder`），远程集合走节点
  /// `rescan_media_folder` action —— 后者的目录在节点磁盘上，本机 FFI 看不见，
  /// 早先这里把远程集合整个过滤掉，于是远程模式下点「重新扫描」只会得到一句
  /// 「请先选中要重新扫描的集合」。用户视角：在 NAS 上增删文件后库永远不同步。
  ///
  /// 去重保证：两端 upsert 都以规范化 folder_path 匹配已有集合并复用其 ID，
  /// 条目按"整集合删旧插新"重写，因此不会产生重复资源；收藏键为集合 ID，不受影响。
  Future<void> rescanCollection() async {
    if (isScanning.value) return;
    // 目标集合：优先使用浏览模式长按选中的集合；未选中时退回当前打开的集合。
    // ★ 不按 isRemoteCollection 过滤：远程集合同样要能重扫（见方法注释）。
    // ★ selectedIds 在**详情模式**里装的是媒体条目 ID，与集合 ID 不会命中；
    //   此时必须退回当前打开的集合，否则用户明明开着集合、点了「重新扫描当前
    //   集合目录」，得到的却是「请先选中要重新扫描的集合」——那句莫名其妙的话。
    var targets = selectedIds.isEmpty
        ? const <media_api.MediaCollection>[]
        : mergedCollections
              .where((c) => selectedIds.contains(c.id))
              .toList(growable: false);
    if (targets.isEmpty) {
      final openCol = currentCollection;
      targets = openCol == null
          ? const <media_api.MediaCollection>[]
          : <media_api.MediaCollection>[openCol];
    }
    if (targets.isEmpty) {
      showSnack('提示', '请先选中要重新扫描的集合');
      return;
    }
    // 按来源分流：远程集合发给节点扫它的磁盘目录，本地集合仍走本机 FFI
    final remoteTargets = targets
        .where((c) => isRemoteCollection(c.id))
        .toList(growable: false);
    var localTargets = targets
        .where((c) => !isRemoteCollection(c.id))
        .toList(growable: false);
    if (localTargets.isNotEmpty && (Platform.isIOS || Platform.isAndroid)) {
      // 移动端没有本机媒体库，本地集合无从扫起；远程集合仍然可以（那是节点在扫）
      if (remoteTargets.isEmpty) {
        showSnack('提示', '移动端不支持本地重新扫描');
        return;
      }
      _logger.info('[Rescan] 移动端跳过 ${localTargets.length} 个本地集合');
      localTargets = const [];
    }

    isScanning.value = true;
    scanStatusText.value = '重新扫描中...';
    int totalNew = 0;
    int fail = 0;
    // 远程侧只按条数净变化汇报：把整集合条目两次跨网络拉回来只为算"新增"，
    // 大集合是几十 MB 的往返，而用户在意的就是"盘上的变化同步进来了没有"。
    int remoteDelta = 0;
    int remoteScanned = 0;
    List<String> remoteErrors = const [];

    // ── 远程集合：节点侧 rescan ────────────────────────────────────────────
    for (final col in remoteTargets) {
      final nodeId = getRemoteNodeId(col.id);
      if (nodeId == null || col.folderPath.isEmpty) {
        fail++;
        _logger.error('[Rescan] 远程集合映射/路径缺失，跳过: ${col.id}');
        remoteErrors = [...remoteErrors, '${col.title}（节点映射不存在）'];
        continue;
      }
      try {
        scanStatusText.value = '重新扫描: ${col.title}（节点）';
        final before = col.itemCount.toInt();
        final payload = await nodeSettingsService.rescanNodeMediaFolder(
          nodeId: nodeId,
          folderPath: col.folderPath,
          generateThumbnails: true,
          coverWidth: mediaPrefs.effectiveRemoteCoverWidth,
        );
        // 节点的 item_count 是重扫后的真实条数；拿不到就退回集合列表刷新的值
        final after = payload == null
            ? before
            : _parseIntLike(payload['item_count']);
        remoteDelta += after - before;
        remoteScanned++;
      } catch (e) {
        fail++;
        final message = '$e';
        remoteErrors = [...remoteErrors, _briefNodeError(col.title, message)];
        _logger.error('[Rescan] 节点集合 ${col.title} 重新扫描失败: $e');
      }
    }
    if (remoteTargets.isNotEmpty) {
      // 条数/体积/封面都由节点重算过，列表必须重新取一次才对得上
      await refreshRemoteLibrary();
    }

    // ── 本地集合：本机 FFI ──────────────────────────────────────────────────
    for (final col in localTargets) {
      try {
        final oldPaths = (await media_api.getMediaCollectionItems(collectionId: col.id))
            .map((item) => item.filePath)
            .toSet();
        scanStatusText.value = '重新扫描: ${col.title}';
        // 走专用 rescan FFI：绕开"已导入"拦截，对同一 folder_path 做 upsert
        // 覆盖，磁盘新增文件被拾取、已删文件被清掉，条目不会重复
        await media_api.rescanMediaFolder(folderPath: col.folderPath);
        final newItems = (await media_api.getMediaCollectionItems(collectionId: col.id))
            .where((item) => !oldPaths.contains(item.filePath))
            .toList(growable: false);
        totalNew += newItems.length;
        // 仅为新增文件生成缩略图（新文件必然无旁路缓存）
        for (final item in newItems) {
          _enqueueItemThumbnail(item.filePath);
        }
      } catch (e) {
        fail++;
        _logger.error('[Rescan] 集合 ${col.title} 重新扫描失败: $e');
      }
    }
    if (localTargets.isNotEmpty) {
      await loadCollections();
    }
    // 当前打开的就是被扫的集合（本地或远程）：条目列表就地刷一次
    final openId = currentCollectionId.value;
    if (openId != null && targets.any((c) => c.id == openId)) {
      await loadCurrentCollectionItems();
    }
    scanStatusText.value = '';
    isScanning.value = false;

    final scanned = targets.length - fail;
    _logger.info(
      '[Rescan] 完成: 扫描 $scanned 个集合（节点 $remoteScanned），'
      '本地新增 $totalNew 项，节点净变化 $remoteDelta，失败 $fail 个',
    );
    _reportRescanOutcome(
      localScanned: localTargets.length,
      remoteScanned: remoteScanned,
      totalNew: totalNew,
      remoteDelta: remoteDelta,
      fail: fail,
      scanned: scanned,
      remoteErrors: remoteErrors,
    );
  }

  /// 重扫结果如实汇报：节点回错就弹节点原文，别吞成"无新增"。
  void _reportRescanOutcome({
    required int localScanned,
    required int remoteScanned,
    required int totalNew,
    required int remoteDelta,
    required int fail,
    required int scanned,
    required List<String> remoteErrors,
  }) {
    if (fail > 0 && scanned == 0) {
      // 全失败：把节点原文（或常见原因）摆给用户，别只丢一句"请检查目录"
      final detail = remoteErrors.isEmpty ? '' : '：${remoteErrors.first}';
      showSnack('错误', '重新扫描失败，请检查目录是否存在$detail');
      return;
    }
    final parts = <String>[];
    if (remoteScanned > 0) {
      // 节点侧只报净变化：新增/移除如实说，净变化为 0 就是"无新增"
      if (remoteDelta > 0) {
        parts.add('节点集合新增 $remoteDelta 项');
      } else if (remoteDelta < 0) {
        parts.add('节点集合移除了 ${-remoteDelta} 项');
      } else {
        parts.add('节点集合无新增');
      }
    }
    if (localScanned > 0) {
      parts.add(totalNew > 0 ? '本地新增 $totalNew 个资源' : '本地无新增');
    }
    if (fail > 0) {
      final detail = remoteErrors.isEmpty ? '' : '（${remoteErrors.first}）';
      showSnack('部分完成', '${parts.join('，')}，$fail 个集合失败$detail');
      return;
    }
    final changed = remoteDelta != 0 || totalNew > 0;
    showSnack(changed ? '成功' : '提示', '重新扫描完成，${parts.join('，')}');
  }

  /// 节点错误原文太长的截断成一句话（完整原文仍进日志）
  String _briefNodeError(String title, String message) {
    final brief = message.length > 140 ? '${message.substring(0, 140)}…' : message;
    return '$title: $brief';
  }

  // ── 封面重新扫描 ─────────────────────────────────────────────────────────

  /// 重新扫描当前文件夹（含所有层级）的封面：逐个集合检查集合封面与资源缩略图，
  /// 缺失的重新加入生成队列；远程集合下发到对应节点后台补生成。
  ///
  /// [force] = true 是「覆盖模式」（长按按钮触发）：不管之前有没有封面，
  /// 都清掉内存/磁盘结论后重新生成一遍。默认 false 只补缺失的。
  ///
  /// 范围口径与浏览层一致：根目录=整个本地库 + 全部启用节点；普通文件夹=整棵子树；
  /// 智能文件夹=命中集合；同名分组=组内集合；远程文件夹=节点按子树扫描。
  Future<void> rescanFolderCovers({bool force = false}) async {
    if (isScanning.value) return;
    // 用户主动点击即表示要生成：暂停状态下先恢复，否则新任务会被入队入口直接拦掉
    if (thumbGenerationPaused.value) resumeThumbGeneration();

    final folderId = currentFolderId.value;

    // 远程文件夹：整棵子树交给节点扫描（节点并发执行，进度走远程进度条）
    if (folderId != null && isRemoteFolder(folderId)) {
      final nodeId = getRemoteFolderNodeId(folderId);
      final rawId = getRemoteRawFolderId(folderId);
      if (nodeId == null || rawId == null) {
        showSnack('错误', '远程文件夹映射不存在');
        return;
      }
      await _rescanRemoteFolderCovers(nodeId: nodeId, folderId: rawId, force: force);
      return;
    }

    final localTargets = <media_api.MediaCollection>[];
    // nodeId → 节点原始集合 ID（按节点归组，一次调用下发一批）
    final remoteTargets = <String, List<String>>{};
    var scanAllRemoteNodes = false;

    if (folderId == null) {
      // 根目录 = 整个媒体库
      localTargets.addAll(collections);
      scanAllRemoteNodes = true;
    } else if (isSmartFolder(folderId)) {
      final sf = getSmartFolder(folderId);
      if (sf == null) {
        showSnack('错误', '智能文件夹不存在');
        return;
      }
      _splitCoverTargets(
        collectionsMatchingSmartFolder(sf),
        localTargets,
        remoteTargets,
      );
    } else if (isDupGroup(folderId)) {
      _splitCoverTargets(dupGroupCollections(folderId), localTargets, remoteTargets);
    } else {
      // 普通本地文件夹：包含自身及全部子孙层级的集合
      final subtree = _collectLocalFolderSubtree(folderId);
      localTargets.addAll(
        collections.where(
          (c) => c.folderId != null && subtree.contains(c.folderId),
        ),
      );
    }

    isScanning.value = true;
    var checked = 0;
    var itemCount = 0;
    var fail = 0;
    var remoteCount = 0;
    try {
      if (localTargets.isNotEmpty) {
        // 先清掉上轮的失败/无封面负缓存，否则这些集合不会重新尝试
        for (final collection in localTargets) {
          _collectionCoverFailed.remove(collection.id);
          _audioCoverEmptyCollections.remove(collection.id);
          if (force) {
            // 覆盖模式：连「已有结果」也一起清掉。
            // 不清的话，下面的磁盘就绪预检会把它们全部判成"已就绪"直接跳过，
            // 长按就变成了空操作。
            _collectionVideoThumbnails.remove(collection.id);
            // 磁盘缓存也要删：Rust 侧命中缓存会把旧图原样返回
            final coverPath = collection.coverPath;
            if (coverPath != null && coverPath.isNotEmpty) {
              await _invalidateLocalCoverCache(coverPath);
            }
          }
        }
        if (force) {
          // 同时清掉条目缩略图的结论，让每个文件都真正重新生成
          _itemThumbnails.clear();
          _itemThumbFailed.clear();
          _audioCoverCache.clear();
          // 视频 scrub 帧缓存也要清：视频封面与视频条目缩略图都取自这些帧
          _videoFrameCache.clear();
          _videoFrameResults.clear();
        }
        // 清负缓存后「生成中」加载态需要立刻反映到卡片上
        _notifyCoverChanged();
        for (var i = 0; i < localTargets.length; i++) {
          final collection = localTargets[i];
          scanStatusText.value =
              '检查封面 ${i + 1}/${localTargets.length}: ${collection.title}';
          try {
            // 不挂当前文件夹取消组：扫描是显式操作，离开文件夹也不应中断
            enqueueLocalCollectionCover(collection, trackFolder: false, force: force);
            final items = await media_api.getMediaCollectionItems(
              collectionId: collection.id,
            );
            // 音频封面批量预检：一次 FFI 判完整集合的音频（三态），
            // 替代旧实现里每文件一次 readyCoverThumbnailPath 往返——
            // 实测一个 34 个 m4a 的集合要空转几十秒，大头全在逐次 FFI 上。
            final audioItems = items
                .where((it) => it.kind == media_api.MediaKind.audio)
                .toList();
            Map<String, media_api.CoverReadiness> audioReadiness = const {};
            if (audioItems.isNotEmpty && !force) {
              try {
                final states = await media_api.coverReadinessBatch(
                  filePaths: audioItems.map((it) => it.filePath).toList(),
                  width: 300,
                );
                audioReadiness = {
                  for (var j = 0; j < audioItems.length; j++)
                    if (j < states.length) audioItems[j].filePath: states[j],
                };
              } catch (e) {
                // 批量查询失败就退回逐文件的生成路径（getAudioCoverSource
                // 内部还有攒批就绪判定兜底），不让整集合检查失败
                _logger.error('[RescanCover] 音频批量就绪查询失败: $e');
              }
            }
            for (final item in items.where((item) => item.kind != media_api.MediaKind.book)) {
              itemCount++;
              // 覆盖模式：先作废该文件磁盘上的缩略图/预取帧缓存，
              // 否则 Rust 侧缓存命中会把旧图原样返回，等于没重建
              if (force) await _invalidateLocalCoverCache(item.filePath);
              // 视频/音频：振幅缺失就补齐（长按覆盖模式下先清进程缓存，
              // 让它重新走一遍 ensure；Rust 侧仍按源文件身份判断是否真需重算）。
              // 不 await：扫描进度不等解码（服务层闸门限 2 路，其余排队）
              if (force) {
                getIt<VideoWaveformService>().invalidate(item.filePath);
              }
              unawaited(_ensureItemWaveform(item));
              switch (item.kind) {
                case media_api.MediaKind.image || media_api.MediaKind.book:
                  _itemThumbFailed.remove(item.filePath);
                  // _enqueueItemThumbnail 内部会先查磁盘，命中则不入队
                  _enqueueItemThumbnail(item.filePath, force: force);
                case media_api.MediaKind.video:
                  _enqueueOrPrioritizeScrub(item.filePath);
                case media_api.MediaKind.audio:
                  final state = audioReadiness[item.filePath];
                  if (state != null && state.status == 'ready') {
                    // 磁盘已就绪：直接写缓存，不产生任何生成任务
                    final p = state.path;
                    if (p != null && p.isNotEmpty) {
                      _audioCoverCache[item.filePath] = Future.value(p);
                    }
                  } else if (state != null && state.status == 'no_cover') {
                    // 确定没有内嵌封面：记住结论，别再排队白跑 ensure
                    _audioCoverCache[item.filePath] = Future.value(null);
                  } else {
                    // pending / missing / force / 批量查询失败：走生成路径
                    _audioCoverCache.remove(item.filePath);
                    getAudioCoverSource(item.filePath).ignore();
                  }
              }
            }
            checked++;
          } catch (e) {
            fail++;
            _logger.error('[RescanCover] 集合 ${collection.title} 检查失败: $e');
          }
          // 让出 UI 线程：集合很多时保持进度文本可刷新
          if (i % 5 == 4) await Future.delayed(Duration.zero);
        }
      }

      if (scanAllRemoteNodes) {
        final nodes = enabledRemoteNodes;
        for (var i = 0; i < nodes.length; i++) {
          scanStatusText.value = '节点检查 ${i + 1}/${nodes.length}: ${nodes[i].name}';
          try {
            remoteCount += await nodeSettingsService.rescanNodeMediaCovers(
              nodeId: nodes[i].id,
              width: mediaPrefs.effectiveRemoteCoverWidth,
              force: force,
            );
          } catch (e) {
            fail++;
            _logger.error('[RescanCover] 节点 ${nodes[i].name} 检查失败: $e');
          }
        }
      }
      for (final entry in remoteTargets.entries) {
        if (entry.value.isEmpty) continue;
        scanStatusText.value = '节点检查 ${entry.value.length} 个集合';
        try {
          remoteCount += await nodeSettingsService.rescanNodeMediaCovers(
            nodeId: entry.key,
            collectionIds: entry.value,
            width: mediaPrefs.effectiveRemoteCoverWidth,
            force: force,
          );
        } catch (e) {
          fail++;
          _logger.error('[RescanCover] 节点 ${entry.key} 检查失败: $e');
        }
      }
      if (remoteCount > 0) {
        // 覆盖模式：节点缓存已作废，客户端也要换 URL 版本才能绕开旧图缓存
        if (force) {
          _remoteCoverEpoch.value += 1;
          _notifyCoverChanged();
        }
        // 节点已开始后台生成，立刻切到繁忙轮询（2s）
        _scheduleRemoteThumbPoll(const Duration(seconds: 2));
      }
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }

    _logger.info(
      '[RescanCover] 本地集合 $checked 个/资源 $itemCount 个，远程集合 $remoteCount 个，失败 $fail 个',
    );
    if (checked == 0 && remoteCount == 0 && fail > 0) {
      showSnack('错误', '封面扫描失败，请检查目录是否存在');
      return;
    }
    final parts = <String>[
      if (checked > 0) '已检查 $checked 个集合（$itemCount 个资源）',
      if (remoteCount > 0) '节点已开始检查 $remoteCount 个集合',
    ];
    showSnack(
      '完成',
      parts.isEmpty
          ? '当前范围没有可扫描的集合'
          : '${parts.join('，')}，${force ? '已有封面已清空并重新生成' : '缺失封面已加入生成队列'}',
    );
  }

  /// 远程文件夹封面扫描：节点按文件夹子树自行收集集合并后台生成。
  Future<void> _rescanRemoteFolderCovers({
    required String nodeId,
    required String folderId,
    bool force = false,
  }) async {
    isScanning.value = true;
    scanStatusText.value = '节点检查封面...';
    try {
      final count = await nodeSettingsService.rescanNodeMediaCovers(
        nodeId: nodeId,
        folderId: folderId,
        width: mediaPrefs.effectiveRemoteCoverWidth,
        force: force,
      );
      if (count > 0) {
        if (force) {
          _remoteCoverEpoch.value += 1;
          _notifyCoverChanged();
        }
        _scheduleRemoteThumbPoll(const Duration(seconds: 2));
      }
      showSnack(
        count > 0 ? '完成' : '提示',
        count > 0 ? '节点已开始检查 $count 个集合的封面' : '当前文件夹下没有可扫描的集合',
      );
    } catch (e) {
      showSnack('错误', '节点封面扫描失败: $e');
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }
  }

  /// 把一批集合按「本地 / 远程节点」拆开，供重扫封面分别入队与下发。
  void _splitCoverTargets(
    Iterable<media_api.MediaCollection> source,
    List<media_api.MediaCollection> local,
    Map<String, List<String>> remote,
  ) {
    for (final collection in source) {
      if (!isRemoteCollection(collection.id)) {
        local.add(collection);
        continue;
      }
      final nodeId = getRemoteNodeId(collection.id);
      final rawId = getRemoteRawCollectionId(collection.id);
      if (nodeId == null || rawId == null) continue;
      (remote[nodeId] ??= <String>[]).add(rawId);
    }
  }

  /// 收集 [rootId] 及其全部子孙文件夹 ID（仅文件夹层级，不含集合）。
  Set<String> _collectLocalFolderSubtree(String rootId) {
    final ids = <String>{};
    final queue = <String>[rootId];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!ids.add(id)) continue;
      for (final folder in mergedFolders) {
        if (folder.parentId == id) queue.add(folder.id);
      }
    }
    return ids;
  }

  // ── 集合 CRUD ────────────────────────────────────────────────────────────

  /// 处理桌面端拖入的文件或文件夹路径列表。
  /// - 目录 → 调用 scanMediaFolders，递归发现子目录，每个子目录创建一个集合
  /// - 文件 → 去重后按父目录分组，对每个父目录调用 importMediaFolder
  /// - 当前处于远程节点文件夹 → 转 [importPathsToNodeFolder]（先上传再让节点导入）
  /// [generateThumbnails]：全部扫描入库后批量入队缩略图任务（与点击导入一致）
  /// [preserveStructure]：按原始目录层级归档（与点击导入一致）；false 时为同名包裹文件夹
  /// [softLink]：原路径软链导入（与点击导入一致）；目录逐个镜像并登记源路径
  /// [targetFolderId]：调用方预先捕获的落点文件夹；不传则取当前浏览上下文
  Future<void> importDroppedPaths(
    List<String> paths, {
    bool generateThumbnails = false,
    bool preserveStructure = false,
    bool softLink = false,
    String? targetFolderId,
  }) async {
    if (paths.isEmpty) return;
    if (isScanning.value) return;

    // 当前上下文是远程节点文件夹：先上传到节点再让节点自己导入
    final dropFolderId = targetFolderId ?? effectiveFolderId;
    if (dropFolderId != null && isRemoteFolder(dropFolderId)) {
      final nodeId = getRemoteFolderNodeId(dropFolderId);
      final rawFolderId = getRemoteRawFolderId(dropFolderId);
      if (nodeId == null || rawFolderId == null) {
        showSnack('错误', '远程文件夹映射缺失，无法导入');
        return;
      }
      await importPathsToNodeFolder(
        nodeId: nodeId,
        rawFolderId: rawFolderId,
        paths: paths,
        generateThumbnails: generateThumbnails,
        preserveStructure: preserveStructure,
      );
      return;
    }
    // 远程模式下没有节点文件夹上下文时不能落回本机库：本机集合在远程模式不可见
    if (nodeSettingsService.isRemoteMode) {
      showSnack('提示', '拖拽上传需要先进入节点上的文件夹；在节点根目录请点「导入文件夹」选择节点目录');
      return;
    }

    isScanning.value = true;
    scanStatusText.value = '正在分析拖入文件...';

    final directoryPaths = <String>{};
    final filePaths = <String>{};
    for (final path in paths) {
      final entity = FileSystemEntity.typeSync(path);
      if (entity == FileSystemEntityType.directory) {
        directoryPaths.add(path);
      } else if (entity == FileSystemEntityType.file) {
        filePaths.add(path);
      }
    }

    // 文件：取不重复的父目录，每个目录 importMediaFolder（单集合）
    final fileParentDirs = filePaths.map((p) => File(p).parent.path).toSet();

    if (directoryPaths.isEmpty && fileParentDirs.isEmpty) {
      isScanning.value = false;
      scanStatusText.value = '';
      showSnack('提示', '未检测到有效路径');
      return;
    }

    int success = 0;
    int fail = 0;
    bool foldersChanged = false;
    // 落点上下文：调用方传入的优先，兜底当前浏览文件夹
    final resolvedTargetId = dropFolderId;
    // 收集所有扫描入库后的有效集合，用于最后统一批量入队缩略图任务
    final allValidCollections = <media_api.MediaCollection>[];

    // 目录：使用 scanMediaFolders，每个子目录创建独立集合；
    // - preserveStructure=false：在当前目标位置下新建与拖入目录同名的包裹文件夹，
    //   集合统一移入；同名不合并——每次导入独立成夹，允许同名共存
    // - preserveStructure=true：按拖入目录相对层级归档（与点击导入一致）
    for (final dir in directoryPaths) {
      final dirName = dir.split(Platform.pathSeparator).last;
      scanStatusText.value = '扫描: $dirName';
      try {
        if (softLink) {
          // 原路径软链：每个拖入目录镜像完整层级（含空目录）并登记源路径；
          // 缩略图入队统一交给下方批量流程，这里不单独触发
          final linked = await _importDroppedPathSoftLink(
            dir: dir,
            targetFolderId: resolvedTargetId,
          );
          allValidCollections.addAll(linked);
          success += linked.length;
          foldersChanged = true;
          continue;
        }
        final collections = await media_api.scanMediaFolders(folderPath: dir);
        final validCollections = collections.where((c) => c.itemCount > BigInt.zero).toList();
        final emptyCollections = collections.where((c) => c.itemCount == BigInt.zero).toList();
        for (final empty in emptyCollections) {
          media_api.deleteMediaCollection(collectionId: empty.id);
        }

        if (preserveStructure) {
          // 按原始目录结构归档，不在拖入位置创建包裹文件夹
          await _archiveImportedCollectionsByStructure(
            root: dir,
            collections: validCollections,
            baseFolderId: (resolvedTargetId != null && !isRemoteFolder(resolvedTargetId))
                ? resolvedTargetId
                : null,
          );
          foldersChanged = true;
        } else if (validCollections.isNotEmpty &&
            dirName.isNotEmpty &&
            (resolvedTargetId == null || !isRemoteFolder(resolvedTargetId))) {
          // 每次导入都新建同名包裹文件夹：同名文件夹允许共存（UI 按 ID 渲染），
          // 不再按名字复用旧夹——复用会把新导入的内容混进旧夹，等于变相合并
          final created = resolvedTargetId == null
              ? media_api.createMediaFolder(name: dirName)
              : media_api.createChildMediaFolder(name: dirName, parentId: resolvedTargetId);
          foldersChanged = true;
          for (final collection in validCollections) {
            media_api.moveMediaCollectionToFolder(
              collectionId: collection.id,
              folderId: created.id,
            );
          }
        }
        allValidCollections.addAll(validCollections);
        success += validCollections.length;
        if (collections.isEmpty) {
          _logger.info('[拖拽] 目录无媒体: $dir');
        } else if (emptyCollections.isNotEmpty) {
          _logger.info(
            '[拖拽] 目录 ${dir.split(Platform.pathSeparator).last} 跳过 ${emptyCollections.length} 个空集合',
          );
        }
      } catch (e) {
        fail++;
        final errorMsg = e.toString();
        if (errorMsg.contains('已导入') || errorMsg.contains('already imported')) {
          _logger.info('[拖拽] 目录已导入，跳过: $dir');
        } else {
          _logger.error('[拖拽] 扫描目录失败: $dir => $e');
        }
      }
    }

    // 文件父目录：importMediaFolder（单集合，只包含该目录直接文件）
    int skippedDuplicate = 0;
    for (final dir in fileParentDirs) {
      scanStatusText.value = '导入: ${dir.split(Platform.pathSeparator).last}';
      try {
        final collection = await media_api.importMediaFolder(folderPath: dir);
        if (collection.itemCount == BigInt.zero) {
          media_api.deleteMediaCollection(collectionId: collection.id);
          _logger.info('[拖拽] 空集合已删除: ${dir.split(Platform.pathSeparator).last}');
          continue;
        }
        if (resolvedTargetId != null && !isRemoteFolder(resolvedTargetId)) {
          media_api.moveMediaCollectionToFolder(
            collectionId: collection.id,
            folderId: resolvedTargetId,
          );
        }
        allValidCollections.add(collection);
        success++;
      } catch (e) {
        final errorMsg = e.toString();
        if (errorMsg.contains('已导入') || errorMsg.contains('already imported')) {
          _logger.info('[拖拽] 目录已导入，跳过: $dir');
          skippedDuplicate++;
        } else {
          fail++;
          _logger.error('[拖拽] 导入失败: $dir => $e');
        }
      }
    }

    // 全部目录扫描入库后统一批量入队缩略图任务，避免边扫描边生成导致中断时只持久化一部分
    if (generateThumbnails && allValidCollections.isNotEmpty) {
      _enqueueBulkItemThumbnails(allValidCollections);
    }

    // 拖入目录时可能新建了包裹文件夹，先刷新文件夹列表再刷新集合
    if (foldersChanged) {
      await loadFolders();
    }
    await loadCollections();
    scanStatusText.value = '';
    isScanning.value = false;

    final skippedMsg = skippedDuplicate > 0 ? '（$skippedDuplicate 个已导入跳过）' : '';
    if (success > 0 && fail == 0) {
      showSnack('成功', '成功导入 $success 个集合$skippedMsg');
    } else if (success > 0) {
      showSnack('部分完成', '成功 $success 个，失败 $fail 个$skippedMsg');
    } else if (skippedDuplicate > 0) {
      showSnack('提示', '$skippedDuplicate 个文件夹已导入，无需重复操作');
    } else {
      showSnack('失败', '导入失败，请检查文件夹是否含有支持的媒体文件');
    }
  }

  /// 把本地拖入的目录/文件上传进远程节点，并在节点侧按导入流程入库。
  ///
  /// 传输链路：本地目录整棵 zip → 节点 `/node/upload/archive` 流式落盘并解压到
  /// 「当前远程文件夹对应的磁盘目录」→ 节点 `import_media_folder`（带 base_folder_id，
  /// 归档进当前文件夹）→ 删除本地临时 zip。
  /// 松散文件按其父目录归组（与本地导入一致：整目录入库）。
  Future<void> importPathsToNodeFolder({
    required String nodeId,
    required String rawFolderId,
    required List<String> paths,
    bool generateThumbnails = false,
    bool preserveStructure = false,
  }) async {
    isScanning.value = true;
    scanStatusText.value = '正在确认节点上传目录...';

    final targetDir = await _resolveNodeUploadTarget(nodeId: nodeId, rawFolderId: rawFolderId);
    if (targetDir.isEmpty) {
      // 反推失败或用户在目录浏览器里取消：不猜落点，直接结束
      scanStatusText.value = '';
      isScanning.value = false;
      return;
    }

    final dirPaths = <String>{};
    for (final path in paths) {
      final entity = FileSystemEntity.typeSync(path);
      if (entity == FileSystemEntityType.directory) {
        dirPaths.add(path);
      } else if (entity == FileSystemEntityType.file) {
        dirPaths.add(File(path).parent.path);
      }
    }
    if (dirPaths.isEmpty) {
      scanStatusText.value = '';
      isScanning.value = false;
      showSnack('提示', '未检测到有效路径');
      return;
    }

    int success = 0;
    int fail = 0;
    int skippedDuplicate = 0;
    int noValidMedia = 0;
    // 最后一次失败的原文：全失败时把它写进提示，替掉「请检查磁盘空间」这种瞎猜
    String? lastFailure;
    // 本地就是空目录、压根没上传的（节点无从报错，得由客户端说清楚）
    final emptyDirs = <String>[];
    // 节点磁盘现有目录名（小写归一）：同名目录解压会覆盖/混写旧文件，
    // 上传前据此给 entryRoot 追加后缀让两批内容在磁盘上共存。
    // 查询失败时退化为只防本批内重名（不阻断导入主流程）。
    Set<String> nodeDirNames = {};
    try {
      nodeDirNames = (await nodeSettingsService.listNodeDirectories(nodeId: nodeId, path: targetDir))
          .map((p) => _pathBaseName(p).toLowerCase())
          .toSet();
    } catch (e) {
      _logger.error('[拖拽] 节点目录列举失败，仅防本批重名: $e');
    }
    int index = 0;
    for (final dir in dirPaths) {
      index++;
      final dirName = _pathBaseName(dir);
      final stage = '$dirName ($index/${dirPaths.length})';
      String? zipPath;
      try {
        // 空目录在本地就挡掉：上传过去一个文件都没有，节点导入直接报错，
        // 客户端只能回一句「请检查磁盘空间」——实测 Telegram 里已清空的相册就是这样被误诊的。
        if (!await dirHasAnyFile(dir)) {
          emptyDirs.add(dirName);
          _logger.info('[拖拽] 远程目录为空，跳过上传: $dir');
          continue;
        }
        // 磁盘同名 → 唯一化名（照片 → 照片 (2)），库内显示名仍是原名（同名允许共存）
        var entryName = dirName;
        var seq = 2;
        while (nodeDirNames.contains(entryName.toLowerCase())) {
          entryName = '$dirName ($seq)';
          seq++;
        }
        nodeDirNames.add(entryName.toLowerCase());
        scanStatusText.value = '打包: $stage';
        zipPath = await extract_api.zipDirectoryToTmp(srcDir: dir, entryRoot: entryName);

        scanStatusText.value = '上传: $stage';
        await nodeSettingsService.uploadArchiveToNode(
          nodeId: nodeId,
          zipPath: zipPath,
          destDir: targetDir,
        );

        scanStatusText.value = '节点导入: $stage';
        final payload = await nodeSettingsService.importNodeMediaFolder(
          nodeId: nodeId,
          folderPath: _joinNodePath(targetDir, entryName),
          generateThumbnails: generateThumbnails,
          preserveStructure: preserveStructure,
          baseFolderId: rawFolderId,
          // 与客户端封面请求宽度对齐，避免节点预热缓存未命中
          coverWidth: mediaPrefs.effectiveRemoteCoverWidth,
          // 磁盘名唯一化过也要按原目录名显示（同名允许共存）
          displayName: entryName == dirName ? null : dirName,
        );
        // item_count：单集合模式是文件数，按目录结构模式是集合数；0 都表示没有有效媒体
        final importedCount = payload == null ? null : _parseIntLike(payload['item_count']);
        if (importedCount == 0) {
          final emptyRawId = _stringOrNull(payload?['id']);
          if (emptyRawId != null && emptyRawId.isNotEmpty) {
            // 媒体全被尺寸过滤掉的空集合不留库里（与本地导入一致）
            await nodeSettingsService.deleteNodeMediaCollection(
              nodeId: nodeId,
              collectionId: emptyRawId,
            );
          }
          noValidMedia++;
          _logger.info('[拖拽] 远程目录无有效媒体，已跳过: $dirName');
        } else {
          success++;
        }
      } catch (e) {
        final errorMsg = e.toString();
        if (errorMsg.contains('已导入') || errorMsg.contains('already imported')) {
          skippedDuplicate++;
          _logger.info('[拖拽] 远程目录已导入，跳过: $dir');
        } else {
          fail++;
          lastFailure = errorMsg;
          _logger.error('[拖拽] 远程导入失败: $dir => $e');
        }
      } finally {
        _deleteQuietly(zipPath);
      }
    }

    scanStatusText.value = '';
    isScanning.value = false;
    await refreshRemoteLibrary();
    final currentId = currentCollectionId.value;
    if (currentId != null && isRemoteCollection(currentId)) {
      await loadCurrentCollectionItems();
    }

    final skippedMsg = skippedDuplicate > 0 ? '（$skippedDuplicate 个已导入跳过）' : '';
    final emptyMsg = emptyDirs.isNotEmpty ? '，${emptyDirs.length} 个空文件夹未上传' : '';
    if (success > 0 && fail == 0) {
      showSnack('成功', '已上传并导入 $success 个文件夹$skippedMsg$emptyMsg');
    } else if (success > 0) {
      showSnack('部分完成', '成功 $success 个，失败 $fail 个$skippedMsg$emptyMsg');
    } else if (skippedDuplicate > 0) {
      showSnack('提示', '$skippedDuplicate 个文件夹已导入，无需重复操作$emptyMsg');
    } else if (noValidMedia > 0) {
      showSnack('提示', '已上传 $noValidMedia 个目录，但未发现有效媒体文件$emptyMsg');
    } else if (emptyDirs.isNotEmpty) {
      final names = emptyDirs.length <= 2 ? emptyDirs.join('、') : '${emptyDirs.length} 个文件夹';
      showSnack('提示', '$names 是空目录，没有可上传的文件');
    } else {
      // 节点原文优先：它说的是这次导入真正的死因，比笼统的「检查磁盘空间」有用得多
      final reason = lastFailure;
      final brief = reason == null
          ? ''
          : (reason.length > 120 ? '${reason.substring(0, 120)}…' : reason);
      showSnack('失败', brief.isEmpty ? '上传导入失败' : '上传导入失败$brief');
    }
  }

  /// 反推节点上传落点：由该远程文件夹下已有集合的磁盘位置推出；
  /// 推不出（无集合或集合散落多个父目录）时弹节点目录浏览器让用户手选。
  /// 返回空串 = 用户取消或无法弹窗。
  Future<String> _resolveNodeUploadTarget({
    required String nodeId,
    required String rawFolderId,
  }) async {
    final resolved = await nodeSettingsService.resolveNodeUploadTarget(
      nodeId: nodeId,
      folderId: rawFolderId,
    );
    final inferred = resolved.targetDir.trim();
    if (inferred.isNotEmpty) return inferred;

    final context = navigatorKey.currentContext;
    if (context == null) {
      showSnack('错误', '无法确定节点上传目录，请在节点上手动导入');
      return '';
    }
    final candidates = resolved.candidates;
    // 异步间隙后主页面可能已销毁，mounted 为假就不再弹目录浏览器
    if (!context.mounted) return '';
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => NodeDirectoryPicker(
        nodeId: nodeId,
        nodeSettingsService: nodeSettingsService,
        initialPath: candidates.isNotEmpty ? candidates.first : '/',
      ),
    );
    return picked?.trim() ?? '';
  }

  /// 取路径最后一段目录名（同时兼容 Windows 与 POSIX 分隔符，容忍结尾分隔符）。
  String _pathBaseName(String path) {
    final normalized = path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }

  /// 拼接节点侧路径：落点可能是 Windows 路径，'/' 在 Win32 与 Rust 的 Path 中同样有效，
  /// 因此统一用 '/' 拼接，避免在客户端猜测节点操作系统。
  String _joinNodePath(String dir, String name) {
    final base = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$base/$name';
  }

  /// 删除本地临时 zip：上传完就没用了，失败也不影响导入结果。
  void _deleteQuietly(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      File(path).deleteSync();
    } catch (_) {
      // 临时文件删不掉交给系统清理，不打断导入流程
    }
  }

  /// 目录里是否至少有一个文件（深处的也算，找到一个就返回）。
  ///
  /// 读不动目录（权限、坏链接）时按「有内容」处理，让原有的失败分支去报告，
  /// 不在这里替用户武断地判定「这个文件夹是空的」。
  Future<bool> dirHasAnyFile(String dir) async {
    try {
      await for (final entity in Directory(dir).list(recursive: true, followLinks: false)) {
        if (entity is File) return true;
      }
    } catch (_) {
      return true;
    }
    return false;
  }

  /// 从相册/文件系统选取媒体，上传到当前远程集合。
  Future<void> uploadMediaToCurrentCollection() async {
    final collectionId = currentCollectionId.value;
    if (collectionId == null || !isRemoteCollection(collectionId)) return;

    final nodeId = getRemoteNodeId(collectionId);
    final rawId = getRemoteRawCollectionId(collectionId);
    if (nodeId == null) return;

    final result = await FilePicker.platform.pickFiles(type: FileType.media, allowMultiple: true);
    if (result == null || result.files.isEmpty) return;

    isScanning.value = true;
    int success = 0;
    int fail = 0;
    // 记下最后一个失败原因：旧代码只 +=1，用户看到「N 失败」却不知道
    // 为什么失败（节点没实现、目录不可写、集合不存在……全被吞成同一个数）。
    String? lastFailure;

    for (int i = 0; i < result.files.length; i++) {
      final path = result.files[i].path;
      if (path == null) continue;
      scanStatusText.value = '上传 ${i + 1}/${result.files.length}...';
      try {
        await nodeSettingsService.uploadMediaToNode(
          nodeId: nodeId,
          localPath: path,
          collectionId: rawId,
        );
        success++;
      } catch (e) {
        fail++;
        lastFailure = e.toString();
        _logger.error('[上传] 文件上传失败: $path => $e');
      }
    }

    // 文件已落到节点磁盘，但库还不知道：必须让节点重扫这个集合目录，
    // 否则用户看到「已上传成功」却进集合看不到新文件（条目/体积都没动）。
    // 重扫本身失败不影响「文件确实传上去了」这个事实，但要如实说出来。
    String? rescanWarning;
    if (success > 0) {
      scanStatusText.value = '节点入库中...';
      try {
        final collection = mergedCollections.firstWhereOrNull((c) => c.id == collectionId);
        final folderPath = collection?.folderPath ?? '';
        if (folderPath.isNotEmpty) {
          await nodeSettingsService.rescanNodeMediaFolder(
            nodeId: nodeId,
            folderPath: folderPath,
            generateThumbnails: true,
            coverWidth: mediaPrefs.effectiveRemoteCoverWidth,
          );
        }
      } catch (e) {
        rescanWarning = '文件已上传，但节点入库失败：$e';
        _logger.error('[上传] 上传后重扫失败: $collectionId => $e');
      }
    }

    isScanning.value = false;
    scanStatusText.value = '';

    if (fail == 0 && rescanWarning == null) {
      showSnack('成功', '已上传 $success 个文件');
    } else if (rescanWarning != null) {
      showSnack('警告', rescanWarning);
    } else {
      // 把节点原文带出来，别只报一个计数
      final brief = lastFailure == null
          ? ''
          : (lastFailure.length > 120 ? '：${lastFailure.substring(0, 120)}…' : '：$lastFailure');
      showSnack('部分完成', '上传 $success 成功，$fail 失败$brief');
    }

    // 刷新远程集合列表 + 当前集合内容
    await refreshRemoteLibrary();
    await loadCurrentCollectionItems();
  }

  Future<void> renameCollection(String collectionId, String title) async {
    final normalized = title.trim();
    if (normalized.isEmpty) {
      return;
    }
    try {
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        final rawId = getRemoteRawCollectionId(collectionId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体集合映射不存在');
        }
        await nodeSettingsService.renameNodeMediaCollection(
          nodeId: nodeId,
          collectionId: rawId,
          title: normalized,
        );
        await refreshRemoteLibrary();
      } else {
        media_api.renameMediaCollection(collectionId: collectionId, title: normalized);
        await loadCollections();
      }
      if (currentCollectionId.value == collectionId) {
        await loadCurrentCollectionItems();
      }
    } catch (error) {
      showSnack('错误', '重命名集合失败: $error');
    }
  }

  Future<void> moveCollectionToFolder(String collectionId, String? folderId) async {
    try {
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        final rawCollectionId = getRemoteRawCollectionId(collectionId);
        if (nodeId == null || rawCollectionId == null) {
          throw StateError('远程媒体集合映射不存在');
        }
        final targetNodeId = folderId == null ? nodeId : getRemoteFolderNodeId(folderId);
        if (targetNodeId != nodeId) {
          throw StateError('远程媒体集合只能移动到同一节点中的文件夹');
        }
        await nodeSettingsService.moveNodeMediaCollectionToFolder(
          nodeId: nodeId,
          collectionId: rawCollectionId,
          folderId: folderId == null ? null : getRemoteRawFolderId(folderId),
        );
        await refreshRemoteLibrary();
      } else {
        if (folderId != null && isRemoteFolder(folderId)) {
          throw StateError('本地媒体集合不能移动到远程文件夹');
        }
        media_api.moveMediaCollectionToFolder(collectionId: collectionId, folderId: folderId);
        await loadCollections();
      }
      if (currentCollectionId.value == collectionId) {
        await loadCurrentCollectionItems();
      }
    } catch (error) {
      showSnack('错误', '移动集合失败: $error');
    }
  }

  Future<void> clearLocalLibrary({
    bool clearAppThumbnailCache = true,
    bool clearResourceThumbnailCache = true,
  }) async {
    isScanning.value = true;
    scanStatusText.value = '清空本地媒体库中…';
    try {
      // 单次 FFI 调用：Rust 端单事务清空所有表 + 内存 + 可选清理磁盘缓存。
      // 相比逐条删除（N×M 次 redb 写事务），降至 6 次事务，CPU/磁盘 IO 利用率显著提升。
      final result = media_api.clearAllLocalMedia(
        clearAppThumbnailCache: clearAppThumbnailCache,
        clearResourceThumbnailCache: clearResourceThumbnailCache,
      );
      final clearedTables = result.$1;
      final clearedFiles = result.$2;
      currentCollectionId.value = null;
      currentFolderId.value = null;
      currentItems.clear();
      exitSelection();
      _browseScrollOffsets.clear();
      savedScrollOffset.value = 0.0;
      await loadCollections();
      await loadFolders();
      // 清库后所有软链根已不存在，同步清空登记表
      await pruneMissingMediaLinkRoots();
      showSnack(
        '成功',
        '已清空本地媒体库（$clearedTables 张表${clearedFiles > 0 ? " + $clearedFiles 个缓存文件" : ""}）',
      );
    } catch (error) {
      showSnack('错误', '清空媒体库失败: $error');
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }
  }

  Future<void> deleteCollection(String collectionId) async {
    try {
      if (isRemoteCollection(collectionId)) {
        final nodeId = getRemoteNodeId(collectionId);
        final rawId = getRemoteRawCollectionId(collectionId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程媒体集合映射不存在');
        }
        await nodeSettingsService.deleteNodeMediaCollection(nodeId: nodeId, collectionId: rawId);
        await refreshRemoteLibrary();
      } else {
        media_api.deleteMediaCollection(collectionId: collectionId);
        await loadCollections();
      }
      if (currentCollectionId.value == collectionId) {
        exitCollection();
      }
    } catch (error) {
      showSnack('错误', '删除集合失败: $error');
    }
  }

  Future<void> deleteSelectedItems() async {
    final folderIds = selectedIds
        .where((id) => mergedFolders.any((folder) => folder.id == id))
        .toList();
    final collectionIds = selectedIds
        .where((id) => mergedCollections.any((collection) => collection.id == id))
        .toList();
    for (final collectionId in collectionIds) {
      await deleteCollection(collectionId);
    }
    for (final folderId in folderIds) {
      await deleteFolder(folderId);
    }
    exitSelection();
  }

  /// 将远程文件夹中的所有集合文件拉取到用户指定的本地目录。
  Future<void> pullRemoteFolderToLocal(String folderId) async {
    final nodeId = getRemoteFolderNodeId(folderId);
    if (nodeId == null) {
      showSnack('错误', '远程文件夹映射不存在');
      return;
    }

    final localDir = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择拉取目标目录');
    if (localDir == null || localDir.isEmpty) return;

    final folderCollections = mergedCollections
        .where((c) => c.folderId == folderId && isRemoteCollection(c.id))
        .toList();

    if (folderCollections.isEmpty) {
      showSnack('提示', '该远程文件夹暂无集合');
      return;
    }

    isScanning.value = true;
    int successFiles = 0;
    int failFiles = 0;

    for (int ci = 0; ci < folderCollections.length; ci++) {
      final collection = folderCollections[ci];
      final rawCollectionId = getRemoteRawCollectionId(collection.id);
      if (rawCollectionId == null) continue;

      final safeTitle = collection.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final collectionDir = Directory('$localDir/$safeTitle');
      await collectionDir.create(recursive: true);

      scanStatusText.value = '拉取集合 ${ci + 1}/${folderCollections.length}: ${collection.title}';
      try {
        final items = await nodeSettingsService.fetchNodeMediaCollectionItems(
          nodeId: nodeId,
          collectionId: rawCollectionId,
        );
        for (int ii = 0; ii < items.length; ii++) {
          final item = items[ii];
          final filePath = (item['file_path'] ?? '').toString();
          if (filePath.isEmpty) {
            failFiles++;
            continue;
          }
          final filename = filePath.split('/').last.split('\\').last;
          final savePath = '${collectionDir.path}/$filename';
          scanStatusText.value = '下载 ${collection.title} · $filename (${ii + 1}/${items.length})';
          try {
            await nodeSettingsService.downloadNodeFileTo(
              nodeId: nodeId,
              filePath: filePath,
              savePath: savePath,
            );
            successFiles++;
          } catch (_) {
            failFiles++;
          }
        }
      } catch (e) {
        showSnack('错误', '获取集合 ${collection.title} 失败: $e');
      }
    }

    isScanning.value = false;
    scanStatusText.value = '';

    if (failFiles == 0) {
      showSnack('完成', '已拉取 $successFiles 个文件到 $localDir');
    } else {
      showSnack('部分完成', '成功 $successFiles 个，失败 $failFiles 个');
    }
  }

  /// 将单个远程集合的所有文件拉取到用户指定的本地目录。
  Future<void> pullRemoteCollectionToLocal(String collectionId) async {
    final nodeId = getRemoteNodeId(collectionId);
    final rawCollectionId = getRemoteRawCollectionId(collectionId);
    if (nodeId == null || rawCollectionId == null) {
      showSnack('错误', '远程集合映射不存在');
      return;
    }

    final collection = mergedCollections.firstWhereOrNull((c) => c.id == collectionId);
    final title = collection?.title ?? '未命名集合';

    final localDir = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择拉取目标目录');
    if (localDir == null || localDir.isEmpty) return;

    final safeTitle = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final collectionDir = Directory('$localDir${Platform.pathSeparator}$safeTitle');
    await collectionDir.create(recursive: true);

    isScanning.value = true;
    int successFiles = 0;
    int failFiles = 0;

    try {
      final items = await nodeSettingsService.fetchNodeMediaCollectionItems(
        nodeId: nodeId,
        collectionId: rawCollectionId,
      );

      for (int ii = 0; ii < items.length; ii++) {
        final item = items[ii];
        final filePath = (item['file_path'] ?? '').toString();
        if (filePath.isEmpty) {
          failFiles++;
          continue;
        }
        final filename = filePath.split('/').last.split('\\').last;
        final savePath = '${collectionDir.path}${Platform.pathSeparator}$filename';
        scanStatusText.value = '下载 $title · $filename (${ii + 1}/${items.length})';
        try {
          await nodeSettingsService.downloadNodeFileTo(
            nodeId: nodeId,
            filePath: filePath,
            savePath: savePath,
          );
          successFiles++;
        } catch (_) {
          failFiles++;
        }
      }
    } catch (e) {
      showSnack('错误', '获取集合 $title 失败: $e');
    } finally {
      isScanning.value = false;
      scanStatusText.value = '';
    }

    if (failFiles == 0) {
      showSnack('完成', '已拉取 $successFiles 个文件到 ${collectionDir.path}');
    } else {
      showSnack('部分完成', '成功 $successFiles 个，失败 $failFiles 个');
    }
  }

  /// 删除远程节点上某个集合的本地物理文件。
  /// 删完必须重新取一次节点元数据：体积与条数来自节点侧的聚合表，
  /// 上一级文件夹卡汇总的正是这份数据，不重取就还是删除前的旧体积。
  /// 若节点回报该集合已无现存资源，则同时从库中移除集合记录；
  /// 若所属文件夹因此变为空，也一并删除文件夹。
  Future<void> deleteNodeLocalFilesForCollection(String collectionId) async {
    final nodeId = getRemoteNodeId(collectionId);
    final rawId = getRemoteRawCollectionId(collectionId);
    if (nodeId == null || rawId == null) {
      showSnack('错误', '远程集合映射不存在');
      return;
    }

    final collection = mergedCollections.firstWhereOrNull(
      (c) => c.id == collectionId,
    );
    final knownItemCount = collection?.itemCount.toInt() ?? 0;
    final folderId = collection?.folderId;

    try {
      isScanning.value = true;
      final deleted = await nodeSettingsService.deleteNodeCollectionLocalFiles(
        nodeId: nodeId,
        rawCollectionId: rawId,
      );
      // 体积与条数由节点在删除时改写进聚合表，这里必须重取一次才拿得到新值；
      // 判空也以节点回报的现存条数为准，不再拿本地 itemCount 与删除数硬比大小
      // （两者本就可能不一致，比不上的话会被误判成「部分删除」，于是整条刷新链都不走，
      //  上一级文件夹的体积看着一动不动——这就是这个 bug 的成因）。
      await refreshRemoteLibrary();
      // ★ 取数本身失败时，这份列表是沿用的旧快照，不能作为「删空了」的证据：
      // 删除瞬间节点正忙于删文件，list_media_collections 超时几乎必现，
      // 据此删除集合记录会把一个还有内容的集合连记录一起抹掉。
      final listingStale = remoteCollectionsStaleNodes.contains(nodeId);
      final stillListed = mergedCollections.firstWhereOrNull(
        (c) => c.id == collectionId,
      );
      final remaining = stillListed?.itemCount.toInt() ?? 0;
      // 旧版节点删完不改聚合表，回报的仍是删除前的条数，只能沿用删除数比对兜底
      final cleanedByCount = deleted > 0 && deleted >= knownItemCount;

      if (!listingStale && (remaining == 0 || cleanedByCount)) {
        // 全部文件已删，清理图片缓存
        _invalidateCollectionMediaCache(collectionId);
        // 节点列表已不再回报该集合时（集合记录早没了）只清本地视图，
        // 再调 deleteCollection 会因为映射缺失而报「删除集合失败」。
        if (stillListed != null) {
          await deleteCollection(collectionId);
        }
        // 检查所属文件夹是否因此变空
        if (folderId != null) {
          final inFolder = mergedCollections.where(
            (c) => c.folderId == folderId,
          ).length;
          if (inFolder == 0) {
            await deleteFolder(folderId);
            showSnack('完成', '已删除全部文件，集合及空文件夹已移除');
          } else {
            showSnack('完成', '已删除全部文件，集合已从库中移除');
          }
        } else {
          showSnack('完成', '已删除全部文件，集合已从库中移除');
        }
      } else if (listingStale) {
        // 文件确实删了（deleted 个），但这轮拿不到节点的最新集合列表，
        // 因此不敢判定「删空了」：只报告删除数，集合记录保留，下次刷新自然收敛。
        showSnack(
          '完成',
          '已删除节点上 $deleted 个文件；节点列表暂时取不到，暂不清理集合记录',
        );
      } else {
        showSnack('完成', '已删除节点上 $deleted 个文件，集合还剩 $remaining 项');
      }
    } catch (e) {
      showSnack('错误', '删除节点本地文件失败: $e');
    } finally {
      isScanning.value = false;
    }
  }

  /// 清除某集合相关的本地图片内存缓存（Flutter imageCache + viewmodel 封面缓存）。
  void _invalidateCollectionMediaCache(String collectionId) {
    _collectionVideoThumbnails.remove(collectionId);
    _notifyCoverChanged();
    // 清除 Flutter 网络图片内存缓存（集合的远程封面 URL 均在其中）
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  /// 收集 [rootFolderId] 及其全部子孙文件夹的 ID（BFS，含自身）。
  Set<String> _folderSubtreeIds(String rootFolderId) {
    final ids = <String>{};
    final queue = <String>[rootFolderId];
    while (queue.isNotEmpty) {
      final id = queue.removeLast();
      if (!ids.add(id)) continue;
      for (final folder in mergedFolders) {
        if (folder.parentId == id) queue.add(folder.id);
      }
    }
    return ids;
  }

  /// 收集 [rootFolderId] 整棵子树（含自身与全部子孙文件夹）下的远程集合。
  ///
  /// 远程文件夹经常只是层级容器：集合挂在更深的子文件夹里，只看直接子级
  /// 会把一个明明装满内容的文件夹判成「暂无集合」。
  List<media_api.MediaCollection> _collectionsInFolderSubtree(String rootFolderId) {
    final folderIds = _folderSubtreeIds(rootFolderId);
    return mergedCollections
        .where(
          (c) =>
              isRemoteCollection(c.id) &&
              c.folderId != null &&
              folderIds.contains(c.folderId),
        )
        .toList();
  }

  /// 清理子树里已被删空的远程文件夹（自底向上：先删空子级，父级才能跟着变空）。
  ///
  /// 删除节点文件只会移除集合记录，子文件夹会原样留在库中；
  /// 不清掉的话，删完一个装满内容的文件夹还会剩下一批空壳目录。
  /// [rootFolderId] 自身不在这里处理，交由调用方决定。
  Future<void> _pruneEmptyRemoteSubfolders(
    Set<String> subtreeIds,
    String rootFolderId,
  ) async {
    // 按层级深度倒序：先处理最深的，父级才可能在同一轮里也变空
    final ordered = subtreeIds.where((id) => id != rootFolderId).toList()
      ..sort((a, b) => _folderDepth(b).compareTo(_folderDepth(a)));
    for (final folderId in ordered) {
      final hasCollection = mergedCollections.any(
        (c) => c.folderId == folderId,
      );
      final hasChild = mergedFolders.any((f) => f.parentId == folderId);
      if (hasCollection || hasChild) continue;
      if (currentFolderId.value == folderId) {
        currentFolderId.value = mergedFolders
            .firstWhereOrNull((f) => f.id == folderId)
            ?.parentId;
      }
      await deleteFolder(folderId);
    }
  }

  /// 文件夹在树中的深度（根下的文件夹为 1），用于自底向上清理。
  int _folderDepth(String folderId) {
    var depth = 0;
    var cursor = mergedFolders.firstWhereOrNull((f) => f.id == folderId);
    final visited = <String>{};
    while (cursor != null && visited.add(cursor.id)) {
      depth++;
      final parentId = cursor.parentId;
      cursor = parentId == null
          ? null
          : mergedFolders.firstWhereOrNull((f) => f.id == parentId);
    }
    return depth;
  }

  /// 删除远程节点上某个文件夹内所有集合的本地物理文件。
  /// 全部删完后统一重取一次节点元数据（体积/条数来自节点侧聚合表，不重取就是旧值），
  /// 再把节点已无现存资源的集合移出库；文件夹变空后自动删除文件夹。
  Future<void> deleteNodeLocalFilesForFolder(String folderId) async {
    final nodeId = getRemoteFolderNodeId(folderId);
    if (nodeId == null) {
      showSnack('错误', '远程文件夹映射不存在');
      return;
    }

    final folderCollections = _collectionsInFolderSubtree(folderId);
    // 子树 ID 要在删除前先取：集合删光后 deleteFolder 会改 mergedFolders
    final subtreeIds = _folderSubtreeIds(folderId);

    if (folderCollections.isEmpty) {
      // 「暂无集合」原本只查直接子级，但远程文件夹常是空壳——集合都挂在子文件夹里，
      // 表现为对一个明明有内容的文件夹报「暂无集合」。这里递归收集整棵子树，
      // 顺带把子文件夹里的集合并进删除范围。
      showSnack('提示', '该远程文件夹暂无集合');
      return;
    }

    isScanning.value = true;
    final deletedByCollection = <String, int>{};
    int fullyCleanedCount = 0;
    // 删除前先记下各集合的条数：旧版节点删完不改聚合表，判空只能靠它兜底
    final itemsBefore = {
      for (final collection in folderCollections)
        collection.id: collection.itemCount.toInt(),
    };
    try {
      for (final collection in folderCollections) {
        final rawId = getRemoteRawCollectionId(collection.id);
        if (rawId == null) continue;
        try {
          deletedByCollection[collection.id] =
              await nodeSettingsService.deleteNodeCollectionLocalFiles(
                nodeId: nodeId,
                rawCollectionId: rawId,
              );
        } catch (e) {
          _logger.error('删除节点集合文件失败: ${collection.id} -> $e');
        }
      }

      // 一次重取覆盖整批删除：现存体积/条数由节点改写，这里只负责把新值拉回来
      await refreshRemoteLibrary();
      // 集合列表这轮没取到（删除期间节点忙于删文件，超时很常见）：此时列表是
      // 沿用的旧快照，既不能据它删集合记录，也不能据它判文件夹已空。
      final listingStale = remoteCollectionsStaleNodes.contains(nodeId);
      if (listingStale) {
        final totalDeleted = deletedByCollection.values.fold(
          0,
          (sum, count) => sum + count,
        );
        _logger.info(
          '[删除节点文件] 集合列表取数失败，本轮跳过集合/文件夹清理: node=$nodeId',
        );
        showSnack(
          '完成',
          '已从节点删除 $totalDeleted 个文件；节点列表暂时取不到，暂不清理集合记录',
        );
        return;
      }
      for (final collection in folderCollections) {
        final stillListed = mergedCollections.firstWhereOrNull(
          (c) => c.id == collection.id,
        );
        if (stillListed == null) continue;
        final deleted = deletedByCollection[collection.id] ?? 0;
        final cleanedByCount =
            deleted > 0 && deleted >= (itemsBefore[collection.id] ?? 0);
        if (stillListed.itemCount == BigInt.zero || cleanedByCount) {
          _invalidateCollectionMediaCache(collection.id);
          await deleteCollection(collection.id);
          fullyCleanedCount++;
        }
      }

      final totalDeleted = deletedByCollection.values.fold(
        0,
        (sum, count) => sum + count,
      );

      // 若文件夹现在已空则一并删除；若还有内容，顺带清掉已被删空的子文件夹
      await _pruneEmptyRemoteSubfolders(subtreeIds, folderId);
      final remainingInFolder = _collectionsInFolderSubtree(folderId);
      if (remainingInFolder.isEmpty) {
        await deleteFolder(folderId);
        showSnack('完成', '已从节点删除 $totalDeleted 个文件，文件夹已清空并移除');
      } else {
        final remainingItems = remainingInFolder.fold(
          0,
          (sum, c) => sum + c.itemCount.toInt(),
        );
        showSnack(
          '完成',
          remainingItems == 0
              ? '已从节点删除 $totalDeleted 个文件（$fullyCleanedCount 个集合已移除）'
              : '已从节点删除 $totalDeleted 个文件，还剩 $remainingItems 项',
        );
      }
    } finally {
      isScanning.value = false;
    }
  }
}
