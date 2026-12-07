import 'dart:async';
import 'dart:io';

import 'package:better_player_ios/better_player_ios.dart';
import 'package:better_player_platform_interface/better_player_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// 视频播放内核。
///
/// iOS 使用 better_player 系列的 AVPlayer：系统 PiP 直接绑定当前
/// AVPlayerLayer，不再需要「mpv 暂停 + 另起 AVPlayer」的双播放器桥接。
/// 其他平台暂时保留 media_kit，避免影响桌面波形/下载速率等 mpv 专属能力。
enum VideoEngineKind { mediaKit, avPlayer }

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
  MediaKitPlaybackSession(this.player, this.videoController, this.source);

  final Player player;
  final VideoController videoController;
  final String source;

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
  Future<void> dispose() => player.dispose();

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
