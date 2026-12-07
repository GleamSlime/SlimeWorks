import 'dart:async';
import 'dart:io';

import 'package:better_player_ios/better_player_ios.dart';
import 'package:better_player_platform_interface/better_player_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:slime_works/core/utils/logger.dart';

/// 视频播放内核。
///
/// iOS 使用 better_player 系列的 AVPlayer：系统 PiP 直接绑定当前
/// AVPlayerLayer，不再需要「mpv 暂停 + 另起 AVPlayer」的双播放器桥接。
/// 其他平台暂时保留 media_kit，避免影响桌面波形/下载速率等 mpv 专属能力。
enum VideoEngineKind { mediaKit, avPlayer }

/// 播放器诊断日志；error() 使用实例上的 name 作为文件日志标签。
const _playbackLogger = Loggers(name: 'PLAYER');

VideoEngineKind videoEngineForPlatform(TargetPlatform platform) {
  return platform == TargetPlatform.iOS
      ? VideoEngineKind.avPlayer
      : VideoEngineKind.mediaKit;
}

/// seek 后读到的进度是否已接近目标位置。
///
/// AVPlayer 轮询可能在 seek 完成前返回旧位置；只有接近目标的事件才能
/// 结束位置保护，避免进度条先跳回旧位置再前进。
bool isSeekPositionSettled({required int positionMs, required int targetMs}) {
  return (positionMs - targetMs).abs() <= 1500;
}

double avVolumeFromMediaKit(double value) => (value / 100).clamp(0.0, 1.0);

double mediaKitVolumeFromAv(double value) => value.clamp(0.0, 1.0) * 100;

/// 从播放源推断容器扩展名（不带点，如 `mp4`）。
///
/// 远程节点 URL 形如 `/node/media?path=/x/y.mp4`，URL 路径本身没有扩展名；
/// 而 AVFoundation 靠 URL 扩展名判断容器格式，拿不到就会直接加载失败
/// （表现是 `NSURLErrorDomain Code=-1 unknown error`）。这里从 `path`
/// 查询参数或本地路径里取真实文件名的扩展名，交给 videoExtension。
String? avVideoExtensionForSource(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null) return null;
  final rawPath = uri.queryParameters['path'] ?? uri.path;
  final name = rawPath.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  final extension = name.substring(dot + 1).toLowerCase();
  // 只接受短的字母数字扩展名，避免把带点的章节名、参数误当格式提示。
  return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(extension) ? extension : null;
}

/// 展开 AVPlayer 的 PlatformException。
///
/// 截图里只能看到 `NSURLErrorDomain Code=-1`，真正的状态码、底层 OSStatus 和
/// 失败 URL 在 `details`。界面与调试日志都必须带上它，否则后续排查只能猜。
/// 节点 URL 的 `sw_auth` 是授权摘要，写入日志前必须打码。
String avPlaybackErrorText(Object error) {
  final String text;
  if (error is PlatformException) {
    final parts = <String>[
      error.code,
      if (error.message != null && error.message!.isNotEmpty) error.message!,
      if (error.details != null && error.details.toString().isNotEmpty)
        error.details.toString(),
    ];
    text = parts.join(': ');
  } else {
    text = error.toString();
  }
  return text.replaceAll(RegExp(r'([?&]sw_auth=)[^&\s"}]+'), r'$1<redacted>');
}

DataSource avDataSourceForSource(String source) {
  final videoExtension = avVideoExtensionForSource(source);
  if (source.startsWith('http://') || source.startsWith('https://')) {
    return DataSource(
      sourceType: DataSourceType.network,
      uri: source,
      videoExtension: videoExtension,
    );
  }
  final uri = source.startsWith('file://')
      ? source
      : Uri.file(source).toString();
  return DataSource(
    sourceType: DataSourceType.file,
    uri: uri,
    videoExtension: videoExtension,
  );
}

/// 控制条所需的最小播放状态。
abstract interface class VideoPlaybackState {
  Duration get position;
  Duration get duration;
  double get volume;
  double get rate;
  bool get playing;
  bool get buffering;
}

