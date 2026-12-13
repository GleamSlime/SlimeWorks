part of 'music_player_viewmodel.dart';

/// 播放列表读取状态；歌曲列表和播放队列仍由 [MusicPlayerViewModel] 持有。
mixin _MusicPlaylistLoadState {
  /// 读取当前播放列表；刷新失败不清空已有歌曲。
  final isPlaylistLoading = false.obs;
  final playlistError = Rxn<Object>();
  final loadedPlaylistId = Rxn<String>();
  final isPlaylistsLoading = false.obs;
  final playlistsError = Rxn<Object>();
  int _playlistLoadGeneration = 0;
}

extension _MusicPlaylistLoadGuard on MusicPlayerViewModel {
  bool _isCurrentPlaylistLoad(String playlistId, int generation) =>
      currentPlaylistId.value == playlistId &&
      generation == _playlistLoadGeneration;

  Future<void> _guardPlaylistsLoad(Future<void> Function() action) =>
      _guardPlaylistLoad(
        isPlaylistsLoading,
        playlistsError,
        '[播放器] 加载播放列表失败',
        action,
      );

  Future<void> _guardPlaylistItemsLoad(
    String playlistId,
    Future<void> Function(int generation) action,
  ) {
    final generation = ++_playlistLoadGeneration;
    return _guardPlaylistLoad(
      isPlaylistLoading,
      playlistError,
      '[播放器] 加载音乐列表失败',
      () => action(generation),
      isCurrent: () => _isCurrentPlaylistLoad(playlistId, generation),
    );
  }

  Future<void> _guardPlaylistLoad(
    RxBool loading,
    Rxn<Object> errorState,
    String failureMessage,
    Future<void> Function() action, {
    bool Function()? isCurrent,
  }) async {
    loading.value = true;
    errorState.value = null;
    try {
      await action();
    } catch (error) {
      _logger.info('$failureMessage: $error');
      if (isCurrent?.call() ?? true) errorState.value = error;
    } finally {
      if (isCurrent?.call() ?? true) loading.value = false;
    }
  }
}

extension MusicPlaylistRefresh on MusicPlayerViewModel {
  /// 切换播放列表后的首次读取显示骨架；同一列表刷新则保留旧歌曲。
  bool get isInitialPlaylistLoading =>
      isPlaylistLoading.value &&
      loadedPlaylistId.value != currentPlaylistId.value;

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
  Future<void> refreshPlaylistView() => refreshCurrentPlaylist();
}
