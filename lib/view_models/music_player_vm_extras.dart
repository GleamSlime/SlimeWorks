part of 'music_player_viewmodel.dart';

/// 可选播放倍速列表。
const List<double> musicPlaybackRates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

const String _keyMusicPlaybackRate = 'music_player_playback_rate';

/// 睡眠定时器预设分钟数。
const List<int> musicSleepTimerPresetMinutes = [15, 30, 60, 90];

/// 计算 A-B 复读是否需要跳回 A 点，返回目标毫秒；无需跳转返回 null。
int? abRepeatSeekTarget({
  required int? startMs,
  required int? endMs,
  required int positionMs,
}) {
  if (startMs == null || endMs == null || endMs <= startMs) return null;
  if (positionMs < endMs) return null;
  return startMs;
}

/// 音乐播放器 A-B 复读状态。
mixin _MusicPlayerABState {
  /// A-B 复读起点（毫秒）。
  final abRepeatStartMs = Rxn<int>();

  /// A-B 复读终点（毫秒）。
  final abRepeatEndMs = Rxn<int>();

  DateTime? _lastAbSeekAt;
}

/// 音乐播放器 A-B 复读操作入口。
extension MusicPlayerABOps on MusicPlayerViewModel {
  /// A-B 复读是否已设置完整区间。
  bool get abRepeatActive =>
      abRepeatStartMs.value != null &&
      abRepeatEndMs.value != null &&
      abRepeatEndMs.value! > abRepeatStartMs.value!;

  /// 在当前位置设置 A-B 复读的 A 点，若旧 B 点不在 A 之后则清除 B 点。
  bool setABRepeatStart([int? positionMs]) {
    final position = positionMs ?? currentPositionMs.value;
    if (position < 0) return false;
    abRepeatStartMs.value = position;
    final end = abRepeatEndMs.value;
    if (end != null && end <= position) {
      abRepeatEndMs.value = null;
    }
    _lastAbSeekAt = null;
    return true;
  }

  /// 在当前位置设置 B 点，需先设置 A 点且 B 点晚于 A 点。
  bool setABRepeatEnd([int? positionMs]) {
    final position = positionMs ?? currentPositionMs.value;
    final start = abRepeatStartMs.value;
    if (start == null || position <= start) return false;
    abRepeatEndMs.value = position;
    _lastAbSeekAt = null;
    return true;
  }

  /// 清除 A-B 复读区间，切歌时调用。
  void clearABRepeat() {
    abRepeatStartMs.value = null;
    abRepeatEndMs.value = null;
    _lastAbSeekAt = null;
  }

  /// 处理播放位置流：更新歌词高亮，到达 B 点后防抖跳回 A 点。
  void handlePlayerPosition(int positionMs) {
    _updateLyricIndex(positionMs);
    final target = abRepeatSeekTarget(
      startMs: abRepeatStartMs.value,
      endMs: abRepeatEndMs.value,
      positionMs: positionMs,
    );
    if (target == null || _isDisposed || _isSwitching) return;
    final now = DateTime.now();
    final last = _lastAbSeekAt;
    if (last != null && now.difference(last) < const Duration(milliseconds: 500)) {
      return;
    }
    _lastAbSeekAt = now;
    seekToForABRepeat(target);
  }
}

/// 音乐播放器倍速状态。
mixin _MusicPlayerSpeedState {
  /// 当前播放倍速。
  final playbackRate = 1.0.obs;
}

/// 音乐播放器睡眠定时器状态。
mixin _MusicPlayerSleepState {
  /// 睡眠定时器剩余秒数，0 表示未开启。
  final sleepTimerRemainingSeconds = 0.obs;

  /// 睡眠定时器预计结束时间。
  final Rxn<DateTime> sleepTimerEndAt = Rxn<DateTime>();

  Timer? _sleepTimer;
}

/// 音乐播放器睡眠定时器操作入口。
extension MusicPlayerSleepOps on MusicPlayerViewModel {
  /// 开启睡眠定时器，到点暂停播放；切歌与页面切换不会清空设置。
  void startSleepTimer(Duration duration) {
    cancelSleepTimer();
    final seconds = duration.inSeconds;
    if (seconds <= 0) return;
    sleepTimerRemainingSeconds.value = seconds;
    sleepTimerEndAt.value = DateTime.now().add(duration);
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = sleepTimerRemainingSeconds.value - 1;
      if (left <= 0) {
        _sleepTimer?.cancel();
        _sleepTimer = null;
        sleepTimerRemainingSeconds.value = 0;
        sleepTimerEndAt.value = null;
        unawaited(pauseForSleepTimer());
      } else {
        sleepTimerRemainingSeconds.value = left;
      }
    });
  }

  /// 用户主动关闭睡眠定时器。
  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepTimerRemainingSeconds.value = 0;
    sleepTimerEndAt.value = null;
  }

  /// 释放睡眠定时器资源。
  void disposeSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }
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