/// 控制条所需的流，字段名与 media_kit 的 `player.stream` 保持一致。
abstract interface class VideoPlaybackStreams {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<double> get volume;
  Stream<double> get rate;
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<String> get error;
}

class _MediaKitStreams implements VideoPlaybackStreams {
  const _MediaKitStreams(this._player);

  final Player _player;

  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<double> get volume => _player.stream.volume;
  @override
  Stream<double> get rate => _player.stream.rate;
  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<bool> get buffering => _player.stream.buffering;
  @override
  Stream<String> get error => _player.stream.error;
}

class _AvStreams implements VideoPlaybackStreams {
  const _AvStreams(this._session);

  final AvPlaybackSession _session;

  @override
  Stream<Duration> get position => _session._position.stream;
  @override
  Stream<Duration> get duration => _session._duration.stream;
  @override
  Stream<double> get volume => _session._volume.stream;
  @override
  Stream<double> get rate => _session._rate.stream;
  @override
  Stream<bool> get playing => _session._playing.stream;
  @override
  Stream<bool> get buffering => _session._buffering.stream;
  @override
  Stream<String> get error => _session._errors.stream;
}

abstract interface class VideoPlaybackSession {
  VideoEngineKind get engine;

  VideoPlaybackState get state;

  VideoPlaybackStreams get stream;

  /// media_kit 专属播放器；AVPlayer 实现返回 null。
  Player? get mediaKitPlayer;

  /// media_kit 视频输出；AVPlayer 实现返回 null。
  VideoController? get mediaKitVideoController;

  /// 重建视频表面时变化；AVPlayer 为 textureId。
  int? get textureId;

  Future<void> open();
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double mediaKitVolume);
  Future<void> setRate(double rate);
  Future<void> dispose();

  /// 等待首帧/初始化完成。
  Future<void> waitUntilReady();

  Future<bool> isPipSupported();

  /// 使用当前播放器进入系统 PiP，不暂停、不创建第二个播放器。
  Future<void> enterPip({required Rect sourceRect});
  Future<void> exitPip();
}

/// 下载统计的可选能力；未实现的内核按不支持处理。
extension VideoDownloadStats on VideoPlaybackSession {
  Future<double?> getDownloadRateBytesPerSec() async {
    final self = this;
    return self is AvPlaybackSession ? self.sampleDownloadRateBytesPerSec() : null;
  }
}

class MediaKitPlaybackState implements VideoPlaybackState {
  const MediaKitPlaybackState(this._state);

  final PlayerState _state;

  @override
  Duration get position => _state.position;
  @override
  Duration get duration => _state.duration;
  @override
  double get volume => _state.volume;
  @override
  double get rate => _state.rate;
  @override
  bool get playing => _state.playing;
  @override
  bool get buffering => _state.buffering;
}

class MediaKitPlaybackSession implements VideoPlaybackSession {
  MediaKitPlaybackSession(this.player, this.videoController, this.source) {
    _audioWatchdog = MediaKitAudioWatchdog(
      player,
      onReport: (kind, message) {
        if (kind == 'AUDIO_STALL') {
          // 异常快照立即刷盘，避免进程随后崩溃丢失唯一现场。
          unawaited(_playbackLogger.error(
            '[$kind] $message',
            reportToLoki: false,
          ));
        } else {
          _playbackLogger.log('[$kind] $message', name: 'PLAYER');
        }
      },
    )..start();
  }

  final Player player;
  final VideoController videoController;
  final String source;
  late final MediaKitAudioWatchdog _audioWatchdog;

  @override
  VideoEngineKind get engine => VideoEngineKind.mediaKit;

  @override
  VideoPlaybackState get state => MediaKitPlaybackState(player.state);

  @override
  VideoPlaybackStreams get stream => _MediaKitStreams(player);

  @override
  Player? get mediaKitPlayer => player;

  @override
  VideoController? get mediaKitVideoController => videoController;

  @override
  int? get textureId => null;

  @override
  Future<void> open() {
    final uri = source.startsWith('http')
        ? source
        : Uri.file(source).toString();
    return player.open(Media(uri));
  }

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> setVolume(double mediaKitVolume) =>
      player.setVolume(mediaKitVolume);

