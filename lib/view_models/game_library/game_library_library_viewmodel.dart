import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/game_library_metadata_api.dart';
import 'package:slime_works/core/services/game_library_service.dart';
import 'package:slime_works/core/services/game_process_tracker.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/mock/seams/game_api_seam.dart' as rust_api;
const Loggers _logger = Loggers(name: '游戏库ViewModel');


class GameLibraryViewModel extends BaseViewModel {
  final GameLibraryService _service = getIt<GameLibraryService>();
  final GameProcessTracker _processTracker = getIt<GameProcessTracker>();

  final RxList<GameItem> games = <GameItem>[].obs;

  /// 最近一次列表读取错误；为空不代表列表为空，UI 据此区分空库与加载失败。
  final Rxn<Object> loadError = Rxn<Object>();

  final RxString searchQuery = ''.obs;
  final Rxn<GameStatus> selectedStatus = Rxn<GameStatus>();
  final RxString selectedSort = 'updatedAt_desc'.obs;
  final RxString selectedTag = ''.obs;

  /// 收藏游戏 ID 集合（随 refresh 同步，供 UI 同步读取）
  final RxSet<String> favoriteIds = <String>{}.obs;

  /// 多选模式下已选中的游戏 ID 集合
  final RxSet<String> selectedIds = <String>{}.obs;

  /// 是否处于多选模式
  bool get isSelecting => selectedIds.isNotEmpty;

  /// 游玩会话保存事件订阅（onClose 时必须销毁，否则页面销毁后仍持续刷新）
  Worker? _sessionWorker;

  bool _pageStateRestored = false;

  /// 仅恢复非敏感筛选；设置里的默认排序不能覆盖冷启动快照。
  void restorePageState(Map<String, Object?> filters) {
    if (_pageStateRestored || filters.isEmpty) return;
    _pageStateRestored = true;
    final status = filters['status'];
    if (status is String) {
      selectedStatus.value = GameStatus.values
          .where((value) => value.name == status)
          .firstOrNull;
    }
    final sort = filters['sort'];
    const sorts = {
      'name_asc', 'name_desc', 'rating_desc', 'rating_asc',
      'release_desc', 'release_asc', 'last_played_desc',
      'last_played_asc', 'updatedAt_asc', 'updatedAt_desc',
    };
    if (sort is String && sorts.contains(sort)) selectedSort.value = sort;
    final tag = filters['tag'];
    if (tag is String && tag.length <= 64) selectedTag.value = tag;
  }

  Map<String, Object?> exportPageState() => {
    'status': selectedStatus.value?.name ?? '',
    'sort': selectedSort.value,
    'tag': selectedTag.value,
  };

  @override
  Future<void> onInitAsync() async {
    await super.onInitAsync();
    await _service.init();
    final GameLibrarySettings settings = await _service.getSettings();
    if (!_pageStateRestored) selectedSort.value = settings.defaultSort;
    try {
      await refresh();
    } catch (_) {
      // 列表错误已写入 loadError，由游戏库页面展示重试；不能让 BasePage 用整页错误覆盖已有数据。
    }
    // 监听游玩会话保存事件，自动刷新列表（游戏进程退出后触发）
    _sessionWorker ??= ever(_processTracker.sessionSavedCount, (_) {
      if (!isClosed) {
        // 后台刷新失败已写入 loadError，不能形成无人等待的异常；用户可在页面手动重试。
        unawaited(refresh().catchError((Object _) {}));
      }
    });
  }

  @override
  void onClose() {
    _sessionWorker?.dispose();
    _sessionWorker = null;
    super.onClose();
  }

  Future<void>? _refreshFuture;

  @override
  Future<void> refresh() {
    final Future<void>? ongoing = _refreshFuture;
    if (ongoing != null) return ongoing;
    late final Future<void> future;
    future = _refreshGames().whenComplete(() {
      if (identical(_refreshFuture, future)) _refreshFuture = null;
    });
    _refreshFuture = future;
    return future;
  }

  /// 增删改后不能复用写入前发出的旧请求：先等它结束，再读取一次最新全量数据。
  Future<void> refreshAfterWrite() async {
    final Future<void>? ongoing = _refreshFuture;
    if (ongoing != null) {
      try {
        await ongoing;
      } catch (_) {
        // 旧请求的错误已由它自己记录，写入后的最新读取仍应继续。
      }
    }
    await refresh();
  }

