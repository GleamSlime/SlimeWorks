import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/novel_import_task_adapter.dart';
import 'package:slime_works/core/services/time_consumption_test.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_alert_policy.dart';
import 'package:slime_works/core/services/node/node_log_reporter.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/node/novel_search_node_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/services/novel_detection_service.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/pages/collection/library/components/library_item.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as rust_api;
import 'package:slime_works/mock/seams/novel_search_seam.dart';
import 'package:slime_works/view_models/novel_library_folder_cover_mixin.dart';

part 'novel_library_viewmodel_novel.dart';
part 'novel_library_viewmodel_actions.dart';
part 'novel_library_search_filters.dart';
part 'novel_library_vm_load_state.dart';
part 'novel_library_chapter_counts.dart';
part 'novel_library_recent_reading.dart';

const Loggers _logger = Loggers(name: '书库');

/// 书籍导入支持的扩展名（与 Rust NovelFormat::from_extension 保持一致）
const List<String> kNovelSupportedExtensions = ['txt', 'epub', 'docx', 'pdf'];

/// 远程格式字符串 → 枚举：节点回传的是 Rust `NovelFormat::as_str()`，
/// 只认 epub/txt 会把 docx/pdf 静默标成 TXT，卡片徽标和后续分支都会错。
NovelFormat _parseNovelFormat(Object? raw) {
  switch (raw?.toString().toLowerCase()) {
    case 'epub':
      return NovelFormat.epub;
    case 'docx':
      return NovelFormat.docx;
    case 'pdf':
      return NovelFormat.pdf;
    default:
      return NovelFormat.txt;
  }
}

/// 后台封面存在性检查的 isolate 入口（顶层函数）。
/// ★ 闭包必须只捕获可发送的参数：捕获 VM 实例（哪怕只在 catch 里用 _logger）
/// 会让 Isolate.run 报 object is unsendable。
Map<String, bool> _checkCoverFilesExist(Set<String> paths) {
  final map = <String, bool>{};
  for (final p in paths) {
    try {
      map[p] = File(p).existsSync();
    } catch (_) {
      map[p] = false;
    }
  }
  return map;
}

/// 文件夹封面候选缓存条目：只保留前 N 个候选；`complete` 表示整棵子树已扫完。
class _FolderCoverCandidates {
  const _FolderCoverCandidates(this.paths, {required this.complete});

  final List<String> paths;
  final bool complete;
}