  @override
  Future<void> setRate(double rate) => player.setRate(rate);

  @override
  Future<void> dispose() async {
    _audioWatchdog.dispose();
    await player.dispose();
  }

  @override
  Future<void> waitUntilReady() => videoController.waitUntilFirstFrameRendered;

  @override
  Future<bool> isPipSupported() async => false;

  @override
  Future<void> enterPip({required Rect sourceRect}) async {
    throw UnsupportedError('media_kit 不使用本接口进入系统 PiP');
  }

  @override
  Future<void> exitPip() async {}
}

/// 一次音频时钟采样的判定结果。
class AudioStallEvaluation {
  const AudioStallEvaluation({
    required this.stalled,
    required this.stallDuration,
    required this.positionAdvance,
    required this.audioClockSeen,
  });

  final bool stalled;
  final Duration stallDuration;
  final double positionAdvance;
  final bool audioClockSeen;
}

/// 画面继续前进但音频时钟停滞的状态机。
///
/// 只使用播放状态与 mpv `audio-pts`，便于单元测试。暂停、缓冲、静音、
/// 关闭音轨、尚未读到音频时钟、画面进度不走以及 seek/切音轨均不判故障。
class AudioStallDetector {
  AudioStallDetector({
    this.stallAfter = const Duration(seconds: 6),
    this.minPositionAdvance = 1.0,
    this.audioMovementEpsilon = 0.005,
  });

  final Duration stallAfter;
  final double minPositionAdvance;
  final double audioMovementEpsilon;

  String? _trackId;
  bool _audioClockSeen = false;
  double? _lastAudioPts;
  double? _lastPosition;
  DateTime? _lastSampleAt;
  DateTime? _noAudioSince;
  double? _positionAtStallStart;

  AudioStallEvaluation sample({
    required DateTime at,
    required bool playing,
    required bool buffering,
    required double volume,
    required String audioTrackId,
    bool muted = false,
    required Duration position,
    required double? audioPts,
  }) {
    final positionSeconds = position.inMilliseconds / 1000.0;
    // auto 是 media_kit 的自动选轨策略，不代表没有音轨；no 才是关闭音频。
    final trackReady = audioTrackId.isNotEmpty && audioTrackId != 'no';

    if (!playing || buffering || muted || volume <= 0.01 || !trackReady) {
      _clearStall();
      _lastAudioPts = audioPts;
      _lastPosition = positionSeconds;
      _lastSampleAt = at;
      return _evaluation(stalled: false, positionAdvance: 0);
    }

    if (_trackId != audioTrackId) {
      _trackId = audioTrackId;
      _resetAudioClock(audioPts, positionSeconds, at);
      return _evaluation(stalled: false, positionAdvance: 0);
    }

    final previousPosition = _lastPosition;
    final previousSampleAt = _lastSampleAt;
    if (previousPosition != null && previousSampleAt != null) {
      final elapsed = at.difference(previousSampleAt).inMilliseconds / 1000.0;
      final positionDelta = positionSeconds - previousPosition;
      // 回退是 seek；大幅向前跳也通常是拖动/续播。阈值留出倍速与进度事件
      // 抖动空间，不能把正常播放的位置增量当成 seek。
      final maxReasonableAdvance = (elapsed * 4 + 3).clamp(4.0, 30.0);
      if (positionDelta < -0.5 || positionDelta > maxReasonableAdvance) {
        _resetAudioClock(audioPts, positionSeconds, at);
        return _evaluation(stalled: false, positionAdvance: 0);
      }
    }
    _lastPosition = positionSeconds;
    _lastSampleAt = at;

    if (audioPts != null && audioPts.isFinite) {
      final moved = _lastAudioPts == null ||
          (audioPts - _lastAudioPts!).abs() > audioMovementEpsilon;
      _lastAudioPts = audioPts;
      if (!_audioClockSeen) {
        _audioClockSeen = true;
        _clearStall();
        return _evaluation(stalled: false, positionAdvance: 0);
      }
      if (moved) {
        _clearStall();
        return _evaluation(stalled: false, positionAdvance: 0);
      }
    } else if (!_audioClockSeen) {
      // 启动初期或本身没有可用音频时钟的文件，不推断“从未有过声音”。
      _lastAudioPts = null;
      return _evaluation(stalled: false, positionAdvance: 0);
    }

    _noAudioSince ??= at;
    _positionAtStallStart ??= positionSeconds;
    final stallDuration = at.difference(_noAudioSince!);
    final positionAdvance = positionSeconds - _positionAtStallStart!;
    final stalled = stallDuration >= stallAfter &&
        positionAdvance >= minPositionAdvance;
    return _evaluation(
      stalled: stalled,
      stallDuration: stallDuration,
      positionAdvance: positionAdvance,
    );
  }