  Future<void> _refreshGames() async {
    try {
      final List<GameItem> all = await _service.getGames();
      games.assignAll(all);
      _invalidateFilteredCache();
      // 批量加载收藏状态（审计 #7：一次 FFI 取集合，替代逐游戏 N+1 串行查询）
      final Set<String> favs = await _service.getFavoriteIds();
      favoriteIds.assignAll(favs);
      loadError.value = null;
    } catch (error) {
      // 刷新失败不能清空旧列表，也不能伪装成“暂无游戏”；错误交给页面显式重试。
      loadError.value = error;
      rethrow;
    }
  }

  // ── filteredGames 缓存 ────────────────────────────────────────────────
  // 旧实现是纯 getter：网格每一帧都整表复制 + 过滤 + 排序。框选拖拽时
  // 每次指针移动都 setState，等于每帧给几十上百条游戏重排一遍。
  // 现在按「库内容 + 关键词 + 状态 + 标签 + 排序键」做失效；选择变化不进指纹
  // （选择不改变列表内容）——这正是拖拽期不再重排的关键。
  List<GameItem>? _filteredCache;
  String? _filteredCacheKey;

  /// 过滤+排序真正重算的次数（测试据此断言选择变化不触发重算）
  int filteredGamesComputeCount = 0;

  /// 缓存指纹：任一过滤/排序条件变化就重算。
  /// 库内容用长度 + 首尾 id 认，避免为比较整个列表再花一遍 O(n)；
  /// 「原地改一条、条数不变」由 [_invalidateFilteredCache] 兜底。
  String _filterFingerprint() {
    final int n = games.length;
    final String head = n > 0 ? games.first.id : '';
    final String tail = n > 0 ? games.last.id : '';
    final String status = selectedStatus.value?.name ?? '';
    return <String>[
      n.toString(),
      head,
      tail,
      searchQuery.value,
      status,
      selectedTag.value,
      selectedSort.value,
    ].join('|');
  }

  List<GameItem> get filteredGames {
    final String key = _filterFingerprint();
    final List<GameItem>? cached = _filteredCache;
    if (cached != null && _filteredCacheKey == key) return cached;
    final List<GameItem> computed = _computeFilteredGames();
    _filteredCache = computed;
    _filteredCacheKey = key;
    filteredGamesComputeCount++;
    return computed;
  }

  /// 库内容变了（增删改/刷新）时手动失效：
  /// 指纹里的长度与首尾 id 对「原地改一条」不敏感，靠这里兜底。
  void _invalidateFilteredCache() {
    _filteredCache = null;
    _filteredCacheKey = null;
  }

  List<GameItem> _computeFilteredGames() {
    List<GameItem> result = List<GameItem>.from(games);

    final String keyword = searchQuery.value.trim().toLowerCase();
    if (keyword.isNotEmpty) {
      result = result
          .where((GameItem game) {
            return game.name.toLowerCase().contains(keyword) ||
                game.company.toLowerCase().contains(keyword) ||
                game.tags.any((String e) => e.toLowerCase().contains(keyword));
          })
          .toList(growable: false);
    }

    final GameStatus? status = selectedStatus.value;
    if (status != null) {
      result = result.where((GameItem game) => game.status == status).toList(growable: false);
    }

    final String tagFilter = selectedTag.value.trim();
    if (tagFilter.isNotEmpty) {
      result = result
          .where((GameItem game) => game.tags.contains(tagFilter))
          .toList(growable: false);
    }

    final String sortKey = selectedSort.value;
    result.sort((GameItem a, GameItem b) {
      switch (sortKey) {
        case 'name_asc':
          return a.name.compareTo(b.name);
        case 'name_desc':
          return b.name.compareTo(a.name);
        case 'rating_desc':
          return b.rating.compareTo(a.rating);
        case 'rating_asc':
          return a.rating.compareTo(b.rating);
        case 'release_desc':
          return b.releaseDate.compareTo(a.releaseDate);
        case 'release_asc':
          return a.releaseDate.compareTo(b.releaseDate);
        case 'last_played_desc':
          return (b.lastPlayedAt ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
            a.lastPlayedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          );
        case 'last_played_asc':
          return (a.lastPlayedAt ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
            b.lastPlayedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
          );
        case 'updatedAt_asc':
          return a.updatedAt.compareTo(b.updatedAt);
        case 'updatedAt_desc':
        default:
          return b.updatedAt.compareTo(a.updatedAt);
      }
    });

    return result;
  }

