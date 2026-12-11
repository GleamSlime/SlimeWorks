part of 'novel_library_viewmodel.dart';

/// 文件夹导航 / CRUD 以及书籍 CRUD / 元数据操作
extension NovelLibraryNovelOps on NovelLibraryViewModel {
  bool _isHiddenNovelPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final segments = normalized.split('/');
    for (final segment in segments) {
      if (segment.isEmpty) continue;
      if (segment.startsWith('.') || segment.startsWith('._')) {
        return true;
      }
    }
    return false;
  }

  String _normalizePath(String path) {
    final normalized = path.replaceAll('\\', '/');
    return normalized.replaceAll(RegExp('/+'), '/');
  }

  String? _extractLeafFolderName({
    required String scanRoot,
    required String filePath,
  }) {
    final root = _normalizePath(scanRoot).replaceAll(RegExp(r'/+$'), '');
    final normalizedPath = _normalizePath(filePath);
    final rootPrefix = '$root/';

    if (!normalizedPath.startsWith(rootPrefix)) {
      return null;
    }

    final relativePath = normalizedPath.substring(rootPrefix.length);
    final segments = relativePath.split('/');
    if (segments.length < 2) {
      return null;
    }

    final leaf = segments[segments.length - 2].trim();
    if (leaf.isEmpty ||
        leaf == '.' ||
        leaf.startsWith('.') ||
        leaf.startsWith('._')) {
      return null;
    }

    return leaf;
  }

  Future<String> _ensureChildFolderForScan({
    required String parentId,
    required String folderName,
    required Map<String, String> cache,
  }) async {
    final cached = cache[folderName];
    if (cached != null) {
      return cached;
    }

    final existed = folders.firstWhereOrNull(
      (f) => f.parentId == parentId && f.name == folderName,
    );
    if (existed != null) {
      cache[folderName] = existed.id;
      return existed.id;
    }

    try {
      final created = rust_api.createChildFolder(
        name: folderName,
        parentId: parentId,
      );
      cache[folderName] = created.id;
      if (!folders.any((f) => f.id == created.id)) {
        folders.add(created);
      }
      return created.id;
    } catch (_) {
      await loadFolders();
      final fallback = folders.firstWhereOrNull(
        (f) => f.parentId == parentId && f.name == folderName,
      );
      if (fallback != null) {
        cache[folderName] = fallback.id;
        return fallback.id;
      }
      rethrow;
    }
  }

  String get _chapterCountFilePath {
    final appData =
        Platform.environment['APPDATA'] ?? Platform.environment['HOME'];
    final base = appData != null
        ? '$appData${Platform.pathSeparator}slimeworks'
        : Directory.systemTemp.path;
    return '$base${Platform.pathSeparator}chapter_counts.json';
  }

  Future<void> loadChapterCounts() async {
    try {
      final file = File(_chapterCountFilePath);
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final loaded = <String, int>{};
      decoded.forEach((key, value) {
        if (value is int) {
          loaded[key] = value;
        } else if (value is num) {
          loaded[key] = value.toInt();
        }
      });
      chapterCountMap.assignAll(loaded);
    } catch (e) {
      if (kDebugMode) {
        _logger.error('[章节数] 加载失败: $e');
      }
    }
  }

  Future<void> saveChapterCounts() async {
    try {
      final file = File(_chapterCountFilePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(chapterCountMap),
        encoding: const Utf8Codec(),
      );
    } catch (e) {
      if (kDebugMode) {
        _logger.error('[章节数] 保存失败: $e');
      }
    }
  }

  Future<void> _computeChapterCountsForPaths(List<String> filePaths) async {
    if (filePaths.isEmpty) return;

    bool changed = false;
    for (final path in filePaths) {
      final novel = novels.firstWhereOrNull(
        (n) =>
            n.filePath == path ||
            n.filePath.replaceAll('\\', '/') == path.replaceAll('\\', '/'),
      );
      if (novel == null) continue;
      if (chapterCountMap.containsKey(novel.id)) continue;

      try {
        final content = await rust_api.getNovelContent(
          filePath: novel.filePath,
        );
        chapterCountMap[novel.id] = content.chapters.length;
        changed = true;
      } catch (e) {
        _logger.log('[ChapterCount] compute failed for ${novel.id}: $e');
      }
    }

    if (changed) {
      await saveChapterCounts();
    }
  }

  Future<void> ensureChapterCounts() async {
    if (nodeSettingsService.isRemoteMode) {
      await _ensureRemoteChapterCounts();
      return;
    }
    final paths = novels
        .where((novel) => !chapterCountMap.containsKey(novel.id))
        .map((novel) => novel.filePath)
        .toSet()
        .toList(growable: false);
    await _computeChapterCountsForPaths(paths);
  }

  /// 远程模式：让节点分批解析缺失章节数的书，边回填边刷新卡片。
  ///
  /// 节点逐本解析（TXT 分词 / EPUB 开包）比列表慢得多，所以按批调用：
  /// 每批 [batchSize] 本，直到节点报「剩余 0」或整批都解析失败为止。
  /// 之前远程书籍的章节数只能来自节点落盘的 chapter_counts.json，
  /// 而节点没有任何地方写这份缓存 —— 导入后卡片永远显示「章节 --」。
  Future<void> _ensureRemoteChapterCounts() async {
    if (_remoteChapterCountsInFlight) return;
    _remoteChapterCountsInFlight = true;
    try {
      const batchSize = 8;
      // 兜底轮次：解析失败的书会一直算「剩余」，不能无限空转
      const maxRounds = 500;
      for (var round = 0; round < maxRounds; round++) {
        if (isClosed || !nodeSettingsService.isRemoteMode) return;
        var computedAny = false;
        for (final node in nodeSettingsService.dataRemoteNodes) {
          final prefix = 'remote:${node.id}:';
          final missing = remoteNovels
              .where((n) => n.id.startsWith(prefix))
              .where((n) => !chapterCountMap.containsKey(n.id))
              .length;
          if (missing == 0) continue;
          try {
            final response = await nodeSettingsService.computeNodeChapterCounts(
              nodeId: node.id,
              limit: batchSize,
            );
            if (isClosed) return;
            final data = response['data'];
            final counts = data is Map ? data['counts'] : null;
            if (counts is! Map || counts.isEmpty) continue;
            counts.forEach((key, value) {
              final rawId = key?.toString() ?? '';
              final parsed = value is num
                  ? value.toInt()
                  : int.tryParse(value?.toString() ?? '');
              if (rawId.isEmpty || parsed == null) return;
              chapterCountMap['$prefix$rawId'] = parsed;
              computedAny = true;
            });
          } catch (e) {
            // 单节点失败不影响其它节点；失败的书下次刷新再补
            _logger.log('[ChapterCount] 节点章节数补齐失败 ${node.id}: $e');
          }
        }
        if (!computedAny) return;
      }
    } finally {
      _remoteChapterCountsInFlight = false;
    }
  }

  // ─────────────────────────────────────────
  // 文件夹导航
  // ─────────────────────────────────────────

  void enterFolder(String folderId) {
    currentFolderId.value = folderId;
    exitSelection();
    resetPagination();
  }

  void exitFolder() {
    final folderId = currentFolderId.value;
    final folder = folderId == null
        ? null
        : isRemoteFolderId(folderId)
        ? _buildRemoteVirtualFolders().firstWhereOrNull((f) => f.id == folderId)
        : folders.firstWhereOrNull((f) => f.id == folderId);
    currentFolderId.value = folder?.parentId;
    exitSelection();
    resetPagination();
  }

  // ─────────────────────────────────────────
  // 文件夹 CRUD
  // ─────────────────────────────────────────

  /// 创建文件夹（名称由界面层弹窗获取）
  /// 如果当前在文件夹内，则创建为当前文件夹的子文件夹
  Future<void> createFolderWithName(String name) async {
    if (name.isEmpty) return;
    try {
      final parentId = currentFolderId.value;
      // 远程目录卡片是节点侧文件夹的镜像：在远程夹里再建夹必须发到节点，
      // 否则合成 id 灌进本机 FFI 只会静默失败（或建出一个本地孤儿夹）。
      // 同理，全局远程模式下的根目录也是节点库的根——建在本机等于建了个看不见的夹。
      final activeNode = nodeSettingsService.activeNode;
      if (parentId != null && isRemoteFolderId(parentId)) {
        final nodeId = getRemoteFolderNodeId(parentId);
        final rawParentId = getRemoteFolderRawId(parentId);
        if (nodeId == null || rawParentId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.createNodeNovelFolder(
          nodeId: nodeId,
          name: name,
          parentId: rawParentId,
        );
        await refreshRemoteNovels();
        showSnack('成功', '已创建文件夹 "$name"');
        return;
      }
      if (parentId == null && activeNode != null) {
        await nodeSettingsService.createNodeNovelFolder(
          nodeId: activeNode.id,
          name: name,
        );
        await refreshRemoteNovels();
        showSnack('成功', '已创建文件夹 "$name"');
        return;
      }
      if (parentId != null) {
        createChildFolder(name: name, parentId: parentId);
      } else {
        createFolder(name: name);
      }
      await loadFolders();
      showSnack('成功', '已创建文件夹 "$name"');
    } catch (e) {
      showSnack('错误', '创建文件夹失败: $e');
    }
  }

  /// 重命名文件夹
  Future<void> renameFolder(String folderId, String name) async {
    if (name.isEmpty) return;
    try {
      if (isRemoteFolderId(folderId)) {
        final nodeId = getRemoteFolderNodeId(folderId);
        final rawId = getRemoteFolderRawId(folderId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.renameNodeNovelFolder(
          nodeId: nodeId,
          folderId: rawId,
          name: name,
        );
        await refreshRemoteNovels();
        return;
      }
      rust_api.renameFolder(folderId: folderId, name: name);
      await loadFolders();
    } catch (e) {
      showSnack('错误', '重命名失败: $e');
    }
  }

  /// 删除文件夹（书籍移至根目录）
  Future<void> deleteFolder(String folderId) async {
    try {
      // ★ 远程目录必须发到节点：合成 id 灌进本机 FFI 只会报错或什么都没删，
      //   而旧实现照旧走「已删除文件夹」成功路径 —— 用户看到的假成功就是这么来的
      if (isRemoteFolderId(folderId)) {
        final nodeId = getRemoteFolderNodeId(folderId);
        final rawId = getRemoteFolderRawId(folderId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.deleteNodeNovelFolder(
          nodeId: nodeId,
          folderId: rawId,
        );
        await _afterRemoteFolderRemoved(folderId);
        showSnack('成功', '已删除远程文件夹');
        return;
      }
      rust_api.deleteFolder(folderId: folderId);
      await loadData();
      showSnack('成功', '已删除文件夹');
    } catch (e) {
      showSnack('错误', '删除文件夹失败: $e');
    }
  }

  /// 删除文件夹及其中的所有书籍
  Future<void> deleteFolderWithNovels(String folderId) async {
    try {
      if (isRemoteFolderId(folderId)) {
        final nodeId = getRemoteFolderNodeId(folderId);
        final rawId = getRemoteFolderRawId(folderId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.deleteNodeNovelFolderWithNovels(
          nodeId: nodeId,
          folderId: rawId,
        );
        await _afterRemoteFolderRemoved(folderId);
        showSnack('成功', '已删除远程文件夹及其中所有书籍');
        return;
      }
      rust_api.deleteFolderWithNovels(folderId: folderId);
      await loadData();
      showSnack('成功', '已删除文件夹及其中所有书籍');
    } catch (e) {
      showSnack('错误', '删除文件夹失败: $e');
    }
  }

  /// 远程文件夹删除后的收尾：刷新远程书架；若正停在该夹里则退回根目录
  ///（否则会留在「指向已消失文件夹」的空页面，用户会以为书全丢了）。
  Future<void> _afterRemoteFolderRemoved(String folderId) async {
    await refreshRemoteNovels();
    if (currentFolderId.value == folderId) {
      exitFolder();
    }
  }

  /// 获取当前文件夹的子文件夹列表
  ///
  /// 远程夹的子夹不在本机 folders 表里（那是节点侧层级），从远程卡片里筛；
  /// 两者都按 order 排。父夹是远程时**只**返回远程子夹——本地夹不可能挂在远程夹下。
  List<NovelFolder> getChildFolders(String parentId) {
    final List<NovelFolder> source;
    if (isRemoteFolderId(parentId)) {
      source = _buildRemoteVirtualFolders()
          .where((f) => f.parentId == parentId)
          .toList();
    } else {
      source = folders.where((f) => f.parentId == parentId).toList();
    }
    return source..sort((a, b) => a.order.compareTo(b.order));
  }

  // ─────────────────────────────────────────
  // 书籍操作
  // ─────────────────────────────────────────

  /// 扫描文件夹（优化版，支持大量书籍）。如果当前在文件夹内，自动将扫描到的书籍归入该文件夹
  Future<void> scanFolder({
    OllamaModelOption? detectionModel,
    String? remoteFolderPath,
    String? localFolderPath,
    bool preserveDirectoryStructure = true,
    bool ignoreTagCache = false,
  }) async {
    try {
      if (nodeSettingsService.isRemoteMode) {
        await _scanRemoteFolder(
          folderPath: remoteFolderPath ?? '',
          detectionModel: detectionModel,
          preserveDirectoryStructure: preserveDirectoryStructure,
          ignoreTagCache: ignoreTagCache,
        );
        return;
      }
      _logger.log(
        '[ScanDebug] 触发 scanFolder，platform=${Platform.operatingSystem}',
        name: '书库',
      );
      scanStatusText.value = '准备扫描...';
      scanProgressText.value = '';
      if (Platform.isIOS || Platform.isAndroid) {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: kNovelSupportedExtensions,
          allowMultiple: true,
        );
        if (picked == null || picked.files.isEmpty) {
          showSnack('提示', '已取消导入');
          return;
        }

        final paths = picked.files
            .map((f) => f.path)
            .whereType<String>()
            .toList();
        if (paths.isEmpty) {
          showSnack('错误', '未获取到可导入的文件路径');
          if (!isDetecting.value) scanStatusText.value = '';
          return;
        }

        isScanning.value = true;
        scanStatusText.value = '导入中...';
        scanProgressText.value = '0/${paths.length}';

        final fid = currentFolderId.value;
        if (fid != null) {
          addNovelToFolder(filePaths: paths, folderId: fid);
        } else {
          addNovel(filePaths: paths);
        }
        await loadNovels();
        if (detectionModel != null) {
          final imported = novels
              .where((n) => paths.contains(n.filePath))
              .toList();
          await _detectImportedNovels(
            imported,
            detectionModel,
            nodeId: null,
            ignoreTagCache: ignoreTagCache,
          );
          if (!isDetecting.value) scanStatusText.value = '计算章节信息...';
          await _computeChapterCountsForPaths(paths);
        } else {
          await _computeChapterCountsForPaths(paths);
          await _autoTagByPaths(paths);
        }
        if (!isDetecting.value) scanStatusText.value = '';
        scanProgressText.value = '';
        showSnack('成功', '已导入 ${paths.length} 本书籍');
        return;
      }

      final result =
          localFolderPath ?? await FilePicker.platform.getDirectoryPath();
      if (result == null) {
        showSnack('提示', '已取消扫描');
        _logger.log('[ScanDebug] 用户取消目录选择', name: '书库');
        return;
      }
      showSnack('扫描中', '正在扫描目录，请稍候...', duration: AppMotion.dwell);
      _logger.log('[ScanDebug] 已选择目录: $result', name: '书库');
      scanStatusText.value = '扫描中...';

      isScanning.value = true;
      final scanRoot = result;
      final fid = currentFolderId.value;
      final childFolderIdCache = <String, String>{};
      if (fid != null && !preserveDirectoryStructure) {
        for (final folder in folders.where((f) => f.parentId == fid)) {
          childFolderIdCache[folder.name] = folder.id;
        }
      }

      final batches = await scanNovelsFolderBatched(
        folderPath: scanRoot,
        batchSize: BigInt.from(100),
      );
      _logger.log('[ScanDebug] Rust返回批次数: ${batches.length}', name: '书库');

      int totalFound = 0;
      final allScannedPaths = <String>[];
      for (final batch in batches) {
        scanProgressText.value = '${batch.completed}/${batch.total}';
        final visibleNovels = <NovelMetadata>[];
        for (final novel in batch.novels) {
          if (_isHiddenNovelPath(novel.filePath)) {
            rust_api.removeNovel(novelId: novel.id);
            continue;
          }
          visibleNovels.add(novel);
        }

        totalFound += visibleNovels.length;
        allScannedPaths.addAll(visibleNovels.map((n) => n.filePath));
        await loadNovels();

        // 如果在文件夹内，按扫描路径自动创建子文件夹并归类书籍
        if (fid != null && !preserveDirectoryStructure) {
          for (final novel in visibleNovels) {
            final leafFolder = _extractLeafFolderName(
              scanRoot: scanRoot,
              filePath: novel.filePath,
            );
            String targetFolderId = fid;

            if (leafFolder != null) {
              targetFolderId = await _ensureChildFolderForScan(
                parentId: fid,
                folderName: leafFolder,
                cache: childFolderIdCache,
              );
              _logger.log(
                '[ScanDebug] 目录映射: file=${novel.filePath} -> childFolder=$leafFolder($targetFolderId)',
                name: '书库',
              );
            }

            rust_api.moveNovelToFolder(
              novelId: novel.id,
              folderId: targetFolderId,
            );
          }
          await loadNovels();
          await loadFolders();
        }

        if (!batch.isFinished) {
          showSnack(
            '扫描中',
            '已扫描 ${batch.completed}/${batch.total} 个文件，找到 $totalFound 本书籍',
            duration: AppMotion.dwell,
          );
        }
      }

      await loadNovels();
      if (preserveDirectoryStructure) {
        await rust_api.organizeNovelsBySourcePath(
          filePaths: allScannedPaths,
          scanRoot: scanRoot,
          targetFolderId: fid,
        );
        await loadFolders();
        await loadNovels();
      }
      if (detectionModel != null) {
        final imported = novels
            .where((n) => allScannedPaths.contains(n.filePath))
            .toList();
        await _detectImportedNovels(
          imported,
          detectionModel,
          nodeId: null,
          ignoreTagCache: ignoreTagCache,
        );
        if (!isDetecting.value) scanStatusText.value = '计算章节信息...';
        await _computeChapterCountsForPaths(allScannedPaths);
      } else {
        await _computeChapterCountsForPaths(allScannedPaths);
        // 未选择大模型时，才对本次扫描中的新书籍应用关键词规则。
        await _autoTagByPaths(allScannedPaths);
      }
      if (!isDetecting.value) scanStatusText.value = '';
      scanProgressText.value = '';
      showSnack('成功', '扫描完成，共找到 $totalFound 本新书籍');
    } catch (e) {
      if (!isDetecting.value) scanStatusText.value = '';
      scanProgressText.value = '';
      showSnack('错误', '扫描失败: $e');
    } finally {
      isScanning.value = false;
    }
  }

  /// 添加单个书籍。如果当前在文件夹内，自动将导入的书籍归入该文件夹
  Future<void> addSingleNovel({
    OllamaModelOption? detectionModel,
    bool ignoreTagCache = false,
  }) async {
    var started = false;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: kNovelSupportedExtensions,
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;
      final paths = result.files.map((f) => f.path!).toList();
      if (nodeSettingsService.isRemoteMode) {
        await _importRemoteFiles(
          paths,
          detectionModel: detectionModel,
          ignoreTagCache: ignoreTagCache,
        );
        return;
      }

      started = true;
      isScanning.value = true;
      scanStatusText.value = '导入中...';
      scanProgressText.value = '0/${paths.length}';
      final fid = currentFolderId.value;
      if (fid != null) {
        addNovelToFolder(filePaths: paths, folderId: fid);
      } else {
        addNovel(filePaths: paths);
      }
      await loadNovels();
      if (detectionModel != null) {
        final imported = novels
            .where((n) => paths.contains(n.filePath))
            .toList();
        await _detectImportedNovels(
          imported,
          detectionModel,
          nodeId: null,
          ignoreTagCache: ignoreTagCache,
        );
        if (!isDetecting.value) scanStatusText.value = '计算章节信息...';
        await _computeChapterCountsForPaths(paths);
      } else {
        await _computeChapterCountsForPaths(paths);
        await _autoTagByPaths(paths);
      }
      showSnack('成功', '已添加 ${result.files.length} 本书籍');
    } catch (e) {
      showSnack('错误', '添加书籍失败: $e');
    } finally {
      if (started) {
        isScanning.value = false;
        if (!isDetecting.value) scanStatusText.value = '';
        scanProgressText.value = '';
      }
    }
  }

  Future<void> _scanRemoteFolder({
    required String folderPath,
    OllamaModelOption? detectionModel,
    bool preserveDirectoryStructure = true,
    bool ignoreTagCache = false,
  }) async {
    final node = nodeSettingsService.activeNode;
    if (node == null) throw StateError('远程节点不存在');
    isScanning.value = true;
    scanStatusText.value = '扫描节点目录...';
    try {
      final folderId = currentFolderId.value;
      final result = await nodeSettingsService.scanNodeNovelFolder(
        nodeId: node.id,
        folderPath: folderPath,
        targetFolderId: folderId == null
            ? null
            : getRemoteFolderRawId(folderId),
        preserveDirectoryStructure: preserveDirectoryStructure,
      );
      if (!_isCurrentNovelAiNode(node.id)) {
        throw StateError('节点已切换，扫描结果已忽略');
      }
      await refreshRemoteNovels();
      if (detectionModel != null) {
        final ids = (result['data']?['ids'] as List? ?? const [])
            .whereType<String>()
            .toSet();
        await _detectImportedNovels(
          remoteNovels
              .where((n) => ids.contains(getRemoteRawNovelId(n.id)))
              .toList(),
          detectionModel,
          nodeId: node.id,
          ignoreTagCache: ignoreTagCache,
        );
      }
      final found = result['data']?['imported'] ?? 0;
      showSnack('成功', '节点扫描完成，导入 $found 本书籍');
    } finally {
      isScanning.value = false;
      if (!isDetecting.value) scanStatusText.value = '';
    }
  }

  Future<void> _importRemoteFiles(
    List<String> paths, {
    OllamaModelOption? detectionModel,
    bool ignoreTagCache = false,
  }) async {
    final node = nodeSettingsService.activeNode;
    if (node == null) throw StateError('远程节点不存在');
    final folderId = currentFolderId.value;
    final targetFolderId = folderId == null
        ? null
        : getRemoteFolderRawId(folderId);
    isScanning.value = true;
    scanStatusText.value = '上传到节点...';
    scanProgressText.value = '0/${paths.length}';
    try {
      final uploaded = <String>[];
      // 落点由节点自报（旧值 '/' 会往节点机器根目录写文件）
      final destDir = await nodeSettingsService.nodeNovelUploadDir(
        nodeId: node.id,
      );
      for (var index = 0; index < paths.length; index++) {
        if (!_isCurrentNovelAiNode(node.id)) {
          throw StateError('节点已切换，上传已停止');
        }
        uploaded.add(
          await nodeSettingsService.uploadNovelToNode(
            nodeId: node.id,
            localPath: paths[index],
            destDir: destDir,
          ),
        );
        scanProgressText.value = '${index + 1}/${paths.length}';
      }
      scanStatusText.value = '导入节点书库...';
      final result = await nodeSettingsService.importNodeNovels(
        nodeId: node.id,
        filePaths: uploaded,
        targetFolderId: targetFolderId,
      );
      if (!_isCurrentNovelAiNode(node.id)) {
        throw StateError('节点已切换，导入结果已忽略');
      }
      await refreshRemoteNovels();
      if (detectionModel != null) {
        final ids = (result['data']?['ids'] as List? ?? const [])
            .whereType<String>()
            .toSet();
        await _detectImportedNovels(
          remoteNovels
              .where((n) => ids.contains(getRemoteRawNovelId(n.id)))
              .toList(),
          detectionModel,
          nodeId: node.id,
          ignoreTagCache: ignoreTagCache,
        );
      }
      showSnack('成功', '已导入 ${paths.length} 本书籍到节点');
    } finally {
      isScanning.value = false;
      if (!isDetecting.value) scanStatusText.value = '';
      scanProgressText.value = '';
    }
  }

  bool _isCurrentNovelAiNode(String? nodeId) {
    if (nodeId == null) return !nodeSettingsService.isRemoteMode;
    return nodeSettingsService.isRemoteMode &&
        nodeSettingsService.activeNodeId.value == nodeId;
  }

  Future<void> _detectImportedNovels(
    List<NovelMetadata> imported,
    OllamaModelOption model, {
    required String? nodeId,
    bool ignoreTagCache = false,
  }) async {
    if (imported.isEmpty) return;
    if (!_isCurrentNovelAiNode(nodeId)) {
      throw StateError('节点已切换，未启动 AI 解析');
    }
    if (nodeId != null && nodeId.isEmpty) {
      throw StateError('远程节点不存在');
    }
    final novelIds = <String>[];
    for (final novel in imported) {
      if (nodeId == null) {
        if (isRemoteNovel(novel.id)) throw StateError('远程书籍不能在本机创建任务');
        novelIds.add(novel.id);
      } else {
        final rawId = getRemoteRawNovelId(novel.id);
        if (rawId == null || getRemoteNodeId(novel.id) != nodeId) {
          throw StateError('书籍不属于当前远程节点');
        }
        novelIds.add(rawId);
      }
    }
    await _startNovelAiTask(
      novelIds: novelIds,
      model: model,
      nodeId: nodeId,
      ignoreTagCache: ignoreTagCache,
    );
  }

  Future<void> _startNovelAiTask({
    required List<String> novelIds,
    required OllamaModelOption model,
    required String? nodeId,
    bool ignoreTagCache = false,
  }) async {
    final generation = ++_novelAiTaskGeneration;
    _novelAiTaskPollTimer?.cancel();
    _novelAiTaskPollInFlight = false;
    if (!(_novelAiTaskCompletion?.isCompleted ?? true)) {
      _novelAiTaskCompletion?.complete();
    }
    final config = novelAiModelConfigJson(model);
    final NovelAiTaskSnapshot snapshot;
    try {
      snapshot = nodeId == null
          ? rust_api.createNovelAiTask(
              novelIds: novelIds,
              model: config,
              ignoreCache: ignoreTagCache,
            )
          : await nodeSettingsService.createNodeNovelAiTask(
              nodeId: nodeId,
              novelIds: novelIds,
              model: config,
              ignoreCache: ignoreTagCache,
            );
    } catch (_) {
      if (generation == _novelAiTaskGeneration && !isClosed) {
        await refreshNovelAiTasks();
      }
      rethrow;
    }
    if (generation != _novelAiTaskGeneration || isClosed) return;
    _novelAiTaskNodeId = nodeId;
    _novelAiTaskId = snapshot.id;
    _novelAiTaskCompletion = Completer<void>();
    await _applyNovelAiTaskSnapshot(snapshot);
    if (snapshot.isActive && generation == _novelAiTaskGeneration) {
      _novelAiTaskPollTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_pollNovelAiTask()),
      );
    }
  }

  Future<void> refreshNovelAiTasks() async {
    if (isClosed) return;
    final generation = ++_novelAiTaskGeneration;
    _novelAiTaskPollTimer?.cancel();
    _novelAiTaskPollInFlight = false;
    final nodeId = nodeSettingsService.isRemoteMode
        ? nodeSettingsService.activeNodeId.value
        : null;
    if (nodeId != null && nodeId.isEmpty) {
      _novelAiTaskNodeId = nodeId;
      _novelAiTaskId = null;
      activeNovelAiTask.value = null;
      isDetecting.value = false;
      isAiTaskPaused.value = false;
      detectionSampleCompleted.value = 0;
      detectionSampleTotal.value = 0;
      if (!isScanning.value) scanStatusText.value = '';
      if (!(_novelAiTaskCompletion?.isCompleted ?? true)) {
        _novelAiTaskCompletion?.complete();
      }
      return;
    }
    final nodeChanged = _novelAiTaskNodeId != nodeId;
    if (nodeChanged) _novelAiTaskListFailureCount = 0;
    _novelAiTaskNodeId = nodeId;
    if (nodeChanged) {
      _novelAiTaskId = null;
      activeNovelAiTask.value = null;
      isDetecting.value = false;
      isAiTaskPaused.value = false;
      detectionSampleCompleted.value = 0;
      detectionSampleTotal.value = 0;
      if (!(_novelAiTaskCompletion?.isCompleted ?? true)) {
        _novelAiTaskCompletion?.complete();
      }
    }
    try {
      final tasks = nodeId == null
          ? rust_api.listNovelAiTasks()
          : await nodeSettingsService.listNodeNovelAiTasks(nodeId: nodeId);
      if (generation != _novelAiTaskGeneration || isClosed) return;
      _novelAiTaskListFailureCount = 0;
      // 暂停的任务既不是终态也不会自己推进，但必须优先于历史任务展示出来，
      // 否则用户暂停后重进页面就找不到「继续」入口。
      final snapshot =
          tasks.where((task) => task.isActive).firstOrNull ??
          tasks.where((task) => task.isPaused).firstOrNull ??
          tasks.firstOrNull;
      _novelAiTaskId = snapshot?.id;
      if (snapshot == null) {
        activeNovelAiTask.value = null;
        isDetecting.value = false;
        isAiTaskPaused.value = false;
        detectionSampleCompleted.value = 0;
        detectionSampleTotal.value = 0;
        if (!isScanning.value) {
          scanStatusText.value = '';
          scanProgressText.value = '';
        }
        if (!(_novelAiTaskCompletion?.isCompleted ?? true)) {
          _novelAiTaskCompletion?.complete();
        }
        return;
      }
      if (snapshot.isActive && (_novelAiTaskCompletion?.isCompleted ?? true)) {
        _novelAiTaskCompletion = Completer<void>();
      }
      await _applyNovelAiTaskSnapshot(snapshot, notifyTerminal: false);
      if (snapshot.isActive && generation == _novelAiTaskGeneration) {
        _novelAiTaskPollTimer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => unawaited(_pollNovelAiTask()),
        );
      }
    } catch (error) {
      if (generation != _novelAiTaskGeneration || isClosed) return;
      _logger.log('[小说检测] 读取 AI 任务失败: $error');
      if (!isScanning.value) {
        scanStatusText.value = 'AI 任务进度暂时无法获取，正在重试';
      }
      final failure = ++_novelAiTaskListFailureCount;
      // 5、15、30、60 秒封顶；成功一次即清零，避免临时网络抖动后长期慢轮询。
      const delays = [5, 15, 30, 60];
      final seconds = delays[(failure - 1).clamp(0, delays.length - 1)];
      _novelAiTaskPollTimer = Timer(
        Duration(seconds: seconds),
        () => unawaited(refreshNovelAiTasks()),
      );
    }
  }

  Future<void> _pollNovelAiTask() async {
    if (_novelAiTaskPollInFlight || isClosed) return;
    final taskId = _novelAiTaskId;
    final nodeId = _novelAiTaskNodeId;
    if (taskId == null) return;
    final generation = _novelAiTaskGeneration;
    _novelAiTaskPollInFlight = true;
    try {
      final snapshot = nodeId == null
          ? rust_api.getNovelAiTask(taskId: taskId)
          : await nodeSettingsService.getNodeNovelAiTask(
              nodeId: nodeId,
              taskId: taskId,
            );
      if (generation != _novelAiTaskGeneration || isClosed) return;
      await _applyNovelAiTaskSnapshot(snapshot);
    } catch (error) {
      if (generation != _novelAiTaskGeneration || isClosed) return;
      _logger.log('[小说检测] 轮询 AI 任务失败: $error');
      if (!isScanning.value) {
        scanStatusText.value = 'AI 任务进度暂时无法获取，正在重试';
      }
    } finally {
      if (generation == _novelAiTaskGeneration) {
        _novelAiTaskPollInFlight = false;
      }
    }
  }

  Future<void> _applyNovelAiTaskSnapshot(
    NovelAiTaskSnapshot snapshot, {
    bool notifyTerminal = true,
  }) async {
    final generation = _novelAiTaskGeneration;
    final completion = _novelAiTaskCompletion;
    activeNovelAiTask.value = snapshot;
    detectionTotal.value = snapshot.totalBooks;
    detectionCompleted.value = snapshot.completedBooks;
    detectionFailed.value = snapshot.failedBooks;
    detectionSampleTotal.value = snapshot.totalSamples;
    detectionSampleCompleted.value = snapshot.completedSamples;
    isDetecting.value = snapshot.isActive;
    isAiTaskPaused.value = snapshot.isPaused;
    if (snapshot.isActive) {
      scanStatusText.value = snapshot.currentTitle.isEmpty
          ? 'AI 正在解析'
          : 'AI 正在解析：${snapshot.currentTitle}';
      scanProgressText.value =
          '${snapshot.completedBooks}/${snapshot.totalBooks} 本 · 样本 ${snapshot.completedSamples}/${snapshot.totalSamples}';
      return;
    }
    if (snapshot.isPaused) {
      _novelAiTaskPollTimer?.cancel();
      _novelAiTaskPollInFlight = false;
      if (!isScanning.value) {
        scanStatusText.value = 'AI 解析已暂停';
        scanProgressText.value =
            '${snapshot.completedBooks}/${snapshot.totalBooks} 本 · 样本 ${snapshot.completedSamples}/${snapshot.totalSamples}';
      }
      return;
    }
    _novelAiTaskPollTimer?.cancel();
    _novelAiTaskPollInFlight = false;
    if (!isScanning.value) {
      if (!isDetecting.value) scanStatusText.value = '';
      scanProgressText.value = '';
    }
    try {
      if (nodeSettingsService.isRemoteMode) {
        await refreshRemoteNovels();
      } else {
        await loadNovels();
      }
    } catch (error) {
      _logger.log('[小说检测] 任务完成后刷新书库失败: $error');
    }
    if (generation != _novelAiTaskGeneration || isClosed) return;
    if (notifyTerminal && !_notifiedNovelAiTasks.contains(snapshot.id)) {
      _notifiedNovelAiTasks.add(snapshot.id);
      if (snapshot.status == 'succeeded') {
        showSnack('检测完成', '已为 ${snapshot.totalBooks} 本书籍生成类型标签');
      } else {
        showSnack(
          '检测部分失败',
          '成功 ${snapshot.completedBooks} 本，失败 ${snapshot.failedBooks} 本；失败书籍保留原标签',
        );
      }
    }
    if (identical(completion, _novelAiTaskCompletion) &&
        !(completion?.isCompleted ?? true)) {
      completion?.complete();
    }
  }

  /// 暂停当前 AI 解析任务；正在处理的样本会在下一个检查点停下。
  Future<void> pauseActiveNovelAiTask() async {
    final task = activeNovelAiTask.value;
    if (task == null || !task.isActive) return;
    final nodeId = _novelAiTaskNodeId;
    final generation = ++_novelAiTaskGeneration;
    _novelAiTaskPollTimer?.cancel();
    _novelAiTaskPollInFlight = false;
    try {
      final snapshot = nodeId == null
          ? rust_api.pauseNovelAiTask(taskId: task.id)
          : await nodeSettingsService.pauseNodeNovelAiTask(
              nodeId: nodeId,
              taskId: task.id,
            );
      if (generation != _novelAiTaskGeneration || isClosed) return;
      await _applyNovelAiTaskSnapshot(snapshot, notifyTerminal: false);
    } catch (error) {
      _logger.log('[小说检测] 暂停 AI 任务失败: $error');
      if (generation == _novelAiTaskGeneration && !isClosed) {
        unawaited(refreshNovelAiTasks());
        showSnack('暂停失败', '$error');
      }
    }
  }

  /// 继续已暂停的 AI 解析任务。
  Future<void> resumeActiveNovelAiTask() async {
    final task = activeNovelAiTask.value;
    if (task == null || !task.isPaused) return;
    final nodeId = _novelAiTaskNodeId;
    final generation = ++_novelAiTaskGeneration;
    _novelAiTaskPollTimer?.cancel();
    _novelAiTaskPollInFlight = false;
    try {
      final snapshot = nodeId == null
          ? rust_api.resumeNovelAiTask(taskId: task.id)
          : await nodeSettingsService.resumeNodeNovelAiTask(
              nodeId: nodeId,
              taskId: task.id,
            );
      if (generation != _novelAiTaskGeneration || isClosed) return;
      if (snapshot.isActive && (_novelAiTaskCompletion?.isCompleted ?? true)) {
        _novelAiTaskCompletion = Completer<void>();
      }
      await _applyNovelAiTaskSnapshot(snapshot);
      if (snapshot.isActive && generation == _novelAiTaskGeneration) {
        _novelAiTaskPollTimer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => unawaited(_pollNovelAiTask()),
        );
      }
    } catch (error) {
      _logger.log('[小说检测] 继续 AI 任务失败: $error');
      if (generation == _novelAiTaskGeneration && !isClosed) {
        unawaited(refreshNovelAiTasks());
        showSnack('继续失败', '$error');
      }
    }
  }

  Future<void> debugWaitNovelAiTask() async {
    await _novelAiTaskCompletion?.future;
  }

  /// 删除书籍
  Future<void> deleteNovel(String novelId) async {
    try {
      if (isRemoteNovel(novelId)) {
        final nodeId = getRemoteNodeId(novelId);
        final rawId = getRemoteRawNovelId(novelId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.deleteNodeNovel(
          nodeId: nodeId,
          novelId: rawId,
        );
        await refreshRemoteNovels();
        showSnack('成功', '已删除远程书籍');
        return;
      }

      removeNovel(novelId: novelId);
      novels.removeWhere((n) => n.id == novelId);
      chapterCountMap.remove(novelId);
      await saveChapterCounts();
      showSnack('成功', '已删除书籍');
    } catch (e) {
      showSnack('错误', '删除失败: $e');
    }
  }

  /// 清空所有书籍（由界面层完成二次确认后调用）
  ///
  /// [clearAiCache] 对应弹窗里的勾选项：不勾选时保留 AI 标签缓存，
  /// 重新导入同一份文件按内容 MD5 直接复用已解析的标签，不再重复打模型。
  Future<void> clearAllNovelsAction({required bool clearAiCache}) async {
    try {
      isClearingNovels.value = true;
      if (nodeSettingsService.isRemoteMode) {
        // 远程模式只清节点，绝不静默回退本机
        final nodeId = nodeSettingsService.activeNodeId.value;
        if (nodeId.isEmpty) {
          throw StateError('未选择远程节点，已取消清空');
        }
        await nodeSettingsService.clearNodeNovels(
          nodeId: nodeId,
          clearAiCache: clearAiCache,
        );
        await refreshRemoteNovels();
      } else {
        clearAllNovels(clearAiCache: clearAiCache);
        await Future.delayed(const Duration(milliseconds: 100));
        await loadData();
      }
      chapterCountMap.clear();
      await saveChapterCounts();
      showSnack('成功', '已清空所有书籍');
    } catch (e) {
      showSnack('错误', '清空失败: $e');
    } finally {
      isClearingNovels.value = false;
    }
  }

  /// 将书籍移动到指定文件夹（folderId 为 null 时移回根目录）
  Future<void> moveNovelToFolder(String novelId, String? folderId) async {
    try {
      if (isRemoteNovel(novelId)) {
        final nodeId = getRemoteNodeId(novelId);
        final rawId = getRemoteRawNovelId(novelId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.moveNodeNovelToFolder(
          nodeId: nodeId,
          novelId: rawId,
          folderId: folderId,
        );
        await refreshRemoteNovels();
        return;
      }
      rust_api.moveNovelToFolder(novelId: novelId, folderId: folderId);
      await loadNovels();
    } catch (e) {
      showSnack('错误', '移动书籍失败: $e');
    }
  }

  /// 重命名书籍
  Future<void> renameNovel(String novelId, String title) async {
    if (title.isEmpty) return;
    try {
      if (isRemoteNovel(novelId)) {
        final nodeId = getRemoteNodeId(novelId);
        final rawId = getRemoteRawNovelId(novelId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.updateNodeNovelInfo(
          nodeId: nodeId,
          novelId: rawId,
          title: title,
        );
        await refreshRemoteNovels();
        return;
      }

      rust_api.renameNovel(novelId: novelId, title: title);
      await loadNovels();
    } catch (e) {
      showSnack('错误', '重命名失败: $e');
    }
  }

  /// 复制一本书并替换收藏标记（NovelMetadata 不可变，只能整份重建）
  NovelMetadata _novelWithFavorite(NovelMetadata novel, bool isFavorite) {
    return NovelMetadata(
      id: novel.id,
      title: novel.title,
      author: novel.author,
      filePath: novel.filePath,
      format: novel.format,
      fileSize: novel.fileSize,
      modifiedAt: novel.modifiedAt,
      addedAt: novel.addedAt,
      progress: novel.progress,
      lastReadAt: novel.lastReadAt,
      coverPath: novel.coverPath,
      folderId: novel.folderId,
      customOrder: novel.customOrder,
      isFavorite: isFavorite,
      tags: novel.tags,
      notes: novel.notes,
    );
  }

  /// 把远程书在列表里的收藏标记改回 [isFavorite]（刷新后按下标重新定位）
  void _restoreRemoteFavorite(String novelId, bool isFavorite) {
    final index = remoteNovels.indexWhere((n) => n.id == novelId);
    if (index < 0) return;
    if (remoteNovels[index].isFavorite == isFavorite) return;
    remoteNovels[index] = _novelWithFavorite(remoteNovels[index], isFavorite);
  }

  /// 切换书籍收藏状态
  Future<void> toggleFavorite(String novelId) async {
    if (isRemoteNovel(novelId)) {
      // 远程收藏不能等「节点往返 + 整轮书库刷新」回来再翻图标：NAS 上这两步
      // 往往是秒级，用户点完看不到任何变化就会以为按钮坏了（本 bug 的现场）。
      // 先本地乐观更新，让图标立刻响应；节点写失败或被节点静默忽略时再回滚。
      final nodeId = getRemoteNodeId(novelId);
      final rawId = getRemoteRawNovelId(novelId);
      final index = remoteNovels.indexWhere((n) => n.id == novelId);
      if (nodeId == null || rawId == null || index < 0) {
        showSnack('错误', '收藏操作失败: 远程节点映射不存在');
        return;
      }
      final previous = remoteNovels[index].isFavorite;
      final next = !previous;
      remoteNovels[index] = _novelWithFavorite(remoteNovels[index], next);
      try {
        await nodeSettingsService.setNodeNovelFavorite(
          nodeId: nodeId,
          novelId: rawId,
          isFavorite: next,
        );
        await refreshRemoteNovels();
        // 回查节点真实值：旧节点/降级链路可能回 success 却没落库，不能报假成功
        final persisted = remoteNovels
            .firstWhereOrNull((n) => n.id == novelId)
            ?.isFavorite;
        if (persisted != null && persisted != next) {
          _restoreRemoteFavorite(novelId, previous);
          showSnack('错误', '收藏未生效：节点没有保存这次修改');
          return;
        }
        showSnack('成功', next ? '已添加到收藏' : '已取消收藏');
      } catch (e) {
        _restoreRemoteFavorite(novelId, previous);
        showSnack('错误', '收藏操作失败: $e');
      }
      return;
    }

    try {
      final novel = novels.firstWhereOrNull((n) => n.id == novelId);
      if (novel == null) return;
      rust_api.setNovelFavorite(
        novelId: novelId,
        isFavorite: !novel.isFavorite,
      );
      await loadNovels();
    } catch (e) {
      showSnack('错误', '收藏操作失败: $e');
    }
  }

  // ─────────────────────────────────────────
  // 书籍元数据操作
  // ─────────────────────────────────────────

  /// 更新书籍封面（会压缩图片，异步执行避免 UI 阻塞）
  Future<void> updateNovelCover(String novelId, String imagePath) async {
    try {
      if (isRemoteNovel(novelId)) {
        final nodeId = getRemoteNodeId(novelId);
        final rawId = getRemoteRawNovelId(novelId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.updateNodeNovelCover(
          nodeId: nodeId,
          novelId: rawId,
          imagePath: imagePath,
        );
        await refreshRemoteNovels();
        return;
      }

      // 主动清除旧封面缓存，避免 Flutter 返回旧图
      final oldCover = novels
          .firstWhereOrNull((n) => n.id == novelId)
          ?.coverPath;
      if (oldCover != null) {
        try {
          FileImage(File(oldCover)).evict();
        } catch (_) {}
      }
      await rust_api.updateNovelCover(novelId: novelId, imagePath: imagePath);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await loadNovels();
    } catch (e) {
      showSnack('错误', '更新封面失败: $e');
    }
  }

  /// 批量更新书籍信息（标题、作者、备注、标签）
  Future<void> updateNovelInfo({
    required String novelId,
    String? title,
    String? author,
    String? notes,
    List<String>? tags,
  }) async {
    try {
      if (isRemoteNovel(novelId)) {
        final nodeId = getRemoteNodeId(novelId);
        final rawId = getRemoteRawNovelId(novelId);
        if (nodeId == null || rawId == null) {
          throw StateError('远程节点映射不存在');
        }
        await nodeSettingsService.updateNodeNovelInfo(
          nodeId: nodeId,
          novelId: rawId,
          title: title,
          author: author,
          notes: notes,
          tags: tags,
        );
        await refreshRemoteNovels();
        return;
      }

      rust_api.updateNovelInfo(
        novelId: novelId,
        title: title,
        author: author,
        notes: notes,
        tags: tags,
      );
      await loadNovels();
    } catch (e) {
      showSnack('错误', '更新书籍信息失败: $e');
    }
  }

  // ─────────────────────────────────────────
  // 外部拖拽文件导入
  // ─────────────────────────────────────────

  /// 从外部拖入文件或文件夹；文件直接导入，文件夹按原目录结构扫描。
  /// 如果当前在文件夹内，自动关联到该文件夹。
  Future<void> addDroppedFiles(List<String> filePaths) async {
    final directories = <String>[];
    final supported = <String>[];
    for (final path in filePaths) {
      if (Directory(path).existsSync()) {
        directories.add(path);
        continue;
      }
      final lower = path.toLowerCase();
      if (kNovelSupportedExtensions.any((e) => lower.endsWith('.$e'))) {
        supported.add(path);
      }
    }
    if (directories.isEmpty && supported.isEmpty) return;
    try {
      if (nodeSettingsService.isRemoteMode) {
        if (supported.isNotEmpty) {
          await _importRemoteFiles(supported);
        }
        if (directories.isNotEmpty) {
          showSnack('提示', '远程节点模式请使用「扫描文件夹」选择节点目录');
        }
        return;
      }
      if (supported.isNotEmpty) {
        final fid = currentFolderId.value;
        if (fid != null) {
          addNovelToFolder(filePaths: supported, folderId: fid);
        } else {
          addNovel(filePaths: supported);
        }
        await loadNovels();
        await _computeChapterCountsForPaths(supported);
        await _autoTagByPaths(supported);
        showSnack('导入成功', '已导入 ${supported.length} 本书籍');
      }
      for (final directory in directories) {
        await scanFolder(localFolderPath: directory);
      }
    } catch (e) {
      showSnack('错误', '导入失败: $e');
    }
  }

  /// 把一本书拖入【返回】时调用，将其移至当前文件夹的上一级
  Future<void> moveNovelToParentFolder(String novelId) async {
    final parentId = folders
        .firstWhereOrNull((f) => f.id == currentFolderId.value)
        ?.parentId;
    await moveNovelToFolder(novelId, parentId);
  }
  // ─────────────────────────────────────────
  // 关键词规则管理（导入自动打标签）
  // ─────────────────────────────────────────

  /// 关键词规则欲存文件路径
  String get _keywordRulesFilePath {
    final appData =
        Platform.environment['APPDATA'] ?? Platform.environment['HOME'];
    final base = appData != null
        ? '$appData${Platform.pathSeparator}slimeworks'
        : Directory.systemTemp.path;
    return '$base${Platform.pathSeparator}keyword_rules.json';
  }

  /// 加载关键词规则（从 JSON 文件）
  Future<void> loadKeywordRules() async {
    try {
      final file = File(_keywordRulesFilePath);
      if (!file.existsSync()) return;
      final raw = await file.readAsString();
      final list = jsonDecode(raw) as List<dynamic>;
      keywordRules.value = list
          .whereType<Map<String, dynamic>>()
          .map((m) => Map<String, String>.from(m))
          .toList();
      _logger.log(
        '[KeywordRules] loaded ${keywordRules.length} rules from $_keywordRulesFilePath',
      );
    } catch (e) {
      if (kDebugMode) _logger.error('[关键词规则] 加载失败: $e');
    }
  }

  /// 保存关键词规则到 JSON 文件
  Future<void> saveKeywordRules() async {
    try {
      final file = File(_keywordRulesFilePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode(keywordRules.toList()),
        encoding: const Utf8Codec(),
      );
    } catch (e) {
      if (kDebugMode) _logger.error('[关键词规则] 保存失败: $e');
    }
  }

  /// 添加一条关键词规则并保存
  Future<void> addKeywordRule(String keyword, String tag) async {
    if (keyword.trim().isEmpty) return;
    final k = keyword.trim();
    final t = tag.trim().isEmpty ? k : tag.trim();
    // 去重
    if (keywordRules.any((r) => r['keyword'] == k && r['tag'] == t)) return;
    keywordRules.add({'keyword': k, 'tag': t});
    await saveKeywordRules();
  }

  /// 按索引删除关键词规则并保存
  Future<void> removeKeywordRule(int index) async {
    if (index < 0 || index >= keywordRules.length) return;
    keywordRules.removeAt(index);
    await saveKeywordRules();
  }

  /// 对指定书籍应用关键词规则，匹配的关键词自动添加对应 tag
  Future<void> applyKeywordRulesToNovel(String novelId, String filePath) async {
    if (keywordRules.isEmpty) return;
    _logger.log(
      '[KeywordRules] apply to novel $novelId, rules=${keywordRules.length}, file=$filePath',
    );
    final currentNovel = novels.firstWhereOrNull((n) => n.id == novelId);
    if (currentNovel == null) return;
    final matchedTags = <String>{...currentNovel.tags};
    for (final rule in keywordRules) {
      final keyword = rule['keyword'] ?? '';
      final tag = rule['tag'] ?? keyword;
      if (keyword.isEmpty || tag.isEmpty) continue;
      try {
        _logger.log(
          '[KeywordRules] checking keyword="$keyword" -> tag="$tag" for novel=$novelId',
        );
        final matches = await searchInNovel(
          filePath: filePath,
          keyword: keyword,
        );
        _logger.log(
          '[KeywordRules] search returned ${matches.length} matches for keyword="$keyword"',
        );
        if (matches.isNotEmpty) {
          matchedTags.add(tag);
        }
      } catch (e) {
        _logger.log(
          '[KeywordRules] searchInNovel error for keyword="$keyword" novel=$novelId: $e',
        );
      }
    }
    // 仅在有新 tag 时才更新
    if (matchedTags.length > currentNovel.tags.length) {
      _logger.log(
        '[KeywordRules] updating tags for $novelId -> ${matchedTags.toList()}',
      );
      rust_api.updateNovelTags(novelId: novelId, tags: matchedTags.toList());
    }
  }

  /// 对当前库中所有书籍批量应用关键词规则（冘倒挂载）
  Future<void> applyKeywordRulesToAll() async {
    await loadKeywordRules();
    if (keywordRules.isEmpty) {
      showSnack('提示', '请先添加关键词规则');
      return;
    }
    try {
      isScanning.value = true;
      keywordApplyCompleted.value = 0;
      keywordApplyTotal.value = novels.length;

      final rules = keywordRules
          .map(
            (rule) => rust_api.KeywordRuleInput(
              keyword: (rule['keyword'] ?? '').trim(),
              tag:
                  ((rule['tag'] ?? '').trim().isEmpty
                          ? (rule['keyword'] ?? '')
                          : rule['tag'] ?? '')
                      .trim(),
            ),
          )
          .where((r) => r.keyword.isNotEmpty && r.tag.isNotEmpty)
          .toList();

      if (rules.isEmpty) {
        showSnack('提示', '规则为空，请先添加有效关键词规则');
        return;
      }

      BigInt start = BigInt.zero;
      BigInt total = BigInt.zero;
      int updated = 0;

      final BigInt batchSize = BigInt.from(24);
      while (true) {
        final batch = await rust_api.applyKeywordRulesToAllNovelsBatch(
          rules: rules,
          start: start,
          batchSize: batchSize,
        );
        total = batch.total;
        updated += batch.updated.toInt();
        keywordApplyTotal.value = total.toInt();
        keywordApplyCompleted.value = batch.completed.toInt();

        if (batch.isFinished || batch.completed >= total) {
          break;
        }

        start = batch.completed;
      }

      await loadNovels();
      showSnack(
        '完成',
        '已处理 ${keywordApplyCompleted.value}/${keywordApplyTotal.value} 本书籍，更新 $updated 本',
      );
    } catch (e) {
      showSnack('错误', '批量打标失败: $e');
    } finally {
      keywordApplyCompleted.value = 0;
      keywordApplyTotal.value = 0;
      isScanning.value = false;
    }
  }

  /// 导入后对指定路径对应的新书籍追港应用关键词规则
  Future<void> _autoTagByPaths(List<String> filePaths) async {
    if (keywordRules.isEmpty) {
      _logger.log('[KeywordRules] no rules to apply, skip auto-tag');
      return;
    }
    _logger.log(
      '[KeywordRules] auto-tagging paths: ${filePaths.length}, rules=${keywordRules.length}',
    );
    for (final path in filePaths) {
      final novel = novels.firstWhereOrNull(
        (n) =>
            n.filePath == path ||
            n.filePath.replaceAll('\\', '/') == path.replaceAll('\\', '/'),
      );
      if (novel == null) continue;
      await applyKeywordRulesToNovel(novel.id, novel.filePath);
    }
    await loadNovels();
  }
}