  void _resetAudioClock(double? audioPts, double position, DateTime at) {
    _audioClockSeen = audioPts != null && audioPts.isFinite;
    _lastAudioPts = audioPts;
    _lastPosition = position;
    _lastSampleAt = at;
    _clearStall();
  }

  AudioStallEvaluation _evaluation({
    required bool stalled,
    Duration stallDuration = Duration.zero,
    required double positionAdvance,
  }) {
    return AudioStallEvaluation(
      stalled: stalled,
      stallDuration: stallDuration,
      positionAdvance: positionAdvance,
      audioClockSeen: _audioClockSeen,
    );
  }

  void _clearStall() {
    _noAudioSince = null;
    _positionAtStallStart = null;
  }
}

/// 诊断日志中的节点鉴权、CDN 签名与 URL 用户信息不能落盘。
String redactPlayerDiagnostics(String message) {
  return message
      .replaceAllMapped(
        RegExp(
          r'([?&](?:sw_auth|token|access_token|auth|sign|signature|authorization|(?:x-[a-z0-9-]+-)?(?:signature|security-token|credential))=)[^&\s"}]+',
          caseSensitive: false,
        ),
        (match) => '${match.group(1)}<redacted>',
      )
      .replaceAllMapped(
        RegExp(
          r'(https?://[^/\s?&]+):[^@/\s]+@',
          caseSensitive: false,
        ),
        (match) => '${match.group(1)}:<redacted>@',
      );
}

/// Windows media_kit 音频故障现场采集器。
///
/// 每 2 秒只读一次 `audio-pts`，异常时再读取少量 mpv 属性并附带最近的
/// WASAPI/解码/渲染警告。这里不执行恢复命令，避免破坏故障现场；日志用于
/// 区分输出设备丢失、音轨切换、解码停滞和显示设备重置。
class MediaKitAudioWatchdog {
  MediaKitAudioWatchdog(this.player, {this.onReport});

  final Player player;
  final void Function(String kind, String message)? onReport;

  static const Duration sampleInterval = Duration(seconds: 2);
  static const Duration propertyTimeout = Duration(milliseconds: 800);
  static const int maxRecentLogs = 12;

  NativePlayer? _native;
  Timer? _timer;
  StreamSubscription<PlayerLog>? _logSub;
  final AudioStallDetector _detector = AudioStallDetector();
  final List<String> _recentWarnings = <String>[];

  bool _disposed = false;
  bool _sampling = false;
  bool _reportedForCurrentStall = false;
  String? _lastAudioDevice;
  String? _lastImmediateLogKey;
  DateTime? _lastImmediateLogAt;

  void start() {
    if (_disposed || _timer != null || !Platform.isWindows) return;
    final native = player.platform;
    if (native is! NativePlayer) return;
    _native = native;
    _logSub = player.stream.log.listen(
      _onPlayerLog,
      onError: (Object error, StackTrace stack) {
        // 日志流自身异常不能影响播放与页面。
      },
    );
    _timer = Timer.periodic(sampleInterval, (_) => unawaited(_sample()));
  }

  Future<String> _getProperty(String key) {
    final native = _native;
    if (native == null) return Future<String>.value('');
    return native
        .getProperty(key, waitForInitialization: false)
        .timeout(propertyTimeout);
  }