  Set<String> getAllTags() {
    final Set<String> tags = <String>{};
    for (final GameItem game in games) {
      tags.addAll(game.tags);
    }
    return tags;
  }

  /// 从本地缓存过滤指定分类的游戏（同步，避免UI层 await）
  Future<List<GameItem>> getGamesByCategory(String categoryId) {
    return _service.getGamesByCategory(categoryId);
  }

  /// 从本地 games 缓存中同步过滤，供 UI 层 Obx 使用
  List<GameItem> getGamesByCategorySync(String categoryId) {
    // 无法在 ViewModel 层知道分类关联，需异步；UI 层应改用 FutureBuilder 或预加载
    // 返回空列表作占位，调用方请用 getGamesByCategory 并预加载
    return games.toList(growable: false);
  }

  Future<GameItem?> addGame({
    required String name,
    required String company,
    required String summary,
    required double rating,
    required String releaseDate,
    required String path,
    required GameStatus status,
    required String coverPath,
  }) async {
    if (name.trim().isEmpty) {
      setError('游戏名不能为空');
      return null;
    }
    final GameItem game = await _service.addGame(
      name: name,
      company: company,
      summary: summary,
      rating: rating,
      releaseDate: releaseDate,
      path: path,
      status: status,
      coverPath: coverPath,
    );
    await refreshAfterWrite();
    // 异步拉取元数据并回填（不阻塞返回）
    unawaited(_fetchAndApplyMetadata(game));
    return game;
  }

  Future<void> _fetchAndApplyMetadata(GameItem game) async {
    final GameSearchMetadata? meta = await _service.searchMetadataByName(game.name);
    if (meta == null) {
      return;
    }
    final GameItem updated = game.copyWith(
      name: meta.name.trim().isNotEmpty ? meta.name.trim() : game.name,
      company: meta.company.trim().isNotEmpty ? meta.company.trim() : game.company,
      summary: meta.summary.trim().isNotEmpty ? meta.summary.trim() : game.summary,
      rating: meta.rating > 0 ? meta.rating : game.rating,
      releaseDate: meta.releaseDate.trim().isNotEmpty ? meta.releaseDate.trim() : game.releaseDate,
      coverPath: meta.coverUrl.trim().isNotEmpty ? meta.coverUrl.trim() : game.coverPath,
    );
    await _service.updateGame(updated);
    await refreshAfterWrite();
  }

