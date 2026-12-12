import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:slime_works/core/services/ollama/ollama_service.dart';
import 'package:slime_works/core/services/ollama/ollama_settings_service.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/system_proxy.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';

/// 播放模式
enum PlayerPlayMode {
  sequential('顺序播放', StrokeIcons.repeat),
  loop('列表循环', StrokeIcons.repeat),
  singleLoop('单曲循环', StrokeIcons.repeatOne),
  shuffle('随机播放', StrokeIcons.shuffle);

  final String label;
  final StrokeIcon icon;
  const PlayerPlayMode(this.label, this.icon);
}

/// 音乐播放器 ViewModel
class MusicPlayerViewModel extends BaseViewModel {
  final Loggers _logger = Loggers(name: '播放器');

  // ── 播放列表 ─────────────────────────────────────────────────────────────
  final playlists = <music_api.Playlist>[].obs;
  final currentPlaylistId = Rxn<String>();

  // ── 目录 ─────────────────────────────────────────────────────────────────
  final folders = <music_api.FolderInfo>[].obs;

  /// 当前浏览的目录 ID，null 表示根级
  final currentFolderId = Rxn<String>();

  /// 面包屑导航路径
  final breadcrumbFolders = <music_api.FolderInfo>[].obs;

  // ── 音乐列表 ─────────────────────────────────────────────────────────────
  final currentItems = <music_api.MusicItem>[].obs;

  /// 读取当前播放列表；刷新失败不清空已有歌曲。
  final RxBool isPlaylistLoading = false.obs;
  final Rxn<Object> playlistError = Rxn<Object>();
  final Rxn<String> loadedPlaylistId = Rxn<String>();
  final RxBool isPlaylistsLoading = false.obs;
  final Rxn<Object> playlistsError = Rxn<Object>();
  int _playlistLoadGeneration = 0;

  /// 切换播放列表后的首次读取显示骨架；同一列表刷新则保留旧歌曲。
  bool get isInitialPlaylistLoading =>
      isPlaylistLoading.value &&
      loadedPlaylistId.value != currentPlaylistId.value;

  // ── 播放状态 ─────────────────────────────────────────────────────────────
  final isPlaying = false.obs;
  final currentIndex = (-1).obs;
  final currentPositionMs = 0.obs;
  final durationMs = 0.obs;
  final playMode = PlayerPlayMode.sequential.obs;

  // ── 当前播放歌曲信息 ──────────────────────────────────────────────────────
  final currentTitle = ''.obs;
  final currentArtist = Rxn<String>();
  final currentAlbum = Rxn<String>();
  final currentCoverPath = Rxn<String>();

  // ── 收藏 ─────────────────────────────────────────────────────────────────
  final favoriteItems = <music_api.MusicItem>[].obs;

  // ── 最近播放 ─────────────────────────────────────────────────────────────
  final recentRecords = <music_api.PlayRecordInfo>[].obs;

  // ── 均衡器 ───────────────────────────────────────────────────────────────
  final eqPresets = <music_api.EqualizerPresetInfo>[].obs;
  final currentEqPresetId = Rxn<String>();

  // ── 路径映射 ───────────────────────────────────────────────────────────────
  /// 拖拽导入的文件夹路径映射（树形结构）
  final pathMappings = <music_api.PathMappingNodeInfo>[].obs;

  static const _keyPathMappingDirs = 'music_player_path_mapping_dirs';