  Future<void> _sample() async {
    if (_disposed || _sampling) return;
    _sampling = true;
    try {
      final rawAudioPts = await _getProperty('audio-pts');
      if (_disposed) return;
      // state.track.audio 在自动选轨时可能一直是 auto；aid 直接问 mpv。
      final rawAid = (await _getProperty('aid')).trim();
      final rawMute = (await _getProperty('mute')).trim().toLowerCase();
      if (_disposed || rawMute.isEmpty) return;

      // 有些“没声音”并非音频时钟停住，而是默认输出设备切走了。保留设备
      // 基线与变化轨迹，便于把这类情况和 WASAPI 卡死区分开。
      final audioDevice = (await _getProperty('audio-device')).trim();
      if (audioDevice.isNotEmpty && audioDevice != _lastAudioDevice) {
        final previous = _lastAudioDevice;
        _lastAudioDevice = audioDevice;
        if (previous == null) {
          _emit('AUDIO_DEVICE', '初始音频输出设备：$audioDevice');
        } else {
          _emit(
            'AUDIO_DEVICE_CHANGED',
            '音频输出设备变化：$previous -> $audioDevice',
          );
        }
      }

      final state = player.state;
      final evaluation = _detector.sample(
        at: DateTime.now(),
        playing: state.playing,
        buffering: state.buffering,
        volume: state.volume,
        audioTrackId: rawAid.isNotEmpty ? rawAid : state.track.audio.id,
        muted: rawMute == 'yes' || rawMute == 'true' || rawMute == '1',
        position: state.position,
        audioPts: double.tryParse(rawAudioPts.trim()),
      );

      if (!evaluation.stalled) {
        _reportedForCurrentStall = false;
        return;
      }
      if (_reportedForCurrentStall) return;
      _reportedForCurrentStall = true;

      final snapshot = await _readSnapshot();
      if (_disposed) return;
      final message = StringBuffer()
        ..write('画面进度仍在前进但音频时钟停滞：')
        ..write('持续=${evaluation.stallDuration.inMilliseconds}ms, ')
        ..write('进度增量=${evaluation.positionAdvance.toStringAsFixed(2)}s, ')
        ..write('position=${state.position.inMilliseconds}ms, ')
        ..write('volume=${state.volume.toStringAsFixed(1)}, ')
        ..write('aid=${state.track.audio.id}');
      snapshot.forEach((key, value) {
        message.write('; $key=$value');
      });
      message.write('; 最近 mpv 警告/错误：');
      if (_recentWarnings.isEmpty) {
        message.write('无');
      } else {
        message.write(_recentWarnings.map(_oneLine).join(' || '));
      }
      _emit('AUDIO_STALL', message.toString());
    } catch (_) {
      // 属性超时/读取失败不等于音频故障，跳过本轮；诊断不能影响播放。
    } finally {
      _sampling = false;
    }
  }

  Future<Map<String, String>> _readSnapshot() async {
    const keys = <String>[
      'audio-pts',
      'audio-buffer',
      'audio-device',
      'audio-params',
      'current-ao',
      'aid',
      'mute',
      'volume',
      'speed',
      'pause',
      'paused-for-cache',
      'core-idle',
      'demuxer-cache-time',
      'cache-buffering-state',
      'frame-drop-count',
      'vo-delayed-frame-count',
    ];
    final result = <String, String>{};
    for (final key in keys) {
      if (_disposed) break;
      try {
        result[key] = await _getProperty(key);
      } catch (error) {
        result[key] = '<读取失败: $error>';
      }
    }
    return result;
  }