  Future<int> batchImportFromDirectory() async {
    final String? directory = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择包含多个游戏的上级目录',
      lockParentWindow: true,
    );
    if (directory == null || directory.trim().isEmpty) {
      return 0;
    }
    return _batchImportGameFolders(directory);
  }

  Future<int> batchImportFromDroppedPaths(List<String> droppedPaths) async {
    if (droppedPaths.isEmpty) {
      return 0;
    }
    int total = 0;
    for (final String path in droppedPaths) {
      final FileSystemEntityType type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        total += await _batchImportGameFolders(path);
      }
    }
    return total;
  }

  /// 扫描 [parentDir]，调用 Rust 扫描逻辑获取候选游戏文件夹，
  /// 搜索元数据后批量导入。
  Future<int> _batchImportGameFolders(String parentDir) async {
    // Rust 负责文件系统扫描（含递归、exe 检测）
    final String scanJson = await rust_api.gameLibraryScanDirectoryJson(paths: <String>[parentDir]);
    final List<dynamic> rawList = jsonDecode(scanJson) as List<dynamic>;
    if (rawList.isEmpty) {
      _logger.info('批量导入：未在 $parentDir 的子目录中找到含可执行文件的文件夹');
      return 0;
    }

    // 已存在的游戏目录和名称（用于去重）
    final Set<String> existingDirs = games
        .map((GameItem g) => g.gameDir.trim().toLowerCase())
        .where((String d) => d.isNotEmpty)
        .toSet();
    final Set<String> existingNames = games
        .map((GameItem g) => g.name.trim().toLowerCase())
        .toSet();

    int imported = 0;
    for (final dynamic raw in rawList) {
      final Map<String, dynamic> info = Map<String, dynamic>.from(raw as Map);
      final String folderPath = info['folderPath'] as String? ?? '';
      final String folderName = info['folderName'] as String? ?? '';
      final List<String> exePaths =
          (info['exePaths'] as List<dynamic>?)
              ?.map((dynamic e) => e.toString())
              .toList(growable: false) ??
          <String>[];

      if (folderPath.isEmpty || folderName.isEmpty) continue;

      if (existingDirs.contains(folderPath.toLowerCase())) {
        _logger.info('批量导入跳过（目录已存在）: $folderPath');
        continue;
      }

      _logger.info('批量导入：搜索游戏信息 "$folderName"');
      final dynamic metadata = await _service.searchMetadataByName(folderName);
      if (metadata == null) {
        _logger.info('批量导入：API 未找到匹配游戏，跳过 "$folderName"');
        continue;
      }

      final String finalName = (metadata.name as String).trim().isNotEmpty
          ? (metadata.name as String).trim()
          : folderName;

      if (existingNames.contains(finalName.toLowerCase())) {
        _logger.info('批量导入跳过（游戏名已存在）: $finalName');
        existingDirs.add(folderPath.toLowerCase());
        continue;
      }

      // Rust 负责选择默认 exe（取 exePaths 第一项）
      final String defaultExe = exePaths.isNotEmpty ? exePaths.first : '';

      await _service.addGame(
        name: finalName,
        company: (metadata.company as String).trim().isNotEmpty
            ? (metadata.company as String).trim()
            : '未知',
        summary: (metadata.summary as String).trim(),
        rating: metadata.rating as double,
        releaseDate: (metadata.releaseDate as String).trim(),
        path: defaultExe,
        status: GameStatus.notStarted,
        coverPath: (metadata.coverUrl as String).trim(),
        exePaths: exePaths,
        gameDir: folderPath,
      );

      imported++;
      existingDirs.add(folderPath.toLowerCase());
      existingNames.add(finalName.toLowerCase());
      _logger.info('批量导入成功: $finalName ($folderPath)');
    }

    await refreshAfterWrite();
    return imported;
  }

  /// 供 UI 层调用：根据可执行文件路径推导游戏名（委托给 Rust）
  String deriveGameName(String executablePath) {
    return rust_api.gameLibraryDeriveGameName(path: executablePath);
  }

  Future<void> deleteGame(String gameId) async {
    await _service.deleteGame(gameId);
    await refreshAfterWrite();
  }

  Future<void> updateStatus(GameItem game, GameStatus nextStatus) async {
    await _service.updateGame(game.copyWith(status: nextStatus));
    await refreshAfterWrite();
  }

  Future<void> toggleFavorite(GameItem game) async {
    final bool next = !favoriteIds.contains(game.id);
    await _service.toggleFavorite(game.id, next);
    if (next) {
      favoriteIds.add(game.id);
    } else {
      favoriteIds.remove(game.id);
    }
  }

  bool isFavorite(String gameId) {
    return favoriteIds.contains(gameId);
  }

  Future<String?> pickExecutablePath() async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择游戏可执行文件',
      allowMultiple: false,
      type: FileType.any,
      lockParentWindow: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    return result.files.single.path;
  }

  /// 启动游戏。若 [overrideExePath] 不为空则启动指定 exe，否则自动选择默认 exe。
  Future<void> launchGame(GameItem game, {String? overrideExePath}) async {
    final String exePath = (overrideExePath?.trim().isNotEmpty == true)
        ? overrideExePath!.trim()
        : _resolveDefaultExe(game);

    if (exePath.isEmpty) {
      setError('未配置启动路径，请在「编辑」标签中填写');
      return;
    }

    if (!File(exePath).existsSync()) {
      setError('启动文件不存在: $exePath');
      return;
    }

    // 工作目录：优先用游戏根目录，其次用 exe 所在目录
    final String workDir = _resolveWorkingDirectory(game, exePath);

    _logger.info('启动游戏: ${game.name}, exe=$exePath, workDir=$workDir');
    final bool ok = await _processTracker.launchAndTrack(
      gameId: game.id,
      exePath: exePath,
      workingDirectory: workDir,
    );
    if (!ok) {
      setError('启动失败，请确认可执行文件是否有效');
    }
  }

  /// 判断当前游戏是否正在运行
  bool isGameRunning(String gameId) => _processTracker.isRunning(gameId);

  /// 获取游戏所有可用的 exe 路径（供 UI 展示多 exe 选择）
  List<String> getGameExePaths(GameItem game) {
    if (game.exePaths.isNotEmpty) {
      return game.exePaths;
    }
    if (game.path.trim().isNotEmpty) {
      return <String>[game.path.trim()];
    }
    return <String>[];
  }

  /// 解析默认启动 exe
  String _resolveDefaultExe(GameItem game) {
    // 优先使用 path（已设置的默认 exe）
    final String primary = game.path.trim();
    if (primary.isNotEmpty && File(primary).existsSync()) {
      return primary;
    }
    // 从 exePaths 里找第一个有效的
    for (final String p in game.exePaths) {
      if (File(p).existsSync()) {
        return p;
      }
    }
    return primary;
  }

  /// 解析工作目录：优先游戏根目录，其次 exe 父目录
  String _resolveWorkingDirectory(GameItem game, String exePath) {
    final String dir = game.gameDir.trim();
    if (dir.isNotEmpty && Directory(dir).existsSync()) {
      return dir;
    }
    final File exe = File(exePath);
    return exe.parent.path;
  }

  /// 设置游戏默认启动 exe，并持久化到 Service
  Future<void> setDefaultExe(GameItem game, String exePath) async {
    await _service.updateGame(game.copyWith(path: exePath));
    await refreshAfterWrite();
  }

  /// 切换单个游戏的选中状态
  void toggleSelect(String gameId) {
    if (selectedIds.contains(gameId)) {
      selectedIds.remove(gameId);
    } else {
      selectedIds.add(gameId);
    }
  }

  /// 全选/取消全选
  void selectAll() {
    if (selectedIds.length == filteredGames.length) {
      selectedIds.clear();
    } else {
      selectedIds.assignAll(filteredGames.map((GameItem g) => g.id).toSet());
    }
  }

  /// 取消所有选中
  void clearSelection() => selectedIds.clear();

  /// 框选：用索引列表直接替换当前选中集合（供 UI 框选时调用）
  void setSelectedFromIndices(List<int> indices, List<GameItem> sourceList) {
    final Set<String> next = <String>{};
    for (final int i in indices) {
      if (i >= 0 && i < sourceList.length) {
        next.add(sourceList[i].id);
      }
    }
    applyBoxSelection(next);
  }

  /// 框选落的最终落点：**只有成员真的变了**才写进响应式集合。
  ///
  /// 框选拖拽每帧都会算一遍覆盖到的 id，但指针在同一个格子里挪动时结果是一样的；
  /// 旧实现无条件 assignAll → refresh()，导致每一帧都让整屏卡片的 Obx 重建
  /// （而它们每个都要读 isRunning / selectedIds / favoriteIds）。
  /// 返回 true 表示这次确实改动了选择。
  bool applyBoxSelection(Set<String> next) {
    if (next.length == selectedIds.length && next.every(selectedIds.contains)) {
      return false;
    }
    selectedIds.assignAll(next);
    return true;
  }

  /// 批量删除已选中游戏
  Future<void> batchDelete() async {
    final List<String> ids = selectedIds.toList();
    for (final String id in ids) {
      await _service.deleteGame(id);
    }
    selectedIds.clear();
    await refreshAfterWrite();
    _logger.info('批量删除完成，共删除 ${ids.length} 个游戏');
  }

  /// 批量刷新元数据（选中游戏）
  Future<void> batchRefreshMetadata() async {
    final List<GameItem> targets = games.where((GameItem g) => selectedIds.contains(g.id)).toList();
    for (final GameItem game in targets) {
      final GameSearchMetadata? meta = await _service.searchMetadataByName(game.name);
      if (meta == null) {
        continue;
      }
      await _service.updateGame(
        game.copyWith(
          name: meta.name.trim().isNotEmpty ? meta.name.trim() : game.name,
          company: meta.company.trim().isNotEmpty ? meta.company.trim() : game.company,
          summary: meta.summary.trim().isNotEmpty ? meta.summary.trim() : game.summary,
          rating: meta.rating > 0 ? meta.rating : game.rating,
          releaseDate: meta.releaseDate.trim().isNotEmpty
              ? meta.releaseDate.trim()
              : game.releaseDate,
          coverPath: meta.coverUrl.trim().isNotEmpty ? meta.coverUrl.trim() : game.coverPath,
        ),
      );
      _logger.info('批量刷新元数据完成: ${game.name}');
    }
    selectedIds.clear();
    await refreshAfterWrite();
  }

  String formatDuration(int seconds) {
    final int hour = seconds ~/ 3600;
    final int minute = (seconds % 3600) ~/ 60;
    if (hour == 0) {
      return '$minute 分钟';
    }
    return '$hour 小时 $minute 分钟';
  }
}