  /// 加载持久化的路径映射
  /// 性能修复（审计 #6）：扫描已改 async FFI 且本方法在 onInit 里不 await——
  /// 首屏先渲染，每个目录扫描到货后再逐个挂进 pathMappings 刷新 UI；
  /// 逐条 add 也让先扫完的目录先显示，不必等最慢的网络卷
  Future<void> _loadPathMappings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final entries = prefs.getStringList(_keyPathMappingDirs) ?? [];
      final validEntries = <String>[];
      for (final entry in entries) {
        final parts = entry.split('||');
        final dir = parts[0];
        final folderId = parts.length > 1 && parts[1].isNotEmpty ? parts[1] : null;
        if (await Directory(dir).exists()) {
          final mapping = await music_api.scanPathMapping(dirPath: dir);
          final mappingWithFolder = music_api.PathMappingNodeInfo(
            name: mapping.name,
            path: mapping.path,
            nodeType: mapping.nodeType,
            fileSize: mapping.fileSize,
            children: mapping.children,
            hasAudio: mapping.hasAudio,
            folderId: folderId,
          );
          // await 期间 VM 可能已销毁 / 用户可能已拖入同路径映射：去重防重复挂载
          if (_isDisposed) return;
          if (!pathMappings.any((m) => m.path == mappingWithFolder.path)) {
            pathMappings.add(mappingWithFolder);
          }
          validEntries.add(entry);
        }
      }
      // 清理不存在的路径
      if (validEntries.length != entries.length) {
        await prefs.setStringList(_keyPathMappingDirs, validEntries);
      }
    } catch (e) {
      _logger.info('[播放器] 加载路径映射失败: $e');
    }
  }

  /// 保存路径映射目录列表
  Future<void> _savePathMappingDirs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final entries = pathMappings.map((m) => '${m.path}||${m.folderId ?? ''}').toList();
      await prefs.setStringList(_keyPathMappingDirs, entries);
    } catch (e) {
      _logger.info('[播放器] 保存路径映射失败: $e');
    }
  }

  /// 移除路径映射
  Future<void> removePathMapping(String path) async {
    pathMappings.removeWhere((m) => m.path == path);
    await _savePathMappingDirs();
  }

  /// 刷新路径映射（重新扫描）
  Future<void> refreshPathMapping(String path) async {
    try {
      final index = pathMappings.indexWhere((m) => m.path == path);
      if (index >= 0 && await Directory(path).exists()) {
        final folderId = pathMappings[index].folderId;
        final mapping = await music_api.scanPathMapping(dirPath: path);
        // 扫描期间用户可能已移除该映射：按 path 重新定位，且保留原 folderId
        //（Rust 返回的 folderId 恒为 null，直接整节点替换会把映射从当前目录弄丢）
        final newIndex = pathMappings.indexWhere((m) => m.path == path);
        if (newIndex >= 0) {
          pathMappings[newIndex] = music_api.PathMappingNodeInfo(
            name: mapping.name,
            path: mapping.path,
            nodeType: mapping.nodeType,
            fileSize: mapping.fileSize,
            children: mapping.children,
            hasAudio: mapping.hasAudio,
            folderId: folderId,
          );
        }
      }
    } catch (e) {
      _logger.info('[播放器] 刷新路径映射失败: $e');
    }
  }

  // ── 搜索 ─────────────────────────────────────────────────────────────────
  final searchQuery = ''.obs;

  /// 是否正在导入音乐
  final isImporting = false.obs;

  /// 导入状态文本
  final importingStatus = ''.obs;

  /// 导入总进度（0.0~1.0），下载本地文件时实时更新；-1 表示不确定进度
  final importingProgress = (-1.0).obs;

  /// 导入任务代际号：每次发起导入自增，后台封面/延迟清理任务只允许
  /// 清理自己那一代的状态，避免旧任务的 finally 抹掉新导入的进度条
  int _importGeneration = 0;

  // ── 沉浸式播放 ───────────────────────────────────────────────────────────
  /// 是否进入沉浸式播放全屏
  final isImmersiveMode = false.obs;

  /// 是否显示歌词面板
  final showLyricsPanel = false.obs;

  /// 是否显示波形进度模式
  final showWaveformMode = false.obs;

  /// 当前歌词轨道列表（从 CUE 文件加载）
  final currentLyrics = <music_api.CueTrackInfo>[].obs;

  /// 当前高亮歌词索引
  final currentLyricIndex = (-1).obs;

  /// 当前音频波形数据（0.0~1.0 振幅数组）
  final currentWaveform = <double>[].obs;

  /// 波形数据是否正在加载
  final isWaveformLoading = false.obs;

  /// 音量（0~100）
  final volume = 100.obs;

  /// 是否正在翻译歌词
  final isTranslatingLyrics = false.obs;

  /// 翻译后的歌词（与 currentLyrics 一一对应，null 表示未翻译）
  final translatedLyrics = <String?>[].obs;

  // ── 音频播放器（media_kit） ───────────────────────────────────────────────
  // 注意：_player 必须是 final，热重载时不能替换或 dispose，
  // 否则 mpv 的 C 线程回调会触发 DLRT_GetFfiCallbackMetadata 崩溃。
  // 延迟到 _initPlayer 里第一次访问再创建：media_kit 不再随应用启动加载，
  // 没进过音乐页就不会把 libmpv 的常驻内存背在身上
  late final Player _player = Player(
    configuration: const PlayerConfiguration(bufferSize: 64 * 1024 * 1024),
  );
  StreamSubscription? _positionSub;
  StreamSubscription? _durationSub;
  StreamSubscription? _playingSub;
  StreamSubscription? _completedSub;
  bool _playerReady = false;
  bool _isDisposed = false;
  bool _isSwitching = false;

  // ── 播放进度持久化 ─────────────────────────────────────────────────────
  static const _keyLastItemId = 'music_player_last_item_id';
  static const _keyLastPosition = 'music_player_last_position_ms';
  static const _keyLastPlaylistId = 'music_player_last_playlist_id';
  Timer? _savePositionTimer;

  @override
  void onInit() {
    super.onInit();
    _initPlayer();
    _loadFolders();
    _loadPlaylists();
    _loadPathMappings();
    _restorePlaybackPosition();
  }

  void _initPlayer() {
    MediaKit.ensureInitialized();
    // 监听播放位置
    _positionSub = _player.stream.position.listen((pos) {
      currentPositionMs.value = pos.inMilliseconds;
      _updateLyricIndex(pos.inMilliseconds);
    });

    // 监听时长变化
    _durationSub = _player.stream.duration.listen((dur) {
      if (dur.inMilliseconds > 0) {
        durationMs.value = dur.inMilliseconds;
      }
    });

    // 监听播放状态
    _playingSub = _player.stream.playing.listen((playing) {
      isPlaying.value = playing;
    });

    // 监听播放完毕，自动切歌
    _completedSub = _player.stream.completed.listen((completed) {
      if (completed) {
        _onPlaybackCompleted();
      }
    });

    // 每 5 秒保存一次播放进度
    _savePositionTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _savePlaybackPosition();
    });
  }

  /// 播放完毕回调
  void _onPlaybackCompleted() {
    switch (playMode.value) {
      case PlayerPlayMode.singleLoop:
        _player.seek(Duration.zero);
        _player.play();
        break;
      case PlayerPlayMode.loop:
        playNext();
        break;
      case PlayerPlayMode.sequential:
        final next = currentIndex.value + 1;
        if (next < currentItems.length) {
          playItem(next);
        } else {
          isPlaying.value = false;
        }
        break;
      case PlayerPlayMode.shuffle:
        playNext();
        break;
    }
  }

  // ── 播放进度持久化方法 ──────────────────────────────────────────────────

  /// 保存当前播放进度到 SharedPreferences
  void _savePlaybackPosition() {
    // 越界守卫：切列表/删歌后 currentIndex 可能超出新列表范围，
    // 定时器每 5 秒触发一次，不查上界会周期性抛 RangeError
    if (currentIndex.value < 0 ||
        currentIndex.value >= currentItems.length) {
      return;
    }
    final item = currentItems[currentIndex.value];
    final positionMs = currentPositionMs.value;
    final durationMs = this.durationMs.value;
    // 如果播放进度超过 95%，视为已播完，下次从头开始
    final savePos = (durationMs > 0 && positionMs > durationMs * 0.95) ? 0 : positionMs;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setString(_keyLastItemId, item.id);
      prefs.setInt(_keyLastPosition, savePos);
      prefs.setString(_keyLastPlaylistId, currentPlaylistId.value ?? '');
    });
  }

  /// 从 SharedPreferences 恢复上次播放进度
  Future<void> _restorePlaybackPosition() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastItemId = prefs.getString(_keyLastItemId);
      final lastPosition = prefs.getInt(_keyLastPosition) ?? 0;
      final lastPlaylistId = prefs.getString(_keyLastPlaylistId);

      if (lastItemId == null || lastItemId.isEmpty) return;

      // 等待播放列表加载完成
      await Future.delayed(const Duration(milliseconds: 300));

      // 如果有上次的播放列表，先切换到该列表
      if (lastPlaylistId != null && lastPlaylistId.isNotEmpty) {
        final playlist = playlists.firstWhereOrNull((p) => p.id == lastPlaylistId);
        if (playlist != null) {
          await _loadPlaylistItems(lastPlaylistId);
        }
      }

      // 在当前列表中找到上次的歌曲
      final idx = currentItems.indexWhere((item) => item.id == lastItemId);
      if (idx >= 0) {
        currentIndex.value = idx;
        final item = currentItems[idx];
        currentTitle.value = item.title;
        currentArtist.value = item.artist;
        currentAlbum.value = item.album;
        currentCoverPath.value = item.coverPath;
        durationMs.value = item.durationMs != null ? item.durationMs!.toInt() : 0;
        _loadLyrics(item.filePath);
        _loadWaveform(item.filePath);

        // 打开音频但不自动播放
        final uri = item.filePath.startsWith('http')
            ? item.filePath
            : Uri.file(item.filePath).toString();
        await _player.open(Media(uri), play: false);
        _playerReady = true;

        // 恢复播放进度
        if (lastPosition > 0) {
          await _player.seek(Duration(milliseconds: lastPosition));
        }
        _logger.info('[播放器] 恢复上次播放: ${item.title}, 进度: ${lastPosition}ms');
      }
    } catch (e) {
      _logger.info('[播放器] 恢复播放进度失败: $e');
    }
  }

  @override
  void onClose() {
    _isDisposed = true;
    _savePlaybackPosition();
    _savePositionTimer?.cancel();
    // 先取消所有订阅
    _positionSub?.cancel();
    _positionSub = null;
    _durationSub?.cancel();
    _durationSub = null;
    _playingSub?.cancel();
    _playingSub = null;
    _completedSub?.cancel();
    _completedSub = null;
    // 再 dispose Player
    _player.dispose();
    super.onClose();
  }

  /// 热重载前调用：只取消订阅并重新订阅，不 dispose Player。
  /// dispose Player 会触发 mpv shutdown，其 C 线程回调在 isolate 回收后
  /// 导致 DLRT_GetFfiCallbackMetadata 崩溃，因此必须让 Player 跨热重载存活。
  void disposeForHotReload() {
    _savePlaybackPosition();
    _savePositionTimer?.cancel();

    // 取消旧订阅
    _positionSub?.cancel();
    _positionSub = null;
    _durationSub?.cancel();
    _durationSub = null;
    _playingSub?.cancel();
    _playingSub = null;
    _completedSub?.cancel();
    _completedSub = null;

    // 不 dispose Player，不替换 Player，只重新订阅
    _isDisposed = false;
    _isSwitching = false;
    _playerReady = _player.state.playing || _player.state.duration.inMilliseconds > 0;
    _initPlayer();

    // 从 Player 同步当前状态，避免热重载后 UI 状态不同步
    isPlaying.value = _player.state.playing;
    currentPositionMs.value = _player.state.position.inMilliseconds;
    durationMs.value = _player.state.duration.inMilliseconds;
  }

  // ── 目录操作 ─────────────────────────────────────────────────────────────

  Future<void> _loadFolders() async {
    try {
      folders.value = music_api.getAllFolders();
    } catch (e) {
      _logger.info('[播放器] 加载目录失败: $e');
    }
  }

  /// 进入指定目录
  Future<void> navigateToFolder(String? folderId) async {
    currentFolderId.value = folderId;
    await _loadPlaylists();
    _updateBreadcrumb(folderId);
  }

  /// 返回上级目录
  Future<void> navigateUp() async {
    final current = currentFolderId.value;
    if (current == null) return;
    final folder = folders.firstWhereOrNull((f) => f.id == current);
    await navigateToFolder(folder?.parentId);
  }

  /// 更新面包屑导航
  void _updateBreadcrumb(String? folderId) {
    breadcrumbFolders.clear();
    if (folderId == null) return;
    // 从当前目录向上回溯构建路径
    final path = <music_api.FolderInfo>[];
    var current = folders.firstWhereOrNull((f) => f.id == folderId);
    while (current != null) {
      path.insert(0, current);
      current = current.parentId != null
          ? folders.firstWhereOrNull((f) => f.id == current!.parentId)
          : null;
    }
    breadcrumbFolders.value = path;
  }

  /// 获取当前目录下的子目录
  List<music_api.FolderInfo> get currentSubFolders {
    return folders.where((f) => f.parentId == currentFolderId.value).toList();
  }

  /// 获取当前目录下的播放列表
  List<music_api.Playlist> get currentFolderPlaylists {
    return playlists.where((p) => p.folderId == currentFolderId.value).toList();
  }

  /// 创建子目录
  Future<void> createSubFolder(String name) async {
    try {
      final folder = music_api.createFolder(name: name, parentId: currentFolderId.value);
      folders.add(folder);
    } catch (e) {
      _logger.info('[播放器] 创建目录失败: $e');
    }
  }

  /// 重命名目录
  Future<void> renameFolder(String folderId, String name) async {
    try {
      music_api.renameFolder(folderId: folderId, name: name);
      await _loadFolders();
    } catch (e) {
      _logger.info('[播放器] 重命名目录失败: $e');
    }
  }

  /// 删除目录
  Future<void> deleteFolder(String folderId) async {
    try {
      music_api.deleteFolder(folderId: folderId);
      await _loadFolders();
      await _loadPlaylists();
    } catch (e) {
      _logger.info('[播放器] 删除目录失败: $e');
    }
  }

  // ── 播放列表操作 ─────────────────────────────────────────────────────────

  Future<void> _loadPlaylists() async {
    isPlaylistsLoading.value = true;
    playlistsError.value = null;
    try {
      // 初始化数据库
      music_api.musicInitializeDb();
      // 确保默认播放列表存在
      final allPlaylists = music_api.getAllPlaylists();
      if (allPlaylists.isEmpty) {
        music_api.ensureDefaultPlaylist();
      }
      final list = music_api.getPlaylistsByFolder(folderId: currentFolderId.value);
      playlists.value = list;
      if (currentPlaylistId.value == null && playlists.isNotEmpty) {
        await selectPlaylist(playlists.first.id);
      }
    } catch (error) {
      _logger.info('[播放器] 加载播放列表失败: $error');
      playlistsError.value = error;
    } finally {
      isPlaylistsLoading.value = false;
    }
  }

  Future<void> selectPlaylist(String playlistId) async {
    currentPlaylistId.value = playlistId;
    await _loadPlaylistItems(playlistId);
  }

  Future<void> _loadPlaylistItems(String playlistId) async {
    final generation = ++_playlistLoadGeneration;
    isPlaylistLoading.value = true;
    playlistError.value = null;
    try {
      // 记住正在播的曲目 id，换新列表后按 id 重新定位索引：
      // 直接沿用旧 index 会越界（短列表）或指向错曲
      final String? playingId =
          (currentIndex.value >= 0 && currentIndex.value < currentItems.length)
              ? currentItems[currentIndex.value].id
              : null;
      final items = await music_api.getPlaylistItems(playlistId: playlistId);
      // async FFI 到货时用户可能已切到别的列表，写回前校验，避免旧列表覆盖新列表
      if (currentPlaylistId.value != playlistId ||
          generation != _playlistLoadGeneration) {
        return;
      }
      currentItems.value = items;
      loadedPlaylistId.value = playlistId;
      playlistError.value = null;
      if (playingId != null) {
        final newIndex = items.indexWhere((i) => i.id == playingId);
        currentIndex.value = newIndex; // 不在新列表则 -1（无选中）
      } else {
        currentIndex.value = -1;
      }
      // 后台修复缺失的元数据（时长等）
      _repairMetadataInBackground(playlistId);
    } catch (error) {
      _logger.info('[播放器] 加载音乐列表失败: $error');
      if (currentPlaylistId.value == playlistId &&
          generation == _playlistLoadGeneration) {
        playlistError.value = error;
      }
    } finally {
      if (generation == _playlistLoadGeneration) {
        isPlaylistLoading.value = false;
      }
    }
  }

  /// 后台修复缺失的元数据
  void _repairMetadataInBackground(String playlistId) {
    // 检查是否有时长缺失的条目
    final hasMissing = currentItems.any((i) => i.durationMs == null);
    if (!hasMissing) return;
    Future(() async {
      try {
        final count = await music_api.repairMissingMetadata(playlistId: playlistId);
        if (count > BigInt.zero) {
          _logger.info('[播放器] 修复了 ${count.toInt()} 条元数据');
          // 修复期间用户可能已切到别的列表，写回前校验，避免旧列表覆盖新列表
          if (currentPlaylistId.value == playlistId) {
            final refreshed = await music_api.getPlaylistItems(playlistId: playlistId);
            // await 期间也可能切列表，到货后再校验一次
            if (currentPlaylistId.value == playlistId) {
              currentItems.value = refreshed;
            }
          }
        }
      } catch (e) {
        _logger.info('[播放器] 修复元数据失败: $e');
      }
    });
  }

  Future<void> createPlaylist(String name) async {
    try {
      music_api.createPlaylistInFolder(name: name, folderId: currentFolderId.value);
      await _loadPlaylists();
      // 选中新创建的列表
      final newList = music_api.getPlaylistsByFolder(folderId: currentFolderId.value);
      if (newList.isNotEmpty) {
        await selectPlaylist(newList.last.id);
      }
    } catch (e) {
      _logger.info('[播放器] 创建播放列表失败: $e');
    }
  }

  Future<void> renamePlaylist(String playlistId, String name) async {
    try {
      music_api.renamePlaylist(playlistId: playlistId, name: name);
      await _loadPlaylists();
    } catch (e) {
      _logger.info('[播放器] 重命名播放列表失败: $e');
    }
  }

  Future<void> deletePlaylist(String playlistId) async {
    try {
      music_api.deletePlaylist(playlistId: playlistId);
      await _loadPlaylists();
      if (currentPlaylistId.value == playlistId) {
        currentPlaylistId.value = playlists.isNotEmpty ? playlists.first.id : null;
        if (currentPlaylistId.value != null) {
          await selectPlaylist(currentPlaylistId.value!);
        } else {
          currentItems.clear();
        }
      }
    } catch (e) {
      _logger.info('[播放器] 删除播放列表失败: $e');
    }
  }

  // ── 音乐导入 ─────────────────────────────────────────────────────────────

  Future<void> importMusicFolder(String folderPath) async {
    final pid = currentPlaylistId.value;
    if (pid == null) return;
    final gen = ++_importGeneration;
    isImporting.value = true;
    importingStatus.value = '正在扫描音乐文件...';
    try {
      await music_api.importMusicFolder(playlistId: pid, folderPath: folderPath);
      importingStatus.value = '导入完成，正在刷新列表...';
      await _loadPlaylistItems(pid);
      await _loadPlaylists();
      importingStatus.value = '正在提取封面...';
      // 后台提取封面
      _extractCoversInBackground(pid, gen);
      // 后台预计算波形
      _precomputeWaveformsInBackground(pid);
    } catch (e) {
      _logger.info('[播放器] 导入音乐文件夹失败: $e');
      importingStatus.value = '导入失败: $e';
    } finally {
      // 封面提取是后台的，不阻塞 finally；只清理自己这一代的导入状态
      Future.delayed(AppMotion.dwell, () {
        if (gen == _importGeneration &&
            importingStatus.value.contains('提取封面')) {
          isImporting.value = false;
          importingStatus.value = '';
        }
      });
    }
  }

  Future<void> importMusicPaths(List<String> paths) async {
    final pid = currentPlaylistId.value;
    if (pid == null) return;
    final gen = ++_importGeneration;
    isImporting.value = true;
    importingStatus.value = '正在导入音乐...';
    try {
      await music_api.importMusicPaths(playlistId: pid, paths: paths);
      await _loadPlaylistItems(pid);
      await _loadPlaylists();
      _extractCoversInBackground(pid, gen);
      _precomputeWaveformsInBackground(pid);
    } catch (e) {
      _logger.info('[播放器] 导入音乐失败: $e');
      importingStatus.value = '导入失败: $e';
    } finally {
      Future.delayed(AppMotion.dwell, () {
        if (gen == _importGeneration) {
          isImporting.value = false;
          importingStatus.value = '';
        }
      });
    }
  }

  /// 后台提取封面（[gen] 为发起时的导入代际号，防止旧任务清理新任务状态）
  void _extractCoversInBackground(String playlistId, int gen) {
    Future(() async {
      try {
        final count = await music_api.batchExtractCovers(playlistId: playlistId);
        if (count > BigInt.zero) {
          if (gen == _importGeneration) {
            importingStatus.value = '已提取 ${count.toInt()} 个封面';
          }
          // 只在用户仍停留在该列表时刷新，避免旧列表数据覆盖新列表
          if (currentPlaylistId.value == playlistId) {
            await _loadPlaylistItems(playlistId);
          }
        }
      } catch (e) {
        _logger.info('[播放器] 后台提取封面失败: $e');
      } finally {
        if (gen == _importGeneration) {
          isImporting.value = false;
          importingStatus.value = '';
        }
      }
    });
  }

  /// 后台预计算波形数据（缓存到磁盘，后续播放时直接读取）
  void _precomputeWaveformsInBackground(String playlistId) {
    Future(() async {
      try {
        final items = await music_api.getPlaylistItems(playlistId: playlistId);
        int computed = 0;
        for (final item in items) {
          try {
            await music_api.extractWaveform(audioFilePath: item.filePath, samples: 200);
            computed++;
          } catch (_) {}
        }
        if (computed > 0) {
          _logger.info('[播放器] 预计算波形: $computed 首');
        }
      } catch (e) {
        _logger.info('[播放器] 预计算波形失败: $e');
      }
    });
  }

  /// 打开文件选择器导入音乐
  Future<void> pickAndImportFiles() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'mp3',
        'flac',
        'aac',
        'm4a',
        'ogg',
        'opus',
        'wav',
        'wma',
        'ape',
        'aiff',
        'alac',
      ],
      allowMultiple: true,
    );
    if (result != null && result.paths.isNotEmpty) {
      final paths = result.paths.whereType<String>().toList();
      await importMusicPaths(paths);
    }
  }

  /// 打开文件夹选择器导入音乐
  Future<void> pickAndImportFolder() async {
    final result = await FilePicker.platform.getDirectoryPath();
    if (result != null) {
      await importMusicFolder(result);
    }
  }

  /// 拖拽导入
  /// 文件夹→扫描路径映射（显示完整文件/文件夹结构），如果含音频则自动新建播放列表
  /// 多个音频文件→导入到当前目录的当前播放列表
  Future<void> importDroppedPaths(List<String> paths) async {
    final folders = <String>[];
    final files = <String>[];
    for (final p in paths) {
      final entity = FileSystemEntity.typeSync(p);
      if (entity == FileSystemEntityType.directory) {
        folders.add(p);
      } else if (entity == FileSystemEntityType.file) {
        files.add(p);
      }
    }
    // 文件夹：扫描路径映射，含音频则自动新建播放列表
    for (final folder in folders) {
      final dirName = Directory(folder).path.split(Platform.pathSeparator).last;
      try {
        // 扫描路径映射（显示完整文件/文件夹结构）
        final mapping = await music_api.scanPathMapping(dirPath: folder);
        // 关联到当前文件夹
        final mappingWithFolder = music_api.PathMappingNodeInfo(
          name: mapping.name,
          path: mapping.path,
          nodeType: mapping.nodeType,
          fileSize: mapping.fileSize,
          children: mapping.children,
          hasAudio: mapping.hasAudio,
          folderId: currentFolderId.value,
        );
        pathMappings.add(mappingWithFolder);

        // 如果文件夹包含音频文件，自动创建子目录 + 播放列表并导入
        if (mapping.hasAudio) {
          final newFolder = music_api.createFolder(name: dirName, parentId: currentFolderId.value);
          final pl = music_api.createPlaylistInFolder(name: dirName, folderId: newFolder.id);
          await music_api.importMusicFolder(playlistId: pl.id, folderPath: folder);
          // 拖拽自动建列表的导入不占用前台导入状态条，代际号取当前值即可
          _extractCoversInBackground(pl.id, _importGeneration);
          _precomputeWaveformsInBackground(pl.id);
        }
      } catch (e) {
        _logger.info('[播放器] 拖拽导入文件夹失败: $e');
      }
    }
    // 多个音频文件：导入到当前播放列表
    if (files.isNotEmpty) {
      final pid = currentPlaylistId.value;
      if (pid != null) {
        await importMusicPaths(files);
      } else {
        // 当前目录没有播放列表，自动创建一个
        await createPlaylist('导入的音乐');
        final newPid = currentPlaylistId.value;
        if (newPid != null) {
          await importMusicPaths(files);
        }
      }
    }
    // 刷新
    await _loadFolders();
    await _loadPlaylists();
    await _savePathMappingDirs();
  }

  // ── ASMR 链接导入 ─────────────────────────────────────────────────────────

  // asmr.one API 地址（前端 preconnect 暴露）
  static const _asmrApiBase = 'https://api.asmr-200.com';

  /// 缓存的系统代理设置，避免每次请求都调用 scutil
  String? _cachedSystemProxy;
  bool _proxyChecked = false;

  /// 读取 macOS 系统代理设置
  /// Dart 的 HttpClient 不会自动读取 macOS 系统代理，只读 HTTP_PROXY 环境变量
  /// 而 asmr.one 的 API 在国内需走代理才能访问，故需手动读取系统代理配置
  String? _getSystemProxy() {
    if (_proxyChecked) return _cachedSystemProxy;
    _proxyChecked = true;
    if (!Platform.isMacOS) return null;
    try {
      final result = Process.runSync('scutil', ['--proxy']);
      final output = result.stdout as String;
      // 优先 HTTPS 代理
      final httpsEnable = RegExp(r'HTTPSEnable\s*:\s*(\d+)').firstMatch(output);
      final httpsHost = RegExp(r'HTTPSProxy\s*:\s*(\S+)').firstMatch(output);
      final httpsPort = RegExp(r'HTTPSPort\s*:\s*(\d+)').firstMatch(output);
      if (httpsEnable?.group(1) == '1' && httpsHost != null && httpsPort != null) {
        _cachedSystemProxy = 'PROXY ${httpsHost.group(1)}:${httpsPort.group(1)}';
        return _cachedSystemProxy;
      }
      // 其次 HTTP 代理
      final httpEnable = RegExp(r'HTTPEnable\s*:\s*(\d+)').firstMatch(output);
      final httpHost = RegExp(r'HTTPProxy\s*:\s*(\S+)').firstMatch(output);
      final httpPort = RegExp(r'HTTPPort\s*:\s*(\d+)').firstMatch(output);
      if (httpEnable?.group(1) == '1' && httpHost != null && httpPort != null) {
        _cachedSystemProxy = 'PROXY ${httpHost.group(1)}:${httpPort.group(1)}';
        return _cachedSystemProxy;
      }
    } catch (_) {
      // scutil 不可用或解析失败，走直连
    }
    return null;
  }

  /// 创建走系统代理、且只对本地/内网放宽证书校验的 Dio 实例
  Dio _createNetworkDio() {
    final proxy = _getSystemProxy();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        headers: {'User-Agent': 'Mozilla/5.0'},
        responseType: ResponseType.json,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => SystemProxy.createClient(proxyRule: proxy),
    );
    return dio;
  }

  /// 从 URL 中提取 RJ/BJ/VJ 编号
  String? _extractWorkCode(String url) {
    final match = RegExp(r'([RBV]J\d{6,8})', caseSensitive: false).firstMatch(url);
    return match?.group(1)?.toUpperCase();
  }

  /// 将 RJ 编号转为 API 路径用的数字 ID（去前缀，保留前导0）
  /// 例：RJ01292783 → 01292783
  String? _workCodeToApiId(String? workCode) {
    if (workCode == null) return null;
    final digits = workCode.replaceAll(RegExp(r'^[RBV]J', caseSensitive: false), '');
    return digits.isEmpty ? null : digits;
  }

  /// 递归构建 ASMR 树结构
  AsmrTreeNode _buildAsmrNode(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? 'other';
    final title = (json['title'] as String?)?.trim() ?? '未命名';
    final downloadUrl = json['mediaDownloadUrl'] as String?;
    final streamUrl = json['mediaStreamUrl'] as String?;
    final size = (json['size'] as num?)?.toInt();
    final durSec = (json['duration'] as num?)?.toDouble();
    final children = json['children'] as List<dynamic>?;
    // 默认选中音频文件
    final selected = type == 'audio';
    return AsmrTreeNode(
      type: type,
      title: title,
      downloadUrl: downloadUrl,
      streamUrl: streamUrl,
      sizeBytes: size,
      durationSec: durSec,
      selected: selected,
      children: children?.map((c) => _buildAsmrNode(c as Map<String, dynamic>)).toList(),
    );
  }

  /// 从 asmr.one 链接获取作品信息（标题 + 封面 + 完整树结构）
  Future<AsmrWorkInfo?> _fetchAsmrWorkInfo(String url) async {
    try {
      final workCode = _extractWorkCode(url);
      if (workCode == null) {
        _logger.info('[播放器] ASMR链接中未找到作品编号');
        return null;
      }
      final apiId = _workCodeToApiId(workCode)!;
      final dio = _createNetworkDio();

      // Step1: guest 登录
      final loginResp = await dio.post<dynamic>(
        '$_asmrApiBase/api/auth/me',
        data: {'name': 'guest', 'password': 'guest'},
        options: Options(headers: {'authorization': '', 'Content-Type': 'application/json'}),
      );
      final token = (loginResp.data as Map<String, dynamic>)['token'] as String?;
      if (token == null || token.isEmpty) {
        _logger.info('[播放器] ASMR guest登录未返回token');
        return null;
      }
      final authHeader = {'Authorization': 'Bearer $token'};

      // Step2: workInfo 拿标题和封面
      final infoResp = await dio.get<dynamic>(
        '$_asmrApiBase/api/workInfo/$apiId',
        options: Options(headers: authHeader),
      );
      final infoData = infoResp.data as Map<String, dynamic>;
      final title = (infoData['title'] as String?)?.trim();
      if (title == null || title.isEmpty) {
        _logger.info('[播放器] ASMR workInfo 无标题, id=$apiId');
        return null;
      }
      final coverUrl = infoData['mainCoverUrl'] as String?;

      // Step3: tracks 拿完整树
      final tracksResp = await dio.get<dynamic>(
        '$_asmrApiBase/api/tracks/$apiId?v=2',
        options: Options(headers: authHeader),
      );
      final tracksList = tracksResp.data as List<dynamic>;
      final tree = tracksList.map((n) => _buildAsmrNode(n as Map<String, dynamic>)).toList();
      _logger.info('[播放器] ASMR $workCode 标题=$title, 封面=${coverUrl != null}');
      return AsmrWorkInfo(title: title, coverUrl: coverUrl, tree: tree);
    } catch (e) {
      _logger.info('[播放器] 抓取ASMR作品信息失败: $e');
      return null;
    }
  }

  /// ASMR 链接导入：根据选项决定下载本地文件或导入远程流地址。
  /// [downloadLocal] 为真时下载音频到系统「下载/asmr/RJ{work}」并扫描入库；
  /// [remoteStream] 为真且未下载时，按远程流地址导入。
  /// [formats] 为要下载的格式集合（mp3/wav 等，仅下载模式有效）。
  Future<String?> importAsmrLink(
    String url, {
    bool downloadLocal = true,
    bool remoteStream = false,
    Set<String> formats = const {'mp3'},
  }) async {
    isImporting.value = true;
    importingProgress.value = -1;
    importingStatus.value = '正在获取ASMR作品信息...';
    try {
      final info = await _fetchAsmrWorkInfo(url);
      if (info == null || info.tracks.isEmpty) {
        importingStatus.value = '获取ASMR作品信息失败';
        return null;
      }

      String? playlistId;
      if (downloadLocal && formats.isNotEmpty) {
        playlistId = await _downloadAndImport(info, url, formats);
      } else if (remoteStream) {
        playlistId = await _importRemoteStream(info);
      }

      if (playlistId == null) {
        if (importingStatus.value == '获取ASMR作品信息失败') return null;
        importingStatus.value = '导入失败';
        return null;
      }

      // 刷新数据并切换到新列表
      await _loadFolders();
      final asmrFolder = _findOrCreateAsmrFolder();
      if (asmrFolder != null) await navigateToFolder(asmrFolder.id);
      await selectPlaylist(playlistId);
      return playlistId;
    } catch (e) {
      _logger.info('[播放器] ASMR链接导入失败: $e');
      importingStatus.value = '导入失败: $e';
      return null;
    } finally {
      Future.delayed(AppMotion.dwellLong, () {
        isImporting.value = false;
        importingStatus.value = '';
        importingProgress.value = -1;
      });
    }
  }

  /// 下载本地模式：把所选格式的音频下载到系统「下载/asmr/RJ{work}」，再扫描入库
  Future<String?> _downloadAndImport(AsmrWorkInfo info, String url, Set<String> formats) async {
    importingStatus.value = '正在创建ASMR目录结构...';
    final asmrFolder = _findOrCreateAsmrFolder();
    if (asmrFolder == null) {
      importingStatus.value = '创建ASMR文件夹失败';
      return null;
    }

    final workCode = _extractWorkCode(url);
    final root = '${_downloadsDir()}/asmr/RJ${_workCodeDirName(workCode)}';

    // 按格式收集待下载的音频文件（保留树内相对目录）
    final entries = <({String relDir, String title, String url, int size})>[];
    for (final n in info.tree) {
      _collectDownloads(n, '', formats, entries);
    }
    if (entries.isEmpty) {
      importingStatus.value = '所选格式无可用音轨';
      return null;
    }

    importingStatus.value = '正在创建播放列表「${info.title}」...';
    final playlist = music_api.createPlaylistInFolder(name: info.title, folderId: asmrFolder.id);

    // 统计总字节数用于整体进度
    final totalBytes = entries.fold<int>(0, (s, e) => s + (e.size > 0 ? e.size : 0));
    var doneBytes = 0;

    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final dir = e.relDir.isEmpty ? root : '$root/${e.relDir}';
      Directory(dir).createSync(recursive: true);
      final savePath = '$dir/${e.title}';
      final idx = i + 1;
      importingProgress.value = totalBytes > 0 ? doneBytes / totalBytes : -1;
      importingStatus.value = '正在下载 ($idx/${entries.length}) ${e.title}';
      try {
        await _streamDownload(e.url, savePath, e.size, (recv) {
          importingStatus.value = '正在下载 ($idx/${entries.length}) ${e.title} ${_fmtBytes(recv)}';
          if (totalBytes > 0) {
            importingProgress.value = (doneBytes + recv) / totalBytes;
          }
        });
      } catch (err) {
        _logger.info('[播放器] 下载文件失败: ${e.title} $err');
        importingStatus.value = '下载失败: ${e.title}';
      }
      doneBytes += e.size > 0 ? e.size : 0;
    }

    importingProgress.value = -1;
    importingStatus.value = '正在扫描入库...';
    final items = await music_api.importMusicFolder(playlistId: playlist.id, folderPath: root);

    importingStatus.value = '已下载并导入 ${items.length} 首';
    _logger.info('[播放器] ASMR下载入库完成: ${info.title}, ${items.length}首');
    return playlist.id;
  }

  /// 远程流模式：在 asmr 文件夹下创建播放列表并批量导入远程音乐项
  Future<String?> _importRemoteStream(AsmrWorkInfo info) async {
    importingStatus.value = '正在创建ASMR目录结构...';
    final asmrFolder = _findOrCreateAsmrFolder();
    if (asmrFolder == null) {
      importingStatus.value = '创建ASMR文件夹失败';
      return null;
    }

    importingStatus.value = '正在创建播放列表「${info.title}」...';
    final playlist = music_api.createPlaylistInFolder(name: info.title, folderId: asmrFolder.id);

    importingStatus.value = '正在导入 ${info.tracks.length} 首音轨...';
    final remoteItems = info.tracks
        .where((a) => a.playUrl != null)
        .map(
          (a) => music_api.RemoteMusicItem(
            title: a.title,
            url: a.playUrl!,
            durationMs: a.durationMs != null ? BigInt.from(a.durationMs!) : null,
            trackNumber: null,
          ),
        )
        .toList();
    await music_api.addRemoteMusicItems(playlistId: playlist.id, items: remoteItems);

    importingStatus.value = '已导入 ${remoteItems.length} 首音轨';
    return playlist.id;
  }

  /// 递归收集指定格式的音频文件（folder -> 目录，audio -> 文件）
  void _collectDownloads(
    AsmrTreeNode node,
    String baseDir,
    Set<String> formats,
    List<({String relDir, String title, String url, int size})> out,
  ) {
    if (node.type == 'folder') {
      final dir = baseDir.isEmpty ? node.title : '$baseDir/${node.title}';
      for (final c in node.children) {
        _collectDownloads(c, dir, formats, out);
      }
      return;
    }
    if (node.type != 'audio') return;
    final url = node.downloadUrl ?? node.streamUrl;
    if (url == null) return;
    final lower = node.title.toLowerCase();
    final matched = formats.any((f) => lower.endsWith('.${f.toLowerCase()}'));
    if (!matched) return;
    out.add((relDir: baseDir, title: node.title, url: url, size: node.sizeBytes ?? 0));
  }

  /// 系统下载目录
  String _downloadsDir() {
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null) return '$home/Downloads';
    } else if (Platform.isWindows) {
      final profile = Platform.environment['USERPROFILE'];
      if (profile != null) return '$profile/Downloads';
    }
    return Directory.systemTemp.path;
  }

  /// RJ 编号去掉前缀和前导0作为目录名（例：RJ01418453 -> 1418453）
  String _workCodeDirName(String? workCode) {
    if (workCode == null) return 'unknown';
    final digits = workCode.replaceFirst(RegExp(r'^[RBV]J', caseSensitive: false), '');
    final trimmed = digits.replaceFirst(RegExp(r'^0+'), '');
    return trimmed.isEmpty ? 'unknown' : trimmed;
  }

  /// 字节数格式化
  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0B';
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)}MB';
  }

  /// 流式下载文件（走系统代理 + 本地/内网才放宽证书校验，支持基于 Range 的断点续传），
  /// 通过 [onProgress] 回调已接收字节数
  Future<void> _streamDownload(
    String url,
    String savePath,
    int expectedSize,
    void Function(int received) onProgress,
  ) async {
    final proxy = _getSystemProxy();
    final client = SystemProxy.createClient(proxyRule: proxy);
    try {
      final file = File(savePath);
      var exist = file.existsSync() ? file.lengthSync() : 0;
      // 文件已完整，直接跳过
      if (expectedSize > 0 && exist >= expectedSize) {
        onProgress(exist);
        return;
      }
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (exist > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$exist-');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        throw Exception('HTTP ${response.statusCode}');
      }
      // 发过 Range 但服务器回 200：说明它不支持断点续传、返回的是完整文件，
      // 此时必须截断重写；继续 append 会得到「半截+完整」的损坏文件，
      // 且长度超过 expectedSize 反而通过完整性校验、永久跳过重下。
      final isResume =
          exist > 0 && response.statusCode == HttpStatus.partialContent;
      if (!isResume) exist = 0;
      final raf = file.openWrite(
        mode: isResume ? FileMode.writeOnlyAppend : FileMode.write,
      );
      var received = exist;
      await for (final chunk in response) {
        raf.add(chunk);
        received += chunk.length;
        onProgress(received);
        // 事件循环让位，避免长下载阻塞 UI
        await Future.delayed(Duration.zero);
      }
      await raf.flush();
      await raf.close();
      if (expectedSize > 0 && received < expectedSize) {
        throw Exception('下载不完整 $received/$expectedSize');
      }
    } finally {
      client.close();
    }
  }

  /// 在系统资源管理器中显示并选中文件
  Future<void> revealInFileManager(String filePath) async {
    try {
      if (filePath.startsWith('http')) return;
      final file = File(filePath);
      if (!file.existsSync()) return;
      if (Platform.isMacOS) {
        await Process.run('open', ['-R', filePath]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', ['/select,$filePath']);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [file.parent.path]);
      }
    } catch (e) {
      _logger.info('[播放器] 打开资源管理器失败: $e');
    }
  }

  /// 查找或创建当前目录下的 asmr 子文件夹
  music_api.FolderInfo? _findOrCreateAsmrFolder() {
    try {
      // 在当前目录的子文件夹中查找名为 asmr 的
      final existing = folders.firstWhereOrNull(
        (f) => f.parentId == currentFolderId.value && f.name == 'asmr',
      );
      if (existing != null) return existing;
      // 不存在则创建
      final created = music_api.createFolder(name: 'asmr', parentId: currentFolderId.value);
      folders.add(created);
      return created;
    } catch (e) {
      _logger.info('[播放器] 创建asmr文件夹失败: $e');
      return null;
    }
  }

  // ── 音乐操作 ─────────────────────────────────────────────────────────────

  Future<void> deleteMusicItem(String itemId) async {
    try {
      // 记录正在播的曲目 id，删除后按 id 重新定位索引：
      // 删除当前曲之前的条目会使 index 错位（显示/持久化错曲），
      // 删除最后一首会使 index 越界（5 秒定时器 RangeError）
      final String? playingId =
          (currentIndex.value >= 0 && currentIndex.value < currentItems.length)
              ? currentItems[currentIndex.value].id
              : null;
      music_api.deleteMusicItem(itemId: itemId);
      currentItems.removeWhere((i) => i.id == itemId);
      if (playingId != null) {
        currentIndex.value = currentItems.indexWhere((i) => i.id == playingId);
      }
      if (itemId == playingId) {
        // 删的就是正在播的：停止播放并清理当前曲信息
        await _player.pause();
        isPlaying.value = false;
        currentIndex.value = -1;
      }
    } catch (e) {
      _logger.info('[播放器] 删除音乐失败: $e');
    }
  }

  Future<void> updateMusicItem({
    required String itemId,
    String? title,
    String? artist,
    String? album,
    bool? isFavorite,
  }) async {
    try {
      music_api.updateMusicItem(
        itemId: itemId,
        title: title,
        artist: artist,
        album: album,
        isFavorite: isFavorite,
      );
      final pid = currentPlaylistId.value;
      if (pid != null) {
        await _loadPlaylistItems(pid);
      }
    } catch (e) {
      _logger.info('[播放器] 更新音乐信息失败: $e');
    }
  }

  // ── 播放控制 ─────────────────────────────────────────────────────────────

  Future<void> playItem(int index) async {
    if (index < 0 || index >= currentItems.length) return;
    if (_isDisposed) return;
    // 防止快速连续切歌导致 mpv 崩溃
    if (_isSwitching) return;
    _isSwitching = true;

    currentIndex.value = index;
    final item = currentItems[index];
    currentTitle.value = item.title;
    currentArtist.value = item.artist;
    currentAlbum.value = item.album;
    currentCoverPath.value = item.coverPath;
    currentPositionMs.value = 0;
    durationMs.value = item.durationMs != null ? item.durationMs!.toInt() : 0;
    _recordPlay(item.id);
    _loadLyrics(item.filePath);
    _loadWaveform(item.filePath);

    try {
      // 直接 open 新文件，mpv 会自动替换当前播放
      // 不先 stop，避免 stop 触发的事件回调与 open 竞争
      final uri = item.filePath.startsWith('http')
          ? item.filePath
          : Uri.file(item.filePath).toString();
      await _player.open(Media(uri));
      _playerReady = true;
    } catch (e) {
      _logger.info('[播放器] 播放失败: $e');
      isPlaying.value = false;
    } finally {
      _isSwitching = false;
    }
  }

  Future<void> togglePlayPause() async {
    if (_isDisposed) return;
    if (_player.state.playing) {
      await _player.pause();
    } else {
      // 如果还没有加载音频源，播放当前选中项
      if (!_playerReady && currentIndex.value >= 0) {
        await playItem(currentIndex.value);
      } else {
        await _player.play();
      }
    }
  }

  void playNext() {
    if (currentItems.isEmpty) return;
    int next;
    switch (playMode.value) {
      case PlayerPlayMode.singleLoop:
        next = currentIndex.value;
        break;
      case PlayerPlayMode.shuffle:
        next = (currentIndex.value + 1) % currentItems.length;
        break;
      case PlayerPlayMode.loop:
        next = (currentIndex.value + 1) % currentItems.length;
        break;
      case PlayerPlayMode.sequential:
        next = currentIndex.value + 1;
        if (next >= currentItems.length) {
          isPlaying.value = false;
          return;
        }
    }
    playItem(next);
  }

  void playPrevious() {
    if (currentItems.isEmpty) return;
    // 如果播放超过3秒，回到开头而不是上一曲
    if (_player.state.position.inSeconds > 3) {
      _player.seek(Duration.zero);
      return;
    }
    int prev = currentIndex.value - 1;
    if (prev < 0) {
      prev = playMode.value == PlayerPlayMode.loop ? currentItems.length - 1 : 0;
    }
    playItem(prev);
  }

  Future<void> seekTo(int positionMs) async {
    if (_isDisposed) return;
    await _player.seek(Duration(milliseconds: positionMs));
  }

  void cyclePlayMode() {
    final modes = PlayerPlayMode.values;
    final idx = modes.indexOf(playMode.value);
    playMode.value = modes[(idx + 1) % modes.length];
  }

  // ── 收藏 ─────────────────────────────────────────────────────────────────

  Future<void> toggleFavorite(String itemId) async {
    try {
      music_api.toggleFavorite(itemId: itemId);
      final pid = currentPlaylistId.value;
      if (pid != null) {
        await _loadPlaylistItems(pid);
      }
      await loadFavorites();
    } catch (e) {
      _logger.info('[播放器] 切换收藏失败: $e');
    }
  }

  Future<void> loadFavorites() async {
    try {
      favoriteItems.value = music_api.getFavoriteItems();
    } catch (e) {
      _logger.info('[播放器] 加载收藏失败: $e');
    }
  }

  // ── 最近播放 ─────────────────────────────────────────────────────────────

  Future<void> loadRecentPlayed({int limit = 50}) async {
    try {
      // 该绑定已从 sync 改为 async（读 DB 不该卡 UI isolate），必须 await
      recentRecords.value = await music_api.getRecentPlayed(limit: limit);
    } catch (e) {
      _logger.info('[播放器] 加载最近播放失败: $e');
    }
  }

  Future<void> _recordPlay(String musicId) async {
    try {
      // 同上：async 绑定，写盘失败不应阻塞切歌后的 UI 流程
      await music_api.recordPlay(musicId: musicId);
    } catch (_) {}
    // 递增当前文件夹的播放次数
    final folderId = currentFolderId.value;
    if (folderId != null) {
      try {
        music_api.incrementFolderPlayCount(folderId: folderId);
        // 刷新文件夹数据以更新 playCount
        await _loadFolders();
      } catch (_) {}
    }
  }

  // ── 均衡器 ───────────────────────────────────────────────────────────────

  Future<void> loadEqPresets() async {
    try {
      music_api.musicInitializeDb();
      eqPresets.value = music_api.getEqPresets();
    } catch (e) {
      _logger.info('[播放器] 加载均衡器预设失败: $e');
    }
  }

  Future<void> saveEqPreset(String name, List<double> bands) async {
    try {
      music_api.saveEqPreset(name: name, bands: bands);
      await loadEqPresets();
    } catch (e) {
      _logger.info('[播放器] 保存均衡器预设失败: $e');
    }
  }

  /// 应用均衡器频段增益到播放器
  /// 通过 mpv 的 af 属性设置 equalizer 滤镜
  Future<void> applyEqBands(List<double> bands) async {
    try {
      // 构建 mpv equalizer 滤镜字符串
      const frequencies = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
      final parts = <String>[];
      for (int i = 0; i < 10 && i < bands.length; i++) {
        if (bands[i] != 0.0) {
          parts.add('equalizer=f=${frequencies[i]}:t=o:w=50:g=${bands[i].toStringAsFixed(1)}');
        }
      }
      final afValue = parts.isEmpty ? '' : parts.join(',');
      final nativePlayer = _player.platform;
      if (nativePlayer is NativePlayer) {
        await nativePlayer.setProperty('af', afValue);
      }
      _logger.info('[播放器] 应用均衡器: af=$afValue');
    } catch (e) {
      _logger.info('[播放器] 应用均衡器失败: $e');
    }
  }

  // ── 搜索 ─────────────────────────────────────────────────────────────────

  List<music_api.MusicItem> get filteredItems {
    final query = searchQuery.value.trim().toLowerCase();
    if (query.isEmpty) return currentItems;
    return currentItems.where((item) {
      return item.title.toLowerCase().contains(query) ||
          (item.artist?.toLowerCase().contains(query) ?? false) ||
          (item.album?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  // ── 刷新 ─────────────────────────────────────────────────────────────────

  /// 下拉刷新只重读当前歌曲列表，不触发扫描、导入、播放或写操作。
  Future<void> refreshCurrentPlaylist() async {
    final playlistId = currentPlaylistId.value;
    if (playlistId == null) {
      await _loadPlaylists();
      return;
    }
    await _loadPlaylistItems(playlistId);
  }

  /// 首次进入时目录和默认歌单可能尚未就绪；已有歌曲时只重读当前歌单。
  Future<void> refreshPlaylistView() async {
    if (currentPlaylistId.value == null) {
      await _loadPlaylists();
      return;
    }
    await refreshCurrentPlaylist();
  }

  Future<void> refreshAll() async {
    await _loadFolders();
    await _loadPlaylists();
    if (currentPlaylistId.value != null) {
      await _loadPlaylistItems(currentPlaylistId.value!);
    }
    await loadFavorites();
    await loadRecentPlayed();
    await loadEqPresets();
  }

  /// 当前播放的歌曲
  music_api.MusicItem? get currentItem {
    if (currentIndex.value < 0 || currentIndex.value >= currentItems.length) {
      return null;
    }
    return currentItems[currentIndex.value];
  }

  /// 格式化时长 mm:ss
  String formatDuration(int ms) {
    final totalSec = ms ~/ 1000;
    final min = totalSec ~/ 60;
    final sec = totalSec % 60;
    return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  // ── 沉浸式播放 ───────────────────────────────────────────────────────────

  /// 进入沉浸式播放
  void enterImmersiveMode() {
    isImmersiveMode.value = true;
    getIt<DesktopScreenProvider>().desktopImmersiveMode.value = true;
    // 关闭侧边栏
    try {
      Get.find<SidebarController>().closeSidebar();
    } catch (_) {}
  }

  /// 退出沉浸式播放
  void exitImmersiveMode() {
    isImmersiveMode.value = false;
    getIt<DesktopScreenProvider>().desktopImmersiveMode.value = false;
  }

  /// 切换歌词面板
  void toggleLyricsPanel() => showLyricsPanel.value = !showLyricsPanel.value;

  /// 切换波形进度模式
  void toggleWaveformMode() {
    showWaveformMode.value = !showWaveformMode.value;
    // 开启波形模式时，如果当前没有波形数据则加载
    if (showWaveformMode.value && currentWaveform.isEmpty) {
      _loadWaveformForCurrentItem();
    }
  }

  /// 加载当前播放歌曲的波形数据
  void _loadWaveformForCurrentItem() {
    final item = currentItem;
    if (item == null) return;
    _loadWaveform(item.filePath);
  }

  /// 波形加载代际号：快速切歌时多个 extractWaveform 并发，
  /// 旧曲目的 Future 后完成会覆盖新曲波形，用代际号丢弃过期结果
  int _waveformGeneration = 0;

  /// 加载波形数据
  void _loadWaveform(String audioFilePath) {
    final gen = ++_waveformGeneration;
    currentWaveform.clear();
    if (!showWaveformMode.value) return;
    isWaveformLoading.value = true;
    Future(() async {
      try {
        final data = await music_api.extractWaveform(audioFilePath: audioFilePath, samples: 1000);
        if (gen != _waveformGeneration) return; // 已切歌，丢弃过期波形
        currentWaveform.value = data.toList();
        _logger.info('[播放器] 加载波形: ${data.length} 个采样点');
      } catch (e) {
        _logger.info('[播放器] 加载波形失败: $e');
      } finally {
        if (gen == _waveformGeneration) {
          isWaveformLoading.value = false;
        }
      }
    });
  }

  /// 加载歌词（CUE 文件）
  void _loadLyrics(String audioFilePath) {
    currentLyrics.clear();
    currentLyricIndex.value = -1;
    translatedLyrics.clear();
    try {
      // CUE 文件与音频文件同名但扩展名为 .cue
      final cuePath = audioFilePath.replaceFirst(RegExp(r'\.[^.]+$'), '.cue');
      final file = File(cuePath);
      if (file.existsSync()) {
        final cue = music_api.parseCueFile(cuePath: cuePath);
        currentLyrics.value = cue.tracks;
        _logger.info('[播放器] 加载歌词: $cuePath, ${cue.tracks.length} 行');
      }
    } catch (e) {
      _logger.info('[播放器] 加载歌词失败: $e');
    }
  }

  /// 更新当前歌词高亮索引
  void _updateLyricIndex(int positionMs) {
    final lyrics = currentLyrics;
    if (lyrics.isEmpty) return;
    for (int i = lyrics.length - 1; i >= 0; i--) {
      if (positionMs >= lyrics[i].startMs.toInt()) {
        if (currentLyricIndex.value != i) {
          currentLyricIndex.value = i;
        }
        return;
      }
    }
    currentLyricIndex.value = -1;
  }

  /// 设置音量
  Future<void> setVolume(int v) async {
    volume.value = v.clamp(0, 100);
    await _player.setVolume(volume.value.toDouble());
  }

  // ── 歌词翻译 ─────────────────────────────────────────────────────────────

  /// 翻译歌词（使用 Ollama 服务）
  Future<void> translateLyrics() async {
    if (currentLyrics.isEmpty || isTranslatingLyrics.value) return;

    // 如果已有翻译，则清除（切换回原文）
    if (translatedLyrics.isNotEmpty && translatedLyrics.any((t) => t != null)) {
      translatedLyrics.clear();
      return;
    }

    isTranslatingLyrics.value = true;
    // 记住发起翻译时的歌词列表引用：translateBatch 可达分钟级，
    // 期间切歌会由 _loadLyrics 清空/替换 translatedLyrics，
    // 返回后必须校验列表未变，否则越界或把旧译文安到新曲头上
    final sourceLyrics = currentLyrics;
    final targetList = List<String?>.filled(sourceLyrics.length, null);
    translatedLyrics.value = targetList;

    try {
      final ollamaService = getIt.get<OllamaService>();
      final settingsService = getIt.get<OllamaSettingsService>();

      // 确保服务器可用
      final server = ollamaService.currentServer ?? await ollamaService.findAvailableServer();
      if (server == null) {
        _logger.info('[播放器] 翻译歌词失败: 没有可用的 Ollama 服务器');
        isTranslatingLyrics.value = false;
        return;
      }

      // 设置服务的 init 只在 Ollama 设置页/小说翻译面板里被调过（全仓就那三处
      // 入口），音乐路径此前从不 init：新启动没打开过那些面板时 defaultModel
      // 恒为空串，已持久化的模型配置读不到，翻译永远报「未设置默认翻译模型」。
      // init 内部有 isInitialized 幂等守卫，重复调用只是一次布尔判断。
      await settingsService.init();

      final model = settingsService.defaultModel.value;
      if (model.isEmpty) {
        _logger.info('[播放器] 翻译歌词失败: 未设置默认翻译模型');
        isTranslatingLyrics.value = false;
        return;
      }

      final languagePair = TranslationLanguagePair(from: '日文', to: '中文', displayName: '日文 → 中文');

      // 批量翻译歌词标题
      final titles = sourceLyrics.map((t) => t.title).toList();
      final translated = await ollamaService.translateBatch(
        model: model,
        paragraphs: titles,
        languagePair: languagePair,
        onProgress: (current, total) {
          _logger.info('[播放器] 翻译进度: $current/$total');
        },
      );

      // await 期间切歌则歌词列表已被替换，丢弃本次翻译结果
      if (!identical(currentLyrics, sourceLyrics) ||
          !identical(translatedLyrics, targetList)) {
        _logger.info('[播放器] 翻译期间已切歌，丢弃过期译文');
        return;
      }
      // 更新翻译结果（写入发起时捕获的列表，长度天然对齐）
      for (int i = 0; i < translated.length && i < targetList.length; i++) {
        targetList[i] = translated[i];
      }
      translatedLyrics.refresh();
      _logger.info('[播放器] 歌词翻译完成');
    } catch (e) {
      _logger.info('[播放器] 翻译歌词失败: $e');
    } finally {
      isTranslatingLyrics.value = false;
    }
  }

  // ── 语音识别 ─────────────────────────────────────────────────────────────

  /// 识别单个音频文件
  void transcribeItem(music_api.MusicItem item) {
    final queue = getIt<TranscriptionTaskQueue>();
    queue.enqueue(audioFilePath: item.filePath, displayName: item.title);
  }

  /// 批量识别当前列表所有音频
  void transcribeAllItems() {
    if (currentItems.isEmpty) return;
    final queue = getIt<TranscriptionTaskQueue>();
    for (final item in currentItems) {
      queue.enqueue(audioFilePath: item.filePath, displayName: item.title);
    }
  }
}

/// ASMR 树节点（对应 tracks API 的 folder/audio/image/other）
class AsmrTreeNode {
  final String type;
  final String title;
  final String? downloadUrl;
  final String? streamUrl;
  final int? sizeBytes;
  final double? durationSec;
  final List<AsmrTreeNode> children;
  bool selected;

  AsmrTreeNode({
    required this.type,
    required this.title,
    this.downloadUrl,
    this.streamUrl,
    this.sizeBytes,
    this.durationSec,
    List<AsmrTreeNode>? children,
    this.selected = false,
  }) : children = children ?? [];

  bool get isFile => type != 'folder';

  /// 递归统计选中的文件节点
  List<AsmrTreeNode> get selectedFiles {
    final result = <AsmrTreeNode>[];
    void walk(AsmrTreeNode n) {
      if (n.isFile && n.selected && n.downloadUrl != null) {
        result.add(n);
      }
      for (final c in n.children) {
        walk(c);
      }
    }

    walk(this);
    return result;
  }

  void syncChildren() {
    for (final c in children) {
      c.selected = selected;
      c.syncChildren();
    }
  }

  /// 递归收集所有音频节点（深度优先，保持树内顺序）
  List<AsmrTreeNode> get audioFiles {
    final result = <AsmrTreeNode>[];
    void walk(AsmrTreeNode n) {
      if (n.type == 'audio') result.add(n);
      for (final c in n.children) {
        walk(c);
      }
    }

    walk(this);
    return result;
  }

  /// 播放用地址：优先流地址，回退下载地址
  String? get playUrl => streamUrl ?? downloadUrl;

  /// 时长（毫秒）
  int? get durationMs => durationSec == null ? null : (durationSec! * 1000).round();
}

/// ASMR 作品信息（标题 + 封面 + 树结构）
class AsmrWorkInfo {
  final String title;
  final String? coverUrl;
  final List<AsmrTreeNode> tree;
  AsmrWorkInfo({required this.title, this.coverUrl, required this.tree});

  /// 展平后的全部可播放音轨
  List<AsmrTreeNode> get tracks => tree.expand((n) => n.audioFiles).toList();
}