  void _onPlayerLog(PlayerLog log) {
    if (_disposed) return;
    if (log.level != 'warn' && log.level != 'error' && log.level != 'fatal') {
      return;
    }
    final line = '[${log.level}] ${log.prefix}: ${log.text}';
    _recentWarnings.add(line);
    if (_recentWarnings.length > maxRecentLogs) {
      _recentWarnings.removeAt(0);
    }

    final prefix = log.prefix.toLowerCase();
    final text = log.text.toLowerCase();
    final audioRelated = prefix == 'ao' ||
        prefix.startsWith('ao/') ||
        prefix.startsWith('ad') ||
        prefix.contains('audio') ||
        text.contains('wasapi') ||
        text.contains('audclnt') ||
        text.contains('audio device') ||
        text.contains('audio output');
    final renderRelated = prefix == 'vo' ||
        prefix.startsWith('vo/') ||
        prefix.contains('gpu') ||
        prefix.contains('d3d') ||
        prefix.contains('dxgi') ||
        text.contains('device removed') ||
        text.contains('dxgi_error');
    if (!audioRelated && !renderRelated) return;

    final now = DateTime.now();
    final key = '${log.prefix}:${log.text}';
    if (key == _lastImmediateLogKey &&
        _lastImmediateLogAt != null &&
        now.difference(_lastImmediateLogAt!) < const Duration(seconds: 15)) {
      return;
    }
    _lastImmediateLogKey = key;
    _lastImmediateLogAt = now;
    _emit(renderRelated && !audioRelated ? 'MPV_RENDER' : 'MPV_AUDIO', line);
  }

  void _emit(String kind, String message) {
    if (_disposed) return;
    try {
      onReport?.call(kind, redactPlayerDiagnostics(_oneLine(message)));
    } catch (_) {
      // 日志回调失败不影响检测。
    }
  }

  static String _oneLine(String value) {
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    unawaited(_logSub?.cancel());
    _logSub = null;
    _recentWarnings.clear();
  }
}

/// AVPlayer 下载速率采样器。
///
/// `accessLog.numberOfBytesTransferred` 是累计值，但在 HLS/部分远程 MP4 上
/// 可能长时间不刷新。若每次差值为 0 都直接展示，角标就会固定成 0KB/s。
/// 有真实新增字节时以差值为准；字段停滞时退回 accessLog 的 observedBitrate；
/// 字段缺失/回退则保留最近一次有效速率，避免数字无故归零。
class AvDownloadRateSampler {
  int? _lastBytes;
  DateTime? _lastAt;
  double? _lastRate;

  double? sample({
    required int bytes,
    required DateTime at,
    double? observedBitrate,
  }) {
    final previousBytes = _lastBytes;
    final previousAt = _lastAt;
    if (bytes >= 0) {
      _lastBytes = bytes;
      _lastAt = at;
      if (previousBytes != null && previousAt != null && bytes >= previousBytes) {
        final elapsed = at.difference(previousAt).inMicroseconds / 1e6;
        if (elapsed > 0.05 && bytes > previousBytes) {
          _lastRate = (bytes - previousBytes) / elapsed;
          return _lastRate;
        }
      }
    }

    final bitrateBytes = observedBitrate != null &&
            observedBitrate.isFinite &&
            observedBitrate > 0
        ? observedBitrate / 8.0
        : null;
    if (bitrateBytes != null) {
      _lastRate = bitrateBytes;
    }
    // 首次采样没有前值可算，且 observedBitrate 也不可用时保持 null。
    return _lastRate;
  }
}

/// 基于 better_player_platform_interface 的 AVPlayer 会话。
///
/// 直接使用平台接口而不是 `BetterPlayerController`：高层控制器会在
/// AppLifecycleState 非 resumed 时拒绝 play，这与后台继续播放冲突。
class AvPlaybackSession implements VideoPlaybackSession {
  AvPlaybackSession({required this.source}) {
    // better_player_ios 是 better_player 的 federated 实现包；应用没有依赖
    // better_player 主包时不会自动注册，必须显式指定平台实例。
    // 注意：_platform 必须在注册之后赋值，不能用字段初始化器提前取旧实例。
    if (BetterPlayerPlatform.instance is! BetterPlayerIOS) {
      BetterPlayerIOS.registerWith();
    }
    _platform = BetterPlayerPlatform.instance;
  }

  final String source;
  late final BetterPlayerPlatform _platform;
  final StreamController<Duration> _position = StreamController.broadcast();
  final StreamController<Duration> _duration = StreamController.broadcast();
  final StreamController<double> _volume = StreamController.broadcast();
  final StreamController<double> _rate = StreamController.broadcast();
  final StreamController<bool> _playing = StreamController.broadcast();
  final StreamController<bool> _buffering = StreamController.broadcast();
  final StreamController<String> _errors = StreamController.broadcast();