/// 书库 ViewModel
class NovelLibraryViewModel extends BaseViewModel
    with
        _NovelLibraryLoadErrors,
        _NovelRecentReadingMixin,
        NovelFolderCoverCacheMixin {
  @override
  final NodeSettingsService nodeSettingsService = getIt<NodeSettingsService>();
  Worker? _nodeMutationWorker;

  /// mutation tick 整轮重拉的防抖窗口：一次导入/批量操作会连发多个 tick，
  /// 2s 内的变更合并成一次刷新，避免 N 个事件 × N 个节点的整轮重付。
  static const _remoteRefreshDebounce = Duration(seconds: 2);
  Timer? _remoteRefreshDebounceTimer;

  /// 首页派生数据版本：书籍/收藏/最近阅读变更时才重算重数据，
  /// 避免无关 Rx 刷新触发首页每次重扫全库。
  final RxInt libraryHomeRevision = 0.obs;

  /// 远程书架刷新的代际号：并发刷新时旧一轮的结果不得覆盖新一轮。
  int _remoteRefreshGeneration = 0;

  /// 远程书籍缓存：key = `nodeId\u0001folderId`（空串表示根目录直属书籍）。
  /// 初始只拉根目录，进入远程文件夹时再按需拉取该文件夹的子列表。
  final Map<String, List<Map<String, dynamic>>> _remoteScopePayloads = {};

  /// 旧节点忽略 folder_id 仍返回全量的节点：保留历史全量行为，不再重复按夹拉取。
  final Set<String> _remoteLegacyFullNodes = {};

  /// 正在拉取的远程文件夹范围，避免重复点击重复请求。
  final Set<String> _remoteScopeLoadingKeys = {};

  /// 首屏后台远程刷新的在途句柄（不阻塞 onInitAsync，测试可显式等待）。
  Future<void>? _backgroundRemoteRefresh;

  // 书库 数据
  @override
  final novels = <NovelMetadata>[].obs;
  @override
  final remoteNovels = <NovelMetadata>[].obs;

  /// 最近一次远程取书失败的原因；空串表示没有错误。
  ///
  /// 之前这里失败只 `_logger.log(...)`，界面拿不到任何信息：节点离线 /
  /// 地址填错 / 授权码不对，用户看到的都只是「书库是空的」，
  /// 完全分不清是「节点上真没书」还是「根本没连上」。
  final RxString remoteErrorMessage = ''.obs;

  /// 对界面可见的远程节点错误；本机模式下过滤节点断开类提示。
  String get visibleRemoteErrorMessage => NodeAlertPolicy.filterStatusMessage(
    nodeSettingsService,
    remoteErrorMessage.value,
  );

  final isScanning = false.obs;
  final isDetecting = false.obs;

  /// AI 任务被用户暂停：仍占用横幅展示与完成进度，等待「继续」。
  final isAiTaskPaused = false.obs;
  final detectionCompleted = 0.obs;
  final detectionTotal = 0.obs;
  final detectionFailed = 0.obs;
  final detectionSampleCompleted = 0.obs;
  final detectionSampleTotal = 0.obs;
  final scanStatusText = ''.obs;
  final scanProgressText = ''.obs;
  final activeNovelAiTask = Rxn<NovelAiTaskSnapshot>();
  Timer? _novelAiTaskPollTimer;
  Worker? _activeNodeWorker;
  Completer<void>? _novelAiTaskCompletion;
  String? _novelAiTaskNodeId;
  String? _novelAiTaskId;
  int _novelAiTaskGeneration = 0;
  bool _novelAiTaskPollInFlight = false;
  bool _pageVisible = true;
  bool _resumeNovelAiTaskPollOnVisible = false;

  /// 全量 AI 任务列表拉取失败后的退避次数。
  /// 该响应可能有十余 MB，不能在节点不支持时每 3 秒重试一次。
  int _novelAiTaskListFailureCount = 0;
  final _notifiedNovelAiTasks = <String>{};
  final searchQuery = ''.obs;
  final searchByContent = false.obs;
  final isSearching = false.obs;
  final isCancelling = false.obs;
  final searchProgress = 0.0.obs;
  final searchTotal = 0.obs;
  final searchCompleted = 0.obs;
  final contentSearchResults = <NovelMetadata>[].obs;
  // 侧车索引每会话只请求构建一次，避免每次搜索都触发节点写状态
  bool _localSearchIndexEnsured = false;
  final Set<String> _searchIndexEnsuredNodes = <String>{};
  final isLibrarySearchActive = false.obs;
  final librarySearchHistory = <String>[].obs;
  final selectedLibrarySearchId = RxnString();
  final isClearingNovels = false.obs;

  // 文件夹数据
  @override
  final folders = <NovelFolder>[].obs;

  /// 当前文件夹 ID，null = 根目录
  final currentFolderId = RxnString();

  /// 保存的滚动位置
  final savedScrollOffset = 0.0.obs;

  // 分页相关
  final displayedItemCount = 100.obs; // 当前显示的项目数量
  final itemsPerPage = 50; // 每次加载更多的数量

  // 选择相关
  final selectedIds = <String>{}.obs;
  final isSelecting = false.obs;

  // 搜索取消标志
  bool searchCancelled = false;

  // Tag 过滤
  final selectedFilterTags = <String>[].obs;

  // 搜索结果页筛选：格式、分类（文件夹/类型）与标签，与关键词组合生效
  final searchResultFormats = <String>[].obs;
  final searchResultCategories = <String>[].obs;
  final searchResultTags = <String>[].obs;

  // 收藏筛选
  final showFavoritesOnly = false.obs;

  // 关键词规则
  final keywordRules = <Map<String, String>>[].obs;
  final keywordApplyCompleted = 0.obs;
  final keywordApplyTotal = 0.obs;

  // 章节数量缓存（novelId -> chapterCount）
  final chapterCountMap = <String, int>{}.obs;

  /// 远程章节数补齐是否在跑：刷新/导入可能并发触发，只允许一轮在途
  bool _remoteChapterCountsInFlight = false;

  /// 本机章节数补齐是否在跑：同一时间只允许一轮，翻页触发的重复调用直接跳过
  bool _localChapterCountsInFlight = false;

  // 远程节点映射
  @override
  final remoteNovelNodeId = <String, String>{}.obs;
  @override
  final remoteNovelNodeName = <String, String>{}.obs;
  @override
  final remoteNovelRawId = <String, String>{}.obs;
  final remoteFolderDisplayNames = <String, String>{}.obs;

  /// 节点侧小说文件夹原始行：合成 id → 节点返回的 JSON（含 name/order/parent_id）。
  ///
  /// 用途：新建的空文件夹没有任何书，靠 remoteNovels 反推永远看不见它；
  /// 这份列表让「文件夹」成为独立于书籍的一等卡片来源。
  /// 旧节点没有 `list_novel_folders` 时保持空表，退回归结到书籍反推。
  /// ★ 用 RxMap 而非普通 Map：它是 filteredItems 的输入之一，
  ///   普通 Map 变化不会通知 Obx，「新建空文件夹后列表不刷新」就是这么来的。
  @override
  final remoteFolderRows = <String, Map<String, dynamic>>{}.obs;

  // 排序相关
  final sortField = 'addedAt'.obs; // 'addedAt', 'title', 'fileSize'
  final sortAscending = false.obs; // true=升序, false=降序

  /// 当前文件夹名称
  String get currentFolderName {
    final fid = currentFolderId.value;
    if (fid == null) return '';
    if (fid.startsWith('remote-folder:')) {
      return remoteFolderDisplayNames[fid] ?? '';
    }
    return folders.firstWhereOrNull((f) => f.id == fid)?.name ?? '';
  }

  /// 获取文件夹封面（返回该文件夹内第一本有封面的epub或txt书籍的封面路径）
  ///
  /// 纯读派生缓存：build 期间零 IO。存在性检查在后台批量完成后经
  /// coverCheckEpoch 通知刷新；缓存未命中时按「未证实丢失」先展示（占位闪一下可接受）。
  String? getFolderCover(String folderId) {
    final candidates = _folderCoverCandidates(folderId);
    for (final path in candidates) {
      if (_isCoverConfirmedMissing(path)) continue;
      return path;
    }
    return null;
  }

  /// 获取文件夹前6本书的封面列表（用于6宫格显示）
  ///
  /// 与 getFolderCover 同一口径：候选来自派生缓存，存在性只读后台检查结果。
  List<String> getFolderCovers(String folderId, {int maxCount = 6}) {
    final candidates = _folderCoverCandidates(folderId, limit: maxCount * 3);
    final covers = <String>[];
    for (final path in candidates) {
      if (covers.length >= maxCount) break;
      if (_isCoverConfirmedMissing(path)) continue;
      covers.add(path);
    }
    return covers;
  }

  /// 文件夹书量（含全部子孙夹）——无筛选时 O(1) 读派生缓存
  ///
  /// 只放子夹的父夹此前恒显示「0 本」，看不出下面有书；封面预览同口径。
  /// 进入文件夹后的列表仍只显示直属书籍 + 子夹，不跟着合并。
  /// ★ 标签筛选生效时只统计命中标签的书籍，卡片数字与列表口径保持一致。
  int getFolderNovelCount(String folderId) {
    _ensureFolderBooksCache();
    final filterTags = _activeFilterTags;
    if (filterTags.isNotEmpty) {
      return _filteredFolderBooks(folderId, filterTags).length;
    }
    var count = 0;
    for (final id in _folderScopeIds(folderId)) {
      count += _folderBooksCache[id]?.length ?? 0;
    }
    // 远程文件夹懒加载子列表后仍可能有未加载的子孙夹，用节点汇总的子树书量兜底。
    if (filterTags.isEmpty && isRemoteFolderId(folderId)) {
      final remoteCount = remoteFolderRows[folderId]?['novel_count'];
      int? parsed;
      if (remoteCount is num) parsed = remoteCount.toInt();
      if (remoteCount is String) parsed = int.tryParse(remoteCount);
      if (parsed != null && parsed > count) return parsed;
    }
    return count;
  }

  /// 当前标签筛选集合（空集表示不筛选）
  Set<String> get _activeFilterTags => selectedFilterTags.toSet();

  bool _bookMatchesFilterTags(NovelMetadata book, Set<String> filterTags) =>
      filterTags.isEmpty || book.tags.any(filterTags.contains);

  /// 标签筛选缓存键：folderId + 排序后的标签集合
  String _filterCacheKey(String folderId, Set<String> filterTags) {
    final tags = filterTags.toList()..sort();
    return '$folderId\u0001${tags.join('\u0001')}';
  }

  /// 文件夹子树内命中当前标签筛选的书籍。
  ///
  /// 文件夹卡片（计数/封面）与根层文件夹可见性共用这一口径：
  /// 夹里有命中书籍就保留，否则整张卡隐藏；筛选只剔除不匹配的书。
  List<NovelMetadata> _filteredFolderBooks(
    String folderId,
    Set<String> filterTags,
  ) {
    _ensureFolderBooksCache();
    final key = _filterCacheKey(folderId, filterTags);
    final cached = _filteredFolderBooksCache[key];
    if (cached != null) return cached;
    final result = <NovelMetadata>[];
    for (final id in _folderScopeIds(folderId)) {
      for (final book in _folderBooksCache[id] ?? const <NovelMetadata>[]) {
        if (_bookMatchesFilterTags(book, filterTags)) result.add(book);
      }
    }
    _filteredFolderBooksCache[key] = result;
    return result;
  }

  bool _folderHasFilteredBooks(String folderId, Set<String> filterTags) =>
      _filteredFolderBooks(folderId, filterTags).isNotEmpty;

  /// 卡片最多需要的封面候选数（6 格 × 3 倍冗余，用于跳过丢失封面）
  static const int _folderCoverCandidateLimit = 18;

  /// 文件夹封面候选（未做存在性过滤）：来自派生缓存的书籍列表，
  /// 保留书籍顺序、跳过空封面字段；data URI 与 http(s) URL 不做本地存在性检查。
  ///
  /// 按夹缓存前 [limit] 个候选，重复 build（悬停/父级重建/epoch 刷新）
  /// 不再重新扫描整棵子树。标签筛选生效时缓存键带上标签，只取命中书籍的封面。
  List<String> _folderCoverCandidates(
    String folderId, {
    int limit = _folderCoverCandidateLimit,
  }) {
    _ensureFolderBooksCache();
    final need = limit > 0 ? limit : _folderCoverCandidateLimit;
    final filterTags = _activeFilterTags;
    final cacheKey = filterTags.isEmpty
        ? folderId
        : _filterCacheKey(folderId, filterTags);
    var entry = _folderCoverCandidatesCache[cacheKey];
    if (entry == null || (!entry.complete && entry.paths.length < need)) {
      entry = filterTags.isEmpty
          ? _collectFolderCoverCandidates(folderId, need)
          : _collectFilteredCoverCandidates(folderId, filterTags, need);
      _folderCoverCandidatesCache[cacheKey] = entry;
    }
    final paths = entry.paths;
    return paths.length <= need ? paths : paths.sublist(0, need);
  }

  /// 标签筛选下的封面候选：只从命中筛选的书籍里取
  _FolderCoverCandidates _collectFilteredCoverCandidates(
    String folderId,
    Set<String> filterTags,
    int need,
  ) {
    final result = <String>[];
    for (final book in _filteredFolderBooks(folderId, filterTags)) {
      final p = book.coverPath;
      if (p == null || p.isEmpty) continue;
      result.add(p);
      if (result.length >= need) break;
    }
    // 命中书籍列表已整体物化，前缀取完即可视为完整
    return _FolderCoverCandidates(result, complete: true);
  }

  _FolderCoverCandidates _collectFolderCoverCandidates(
    String folderId,
    int need,
  ) {
    final result = <String>[];
    for (final id in _folderScopeIds(folderId)) {
      for (final book in _folderBooksCache[id] ?? const <NovelMetadata>[]) {
        final p = book.coverPath;
        if (p == null || p.isEmpty) continue;
        result.add(p);
        if (result.length >= need) {
          return _FolderCoverCandidates(result, complete: false);
        }
      }
    }
    return _FolderCoverCandidates(result, complete: true);
  }

  int? getNovelChapterCount(String novelId) {
    return chapterCountMap[novelId];
  }

  bool isRemoteNovel(String novelId) {
    return remoteNovelNodeId.containsKey(novelId);
  }

  String? getNovelNodeName(String novelId) {
    return remoteNovelNodeName[novelId];
  }

  String? getRemoteNodeId(String novelId) {
    return remoteNovelNodeId[novelId];
  }

  String? getRemoteRawNovelId(String novelId) {
    return remoteNovelRawId[novelId];
  }

  bool isRemoteFolderId(String folderId) {
    return folderId.startsWith('remote-folder:');
  }

  String _buildRemoteFolderSyntheticId(String nodeId, String folderId) {
    return 'remote-folder:$nodeId:$folderId';
  }

  /// 合成 ID 前缀（与 _buildRemoteFolderSyntheticId 对称）
  static const _remoteFolderPrefix = 'remote-folder:';

  /// 解析 `remote-folder:<nodeId>:<rawFolderId>`。
  ///
  /// ★ 只按「前两段是 nodeId、其余整体是 rawId」切：nodeId 是节点 UUID（不含冒号），
  /// 而 rawFolderId 本身可能含冒号（如 'folder:x'），用 split(':') 取第 3 段会截断。
  /// 解析失败（缺目录段）返回 null，调用方按无效远程目录处理。
  (String nodeId, String rawFolderId)? parseRemoteFolderSyntheticId(String id) {
    if (!id.startsWith(_remoteFolderPrefix)) return null;
    final suffix = id.substring(_remoteFolderPrefix.length);
    final sep = suffix.indexOf(':');
    if (sep <= 0 || sep >= suffix.length - 1) return null;
    return (suffix.substring(0, sep), suffix.substring(sep + 1));
  }

  /// 远程文件夹的节点 ID（本地文件夹返回 null）
  @override
  String? getRemoteFolderNodeId(String folderId) =>
      parseRemoteFolderSyntheticId(folderId)?.$1;

  /// 远程文件夹在节点侧的原始 ID（本地文件夹返回 null）
  @override
  String? getRemoteFolderRawId(String folderId) =>
      parseRemoteFolderSyntheticId(folderId)?.$2;

  List<NovelMetadata> _getBooksInFolder(String folderId) {
    _ensureFolderBooksCache();
    final cached = _folderBooksCache[folderId];
    // ★ 必须给副本：filteredItems 会对返回值原地 _sortBooks，
    // 直接交出缓存列表会把派生缓存的顺序也排掉（封面候选顺序随之漂移）
    if (cached != null) return List<NovelMetadata>.of(cached);
    // 未建索引的临时目录 ID（如刚创建尚未入库）按空处理；
    // 索引在 novels/remoteNovels 下一次变更时整体重建
    return <NovelMetadata>[];
  }
  // ── 文件夹→书籍 派生缓存（审计 #5） ────────────────────────────────────────
  // 原实现每张文件夹卡 build 期间做 O(全部书籍) 过滤 + 逐封面 existsSync，
  // SMB/外置卷上每次重建近百次网络 stat。改为：novels/remoteNovels/映射表变更
  // 时置脏，首次读取一次性重算全部分组；封面存在性由后台批量检查（见下）。

  /// 文件夹分组索引是否已失效（数据变更后待重算）
  bool _folderBooksCacheDirty = true;

  /// folderId（含 remote-folder: 合成 ID）→ 直属书籍列表
  Map<String, List<NovelMetadata>> _folderBooksCache = {};

  /// folderId → 自身 + 全部子孙夹 ID。文件夹卡片按整棵子树统计书量与取封面，
  /// 否则「夹里全是夹」的父夹恒显示 0 本。
  Map<String, List<String>> _folderSubtreeCache = const {};

  /// folderId → 前 N 个封面候选。大子树每张卡 build 都重新扫一遍子孙夹是
  /// O(夹数×书数) 的主要来源；这里只缓存卡片真正需要的最小前缀，
  /// 随分组索引重建时一起清空。
  final Map<String, _FolderCoverCandidates> _folderCoverCandidatesCache = {};

  /// 标签筛选下的 folderId → 命中书籍列表（键含标签集合，见 [_filterCacheKey]）。
  /// 只在 selectedFilterTags 非空时使用，随分组索引重建一起清空。
  final Map<String, List<NovelMetadata>> _filteredFolderBooksCache = {};

  /// 远程虚拟目录树缓存（节点目录表 + 书籍反推合并结果）。
  /// filteredItems 每次 build 都会调它，几百个目录 + 数万本书反推时
  /// 每帧都要全量扫描并重排序，是展开几个目录后卡顿的另一处来源。
  List<NovelFolder>? _remoteVirtualFoldersCache;

  /// 卡片统计口径的文件夹范围：不在目录表里的 ID（旧节点没给父子关系、
  /// 或刚建还没入库）退化为只看自己，保持原有的直属语义
  List<String> _folderScopeIds(String folderId) =>
      _folderSubtreeCache[folderId] ?? <String>[folderId];

  /// 由本地 folders 表 + 远程虚拟目录树重建各夹的子树 ID 列表
  void _rebuildFolderSubtrees() {
    final children = <String, List<String>>{};
    final known = <String>{};
    for (final folder in <NovelFolder>[
      ...folders,
      ..._buildRemoteVirtualFolders(),
    ]) {
      known.add(folder.id);
      final parentId = folder.parentId;
      if (parentId == null || parentId.isEmpty || parentId == folder.id) {
        continue;
      }
      (children[parentId] ??= <String>[]).add(folder.id);
    }
    final result = <String, List<String>>{};
    for (final id in known) {
      final subtree = <String>[];
      final seen = <String>{};
      final stack = <String>[id];
      while (stack.isNotEmpty) {
        final current = stack.removeLast();
        // 脏数据成环时靠 seen 止损，不会无限展开
        if (!seen.add(current)) continue;
        subtree.add(current);
        stack.addAll(children[current] ?? const <String>[]);
      }
      result[id] = subtree;
    }
    _folderSubtreeCache = result;
  }

  /// 缓存失效通知：Obx 里读它即可在数据/存在性变化后重建。
  /// ★ 只允许在 build/Obx 中读取；勿在 initState 里读 .value
  ///（GetX 4.7.3 会把父 Obx 注册成依赖导致整树反复重建）。
  @override
  final coverCheckEpoch = 0.obs;

  /// 数据源变更时挂失效标记（ever worker 回调，不主动 rebuild UI）。
  void _invalidateFolderDerivedCache() {
    _folderBooksCacheDirty = true;
    // 虚拟目录树由同一批数据源推导，必须一并失效
    _remoteVirtualFoldersCache = null;
    onFolderCoverDataChanged();
  }

  /// 缓存命中时补读一次输入 Rx。
  ///
  /// Obx 每次重建都会清空旧依赖再重新收集；若命中路径完全不读 Rx，
  /// 之后数据变更就再也没人通知列表重建（新建书/夹后界面不刷新）。
  void _touchFolderCacheDependencies() {
    novels.length;
    remoteNovels.length;
    remoteNovelNodeId.length;
    folders.length;
    remoteFolderRows.length;
    remoteFolderDisplayNames.length;
  }

  /// 一次性重建 folderId → 书籍分组索引。
  void _ensureFolderBooksCache() {
    if (!_folderBooksCacheDirty) {
      _touchFolderCacheDependencies();
      return;
    }
    final map = <String, List<NovelMetadata>>{};
    for (final n in novels) {
      final fid = n.folderId;
      if (fid == null || fid.isEmpty) continue;
      (map[fid] ??= <NovelMetadata>[]).add(n);
    }
    for (final n in remoteNovels) {
      final nodeId = remoteNovelNodeId[n.id];
      final fid = n.folderId;
      if (nodeId == null || fid == null || fid.isEmpty) continue;
      // 合成格式 'remote-folder:<nodeId>:<folderId>'（与 _buildRemoteFolderSyntheticId 同口径）
      final syntheticId = _buildRemoteFolderSyntheticId(nodeId, fid);
      (map[syntheticId] ??= <NovelMetadata>[]).add(n);
    }
    _folderBooksCache = map;
    _folderCoverCandidatesCache.clear();
    _filteredFolderBooksCache.clear();
    _rebuildFolderSubtrees();
    _folderBooksCacheDirty = false;
  }

  // ── 封面存在性后台检查（审计 #5） ──────────────────────────────────────────
  // existsSync 移出 build：数据变更时后台批量 stat 一轮，结果进缓存；
  // build 只读缓存，未命中按「未证实丢失」处理（先展示，丢失标记最迟下一轮出现）。

  /// 封面路径 → 是否存在（仅本地文件路径；data URI / URL 不参与）
  final Map<String, bool> _coverExistsCache = {};

  /// 后台批量检查的在途句柄（防重入）。
  /// ★ 必须用 completer.future 而不是 async 函数返回值：async 调用在首个 await
  /// 前同步执行，函数体内再置 _coverCheckInFlight 会覆盖掉外层 whenComplete 包装，
  /// 完成回调清掉的是旧引用，句柄永远不清空 → 后续调度全被「在途」挡掉。
  Future<void>? _coverCheckInFlight;

  /// 待检查的封面路径队列（数据变更时重置为全量）
  Set<String> _coverCheckPending = {};

  /// 是否为「已证实不存在」的本地封面。未检查过的路径返回 false（先展示）。
  bool _isCoverConfirmedMissing(String path) {
    if (path.startsWith('data:') ||
        path.startsWith('http://') ||
        path.startsWith('https://')) {
      return false;
    }
    return _coverExistsCache[path] == false;
  }

  /// 单本书封面是否已证实丢失（书卡丢失角标用；远程/未检查返回 false）。
  bool isNovelCoverLost(NovelMetadata meta) {
    if (isRemoteNovel(meta.id)) return false;
    final p = meta.coverPath;
    if (p == null || p.isEmpty) return false;
    // 只读后台批量检查结果：每张卡 build 都重新调度一轮全量 stat 会
    // 把 O(书数) 的收集放大成 O(卡数×书数)，检查已由数据变更钩子统一触发。
    return _isCoverConfirmedMissing(p);
  }

  /// 文件夹是否所有候选封面都已证实丢失（与旧 _isFolderLost 语义一致：
  /// 无封面候选不算丢失；远程虚拟夹不检查本地盘）。
  bool isFolderCoverLost(String folderId) {
    if (isRemoteFolderId(folderId)) return false;
    _ensureFolderBooksCache();
    var hasCandidate = false;
    for (final id in _folderScopeIds(folderId)) {
      for (final book in _folderBooksCache[id] ?? const <NovelMetadata>[]) {
        final p = book.coverPath;
        if (p == null || p.isEmpty) continue;
        hasCandidate = true;
        // 只要有一张未证实丢失就不是丢失：早退，不再物化完整候选列表
        if (!_isCoverConfirmedMissing(p)) return false;
      }
    }
    return hasCandidate;
  }

  /// 数据变更后安排一轮后台存在性检查（幂等：在途则并入下一轮）。
  void _scheduleCoverExistenceCheck() {
    // 收集当前全部本地封面路径（含远程回退的 cover_path 也一并跳过——
    // 远程书的封面存在性由节点负责，本地 stat 无意义）
    final paths = <String>{};
    for (final n in novels) {
      final p = n.coverPath;
      if (p == null || p.isEmpty) continue;
      if (p.startsWith('data:') ||
          p.startsWith('http://') ||
          p.startsWith('https://')) {
        continue;
      }
      paths.add(p);
    }
    _coverCheckPending = paths;
    if (_coverCheckInFlight != null) return;
    // 先挂句柄再启动：async 函数体在首个 await 前同步执行，
    // 若启动后再赋值，whenComplete 清句柄时会误清新一轮的引用
    final completer = Completer<void>();
    _coverCheckInFlight = completer.future;
    _runCoverExistenceCheck().whenComplete(() {
      _coverCheckInFlight = null;
      completer.complete();
    });
  }

  /// 后台批量 stat 的执行体（可被测试注入替换）。
  ///
  /// 默认实现用 Isolate.run 把同步 IO 挪出 UI isolate；flutter_test 的测试区
  /// 禁止 spawn isolate（会报 unsendable/_Future），测试里注入同步实现即可——
  /// 「检查不在 build 期执行、结果经缓存+epoch 通知」的语义不变。
  @visibleForTesting
  static Future<Map<String, bool>> Function(Set<String> paths)
  coverExistenceChecker = _defaultCoverExistenceChecker;

  static Future<Map<String, bool>> _defaultCoverExistenceChecker(
    Set<String> paths,
  ) {
    // 只传纯数据进 isolate：闭包捕获 VM 实例会报 unsendable
    return Isolate.run(() => _checkCoverFilesExist(paths));
  }

  /// 后台批量 stat：结果回来后合并进缓存并 bump coverCheckEpoch 通知卡片重建。
  Future<void> _runCoverExistenceCheck() async {
    // 让出当前帧：本函数可能由 build 期间的同步读触发，
    // 通知必须落在帧外，避免 Obx 重建期写 Rx 冲突
    await null;
    while (_coverCheckPending.isNotEmpty) {
      final batch = _coverCheckPending;
      _coverCheckPending = <String>{};
      Map<String, bool> results;
      try {
        results = await coverExistenceChecker(batch);
      } catch (e) {
        _logger.log('[CoverCheck] 后台存在性检查失败: $e', name: '书库');
        return;
      }
      var changed = false;
      results.forEach((p, exists) {
        if (_coverExistsCache[p] != exists) {
          _coverExistsCache[p] = exists;
          changed = true;
        }
      });
      if (changed && !isClosed) {
        coverCheckEpoch.value++;
      }
    }
  }

  /// 供测试等待后台检查完成（生产代码不需要）。
  Future<void> debugWaitCoverCheck() async {
    while (_coverCheckInFlight != null) {
      await _coverCheckInFlight;
    }
  }

  /// 远程文件夹卡片 = 「节点侧文件夹列表」∪「本地从书籍反推的目录」。
  ///
  /// ★ 只按书籍反推是不够的：新建的空文件夹在节点上有记录但没有任何书，
  /// 反推法永远看不见它（用户建完夹回列表一看「没建成功」）。所以节点给了
  /// `list_novel_folders` 就按它建卡，书籍反推仅作为旧节点兜底。
  /// 两者按合成 id 合并，节点列表优先（它有真实 order / created_at）。
  List<NovelFolder> _buildRemoteVirtualFolders() {
    final cached = _remoteVirtualFoldersCache;
    if (cached != null) {
      // 命中时补读输入 Rx，保证 Obx 仍能收到后续数据变更
      _touchFolderCacheDependencies();
      return cached;
    }
    final map = <String, NovelFolder>{};

    // 1. 节点侧文件夹列表（新节点）：保留顺序与父级，供子夹展开使用
    //    ★ 本函数由 filteredItems 在 Obx build 里调，**只许读 Rx、不许写**；
    //      节点名以 refreshRemoteNovels 合并出的 remoteFolderDisplayNames 为准。
    for (final entry in remoteFolderRows.entries) {
      final syntheticId = entry.key;
      final row = entry.value;
      final parsed = parseRemoteFolderSyntheticId(syntheticId);
      map[syntheticId] = NovelFolder(
        id: syntheticId,
        name:
            remoteFolderDisplayNames[syntheticId] ??
            ((row['name'] ?? '').toString().isEmpty
                ? '远程目录'
                : row['name'].toString()),
        createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
        order: (row['order'] as num?)?.toInt() ?? 999999,
        parentId: parsed == null
            ? null
            : _buildRemoteParentSyntheticId(
                parsed.$1,
                row['parent_id']?.toString(),
              ),
      );
    }

    // 2. 从书籍 payload 反推（旧节点没有 list_novel_folders 时的唯一来源）
    for (final novel in remoteNovels) {
      final nodeId = getRemoteNodeId(novel.id);
      final folderId = novel.folderId;
      if (nodeId == null || folderId == null || folderId.isEmpty) {
        continue;
      }
      final syntheticId = _buildRemoteFolderSyntheticId(nodeId, folderId);
      if (map.containsKey(syntheticId)) continue;
      final name = remoteFolderDisplayNames[syntheticId] ?? '远程目录';
      map[syntheticId] = NovelFolder(
        id: syntheticId,
        name: name,
        createdAt: 0,
        order: 999999,
        parentId: null,
      );
    }

    final list = map.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _remoteVirtualFoldersCache = list;
    return list;
  }

  /// 把节点侧 raw parent_id 转成合成 id；空值/自身返回 null（当顶级夹处理）
  String? _buildRemoteParentSyntheticId(String nodeId, String? rawParentId) {
    if (rawParentId == null || rawParentId.isEmpty) return null;
    return _buildRemoteFolderSyntheticId(nodeId, rawParentId);
  }

  /// 当前展示的 items（文件夹 + 书籍）
  List<LibraryItem> get filteredItems {
    final fid = currentFolderId.value;
    final query = searchQuery.value;
    final filterTags = selectedFilterTags.toSet();
    final favoritesOnly = showFavoritesOnly.value;

    if (query.isNotEmpty) {
      List<NovelMetadata> results;
      if (searchByContent.value) {
        results = contentSearchResults.toList();
      } else {
        final lq = query.toLowerCase();
        final merged = scopeNovelsToCurrentFolder([
          ...novels,
          ...remoteNovels,
        ]);
        results =
            merged.where((n) => n.title.toLowerCase().contains(lq)).toList()
              ..sort((a, b) {
                final at = a.title.toLowerCase();
                final bt = b.title.toLowerCase();
                int rank(String title) {
                  if (title == lq) return 0;
                  if (title.startsWith(lq)) return 1;
                  return 2;
                }

                final byRank = rank(at).compareTo(rank(bt));
                return byRank != 0 ? byRank : at.compareTo(bt);
              });
      }
      results = _filterByTagsAndFavorites(results, filterTags, favoritesOnly);
      results = applySearchResultFilters(results);
      return results.map<LibraryItem>((n) => LibraryBookItem(n)).toList();
    }

    if (fid != null) {
      var folderBooks = _getBooksInFolder(fid);
      folderBooks = _filterByTagsAndFavorites(
        folderBooks,
        filterTags,
        favoritesOnly,
      );
      _sortBooks(folderBooks);
      // 远程夹里的子夹也要能进（节点支持父子层级；本地夹走 folders 表那一套）
      // 标签筛选只剔除不匹配的书，子树里还有命中书籍的子夹继续展示
      final childFolders = _buildRemoteVirtualFolders()
          .where((f) => f.parentId == fid)
          .where(
            (f) =>
                filterTags.isEmpty || _folderHasFilteredBooks(f.id, filterTags),
          )
          .toList();
      return [
        ...childFolders.map<LibraryItem>((f) => LibraryFolderItem(f)),
        ...folderBooks.map<LibraryItem>((n) => LibraryBookItem(n)),
      ];
    }

    final sortedFolders = folders.toList()
      ..sort((a, b) {
        final cmp = a.order.compareTo(b.order);
        if (cmp != 0) return cmp;
        return b.createdAt.compareTo(a.createdAt);
      });
    // 根层只列顶级夹：父夹在别处的子夹不该同时出现在根目录
    final remoteFolders = _buildRemoteVirtualFolders()
        .where((f) => f.parentId == null)
        .toList();

    var rootBooks = novels.where((n) => n.folderId == null).toList();
    rootBooks.addAll(
      remoteNovels.where((n) => n.folderId == null || n.folderId!.isEmpty),
    );
    rootBooks = _filterByTagsAndFavorites(
      rootBooks,
      filterTags,
      favoritesOnly,
    );
    _sortBooks(rootBooks);

    return [
      ...sortedFolders
          .where(
            (f) =>
                filterTags.isEmpty || _folderHasFilteredBooks(f.id, filterTags),
          )
          .map<LibraryItem>((f) => LibraryFolderItem(f)),
      ...remoteFolders
          .where(
            (f) =>
                filterTags.isEmpty || _folderHasFilteredBooks(f.id, filterTags),
          )
          .map<LibraryItem>((f) => LibraryFolderItem(f)),
      ...rootBooks.map<LibraryItem>((n) => LibraryBookItem(n)),
    ];
  }

  /// 按标签与收藏筛选书籍，列表与顶栏计数共用同一口径。
  List<NovelMetadata> _filterByTagsAndFavorites(
    List<NovelMetadata> source,
    Set<String> filterTags,
    bool favoritesOnly,
  ) {
    var result = source;
    if (filterTags.isNotEmpty) {
      result = result
          .where((n) => n.tags.any((t) => filterTags.contains(t)))
          .toList();
    }
    if (favoritesOnly) {
      result = result.where((n) => n.isFavorite).toList();
    }
    return result;
  }

  List<NovelMetadata> get librarySearchResults => filteredItems
      .whereType<LibraryBookItem>()
      .map((item) => item.metadata)
      .toList(growable: false);

  /// 把关键词写入搜索历史（搜索页提交/打开结果时调用）。
  void recordLibrarySearchHistory(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    librarySearchHistory.remove(query);
    librarySearchHistory.insert(0, query);
    if (librarySearchHistory.length > 20) {
      librarySearchHistory.removeRange(20, librarySearchHistory.length);
    }
  }

  int get selectedLibrarySearchIndex {
    final id = selectedLibrarySearchId.value;
    if (id == null) return -1;
    return librarySearchResults.indexWhere((novel) => novel.id == id);
  }

  void openLibrarySearch() {
    isLibrarySearchActive.value = true;
  }

  void setLibrarySearchQuery(String value) {
    final query = value.trim();
    if (searchQuery.value == query) return;
    searchQuery.value = query;
    selectedLibrarySearchId.value = null;
    // 全文模式下关键词一变，旧扫描结果全部失效；等用户回车重新扫描
    if (searchByContent.value) {
      contentSearchResults.clear();
    }
    resetPagination();
  }

  /// 切换书库搜索范围：书名（实时过滤）/ 全文（回车后扫描正文）。
  void setLibrarySearchContentMode(bool content) {
    if (searchByContent.value == content) return;
    searchByContent.value = content;
    contentSearchResults.clear();
    selectedLibrarySearchId.value = null;
    resetPagination();
  }

  void selectLibrarySearchNovel(String id) {
    selectedLibrarySearchId.value = id;
    final query = searchQuery.value.trim();
    if (query.isNotEmpty) {
      recordLibrarySearchHistory(query);
    }
  }

  void selectLibrarySearchAt(int index) {
    final results = librarySearchResults;
    if (index < 0 || index >= results.length) return;
    if (index >= displayedItemCount.value) {
      displayedItemCount.value = index + 1;
    }
    selectLibrarySearchNovel(results[index].id);
  }

  void closeLibrarySearch() {
    isLibrarySearchActive.value = false;
    searchQuery.value = '';
    searchByContent.value = false;
    selectedLibrarySearchId.value = null;
    resetPagination();
  }

  /// 全部收藏书籍（本机 + 远程），沿用列表的排序规则。
  List<NovelMetadata> get favoriteNovels {
    final list = <NovelMetadata>[
      ...novels.where((n) => n.isFavorite),
      ...remoteNovels.where((n) => n.isFavorite),
    ];
    _sortBooks(list);
    return list;
  }

  /// 用于显示的项目（支持分页）
  List<LibraryItem> get displayedItems {
    final allItems = filteredItems;
    final maxCount = displayedItemCount.value;
    if (allItems.length <= maxCount) {
      return allItems;
    }
    return allItems.sublist(0, maxCount);
  }

  /// 是否可以加载更多
  bool get canLoadMore => filteredItems.length > displayedItemCount.value;

  /// 重置分页（切换文件夹或筛选时调用）
  void resetPagination() {
    displayedItemCount.value = 100;
  }

  /// 所有书籍拥有的 tags
  List<String> get allAvailableTags {
    return allTagCounts.keys.toList()..sort();
  }

  void filterBySingleTag(String tag) {
    final normalized = tag.trim();
    if (normalized.isEmpty) {
      return;
    }
    selectedFilterTags.assignAll(<String>[normalized]);
    searchQuery.value = '';
    searchByContent.value = false;
    isLibrarySearchActive.value = false;
    selectedLibrarySearchId.value = null;
    resetPagination();
  }

  /// 所有书籍标签计数（tag -> count）
  Map<String, int> get allTagCounts {
    final tagCountMap = <String, int>{};
    for (final n in [...novels, ...remoteNovels]) {
      for (final tag in n.tags) {
        tagCountMap[tag] = (tagCountMap[tag] ?? 0) + 1;
      }
    }
    return tagCountMap;
  }

  void _sortBooks(List<NovelMetadata> list) {
    list.sort((a, b) {
      // 1. 收藏的书籍优先
      if (a.isFavorite && !b.isFavorite) return -1;
      if (!a.isFavorite && b.isFavorite) return 1;

      // 2. 在收藏分组内按用户选择的排序方式
      final field = sortField.value;
      final ascending = sortAscending.value;
      int cmp = 0;

      switch (field) {
        case 'addedAt':
          cmp = a.addedAt.compareTo(b.addedAt);
          break;
        case 'title':
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
          break;
        case 'fileSize':
          cmp = a.fileSize.compareTo(b.fileSize);
          break;
        case 'customOrder':
          // 使用 customOrder 排序
          final aOrder = a.customOrder ?? 999999;
          final bOrder = b.customOrder ?? 999999;
          cmp = aOrder.compareTo(bOrder);
          if (cmp == 0) cmp = a.addedAt.compareTo(b.addedAt);
          break;
        default:
          // 回退到 addedAt
          cmp = a.addedAt.compareTo(b.addedAt);
      }

      return ascending ? cmp : -cmp;
    });
  }

  /// 设置排序选项
  void setSortOption(String field, bool ascending) {
    sortField.value = field;
    sortAscending.value = ascending;
    _logger.info('排序设置: $field ${ascending ? "升序" : "降序"}');
  }

  /// 过滤后的书籍列表
  List<NovelMetadata> get filteredNovels {
    final sortTest = TimeConsumptionTest()..start(log: false);
    final result = filteredItems
        .whereType<LibraryBookItem>()
        .map((i) => i.metadata)
        .toList();
    _logger.log(
      '书库 ${result.length} 本，耗时 +${sortTest.end(log: false)}ms',
      name: '书库',
    );
    return result;
  }

  /// 阅读历史条目的最大数量
  static const int readingHistoryLimit = 50;

  /// 数据变更挂钩是否已安装（幂等）
  bool _dataHooksInstalled = false;

  /// 书库导入 / AI 解析在全局任务坞中的映射适配器（未注册时为空）。
  NovelImportTaskAdapter? _importTaskAdapter;

  /// 安装派生缓存失效 + 封面存在性检查的数据源挂钩。
  ///
  /// ★ 不能只放 onInitAsync：那是 BasePage 的页面级钩子，VM 被直接使用
  ///（Get.put / 测试）时不会执行，缓存将永远不失效。onStart 在两种路径下
  /// 都会被 GetX 生命周期调用，这里兜底安装；onInitAsync 再调一次是幂等 no-op。
  void _installDataHooks() {
    if (_dataHooksInstalled) return;
    _dataHooksInstalled = true;
    // 派生缓存失效挂数据源：novels/remoteNovels/节点映射任何变更都置脏，
    // 下一次读取一次性重算（worker 回调不在 build 期，无 Obx 依赖收集问题）
    ever<List<NovelMetadata>>(novels, (_) {
      libraryHomeRevision.value++;
      _invalidateFolderDerivedCache();
    });
    ever<List<NovelMetadata>>(remoteNovels, (_) {
      libraryHomeRevision.value++;
      _invalidateFolderDerivedCache();
    });
    ever<List<NovelMetadata>>(remoteRecentReading, (_) {
      libraryHomeRevision.value++;
    });
    ever<List<NovelMetadata>>(cachedRecentReading, (_) {
      libraryHomeRevision.value++;
    });
    ever<Map<String, String>>(
      remoteNovelNodeId,
      (_) => _invalidateFolderDerivedCache(),
    );
    // 目录树本身变了（新建/删除/移动文件夹）也要重算子树，否则父夹数量停在旧值
    ever<List<NovelFolder>>(folders, (_) => _invalidateFolderDerivedCache());
    ever<Map<String, Map<String, dynamic>>>(
      remoteFolderRows,
      (_) => _invalidateFolderDerivedCache(),
    );
    // 节点侧文件夹名参与虚拟目录树构建，改名后也必须让缓存失效
    ever<Map<String, String>>(
      remoteFolderDisplayNames,
      (_) => _invalidateFolderDerivedCache(),
    );
    // 本地书列表变更时安排一轮后台封面存在性检查（existsSync 不进 build）
    ever<List<NovelMetadata>>(novels, (_) => _scheduleCoverExistenceCheck());
  }

  @override
  void onInit() {
    super.onInit();
    _installDataHooks();
    _activeNodeWorker ??= ever<String>(nodeSettingsService.activeNodeId, (_) {
      unawaited(refreshNovelAiTasks());
    });
    if (getIt.isRegistered<NovelImportTaskAdapter>()) {
      _importTaskAdapter = getIt<NovelImportTaskAdapter>();
      _importTaskAdapter!.attach(this);
    }
    unawaited(restoreRecentReadingCache());
  }

  @override
  Future<void> onInitAsync() async {
    if (isInitialized) {
      return;
    }
    await super.onInitAsync();
    _installDataHooks();
    await nodeSettingsService.init();
    _nodeMutationWorker ??= ever<int>(nodeSettingsService.libraryMutationTick, (
      _,
    ) {
      // 本地数据轻量重拉照旧；远程整轮重拉走 2s 防抖合并
      //（一次导入/批量操作会连发多个 tick，避免 N 事件 × N 节点整轮重付）
      unawaited(loadNovels());
      unawaited(loadFolders());
      _scheduleRemoteRefreshDebounced();
    });
    await restoreRecentReadingCache();
    if (cachedRecentReading.isEmpty) recentReadingLoading.value = true;
    // 最近阅读独立刷新：轻量 action，不等待全库分页列表完成。
    _backgroundRemoteRecentRefresh = refreshRemoteRecentReading();
    unawaited(_backgroundRemoteRecentRefresh);
    _backgroundRemoteRefresh = refreshRemoteNovels();
    unawaited(_backgroundRemoteRefresh);
    await Future.wait([loadData(), loadKeywordRules()]);
    unawaited(refreshNovelAiTasks());
    // 远程模式章节数只能来自节点返回的元数据，本机 JSON 里的那批属于另一份书库
    if (!nodeSettingsService.isRemoteMode) {
      librarySnapshotLoaded = true;
      recentReadingLoading.value = false;
      await loadChapterCounts();
      unawaited(ensureChapterCounts());
    }
  }

  /// mutation tick 的远程刷新防抖：窗口内多次触发只执行最后一次。
  void _scheduleRemoteRefreshDebounced() {
    _remoteRefreshDebounceTimer?.cancel();
    _remoteRefreshDebounceTimer = Timer(_remoteRefreshDebounce, () {
      if (isClosed) return;
      unawaited(refreshRemoteNovels());
    });
  }

  /// 供测试等待首屏后台远程刷新完成。
  Future<void> debugWaitRemoteRefresh() async {
    await Future.wait([
      ?_backgroundRemoteRefresh,
      ?_backgroundRemoteRecentRefresh,
    ]);
  }

  @override
  void onPageVisibilityChanged(bool visible) {
    _handlePageVisibility(visible);
  }

  @override
  void onClose() {
    _nodeMutationWorker?.dispose();
    _nodeMutationWorker = null;
    _remoteRefreshDebounceTimer?.cancel();
    _remoteRefreshDebounceTimer = null;
    _stopNovelAiTaskPolling();
    _activeNodeWorker?.dispose();
    _activeNodeWorker = null;
    if (!(_novelAiTaskCompletion?.isCompleted ?? true)) {
      _novelAiTaskCompletion?.complete();
    }
    _importTaskAdapter?.detach(this);
    _importTaskAdapter = null;
    super.onClose();
  }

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

  /// 取节点侧小说文件夹列表；旧节点没有该 action（或本次失败）时回空表。
  ///
  /// ★ 必须吞掉失败：文件夹列表只是「空夹也要显示成卡片」的增强来源，
  /// 它挂了不该连带整个书架刷新失败（旧节点的书架本来就没有空夹概念）。
  /// `@protected` 之外还标 `@visibleForTesting`——测试用桩子类覆写它注入文件夹。
  @visibleForTesting
  Future<List<Map<String, dynamic>>> fetchRemoteFolderRowsOrEmpty(
    NodeEndpoint node,
  ) async {
    try {
      return await nodeSettingsService.fetchNodeNovelFolders(node);
    } catch (e) {
      _logger.log('拉取远程节点文件夹失败（旧节点或离线）: ${node.name} -> $e', name: '书库');
      return <Map<String, dynamic>>[];
    }
  }

  int? _parseChapterCount(Map<String, dynamic> payload) {
    final candidates = <dynamic>[
      payload['chapter_count'],
      payload['chapters_count'],
      payload['chapterCount'],
      payload['chaptersCount'],
      payload['chapter_total'],
    ];

    for (final value in candidates) {
      if (value == null) {
        continue;
      }
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      final parsed = int.tryParse(value.toString());
      if (parsed != null) {
        return parsed;
      }
    }
    return null;
  }

  /// 节点 last_read_at → 秒级时间戳。
  ///
  /// 新节点回 epoch 秒（与 FRB 本机口径一致）；早期无头节点直接
  /// `DateTime::to_string()`（"2026-12-01 03:12:45.123 UTC"），
  /// Dart 不认 " UTC" 后缀，需要归一化成 Zulu 再按 UTC 解析。
  int? _parseLastReadAt(Object? raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final asInt = int.tryParse(text);
    if (asInt != null) return asInt;
    final normalized = text.endsWith(' UTC')
        ? '${text.substring(0, text.length - 4).trim()}Z'
        : text;
    final parsed = DateTime.tryParse(normalized);
    if (parsed == null) return null;
    return parsed.toUtc().millisecondsSinceEpoch ~/ 1000;
  }

  ///
  /// 封面来源三级：
  /// 1. 旧节点仍回 cover_base64（不认识 with_cover=false）→ 保持 data URI（离线可显示）；
  /// 2. 新节点（with_cover=false 只回元数据）且书有封面 → 拼 GET /node/novel_cover
  ///    按需 URL，显示时 Image.network 流式取（首见闪占位可接受）；
  /// 3. 无节点上下文/无封面 → 回退 payload 的 cover_path（可能为 null，显示占位）。
  @override
  NovelMetadata _buildRemoteNovelModel(
    Map<String, dynamic> payload,
    String syntheticId, [
    NodeEndpoint? node,
  ]) {
    final format = _parseNovelFormat(payload['format']);
    final fileSize =
        BigInt.tryParse((payload['file_size'] ?? '0').toString()) ??
        BigInt.zero;
    final modifiedAt =
        int.tryParse((payload['modified_at'] ?? '0').toString()) ?? 0;
    final addedAt = int.tryParse((payload['added_at'] ?? '0').toString()) ?? 0;
    final lastReadAt = _parseLastReadAt(payload['last_read_at']);
    final tags = (payload['tags'] as List<dynamic>? ?? <dynamic>[])
        .map((e) => e.toString())
        .where((e) => e.trim().isNotEmpty)
        .toList();
    final folderIdRaw = payload['folder_id'];
    final folderId = (folderIdRaw == null || folderIdRaw.toString().isEmpty)
        ? null
        : folderIdRaw.toString();
    final coverBase64 = payload['cover_base64']?.toString();
    final coverExt = (payload['cover_ext'] ?? 'png').toString();
    final coverDataUri = (coverBase64 != null && coverBase64.isNotEmpty)
        ? 'data:image/$coverExt;base64,$coverBase64'
        : null;
    final rawCoverPath = payload['cover_path']?.toString();
    var coverPath = coverDataUri;
    if (coverPath == null &&
        node != null &&
        rawCoverPath != null &&
        rawCoverPath.isNotEmpty) {
      coverPath =
          NovelCoverCacheService.instance.resolveRemoteCoverPathForPayload(
            novelId: syntheticId,
            nodeId: node.id,
            rawId: (payload['id'] ?? '').toString(),
            payload: payload,
            modifiedAt: modifiedAt,
            nodeSettingsService: nodeSettingsService,
          );
    }
    // 旧口径回退：无法拼 URL 时保留节点侧路径（与改动前行为一致）
    coverPath ??= rawCoverPath;

    return NovelMetadata(
      id: syntheticId,
      title: (payload['title'] ?? '未命名书籍').toString(),
      author: payload['author']?.toString(),
      filePath: (payload['file_path'] ?? '').toString(),
      format: format,
      fileSize: fileSize,
      modifiedAt: modifiedAt,
      addedAt: addedAt,
      progress: (payload['progress'] is num)
          ? (payload['progress'] as num).toDouble()
          : 0,
      lastReadAt: lastReadAt,
      coverPath: coverPath,
      folderId: folderId,
      customOrder: payload['custom_order'] is int
          ? payload['custom_order'] as int
          : null,
      isFavorite: payload['is_favorite'] == true,
      tags: tags,
      notes: payload['notes']?.toString(),
    );
  }

  void showSnack(String title, String message, {Duration? duration}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppFeedback.legacyTitle(
        title,
        message,
        duration: duration ?? AppMotion.dwell,
      );
    });
  }

  void enterSelection(String firstId) {
    isSelecting.value = true;
    selectedIds.add(firstId);
  }

  void exitSelection() {
    isSelecting.value = false;
    selectedIds.clear();
  }

  void toggleSelection(String id) {
    if (selectedIds.contains(id)) {
      selectedIds.remove(id);
      if (selectedIds.isEmpty) exitSelection();
    } else {
      selectedIds.add(id);
    }
  }

  void toggleSelectAll() {
    final items = filteredItems;
    if (selectedIds.length == items.length) {
      selectedIds.clear();
    } else {
      selectedIds.assignAll(items.map((i) => i.id).toSet());
    }
  }
}
