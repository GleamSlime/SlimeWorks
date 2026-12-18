part of 'music_player_viewmodel.dart';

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