  int? _textureId;
  static const MethodChannel _pipChannel = MethodChannel(
    'slime_works/media_session',
  );
  static const MethodChannel _statsChannel = MethodChannel(
    'slime_works/player_stats',
  );
  StreamSubscription<VideoEvent>? _eventSub;
  Timer? _positionTimer;
  bool _disposed = false;
  double _volumeValue = 100;
  double _rateValue = 1;
  Duration _positionValue = Duration.zero;
  Duration _durationValue = Duration.zero;
  final AvDownloadRateSampler _downloadRateSampler = AvDownloadRateSampler();
  Size? videoSize;
  bool _playingValue = false;
  bool _bufferingValue = true;
  final Completer<void> _ready = Completer<void>();
  final StreamController<bool> _pip = StreamController<bool>.broadcast();
  Completer<void>? _pipStartCompleter;

  /// seek 尚未落到 AVPlayer 的真实进度前，界面保持目标位置。
  Duration? _pendingSeek;
  Timer? _seekGuardTimer;
  double? _lastDownloadRate;

  @override
  VideoEngineKind get engine => VideoEngineKind.avPlayer;

  @override
  VideoPlaybackState get state => _AvState(this);

  @override
  VideoPlaybackStreams get stream => _AvStreams(this);

  @override
  Player? get mediaKitPlayer => null;

  @override
  VideoController? get mediaKitVideoController => null;

  @override
  int? get textureId => _textureId;

  Future<void> create() async {
    _textureId = await _platform.create();
    if (_disposed) return;
    _eventSub = _platform
        .videoEventsFor(_textureId)
        .listen(
          _onEvent,
          onError: (Object error) {
            _errors.add(avPlaybackErrorText(error));
            if (!_ready.isCompleted) _ready.completeError(error);
          },
        );
    await _platform.setDataSource(_textureId, avDataSourceForSource(source));
  }

  void _emitPosition(Duration value) {
    final pending = _pendingSeek;
    if (pending != null) {
      if (!isSeekPositionSettled(
        positionMs: value.inMilliseconds,
        targetMs: pending.inMilliseconds,
      )) {
        return;
      }
      _pendingSeek = null;
      _seekGuardTimer?.cancel();
      _seekGuardTimer = null;
    }
    _positionValue = value;
    _position.add(value);
  }

  void _onEvent(VideoEvent event) {
    if (_disposed) return;
    switch (event.eventType) {
      case VideoEventType.initialized:
        _durationValue = event.duration ?? Duration.zero;
        videoSize = event.size;
        _duration.add(_durationValue);
        _setBuffering(false);
        if (!_ready.isCompleted) _ready.complete();
        _positionTimer?.cancel();
        _positionTimer = Timer.periodic(const Duration(milliseconds: 500), (
          _,
        ) async {
          if (_disposed || !_playingValue) return;
          try {
            final value = await _platform.getPosition(_textureId);
            if (_disposed) return;
            _emitPosition(value);
          } catch (_) {
            // 位置轮询失败不影响播放，下一拍继续。
          }
        });
      case VideoEventType.play:
        _setPlaying(true);
      case VideoEventType.pause:
      case VideoEventType.completed:
        _setPlaying(false);
      case VideoEventType.bufferingStart:
        _setBuffering(true);
      case VideoEventType.bufferingEnd:
        _setBuffering(false);
      case VideoEventType.seek:
        final value = event.position;
        if (value != null) _emitPosition(value);
      case VideoEventType.bufferingUpdate:
      case VideoEventType.changedSize:
        if (event.size != null) videoSize = event.size;
      case VideoEventType.pipStart:
        _pip.add(true);
        if (_pipStartCompleter != null && !_pipStartCompleter!.isCompleted) {
          _pipStartCompleter!.complete();
        }
      case VideoEventType.pipStop:
        _pip.add(false);
      case VideoEventType.captionUpdate:
      case VideoEventType.unknown:
        break;
    }
  }

  void _setPlaying(bool value) {
    if (_playingValue == value) return;
    _playingValue = value;
    _playing.add(value);
  }

  void _setBuffering(bool value) {
    if (_bufferingValue == value) return;
    _bufferingValue = value;
    _buffering.add(value);
  }

