part of 'music_player_viewmodel.dart';

/// 可选播放倍速列表。
const List<double> musicPlaybackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

const String _keyMusicPlaybackRate = 'music_player_playback_rate';

/// 音乐播放器倍速状态。
mixin _MusicPlayerSpeedState {
  /// 当前播放倍速。
  final playbackRate = 1.0.obs;
}

/// 音乐播放器倍速操作入口。
extension MusicPlayerSpeedOps on MusicPlayerViewModel {
  /// 初始化倍速配置：恢复上次保存的播放倍速。
  Future<void> initPlaybackRate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(_keyMusicPlaybackRate);
      if (saved != null && saved >= 0.25 && saved <= 4.0) {
        playbackRate.value = saved;
        if (_playerReady) {
          await applyRateToPlayer(saved);
        }
      }
    } catch (e) {
      _logger.info('[播放器] 恢复播放倍速失败: $e');
    }
  }

  /// 设置播放倍速并持久化。
  Future<void> setPlaybackRate(double rate) async {
    final normalized = double.parse(rate.clamp(0.25, 4.0).toStringAsFixed(2));
    playbackRate.value = normalized;
    try {
      await applyRateToPlayer(normalized);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_keyMusicPlaybackRate, normalized);
    } catch (e) {
      _logger.info('[播放器] 设置播放倍速失败: $e');
    }
  }

  /// 切歌后重新应用当前倍速，避免播放器重置为 1.0。
  Future<void> applyPlaybackRate() async {
    try {
      await applyRateToPlayer(playbackRate.value);
    } catch (e) {
      _logger.info('[播放器] 应用播放倍速失败: $e');
    }
  }
}

/// 音乐播放器歌词加载与高亮逻辑。
extension _MusicPlayerLegacyLyrics on MusicPlayerViewModel {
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
}