  @override
  Future<void> open() => create();

  @override
  Future<void> play() async {
    await _platform.play(_textureId);
    _setPlaying(true);
  }

  @override
  Future<void> pause() async {
    await _platform.pause(_textureId);
    _setPlaying(false);
  }

  @override
  Future<void> seek(Duration position) async {
    _pendingSeek = position;
    _positionValue = position;
    _position.add(position);
    _seekGuardTimer?.cancel();
    // 远程关键帧 seek 可能较慢：最多保持目标位置 5 秒，之后接受真实进度。
    _seekGuardTimer = Timer(const Duration(seconds: 5), () {
      _pendingSeek = null;
      _seekGuardTimer = null;
    });
    await _platform.seekTo(_textureId, position);
  }

  /// 读取累计传输量并换算成采样间隔内的速率。
  Future<double?> sampleDownloadRateBytesPerSec() async {
    final textureId = _textureId;
    if (textureId == null) return null;
    try {
      final stats = await _statsChannel
          .invokeMapMethod<String, Object?>('mediaDownloadStats', {'texture_id': textureId})
          .timeout(const Duration(seconds: 1));
      if (stats == null) return _lastDownloadRate;
      final rawBytes = stats['bytes'];
      final bytes = rawBytes is num ? rawBytes.toInt() : int.tryParse('$rawBytes');
      final rawBitrate = stats['observed_bitrate'];
      final observedBitrate =
          rawBitrate is num ? rawBitrate.toDouble() : double.tryParse('$rawBitrate');
      final rate = _downloadRateSampler.sample(
        bytes: bytes ?? -1,
        at: DateTime.now(),
        observedBitrate: observedBitrate,
      );
      if (rate != null) _lastDownloadRate = rate;
      return _lastDownloadRate;
    } catch (_) {
      return _lastDownloadRate;
    }
  }

  @override
  Future<void> setVolume(double mediaKitVolume) async {
    _volumeValue = mediaKitVolume;
    _volume.add(mediaKitVolume);
    await _platform.setVolume(_textureId, avVolumeFromMediaKit(mediaKitVolume));
  }

  @override
  Future<void> setRate(double rate) async {
    _rateValue = rate;
    _rate.add(rate);
    await _platform.setSpeed(_textureId, rate);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _positionTimer?.cancel();
    _seekGuardTimer?.cancel();
    await _eventSub?.cancel();
    if (_textureId != null) {
      await _platform.dispose(_textureId);
    }
    await _position.close();
    await _duration.close();
    await _volume.close();
    await _rate.close();
    await _playing.close();
    await _buffering.close();
    await _errors.close();
    await _pip.close();
  }

  @override
  Future<void> waitUntilReady() => _ready.future;

  @override
  Future<bool> isPipSupported() async {
    return await _pipChannel.invokeMethod<bool>('isPipSupported') ?? false;
  }

  @override
  Future<void> enterPip({required Rect sourceRect}) async {
    // better_player 自带实现会新建 layer 并在固定 0.2s 后盲启 PiP，失败也不
    // 回传原因。这里把同一个 AVPlayer 交给项目原生桥，等待 possible 和
    // didStart，真正失败时返回可读错误。
    final result = await _pipChannel.invokeMethod<Object?>('enterSharedPip', {
      'texture_id': _textureId,
    });
    if (result is Map && result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? '系统画中画未能启动');
    }
    if (result is bool && !result) {
      throw StateError('系统画中画未能启动');
    }
  }

  @override
  Future<void> exitPip() => _platform.disablePictureInPicture(_textureId);
}

class _AvState implements VideoPlaybackState {
  _AvState(this._session);

  final AvPlaybackSession _session;

  @override
  Duration get position => _session._positionValue;
  @override
  Duration get duration => _session._durationValue;
  @override
  double get volume => _session._volumeValue;
  @override
  double get rate => _session._rateValue;
  @override
  bool get playing => _session._playingValue;
  @override
  bool get buffering => _session._bufferingValue;
}

/// 当前平台是否应启用 better_player AVPlayer 引擎。
bool get useAvVideoEngine => !kIsWeb && Platform.isIOS;
