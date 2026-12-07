part of 'media_viewer_page.dart';

// ── 视频预览 ───────────────────────────────────────────────────────────────

/// 音频占位舞台的底（恒不反转）
///
/// 没有画面可放时，这一层就是"舞台本身"——同 `mediaStage` 一样是恒定暗底，
/// 只是带了点靛蓝色相，让封面/波形那层白色墨字有对比。它不是界面表面，
/// 跟主题反相的话，亮色模式下整块舞台会变白，压在其上的 chrome 白字直接消失。
/// 三档是同一支渐变的三个停靠点，成套，单独调一档就破坏明暗节奏。
abstract final class _AudioStageBackdrop {
  static const List<Color> gradient = [Color(0xFF12101E), Color(0xFF1A1632), Color(0xFF0D0B15)];
}

class _VideoPreview extends StatefulWidget {
  const _VideoPreview({
    required this.source,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.isActive = true,
    this.isAudio = false,
    this.title,
    this.coverSource,
    this.onReady,
    this.onCaptureCover,
    this.onFullscreenChanged,
    this.controller,
    this.onPrev,
    this.onNext,
    this.canPrev = false,
    this.canNext = false,
    this.controlsHidden = false,
  });

  final String? source;
  final VoidCallback onDragStart;
  final void Function(double dy) onDragUpdate;
  final void Function(double velocity, double screenExtent) onDragEnd;

  /// 是否为当前活跃页（仅活跃页初始化 Player 并播放；邻页仅占位）
  final bool isActive;

  /// 是否为纯音频（无视频轨道），显示音乐占位背景
  final bool isAudio;

  /// 媒体标题（用于系统播放控件显示）
  final String? title;

  /// 封面图路径或 URL（用于系统播放控件显示）
  final String? coverSource;

  /// 播放器就绪（画面尺寸已确定）时回调一次，父级据此预热下一项。
  final VoidCallback? onReady;

  /// 截取当前画面作为封面（参数为当前播放位置毫秒）
  final Future<void> Function(int positionMs)? onCaptureCover;

  /// 移动端沉浸全屏切换：父级据此隐藏自己的返回栏，避免两层 chrome 打架
  final ValueChanged<bool>? onFullscreenChanged;

  /// 查看器顶栏持有的当前视频控制器；仅当前页传入，翻页/复用时自动重绑。
  final MediaViewerVideoController? controller;

  /// 系统锁屏/耳机命令：上一个、下一个。
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final bool canPrev;
  final bool canNext;

  /// 查看器顶栏/控件是否已自动隐藏（沉浸式）。
  final bool controlsHidden;

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

/// 查看器顶栏可调用的当前视频能力。
///
/// 由当前视频页在 initState/didUpdateWidget 时绑定，dispose 时解绑；
/// 父级不依赖私有 State 类型，也不会被旧页面的迟到注销误清空。
class MediaViewerVideoController {
  Future<void> Function()? _captureCover;
  void Function(bool hidden)? _setControlsHidden;

  bool get canCaptureCover => _captureCover != null;

  Future<void> captureCover() async {
    await _captureCover?.call();
  }

  /// 父级缓存当前页 Widget 时 didUpdateWidget 可能不触发，
  /// 沉浸状态通过控制器直接同步给视频 State。
  void setControlsHidden(bool hidden) => _setControlsHidden?.call(hidden);
}

class _VideoPreviewState extends State<_VideoPreview> with WidgetsBindingObserver {
  VideoPlaybackSession? _player;
  VideoController? _videoController;
  BoxFit _videoFit = BoxFit.contain;
  bool _swiping = false;
  bool _playerReady = false;

  /// 封面确认不可用（无封面 / 404 / 解码失败）。
  ///
  /// 不能把「封面地址存在」当成「有封面」：远程节点对抽不出帧的视频仍会
  /// 返回 mode=cover 的 URL，只是响应 404。图片加载失败后置 true，封面层
  /// 直接显示无封面占位，不再让 Image 反复重试，也绝不画加载圈。
  bool _coverUnavailable = false;

  /// 当前 Player 是否已激活过 iOS 音频会话。
  ///
  /// mpv 不会像 AVPlayer 那样自动把 AVAudioSession 切到 playback；只在
  /// 首次真正出声时激活一次，避免每次 playing 事件都 setActive 而反复
  /// 打断其他 App。
  bool _audioSessionActivated = false;

  /// 纯音频的就绪监听（没有视频轨道，只能等 playing 事件）。
  StreamSubscription? _audioReadySub;

  /// 播放状态订阅：系统打断/缓冲/错误都要反映到中央按钮，不能只靠首帧事件。
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<String>? _errorSub;

  bool _isPlaying = false;

  final VideoKeepScreenOnController _keepScreenOn = VideoKeepScreenOnController();

  Future<void> _setKeepScreenOn(bool enabled) => _keepScreenOn.setEnabled(enabled);

  bool _isBuffering = true;
  String? _playbackError;

  /// 首帧等待超时后给出重试入口；不代表已经判定播放失败，网络慢时仍可继续等。
  Timer? _loadWatchdog;
  static const _firstFrameTimeout = Duration(seconds: 20);

  /// 播放器音量变化订阅：把用户调节结果写回持久化设置。
  StreamSubscription? _volumeSub;

  /// 音量写盘防抖：拖动滑块会连续触发几十次，合并成停手后写一次。
  Timer? _volumeSaveTimer;

  /// 音量偏好（预览页专用：音量跨集、跨会话沿用，不影响音乐播放器的音量）。
  MediaPrefsService get _volumePrefs => getIt<MediaPrefsService>();

  /// 立即把当前播放器音量落盘（防抖窗口内离开页面时调用，否则这次调节会丢）。
  void _flushVolume() {
    final hadPending = _volumeSaveTimer?.isActive ?? false;
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    if (!hadPending) return;
    final v = _player?.state.volume;
    if (v != null && (v - _volumePrefs.videoVolume.value).abs() >= 0.5) {
      _volumePrefs.setVideoVolume(v);
    }
  }

  // ── 预加载策略：桌面尽量整段缓冲，移动端严格限内存 ───────────────────

  /// 让 libmpv 尽量把整片缓冲下来，而不是只留一小段前滚窗口。
  ///
  /// media_kit 初始化时会把 [PlayerConfiguration.bufferSize] 同时作为 mpv 的
  /// `demuxer-max-bytes` / `demuxer-max-back-bytes` 初值；下面的显式
  /// setProperty 会按平台/来源覆盖它们。真正的运行期闸门仍是 mpv 的
  /// `demuxer-max-bytes` / `demuxer-max-back-bytes` / `cache-secs`。
  ///
  /// 桌面端本地文件放开到 2GiB 并把 cache-secs 设为无限（inf），配合
  /// `cache-pause=no` 让它一路读到底；远程 HTTP 源改为 256MiB / 60 秒的有限
  /// 预读，避免退出后仍长时间占用节点连接。移动端无论本地/远程都使用
  /// 128MiB 前向 + 32MiB 回退的有界缓存：手机内存有限，超长片连续播放时
  /// 不能让解复用缓存无限增长到 GB 级（有被系统 Jetsam 杀掉的风险）。
  Future<void> _applyFullPreload(VideoPlaybackSession session) async {
    final native = session.mediaKitPlayer?.platform;
    if (native is! NativePlayer) return; // Web 播放器没有 mpv 属性
    final isRemote = (widget.source ?? '').startsWith('http');
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final policy = videoPreloadPolicy(isRemote: isRemote, isMobile: isMobile);
    final networkTimeout = policy.networkTimeoutSecs;
    if (networkTimeout != null) {
      try {
        // 节点视频走 HTTP Range。网络断开/节点无响应时不能无限停在 0:00；
        // mpv 的 network-timeout 会把卡住的连接变成可重试错误。
        await native.setProperty('network-timeout', '$networkTimeout');
      } catch (e) {
        // 个别平台的 libmpv 未编译该选项，不能连缓存上限也一起跳过。
        debugPrint('[MVP] network-timeout 不受支持：$e');
      }
    }
    try {
      // 本地文件保持整段预读；远程节点必须收敛。旧配置对两者都用 2GiB + inf，
      // 退出后短时间内仍可能有多个 HTTP 读流排队，PC 作为节点时容易把连接/IO 打满。
      await native.setProperty('demuxer-max-bytes', '${policy.forwardBytes}');
      // 已播过的部分也保留，往回拖不用再下载
      await native.setProperty('demuxer-max-back-bytes', '${policy.backBytes}');
      // 不按"缓冲了多少秒"设限，只按字节上限收口；远程额外用秒数限制预读距离。
      await native.setProperty('cache-secs', '${policy.cacheSecs ?? 'inf'}');
      // 缓冲未满时不要暂停播放等待，边播边继续读
      await native.setProperty('cache-pause', 'no');
      await native.setProperty(
        'demuxer-readahead-secs',
        '${policy.readaheadSecs ?? 'inf'}',
      );
    } catch (e) {
      // 属性不被支持时退回默认策略，不影响播放
      debugPrint('[MVP] 预加载属性设置失败（退回默认缓冲）: $e');
    }
  }

  // ── 断点续播（本地与远程节点视频共用）──────────────────────────────

  /// 打开视频后恢复到上次播放位置。
  ///
  /// 必须等到拿到时长之后才能 seek：`open()` 立刻 seek 会被 libmpv 丢弃，
  /// 表现为"记忆了但每次还是从头播"。这里挂在时长流上，成功 seek 一次即退订。
  void _restoreResumePosition() {
    final src = widget.source;
    if (src == null || src.isEmpty) return;
    final savedMs = _volumePrefs.videoResumePosition(src);
    if (savedMs == null || savedMs <= 0) return;
    final player = _player;
    if (player == null) return;
    _resumeSub?.cancel();
    _resumeSub = player.stream.duration.listen((duration) {
      if (duration <= Duration.zero) return;
      final total = duration.inMilliseconds;
      // 片尾 10 秒内不恢复（等于看完了，下次应从片头开始）
      if (savedMs >= total - 10000) {
        _resumeSub?.cancel();
        _resumeSub = null;
        return;
      }
      _resumeSub?.cancel();
      _resumeSub = null;
      player.seek(Duration(milliseconds: savedMs));
      debugPrint('[MVP] 续播恢复到 ${savedMs}ms / 总时长 ${total}ms');
    });
  }

  /// 周期性记录播放进度（每秒一拍，落盘另有节流）。
  void _startResumeTracking() {
    _resumeTimer?.cancel();
    _resumeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final player = _player;
      if (player == null) return;
      final pos = player.state.position.inMilliseconds;
      final dur = player.state.duration.inMilliseconds;
      if (pos <= 0 || dur <= 0) return;
      // 播到片尾就当看完了，清掉记录，下次从头开始
      final src = widget.source;
      if (src == null || src.isEmpty) return;
      final value = pos >= dur - 10000 ? 0 : pos;
      _volumePrefs.setVideoResumePosition(src, value);
    });
  }

  /// 停止续播记录与锁屏同步定时器。
  ///
  /// 页面滑到相邻项后 Player 已释放，但 State 仍保留在查看器的三页缓存中；
  /// 若不取消，两个周期定时器会一直空转，锁屏信息还会被空播放器覆盖。
  /// 重新激活时 [_initPlayer] 会重新启动它们。
  void _stopReportingTimers() {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    _nowPlayingTimer?.cancel();
    _nowPlayingTimer = null;
  }

  /// 退出时强制把当前进度落盘（切页/销毁时用，绕过节流免得丢最后这几秒）。
  void _flushResumePosition() {
    final player = _player;
    if (player == null) return;
    final pos = player.state.position.inMilliseconds;
    final dur = player.state.duration.inMilliseconds;
    final src = widget.source;
    if (pos <= 0 || dur <= 0 || src == null || src.isEmpty) return;
    _volumePrefs.setVideoResumePosition(
      src,
      pos >= dur - 10000 ? 0 : pos,
    );
    // 值更新只进节流（最坏 10s），dispose 不能 await，用 unawaited 立刻补齐落盘
    unawaited(_volumePrefs.flushVideoResumePositions());
  }

  // 水平拖动快进/快退
  bool _seeking = false;
  double _seekAccumDx = 0.0;
  Duration _seekStart = Duration.zero;

  /// AVPlayer 进度条拖动预览；松手后保留目标值直到真实位置追上。
  double? _avScrubMs;
  Timer? _avScrubGuardTimer;

  // 音量面板是否展开
  bool _showVolumePanel = false;

  /// 只听模式：隐藏画面只保留声音。初始值/切换都走媒体偏好，
  /// 使切到下一个视频、退出重进后仍保持只听。
  bool _audioOnly = false;

  /// 移动端沉浸全屏：复用同一套控件与手势，不再走 media_kit 的另一条全屏 route
  bool _mobileFullscreen = false;

  /// 父级查看器进入沉浸（顶栏自动隐藏）时，波形等自定义 chrome 同步隐藏。
  bool _controlsHidden = false;

  /// 截取封面中：避免连点重复跑 ffmpeg
  bool _capturingCover = false;

  /// 当前持有原生 PiP 通道的预览器（同屏可能有多个 Video 状态实例）
  static _VideoPreviewState? _pipOwner;

  /// iOS 系统画中画是否已启动（仅用于离开页面时释放旧桥状态）。
  bool _pipActive = false;
  bool _pipStarting = false;

  /// 续播：等待时长就绪后 seek 一次即退订
  StreamSubscription<Duration>? _resumeSub;

  /// 续播：周期性记录进度的定时器
  Timer? _resumeTimer;

  /// 锁屏进度周期性同步定时器（系统控件不会自己读 mpv）。
  Timer? _nowPlayingTimer;
  int _lastNowPlayingPositionMs = -1;
  bool? _lastNowPlayingPlaying;
  bool? _lastNowPlayingCanNext;
  bool? _lastNowPlayingCanPrevious;
  int? _lastNowPlayingDurationMs;
  String? _lastNowPlayingTitle;

  /// 封面只需读取/下载一次；定时刷新播放进度时不能重复拉整张图。
  Uint8List? _nowPlayingArtBytes;
  bool _nowPlayingArtLoaded = false;
  final NowPlayingArtworkTracker _nowPlayingArtwork = NowPlayingArtworkTracker();
  final AsyncTaskGate _nowPlayingGate = AsyncTaskGate();

  /// 桌面端全屏（窗口最大化 + 沉浸模式）是否处于本预览页开启的状态。
  ///
  /// 记这一位是为了「谁开谁关」：用户可能是从别处（音乐播放器沉浸模式、系统
  /// 最大化）进到这个状态的，退出预览时不该无条件还原别人的窗口。
  /// 真正的窗口态一律现查 `windowManager.isMaximized()`，本字段只做归属标记。
  bool _ownFullscreen = false;

  // ── 振幅进度条（波形）──────────────────────────────────────────────────
  // 把普通横条进度条换成按音频振幅显示的波形条：高声段顶天、安静段矮，
  // 点哪跳哪。开关持久化在 MediaPrefsService，跨会话沿用。

  /// 当前是否处于振幅模式（初始值取持久化偏好）
  bool _waveMode = false;

  /// 波形数据（0~1 峰值数组）；null = 尚未取得（提取中或失败）
  List<double>? _waveform;

  /// 波形提取是否已失败（失败后退回普通进度条，不再挂转圈骗人）
  bool _waveFailed = false;

  /// 提取任务序号：切源/切页后旧任务的结果直接丢弃，防止串页
  int _waveJob = 0;

  /// 播放位置/总时长（毫秒）。走 ValueNotifier 让波形条自己重绘，
  /// position 事件很密，不值得为它 setState 整个预览页。
  final ValueNotifier<int> _posMs = ValueNotifier<int>(0);
  final ValueNotifier<int> _durMs = ValueNotifier<int>(0);
  StreamSubscription? _posSub;
  StreamSubscription? _durSub;

  /// 本机型可用的振幅进度条开关：仅桌面端 + 本地文件（远程 URL / 移动端没有解码兜底）。
  /// supports() 要摸磁盘（existsSync），按 source 记忆化，避免每帧 build 重复 stat。
  String? _waveAvailSrc;
  bool _waveAvailVal = false;
  bool get _waveAvailable {
    if (!widget.isActive) return false;
    final src = widget.source;
    if (_waveAvailSrc != src) {
      _waveAvailSrc = src;
      _waveAvailVal = getIt<VideoWaveformService>().supports(src);
    }
    return _waveAvailVal;
  }

  /// 重新挂位置/时长订阅（每个 Player 实例一次）
  void _bindPositionStreams(VideoPlaybackSession player) {
    _posSub?.cancel();
    _durSub?.cancel();
    _avScrubGuardTimer?.cancel();
    _avScrubGuardTimer = null;
    _avScrubMs = null;
    _posMs.value = 0;
    _durMs.value = 0;
    _posSub = player.stream.position.listen((d) {
      _posMs.value = d.inMilliseconds;
      final scrub = _avScrubMs;
      if (scrub != null &&
          isSeekPositionSettled(positionMs: d.inMilliseconds, targetMs: scrub.round()) &&
          mounted) {
        setState(() => _avScrubMs = null);
      }
    });
    _durSub = player.stream.duration.listen((d) => _durMs.value = d.inMilliseconds);
  }

  /// 启动当前源的波形提取（开关关 / 平台不支持 / 已失败过则跳过）。
  void _startWaveExtraction() {
    final gen = ++_waveJob;
    _waveform = null;
    _waveFailed = false;
    final src = widget.source;
    if (!_waveMode || src == null || !getIt<VideoWaveformService>().supports(src)) return;
    getIt<VideoWaveformService>().waveformFor(src).then((data) {
      if (!mounted || gen != _waveJob) return;
      if (data == null) {
        setState(() => _waveFailed = true);
      } else {
        setState(() => _waveform = data);
      }
    });
  }

  /// 切换振幅/普通进度条，并写入偏好（下次打开预览沿用）。
  void _toggleWaveMode() {
    final next = !_waveMode;
    setState(() => _waveMode = next);
    getIt<MediaPrefsService>().setVideoWaveformSeek(next);
    if (next && _waveform == null && !_waveFailed) _startWaveExtraction();
  }

  /// 原生 Media Session / Now Playing 通道（iOS + Android）
  static const _mediaChannel = MethodChannel('slime_works/media_session');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 振幅进度条/只听开关：跨会话沿用持久化偏好
    final prefs = getIt<MediaPrefsService>();
    _waveMode = prefs.videoWaveformSeek.value;
    _audioOnly = prefs.videoAudioOnly.value && !widget.isAudio;
    _controlsHidden = widget.controlsHidden;
    widget.controller?._captureCover = _captureCover;
    widget.controller?._setControlsHidden = _setControlsHidden;
    if (widget.isActive) {
      _claimPipChannel();
      _initPlayer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 系统音频焦点被其他 App 抢走后，mpv 通常只会收到 pause。回到前台时主动
    // 同步一次真实状态；若确实停住，中央「继续播放」按钮会保持可见。
    if (state == AppLifecycleState.resumed && mounted) {
      final player = _player;
      if (player != null) {
        setState(() {
          _isPlaying = player.state.playing;
          _isBuffering = player.state.buffering;
        });
      }
      unawaited(_updateNowPlaying());
    }
  }

  /// 抢占原生 PiP 事件通道：只有当前活跃的预览器需要处理 pipStopped/pipFailed。
  void _claimPipChannel() {
    _pipOwner = this;
    _mediaChannel.setMethodCallHandler(_handleNativeMediaCall);
  }

  void _releasePipChannel() {
    if (identical(_pipOwner, this)) {
      _pipOwner = null;
      _mediaChannel.setMethodCallHandler(null);
    }
  }

  Future<dynamic> _handleNativeMediaCall(MethodCall call) async {
    if (call.method == 'pipStopped') {
      _pipActive = false;
      return null;
    }
    if (call.method == 'audioInterrupted') {
      final player = _player;
      if (player != null && mounted) {
        setState(() {
          _isPlaying = player.state.playing;
          _isBuffering = player.state.buffering;
        });
        unawaited(_updateNowPlaying());
      }
      return null;
    }
    if (call.method == 'mediaCommand') {
      final args = call.arguments is Map ? call.arguments as Map : const {};
      final command = args['command'] as String? ?? '';
      final player = _player;
      switch (command) {
        case 'play':
          await player?.play();
          break;
        case 'pause':
          await player?.pause();
          break;
        case 'toggle':
          if (player != null) {
            if (player.state.playing) {
              await player.pause();
            } else {
              await player.play();
            }
          }
          break;
        case 'next':
          widget.onNext?.call();
          break;
        case 'previous':
          widget.onPrev?.call();
          break;
        case 'seek':
          final ms = (args['position_ms'] as num?)?.toInt();
          if (player != null && ms != null) {
            await player.seek(Duration(milliseconds: ms));
          }
          break;
      }
      unawaited(_updateNowPlaying());
      return null;
    }
    if (call.method == 'pipFailed') {
      _pipActive = false;
      return null;
    }
    return null;
  }

  Future<void> _initPlayer({bool forceMediaKit = false}) async {
    final source = widget.source;
    if (source == null || source.isEmpty) return;
    debugPrint('[MVP] _VideoPreview._initPlayer source=$source');
    _playerReady = false;
    _isPlaying = false;
    _isBuffering = true;
    _playbackError = null;
    _coverUnavailable = false;
    _audioSessionActivated = false;
    // 新 Player/新源的系统 NowPlaying 信息需要重新加载并携带一次封面。
    _nowPlayingArtwork.reset();
    _nowPlayingArtLoaded = false;
    _nowPlayingArtBytes = null;
    _lastNowPlayingPositionMs = -1;
    _lastNowPlayingPlaying = null;
    _lastNowPlayingTitle = null;
    _lastNowPlayingCanNext = null;
    _lastNowPlayingCanPrevious = null;
    _lastNowPlayingDurationMs = null;
    _audioReadySub?.cancel();
    _audioReadySub = null;
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _errorSub?.cancel();
    _loadWatchdog?.cancel();

    final VideoPlaybackSession session;
    if (useAvVideoEngine && !forceMediaKit && !_avFallbackUsed) {
      session = AvPlaybackSession(source: source);
    } else {
      // 视频预览按需初始化 media_kit，避免应用启动就加载 libmpv。
      MediaKit.ensureInitialized();
      final player = Player(
        configuration: PlayerConfiguration(
          bufferSize: 128 * 1024 * 1024,
          // Windows 音频丢失/闪屏排查需要 WASAPI 与渲染设备重置警告；
          // 其他平台保持 media_kit 默认的 error 级别。
          logLevel: Platform.isWindows ? MPVLogLevel.warn : MPVLogLevel.error,
        ),
      );
      final videoController = VideoController(player);
      session = MediaKitPlaybackSession(player, videoController, source);
    }
    _player = session;
    _videoController = session.mediaKitVideoController;
    debugPrint(
      '[MVP] 播放内核=${session.engine.name}, source=$source, '
      'texture=${session.textureId}',
    );
    if (session.mediaKitPlayer != null) {
      await _applyFullPreload(session);
      // 套用上次记住的音量：Player 每个实例都是全新状态，不在这里恢复就会回到 100%
      await session.setVolume(_volumePrefs.videoVolume.value);
      await session.mediaKitPlayer!.setPlaylistMode(PlaylistMode.single);
    } else {
      await session.setVolume(_volumePrefs.videoVolume.value);
    }
    if (!mounted || !identical(_player, session)) return;
    // 用户在面板里拖动后写回设置，下次打开预览沿用。
    // 与 videoVolume 同值的事件直接跳过：既避免自己 setVolume 的回声，也防重入。
    _volumeSub?.cancel();
    _volumeSub = _player!.stream.volume.listen((v) {
      if ((v - _volumePrefs.videoVolume.value).abs() < 0.5) return;
      _volumeSaveTimer?.cancel();
      _volumeSaveTimer = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        _volumePrefs.setVideoVolume(v);
      });
    });
    final openingPlayer = _player!;
    unawaited(
      openingPlayer.open().then((_) async {
        if (!mounted || !identical(_player, openingPlayer)) return;
        // 与原 media_kit 行为一致：打开后自动播放。AVPlayer 的 setDataSource
        // 只完成加载，不会自动起播，必须显式调用。
        await openingPlayer.play();
      }).catchError((Object error) {
        if (!mounted || !identical(_player, openingPlayer)) return;
        final detail = avPlaybackErrorText(error);
        debugPrint('[MVP] 视频打开失败：$detail');
        if (_shouldFallback(openingPlayer)) {
          unawaited(_fallbackToMediaKitAfterAvFailure(openingPlayer, detail));
        } else {
          setState(() => _playbackError = '视频打开失败：$detail');
        }
      }),
    );
    _playingSub = _player!.stream.playing.listen((playing) {
      if (!mounted) return;
      // 播放期间禁止自动熄屏；暂停/缓冲暂停时恢复系统锁屏策略。
      unawaited(_setKeepScreenOn(playing));
      if (playing &&
          !_audioSessionActivated &&
          videoBackgroundPlaybackPolicy(defaultTargetPlatform)
              .activateAudioSessionOnPlay) {
        _audioSessionActivated = true;
        // 不 await：激活失败不能阻塞播放状态更新；失败时用户仍可通过
        // 中央「继续播放」按钮重试（那里会再次激活）。
        unawaited(
          _mediaChannel
              .invokeMethod<void>('activateAudioSession')
              .catchError((Object e) {
                debugPrint('[MVP] 首次播放激活音频会话失败：$e');
              }),
        );
      }
      setState(() {
        _isPlaying = playing;
        // 某些纯音频/无视频轨文件不会产生首帧渲染回调，但 playing=true 已能
        // 证明解码和输出已启动，不能让中央加载圈一直转。
        if (playing && !_playerReady && widget.isAudio) {
          _playerReady = true;
          widget.onReady?.call();
        }
        if (playing) {
          _playbackError = null;
          _loadWatchdog?.cancel();
        }
      });
    });
    _bufferingSub = _player!.stream.buffering.listen((buffering) {
      if (!mounted) return;
      setState(() => _isBuffering = buffering);
    });
    _errorSub = _player!.stream.error.listen((error) {
      if (!mounted || error.trim().isEmpty) return;
      final detail = avPlaybackErrorText(error);
      debugPrint('[MVP] 播放错误：$detail');
      // 已出画且仍在播放时，ffmpeg 的单次重连/解码报错不一定是致命错误；
      // 直接盖住画面会把可自行恢复的抖动误判成失败。
      if (_playerReady && _isPlaying) return;
      final current = _player;
      if (current != null && _shouldFallback(current)) {
        unawaited(_fallbackToMediaKitAfterAvFailure(current, detail));
        return;
      }
      setState(() => _playbackError = detail);
    });
    _loadWatchdog = Timer(_firstFrameTimeout, () {
      if (!mounted || _playerReady || _isPlaying) return;
      final current = _player;
      if (current != null && _shouldFallback(current)) {
        // 某些 AVPlayer 不支持的容器既不报错也不发 initialized；不能让用户
        // 只看到无限加载。超时后交给 mpv，至少保证能播。
        unawaited(_fallbackToMediaKitAfterAvFailure(
          current,
          'AVPlayer 首帧超时',
        ));
        return;
      }
      setState(() {
        _playbackError ??= '加载时间较长，请检查节点连接后重试';
      });
    });
    // 振幅进度条：位置/时长订阅 + 提取当前源波形
    _bindPositionStreams(_player!);
    _startWaveExtraction();
    _restoreResumePosition();
    _startResumeTracking();
    // videoParams 只说明解出了尺寸，不代表纹理已经渲染。直接等首帧渲染完成，
    // 避免封面过早淡出后露出黑屏/播放键。
    if (!widget.isAudio) {
      unawaited(openingPlayer.waitUntilReady().then((_) {
        if (!mounted || !identical(_player, openingPlayer) || _playerReady) return;
        _playerReady = true;
        _playbackError = null;
        _loadWatchdog?.cancel();
        setState(() {});
        widget.onReady?.call();
      }).catchError((Object error) {
        debugPrint('[MVP] 等待首帧失败：$error');
      }));
    }
    // 纯音频没有视频轨道，videoParams 永远不会到：用「开始播放」当作就绪信号
    if (widget.isAudio) {
      _audioReadySub?.cancel();
      _audioReadySub = _player!.stream.playing.listen((playing) {
        if (!playing || !mounted || _playerReady) return;
        _playerReady = true;
        _playbackError = null;
        _loadWatchdog?.cancel();
        setState(() {});
        widget.onReady?.call();
      });
    }
    _nowPlayingTimer?.cancel();
    _nowPlayingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) unawaited(_updateNowPlaying());
    });
    _updateNowPlaying();
  }

  bool _shouldFallback(VideoPlaybackSession session) {
    return shouldFallbackFromAvPlayback(
      engine: session.engine,
      alreadyUsed: _avFallbackUsed,
      hasFirstFrame: _playerReady,
      isPlaying: _isPlaying,
    );
  }

  /// AVPlayer 不支持某些容器/编码，或远程资源无法加载时，不能让整个视频
  /// 变成不可用。销毁失败会话后用 media_kit 重新初始化；每个视频只回退一次。
  Future<void> _fallbackToMediaKitAfterAvFailure(
    VideoPlaybackSession failed,
    Object error,
  ) async {
    if (!mounted || !identical(_player, failed)) return;
    if (!_shouldFallback(failed)) return;
    debugPrint('[MVP] AVPlayer 播放失败，自动回退 mpv：$error');
    _avFallbackUsed = true;
    unawaited(_setKeepScreenOn(false));
    _player = null;
    _videoController = null;
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _errorSub?.cancel();
    _audioReadySub?.cancel();
    _resumeSub?.cancel();
    _loadWatchdog?.cancel();
    await failed.dispose();
    if (!mounted) return;
    await _initPlayer(forceMediaKit: true);
  }

  /// 当前 State 是否已从 AVPlayer 回退到 mpv（翻页换源时重置）。
  bool _avFallbackUsed = false;

  final GlobalKey _viewerRenderKey = GlobalKey();

  static String _formatAvTime(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  /// iOS AVPlayer 画面与控制条。
  ///
  /// 不用 better_player 的自带控制层：保留本项目的手势、中央状态、波形、
  /// 音量和倍速 UI。底部栏只负责播放/暂停、进度与常用设置。
  Widget _buildAvVideoWidget(
    VideoPlaybackSession player,
    AppSemantic s, {
    required double bottomInset,
    required double buttonBarH,
    required bool waveCover,
    required List<Widget> customButtons,
    required List<Widget> mobileBottomBar,
  }) {
    final textureId = player.textureId;
    final videoSize = player is AvPlaybackSession ? player.videoSize : null;
    final aspect = (videoSize?.width ?? 0) > 0 && (videoSize?.height ?? 0) > 0
        ? videoSize!.width / videoSize.height
        : 16 / 9;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 只听模式直接不挂载 AV 纹理，黑底与控件都留在同一层。
        if (_audioOnly)
          const Positioned.fill(child: ColoredBox(color: Colors.black))
        else if (textureId != null)
          ColoredBox(
            color: s.mediaStage,
            child: FittedBox(
              fit: _videoFit,
              child: SizedBox(
                width: aspect,
                height: 1,
                child: BetterPlayerPlatform.instance.buildView(textureId),
              ),
            ),
          )
        else
          ColoredBox(color: s.mediaStage),
        if (!waveCover)
          Positioned(
            left: AppTheme.metrics.kSpace12,
            right: AppTheme.metrics.kSpace12,
            bottom: bottomInset + AppTheme.metrics.kSpace12 + buttonBarH,
            child: _immersiveChrome(StreamBuilder<Duration>(
              stream: player.stream.position,
              initialData: player.state.position,
              builder: (context, snapshot) {
                final position = snapshot.data ?? Duration.zero;
                return StreamBuilder<Duration>(
                  stream: player.stream.duration,
                  initialData: player.state.duration,
                  builder: (context, durationSnapshot) {
                    final duration = durationSnapshot.data ?? Duration.zero;
                    final max = duration.inMilliseconds.toDouble();
                    final value = videoSliderValueMs(
                      scrubMs: _avScrubMs,
                      positionMs: position.inMilliseconds,
                      durationMs: duration.inMilliseconds,
                    );
                    return SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                        activeTrackColor: s.info.color,
                        inactiveTrackColor: s.onMedia.withValues(alpha: 0.18),
                        thumbColor: s.onMedia,
                      ),
                      child: Slider(
                        value: value,
                        max: max <= 0 ? 1 : max,
                        onChangeStart: max <= 0
                            ? null
                            : (v) => setState(() => _avScrubMs = v),
                        onChanged: max <= 0
                            ? null
                            : (v) => setState(() => _avScrubMs = v),
                        onChangeEnd: max <= 0
                            ? null
                            : (v) {
                                // 松手后保留目标值，等真实进度接近后再清除，
                                // 避免远程关键帧 seek 期间进度条回跳。
                                setState(() => _avScrubMs = v);
                                unawaited(player.seek(Duration(milliseconds: v.round())));
                                _avScrubGuardTimer?.cancel();
                                _avScrubGuardTimer = Timer(const Duration(seconds: 5), () {
                                  if (mounted && _avScrubMs == v) {
                                    setState(() => _avScrubMs = null);
                                  }
                                });
                              },
                      ),
                    );
                  },
                );
              },
            )),
          ),
        Positioned(
          left: AppTheme.metrics.kSpace8,
          right: AppTheme.metrics.kSpace8,
          bottom: bottomInset + AppTheme.metrics.kSpace12,
          height: buttonBarH,
          child: _immersiveChrome(Row(
            children: [
              StreamBuilder<bool>(
                stream: player.stream.playing,
                initialData: player.state.playing,
                builder: (context, snapshot) {
                  final playing = snapshot.data ?? false;
                  return IconButton(
                    tooltip: playing ? '暂停' : '播放',
                    color: s.onMedia,
                    icon: Icon(
                      playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    onPressed: () => playing ? player.pause() : player.play(),
                  );
                },
              ),
              StreamBuilder<Duration>(
                stream: player.stream.position,
                initialData: player.state.position,
                builder: (context, snapshot) {
                  final pos = snapshot.data ?? Duration.zero;
                  final dur = player.state.duration;
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppTheme.metrics.kSpace4,
                    ),
                    child: Text(
                      '${_formatAvTime(pos)} / ${_formatAvTime(dur)}',
                      style: AppTextStyles.role(
                        context,
                        color: s.onMedia.withValues(alpha: 0.85),
                        fontSize: AppTheme.metrics.fontSize12,
                      ),
                    ),
                  );
                },
              ),
              // 播放键和时间固定在左，其余图标作为整体靠右。
              const Spacer(),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.isAudio)
                        _GlassControlIcon(
                          icon: _audioOnly ? Icons.headphones_rounded : Icons.headphones_outlined,
                          tooltip: _audioOnly ? '退出只听模式' : '只听模式',
                          onTap: _toggleAudioOnly,
                        ),
                      _VideoSpeedButton(player: player),
                      _VideoFitButton(
                        currentFit: _videoFit,
                        onToggle: () =>
                            setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain),
                      ),
                      _VideoVolumeButton(
                        player: player,
                        panelOpen: _showVolumePanel,
                        onTogglePanel: () => setState(() => _showVolumePanel = !_showVolumePanel),
                      ),
                      _GlassControlIcon(
                        icon: Icons.picture_in_picture_alt_rounded,
                        tooltip: '系统画中画',
                        onTap: _toggleMini,
                      ),
                      _GlassControlIcon(
                        icon: _mobileFullscreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                        tooltip: _mobileFullscreen ? '退出全屏' : '全屏',
                        onTap: _toggleMobileFullscreen,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          )),
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(_VideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._captureCover == _captureCover) {
        oldWidget.controller?._captureCover = null;
      }
      widget.controller?._captureCover = _captureCover;
    }
    widget.controller?._setControlsHidden = _setControlsHidden;
    if (oldWidget.controlsHidden != widget.controlsHidden) {
      _setControlsHidden(widget.controlsHidden);
    }
    // 翻页复用同一个 State 时封面地址会变，必须重新给新封面一次加载机会。
    if (oldWidget.coverSource != widget.coverSource ||
        oldWidget.source != widget.source) {
      _coverUnavailable = false;
      if (oldWidget.source != widget.source) {
        // 翻到下一个视频后重新获得一次 AVPlayer 优先和自动回退机会。
        _avFallbackUsed = false;
      }
    }
    // isActive 变化：从非活跃→活跃时初始化 Player，从活跃→非活跃时释放 Player
    if (widget.isActive && !oldWidget.isActive) {
      _claimPipChannel();
      _initPlayer();
      return;
    }
    if (!widget.isActive && oldWidget.isActive) {
      if (_pipActive &&
          _player?.engine == VideoEngineKind.mediaKit) {
        _pipActive = false;
        unawaited(_mediaChannel.invokeMethod<void>('stopPip'));
      }
      _releasePipChannel();
      _audioReadySub?.cancel();
      _audioReadySub = null;
      _playingSub?.cancel();
      _playingSub = null;
      _bufferingSub?.cancel();
      _bufferingSub = null;
      _errorSub?.cancel();
      _errorSub = null;
      _loadWatchdog?.cancel();
      _resumeSub?.cancel();
      _resumeSub = null;
      _stopReportingTimers();
      _volumeSub?.cancel();
      _volumeSub = null;
      _flushVolume();
      // 波形状态随 Player 一起放下（再变活跃时会重新提取/读缓存）
      _waveJob++;
      _waveform = null;
      _waveFailed = false;
      _posSub?.cancel();
      _posSub = null;
      _durSub?.cancel();
      _durSub = null;
      _posMs.value = 0;
      _durMs.value = 0;
      // 定时器已停，切走前补一次进度，避免最后几秒只留在未 flush 的节流窗口里。
      _flushResumePosition();
      unawaited(_disposePlayer(_player));
      _player = null;
      _videoController = null;
      _playerReady = false;
      _playbackError = null;
      // 保留 _audioOnly：这是用户的跨视频偏好，重新激活时继续只听。
      if (_mobileFullscreen) {
        _mobileFullscreen = false;
        widget.onFullscreenChanged?.call(false);
        unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
        unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
      }
      return;
    }
    // 活跃状态下 source 变化
    if (widget.isActive) {
      final oldEmpty = oldWidget.source == null || oldWidget.source!.isEmpty;
      final newEmpty = widget.source == null || widget.source!.isEmpty;
      final sourceChanged = !oldEmpty && !newEmpty && oldWidget.source != widget.source;
      debugPrint(
        '[MVP] _VideoPreview.didUpdateWidget oldSource=${oldWidget.source}, newSource=${widget.source}, oldEmpty=$oldEmpty, newEmpty=$newEmpty, sourceChanged=$sourceChanged',
      );
      if ((oldEmpty && !newEmpty) || sourceChanged) {
        unawaited(_disposePlayer(_player));
        _player = null;
        _videoController = null;
        _initPlayer();
        setState(() {});
      }
    }
  }

  /// 先 stop 再 dispose：dispose 内部也会 stop，但显式先发停止命令，
  /// 让退出查看器/切页时尽快断开 HTTP 读流，而不是等播放器锁排队。
  Future<void> _disposePlayer(VideoPlaybackSession? player) async {
    if (player == null) return;
    try {
      await player.pause().timeout(const Duration(seconds: 2));
    } catch (e) {
      debugPrint('[MVP] 停止播放器失败，继续释放：$e');
    }
    try {
      await player.dispose();
    } catch (e) {
      // 页面已经离开，不能让迟到的释放异常进 Zone 未处理错误。
      debugPrint('[MVP] 释放播放器失败：$e');
    }
  }

  /// 原地重试当前视频：重建 Player，避免 mpv 已进入致命错误状态后 play() 无效。
  Future<void> _retryPlayback() async {
    final oldPlayer = _player;
    _loadWatchdog?.cancel();
    setState(() {
      _playbackError = null;
      _playerReady = false;
      _isPlaying = false;
      _isBuffering = true;
    });
    unawaited(_disposePlayer(oldPlayer));
    _player = null;
    _videoController = null;
    // 用户主动重试时重新尝试 AVPlayer；自动回退仍只发生一次。
    _avFallbackUsed = false;
    _initPlayer();
    if (mounted) setState(() {});
  }

  Future<void> _resumeAfterInterruption() async {
    final player = _player;
    if (player == null) return;
    // 用户明确点击继续时重新激活音频会话，避免中断结束后 mpv 被系统静默拒绝。
    if (Platform.isIOS) {
      try {
        await _mediaChannel.invokeMethod<void>('activateAudioSession');
      } catch (e) {
        debugPrint('[MVP] 激活音频会话失败：$e');
      }
    }
    try {
      await player.play();
      if (mounted) {
        setState(() {
          _isPlaying = player.state.playing;
          _playbackError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _playbackError = '无法继续播放：$e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller?._captureCover == _captureCover) {
      widget.controller?._captureCover = null;
    }
    if (widget.controller?._setControlsHidden == _setControlsHidden) {
      widget.controller?._setControlsHidden = null;
    }
    _avScrubGuardTimer?.cancel();
    // 原生 PiP 与本组件生命周期绑定：页面销毁时一并停掉
    if (_pipActive &&
        _player?.engine == VideoEngineKind.mediaKit) {
      _pipActive = false;
      unawaited(_mediaChannel.invokeMethod<void>('stopPip'));
    }
    _releasePipChannel();
    // 退出预览时若全屏是本页开的，必须还回去：否则回到列表会看到侧栏和顶栏消失。
    // 只还原自己开的那一份，别动用户从别处（音乐播放器沉浸模式等）带来的状态。
    if (_ownFullscreen) {
      _ownFullscreen = false;
      final immersive = getIt<DesktopScreenProvider>().desktopImmersiveMode;
      if (immersive.value) immersive.value = false;
      unawaited(windowManager.unmaximize());
    }
    _audioReadySub?.cancel();
    _playingSub?.cancel();
    // 离开播放器必须恢复自动锁屏，不能让整个 App 一直常亮。
    unawaited(_setKeepScreenOn(false));
    _bufferingSub?.cancel();
    _errorSub?.cancel();
    _loadWatchdog?.cancel();
    _volumeSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _resumeSub?.cancel();
    _stopReportingTimers();
    // 销毁前把最后进度落盘（切视频/返回列表都会走这里）
    _flushResumePosition();
    _posMs.dispose();
    _durMs.dispose();
    _waveJob++;
    _flushVolume();
    // 全屏状态下销毁：方向与系统栏必须还原，否则回到列表还是横屏
    if (_mobileFullscreen) {
      _mobileFullscreen = false;
      widget.onFullscreenChanged?.call(false);
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    }
    unawaited(_disposePlayer(_player));
    _player = null;
    super.dispose();
  }

  /// 把封面图读成字节并通过 MethodChannel 发给原生层，由原生层更新
  /// MPNowPlayingInfoCenter (iOS) 或 MediaSession (Android)。
  Future<void> _updateNowPlaying() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    // MethodChannel 卡住（例如系统媒体服务异常）时，5 秒 tick 不能不断叠加
    // 新的异步任务；跳过这一拍，等上一次结束。
    await _nowPlayingGate.run(() async {
      try {
        if (!_nowPlayingArtLoaded) {
          _nowPlayingArtLoaded = true;
          final cover = widget.coverSource;
          // 本地视频/音频的封面字段就是媒体文件本身，不能整段读入内存。
          if (cover != null && isNowPlayingArtworkSource(cover)) {
            if (cover.startsWith('http')) {
              final resp = await http.get(Uri.parse(cover)).timeout(const Duration(seconds: 10));
              if (resp.statusCode == 200) _nowPlayingArtBytes = resp.bodyBytes;
            } else {
              final f = File(cover.startsWith('file://') ? Uri.parse(cover).path : cover);
              if (f.existsSync()) _nowPlayingArtBytes = await f.readAsBytes();
            }
          }
        }
        final artBytes = _nowPlayingArtBytes;
        final player = _player;
        final artwork = _nowPlayingArtwork.artworkForUpdate(artBytes);
        final positionMs = player?.state.position.inMilliseconds ?? 0;
        final playing = player?.state.playing ?? false;
        final durationMs = player?.state.duration.inMilliseconds ?? 0;
        final title = widget.title ?? '';
        final canNext = widget.canNext;
        final canPrevious = widget.canPrev;
        // 状态没有变化时不重复写 NowPlayingInfo，避免和 AVPlayer 自带的
        // 秒级进度更新互相覆盖。
        final unchanged = artwork == null &&
            title == _lastNowPlayingTitle &&
            playing == _lastNowPlayingPlaying &&
            canNext == _lastNowPlayingCanNext &&
            canPrevious == _lastNowPlayingCanPrevious &&
            durationMs == _lastNowPlayingDurationMs &&
            (positionMs - _lastNowPlayingPositionMs).abs() < 800;
        if (unchanged) return;
        await _mediaChannel
            .invokeMethod<void>('setNowPlaying', {
              'title': title,
              'artist': '',
              // 原生侧按 source 识别换源并清除旧封面。
              'source': widget.source ?? '',
              // 只在首次/换源后携带封面：高频进度更新重复传整图会造成通道拷贝，
              // Android 端还会每 5 秒重新解码一次 Bitmap。
              'artwork': artwork,
              'duration_ms': durationMs,
              'position_ms': positionMs,
              'playing': playing,
              'can_next': canNext,
              'can_previous': canPrevious,
            })
            .timeout(const Duration(seconds: 3));
        _nowPlayingArtwork.markArtworkSent(artwork);
        _lastNowPlayingPositionMs = positionMs;
        _lastNowPlayingPlaying = playing;
        _lastNowPlayingCanNext = canNext;
        _lastNowPlayingCanPrevious = canPrevious;
        _lastNowPlayingDurationMs = durationMs;
        _lastNowPlayingTitle = title;
      } catch (_) {
        // 非致命：系统控件显示默认信息即可；封面未确认发送时下一拍会重试。
      }
    });
  }

  /// 进入系统画中画。失败只提示原因，不再生成应用内悬浮小窗。
  Future<void> _toggleMini() async {
    final player = _player;
    if (player == null) {
      _showPipFailure('播放器尚未就绪，请开始播放后再试');
      return;
    }
    if (_pipStarting) return;
    if (Platform.isAndroid) {
      try {
        final supported =
            await _mediaChannel.invokeMethod<bool>('isPipSupported') ?? false;
        if (!supported) {
          _showPipFailure('当前设备不支持系统画中画');
          return;
        }
        await _mediaChannel.invokeMethod<void>('enterPip');
        return;
      } catch (e) {
        _showPipFailure('系统画中画启动失败：$e');
        return;
      }
    }
    if (!Platform.isIOS) return;

    if (!mounted) return;
    _pipStarting = true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('正在启动系统画中画…'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    try {
      await _mediaChannel.invokeMethod<void>('activateAudioSession');
      if (!mounted || !identical(_player, player)) return;
      final supported = await player.isPipSupported();
      if (!supported) {
        throw StateError('当前设备或视频不支持系统画中画');
      }
      await player
          .enterPip(sourceRect: Rect.zero)
          .timeout(const Duration(seconds: 18));
      _pipActive = true;
    } catch (e) {
      debugPrint('[MVP] 系统 PiP 启动失败：$e');
      _showPipFailure('系统画中画未能启动：$e');
    } finally {
      _pipStarting = false;
    }
  }

  void _showPipFailure(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// 截取当前画面作为封面（交给父级写回本地缓存或远程节点）
  Future<void> _captureCover() async {
    if (_capturingCover || widget.onCaptureCover == null) return;
    final positionMs = _player?.state.position.inMilliseconds ?? 0;
    setState(() => _capturingCover = true);
    try {
      await widget.onCaptureCover!(positionMs);
    } finally {
      if (mounted) setState(() => _capturingCover = false);
    }
  }

  void _toggleAudioOnly() {
    final next = !_audioOnly;
    setState(() => _audioOnly = next);
    unawaited(getIt<MediaPrefsService>().setVideoAudioOnly(next));
  }

  /// 移动端全屏：不再压 media_kit 的独立全屏 route，原地展开同一套控件与手势
  Future<void> _toggleMobileFullscreen() async {
    if (!PlatformUtil.isMobile) return;
    final next = !_mobileFullscreen;
    setState(() => _mobileFullscreen = next);
    widget.onFullscreenChanged?.call(next);
    if (next) {
      if (mounted) setState(() => _controlsHidden = true);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      if (mounted) setState(() => _controlsHidden = false);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  void _setControlsHidden(bool hidden) {
    if (_controlsHidden == hidden || !mounted) return;
    setState(() => _controlsHidden = hidden);
  }

  /// 沉浸时隐藏底部控制条；波形层单独处理，保证贴底可见。
  Widget _immersiveChrome(Widget child) {
    return IgnorePointer(
      ignoring: _controlsHidden,
      child: AnimatedOpacity(
        opacity: _controlsHidden ? 0 : 1,
        duration: AppMotion.base,
        child: child,
      ),
    );
  }

  /// 视频/音频的封面层。
  ///
  /// 这里**不画加载圈**：播放器的缓冲状态统一由 [_buildCenterStatusOverlay]
  /// 显示，否则封面层一个圈、中央层一个圈，看起来就是两个上下排列的圈。
  /// 没有封面（地址为空、节点 404、解码失败）时直接显示视频图标占位，
  /// 不做无意义的反复加载。
  Widget _buildVideoCover(AppSemantic s) {
    final rawCover = widget.coverSource;
    // 本地视频经 buildMediaSource(isCover:true) 返回的是视频文件本身，
    // 不是图片。拿它当封面解码必然失败，还会白等一轮 IO——直接按无封面处理。
    // 远程 http 地址是节点抽出的真实封面帧，可以正常加载。
    final cover = rawCover != null && rawCover.startsWith('http')
        ? rawCover
        : null;
    final hasCoverUrl = !_coverUnavailable && cover != null && cover.isNotEmpty;
    if (!hasCoverUrl) {
      return ColoredBox(
        color: s.mediaStage,
        child: Center(
          child: Icon(
            Icons.movie_outlined,
            color: s.onMediaTertiary.withValues(alpha: 0.55),
            size: AppTheme.metrics.iconSize48,
          ),
        ),
      );
    }
    // 封面加载中保持舞台底色，不叠加第二个进度圈；失败后显示无封面图标。
    Widget coverErrorBuilder(
      BuildContext context,
      Object error,
      StackTrace? stackTrace,
    ) {
      // errorBuilder 在 build 过程中被调用，不能当场 setState。
      if (!_coverUnavailable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _coverUnavailable = true);
        });
      }
      return Center(
        child: Icon(
          Icons.movie_outlined,
          color: s.onMediaTertiary.withValues(alpha: 0.55),
          size: AppTheme.metrics.iconSize48,
        ),
      );
    }
    return ColoredBox(
      color: s.mediaStage,
      child: cover.startsWith('http')
          ? Image.network(cover, fit: _videoFit, errorBuilder: coverErrorBuilder)
          : Image.file(File(cover), fit: _videoFit, errorBuilder: coverErrorBuilder),
    );
  }

  /// 中央状态层：加载时绝不显示播放箭头；暂停/中断后显示始终可点的继续按钮。
  Widget _buildCenterStatusOverlay(VideoPlaybackSession player) {
    final status = resolveVideoCenterStatus(
      hasFirstFrame: _playerReady,
      isPlaying: _isPlaying,
      isBuffering: _isBuffering,
      hasError: _playbackError != null,
    );
    if (status == VideoCenterStatus.hidden) {
      return const SizedBox.shrink();
    }
    final s = AppSemantic.of(context);
    if (status == VideoCenterStatus.loading) {
      return Center(
        child: IgnorePointer(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _VideoLoadingSpinner(),
              // 速率组件无数据时为 SizedBox.shrink，间距也一并收起。
              _VideoLoadingSpeed(player: player),
            ],
          ),
        ),
      );
    }
    if (status == VideoCenterStatus.error) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                color: s.onMediaTertiary,
                size: AppTheme.metrics.iconSize40,
              ),
              SizedBox(height: AppTheme.metrics.kSpace12),
              Text(
                '视频暂时无法加载',
                style: AppTextStyles.role(
                  context,
                  color: s.onMedia,
                  fontSize: AppTheme.metrics.fontSize15,
                  weight: FontWeight.w500,
                ),
              ),
              SizedBox(height: AppTheme.metrics.kSpace8),
              Text(
                _playbackError ?? '未知错误',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppTextStyles.role(
                  context,
                  color: s.onMediaTertiary,
                  fontSize: AppTheme.metrics.fontSize12,
                ),
              ),
              SizedBox(height: AppTheme.metrics.kSpace16),
              FilledButton.icon(
                onPressed: _retryPlayback,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('重新加载'),
              ),
            ],
          ),
        ),
      );
    }
    // 普通暂停、播放结束或被其他 App/系统音频打断：按钮不依赖控制栏是否可见。
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            label: _mobileFullscreen ? '播放' : '继续播放',
            child: GestureDetector(
              onTap: _resumeAfterInterruption,
              child: Container(
                width: AppTheme.metrics.iconSize48,
                height: AppTheme.metrics.iconSize48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: s.mediaScrimStrong,
                  border: Border.all(color: s.immersiveBorder),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: s.onMedia,
                  size: AppTheme.metrics.iconSize28,
                ),
              ),
            ),
          ),
          SizedBox(height: AppTheme.metrics.kSpace12),
          Text(
            _mobileFullscreen ? '播放' : '继续播放',
            style: AppTextStyles.role(
              context,
              color: s.onMediaSecondary,
              fontSize: AppTheme.metrics.fontSize13,
            ),
          ),
        ],
      ),
    );
  }

  // ── 桌面端全屏（窗口语义）────────────────────────────────────────────

  /// 桌面端全屏开关：窗口最大化 + 沉浸模式（隐藏侧栏与顶栏）。
  ///
  /// 不用 media_kit 的 `toggleFullscreen`：那是压一条全屏 route，与窗口真实状态
  /// 完全脱钩 —— 用户把窗口拖小之后 route 仍在栈上，`isFullscreen` 依旧为 true，
  /// 再点一次就被当成「退出全屏」直接 pop，行为与直觉相反。
  /// 改成窗口语义后，"全屏"就是窗口真的最大化，用户手动缩窗也自然退出全屏。
  Future<void> _toggleDesktopFullscreen() async {
    if (!PlatformUtil.isDesktop) return;
    final immersive = getIt<DesktopScreenProvider>().desktopImmersiveMode;
    // 窗口态现查：用户可能用系统按钮/快捷键改过，缓存值不可信
    final maximized = await windowManager.isMaximized();
    // 手动取消最大化后，即使 _ownFullscreen 尚未清除，也必须重新进入；
    // 否则第一次点击只改掉沉浸状态，窗口仍保持小窗，和按钮图标不符。
    if (shouldExitDesktopFullscreen(
      maximized: maximized,
      ownFullscreen: _ownFullscreen,
      immersive: immersive.value,
    )) {
      _ownFullscreen = false;
      immersive.value = false;
      if (maximized) await windowManager.unmaximize();
    } else {
      _ownFullscreen = true;
      immersive.value = true;
      if (!maximized) await windowManager.maximize();
    }
    if (mounted) setState(() {});
  }

  /// 用户通过系统按钮/快捷键改变窗口状态后，同步本页的全屏归属与角标显隐。
  void _handleDesktopWindowStateChanged(bool maximized) {
    final keepOwnership = shouldKeepDesktopFullscreenOwnership(
      maximized: maximized,
      ownFullscreen: _ownFullscreen,
    );
    if (!keepOwnership && _ownFullscreen) {
      _ownFullscreen = false;
      if (mounted) setState(() {});
    }
  }

  void _beginSeek() {
    final p = _player;
    if (p == null) return;
    _seekStart = p.state.position;
    _seekAccumDx = 0.0;
    setState(() => _seeking = true);
  }

  void _updateSeek(double dx) {
    _seekAccumDx += dx;
    if (_seeking) setState(() {});
  }

  /// 一个屏幕宽度对应的快进时长（秒）。
  ///
  /// 线性映射，但跨度跟着视频总长走：短视频拖到底正好到头，
  /// 长视频最多 5 分钟一屏，避免一屏 60s 那种「拖半天才走一点」。
  double _seekSpanSeconds(Duration duration) {
    final total = duration.inMilliseconds / 1000.0;
    if (total <= 0) return 300.0;
    return math.min(300.0, math.max(1.0, total));
  }

  void _commitSeek() {
    final p = _player;
    if (p == null || !_seeking) return;
    final width = MediaQuery.sizeOf(context).width;
    final span = _seekSpanSeconds(p.state.duration);
    final durMs = p.state.duration.inMilliseconds;
    final base = _seekStart.inMilliseconds;
    final targetMs = (base + _seekAccumDx / width * span * 1000).round().clamp(0, durMs);
    p.seek(Duration(milliseconds: targetMs));
    setState(() => _seeking = false);
  }

  void _cancelSeek() {
    if (_seeking) setState(() => _seeking = false);
  }

  /// 快进/快退反馈的屏幕方位（向右拖 = 右侧，向左拖 = 左侧）。
  Alignment get _seekAlign =>
      _seekAccumDx >= 0 ? Alignment.centerRight : Alignment.centerLeft;

  /// 拖动中的目标时间点（null = 未在拖动）。
  Duration? get _seekTarget {
    final p = _player;
    if (p == null || !_seeking) return null;
    final width = MediaQuery.sizeOf(context).width;
    final span = _seekSpanSeconds(p.state.duration);
    final durMs = p.state.duration.inMilliseconds;
    final base = _seekStart.inMilliseconds;
    final ms = (base + _seekAccumDx / width * span * 1000).round().clamp(0, durMs);
    return Duration(milliseconds: ms);
  }

  @override
  Widget build(BuildContext context) {
    // 视频层的所有 chrome 都压在画面/黑台上，取不随明暗翻转的媒体 chrome 语义色
    final s = AppSemantic.of(context);
    final player = _player;
    final controller = _videoController;
    if (player == null ||
        (player.engine == VideoEngineKind.mediaKit && controller == null)) {
      // 非活跃页（邻页预缓存）：显示黑色占位或封面缩略图
      if (!widget.isActive) {
        return SizedBox.expand(child: ColoredBox(color: s.mediaStage));
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: AppTheme.metrics.kSpace56,
              height: AppTheme.metrics.kSpace56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: s.onMedia.withValues(alpha: 0.08),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.error_outline_rounded,
                // 查看器深色画面上的强调色走语义 info 紫（原始色板不进业务代码）
                color: AppSemantic.of(context).info.color.withValues(alpha: 0.7),
                size: scaleW(28),
              ),
            ),
            SizedBox(height: AppTheme.metrics.kSpace12),
            Text(
              '无法加载视频',
              style: AppTextStyles.role(context, color: s.onMediaTertiary, fontSize: AppTheme.metrics.fontSize13),
            ),
          ],
        ),
      );
    }
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final videoWidth = MediaQuery.sizeOf(context).width;
    final compactDesktopBar =
        !isMobile && isCompactVideoWidth(videoWidth);
    final viewPad = MediaQuery.viewPaddingOf(context);
    final bottomInset = isMobile ? viewPad.bottom : 0.0;

    // 底部控制栏：进度指示器 + 弹簧 + [振幅条, 速度, 适应, 音量, 窗口, 全屏]
    // 控制栏已离开屏幕最底端，会有额外 margin
    // 振幅覆盖层：开关开 + 本机可提取 + 未失败。数据未到期间先挂转圈，
    // 让"切换"立刻可见；提取失败则整体退回普通条（不再空转骗人）。
    final waveCover = _waveMode && _waveAvailable && !_waveFailed;

    const double buttonBarH = 52.0;
    // 自定义功能按钮组（两套控件共用）：只听 + 振幅开关 + 速度 + 适应 + 音量
    final customButtons = <Widget>[
      // 只听/适应/音量始终直接显示为图标，不收进三点菜单。
      if (!widget.isAudio)
        _GlassControlIcon(
          icon: _audioOnly ? Icons.headphones_rounded : Icons.headphones_outlined,
          tooltip: _audioOnly ? '退出只听模式' : '只听模式',
          onTap: _toggleAudioOnly,
        ),
      // 振幅进度条开关：仅桌面端本地文件可见（远程/移动端无解码兜底，藏起来免得点了没反应）
      if (_waveAvailable)
        _VideoWaveButton(active: _waveMode, onToggle: _toggleWaveMode),
      _VideoSpeedButton(player: player),
      _VideoFitButton(
        currentFit: _videoFit,
        onToggle: () =>
            setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain),
      ),
      _VideoVolumeButton(
        player: player,
        panelOpen: _showVolumePanel,
        onTogglePanel: () => setState(() => _showVolumePanel = !_showVolumePanel),
      ),
    ];
    final seekBarMargin = EdgeInsets.only(
      bottom: bottomInset + AppTheme.metrics.kSpace12 + buttonBarH,
      left: AppTheme.metrics.kSpace12,
      right: AppTheme.metrics.kSpace12,
    );
    final barMargin = EdgeInsets.only(
      bottom: bottomInset + AppTheme.metrics.kSpace12,
      left: AppTheme.metrics.kSpace8,
      right: AppTheme.metrics.kSpace8,
    );
    // 移动端底栏：只听/适应/音量/画中画/全屏均为直接图标，
    // 不再用三点 popup 把已有入口藏起来。
    final mobileBottomBar = <Widget>[
      // 播放与时间固定在左，剩余空间把功能图标整体推到右侧；
      // 空间不足时只缩放右侧图标组，不挤压左侧状态文案。
      const media_controls.MaterialPlayOrPauseButton(),
      const media_controls.MaterialPositionIndicator(),
      const Spacer(),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.isAudio)
                _GlassControlIcon(
                  icon: _audioOnly ? Icons.headphones_rounded : Icons.headphones_outlined,
                  tooltip: _audioOnly ? '退出只听模式' : '只听模式',
                  onTap: _toggleAudioOnly,
                ),
              _VideoSpeedButton(player: player),
              _VideoFitButton(
                currentFit: _videoFit,
                onToggle: () =>
                    setState(() => _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain),
              ),
              _VideoVolumeButton(
                player: player,
                panelOpen: _showVolumePanel,
                onTogglePanel: () => setState(() => _showVolumePanel = !_showVolumePanel),
              ),
              if (isMobile)
                _GlassControlIcon(
                  icon: Icons.picture_in_picture_alt_rounded,
                  tooltip: '系统画中画',
                  onTap: _toggleMini,
                ),
              if (isMobile)
                _GlassControlIcon(
                  icon: _mobileFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                  tooltip: _mobileFullscreen ? '退出全屏' : '全屏',
                  onTap: _toggleMobileFullscreen,
                ),
            ],
          ),
        ),
      ),
    ];
    // 桌面端（MaterialDesktopVideoControls）底栏：AdaptiveVideoControls 在
    // macOS/Windows 走 desktop 分支且只认 MaterialDesktopVideoControlsTheme，
    // 之前只包了移动端那套主题，桌面端整条自定义栏（含振幅开关）都被默认栏顶掉了。
    // 中央播放/加载/重试统一由本页 _buildCenterStatusOverlay 绘制。
    // media_kit 的 buffering 初值和控制栏自动隐藏都不可靠：首帧前可能闪播放键，
    // 系统打断后控制栏若已隐藏，用户也找不到继续按钮。
    const primaryButtons = <Widget>[SizedBox.shrink()];
    const desktopPrimaryButtons = <Widget>[SizedBox.shrink()];
    final desktopBottomBar = [
      const media_controls.MaterialDesktopPlayOrPauseButton(),
      const media_controls.MaterialDesktopPositionIndicator(),
      const Spacer(),
      // 播放/时间在左，功能图标和全屏按钮整体靠右；
      // 窄桌面只缩放右侧图标组，避免按钮总宽超出窗口。
      if (compactDesktopBar)
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...customButtons,
                _VideoFullscreenButton(
                  onToggle: _toggleDesktopFullscreen,
                  onWindowStateChanged: _handleDesktopWindowStateChanged,
                ),
              ],
            ),
          ),
        )
      else ...[
        ...customButtons,
        _VideoFullscreenButton(
          onToggle: _toggleDesktopFullscreen,
          onWindowStateChanged: _handleDesktopWindowStateChanged,
        ),
      ],
    ];
    final videoWidget = player.engine == VideoEngineKind.avPlayer
        ? _buildAvVideoWidget(
            player,
            s,
            bottomInset: bottomInset,
            buttonBarH: buttonBarH,
            waveCover: waveCover,
            customButtons: customButtons,
            mobileBottomBar: mobileBottomBar,
          )
        : media_controls.MaterialDesktopVideoControlsTheme(
      normal: media_controls.MaterialDesktopVideoControlsThemeData(
        topButtonBar: const [],
        topButtonBarMargin: EdgeInsets.zero,
        primaryButtonBar: desktopPrimaryButtons,
        // 振幅模式下关掉原生横条，由我们叠在正上方的波形条接管点击/拖动
        displaySeekBar: !waveCover,
        seekBarMargin: seekBarMargin,
        seekBarHeight: 3.2,
        seekBarThumbSize: 14.0,
        seekBarColor: s.onMedia.withValues(alpha: 0.15),
        seekBarPositionColor: s.info.color,
        seekBarBufferColor: s.onMedia.withValues(alpha: 0.25),
        seekBarThumbColor: s.onMedia,
        bottomButtonBar: desktopBottomBar,
        bottomButtonBarMargin: barMargin,
        buttonBarHeight: buttonBarH,
        buttonBarButtonColor: s.onMedia.withValues(alpha: 0.85),
        bufferingIndicatorBuilder: (_) => const SizedBox.shrink(),
      ),
      fullscreen: const media_controls.MaterialDesktopVideoControlsThemeData(),
      child: media_controls.MaterialVideoControlsTheme(
        normal: media_controls.MaterialVideoControlsThemeData(
          topButtonBar: const [],
          topButtonBarMargin: EdgeInsets.zero,
          primaryButtonBar: primaryButtons,
          // 振幅模式下关掉原生横条，由我们叠在正上方的波形条接管点击/拖动
          displaySeekBar: !waveCover,
          seekBarMargin: seekBarMargin,
          seekBarHeight: 3.2,
          seekBarThumbSize: 14.0,
          seekBarColor: s.onMedia.withValues(alpha: 0.15),
          seekBarPositionColor: s.info.color,
          seekBarBufferColor: s.onMedia.withValues(alpha: 0.25),
          seekBarThumbColor: s.onMedia,
          bottomButtonBar: mobileBottomBar,
          bottomButtonBarMargin: barMargin,
          buttonBarHeight: buttonBarH,
          buttonBarButtonColor: s.onMedia.withValues(alpha: 0.85),
          backdropColor: s.mediaStage.withValues(alpha: 0.45),
          bufferingIndicatorBuilder: (_) => const SizedBox.shrink(),
        ),
        fullscreen: const media_controls.MaterialVideoControlsThemeData(),
        child: Video(
          controller: controller!,
          fit: _videoFit,
          // iOS 声明了后台音频：退后台/锁屏继续播放，不能让 media_kit
          // 在 AppLifecycleState.paused 时自动暂停。
          pauseUponEnteringBackgroundMode: videoBackgroundPlaybackPolicy(
            defaultTargetPlatform,
          ).pauseUponEnteringBackground,
          resumeUponEnteringForegroundMode: false,
          // 黑色层由 controls 构建器插在纹理之后、真正的控制栏之前；
          // 不能包在整个 Video 外层，否则会连同控制栏一起遮住。
          controls: (state) => buildVideoControls(
            audioOnly: _audioOnly,
            controls: media_controls.AdaptiveVideoControls(state),
          ),
        ),
      ),
    );

    return Stack(
      key: _viewerRenderKey,
      children: [
        if (widget.isAudio)
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: _AudioStageBackdrop.gradient,
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Opacity(
                      opacity: 0.04,
                      child: CustomPaint(painter: _AudioWavePainter(color: s.onMedia)),
                    ),
                  ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (widget.coverSource != null && widget.coverSource!.isNotEmpty)
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: AppTheme.metrics.radius16,
                            boxShadow: [
                              BoxShadow(
                                color: AppSemantic.of(context).info.color.withValues(alpha: 0.2),
                                blurRadius: 40,
                                offset: const Offset(0, 20),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: AppTheme.metrics.radius16,
                            child: widget.coverSource!.startsWith('http')
                                ? Image.network(
                                    widget.coverSource!,
                                    width: scaleW(200),
                                    height: scaleW(200),
                                    fit: BoxFit.cover,
                                  )
                                : Image.file(
                                    File(widget.coverSource!),
                                    width: scaleW(200),
                                    height: scaleW(200),
                                    fit: BoxFit.cover,
                                  ),
                          ),
                        )
                      else
                        Container(
                          width: scaleW(200),
                          height: scaleW(200),
                          decoration: BoxDecoration(
                            borderRadius: AppTheme.metrics.radius16,
                            color: s.onMedia.withValues(alpha: 0.05),
                            border: Border.all(color: s.onMedia.withValues(alpha: 0.08)),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.music_note_rounded,
                            color: AppSemantic.of(context).info.color.withValues(alpha: 0.4),
                            size: AppTheme.metrics.iconSize64,
                          ),
                        ),
                      SizedBox(height: AppTheme.metrics.kSpace24),
                      if (widget.title != null && widget.title!.isNotEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace40),
                          child: Text(
                            widget.title!,
                            style: AppTextStyles.role(
                              context,
                              color: s.onMedia.withValues(alpha: 0.8),
                              fontSize: AppTheme.metrics.fontSize15,
                              weight: FontWeight.w500,
                              letterSpacing: 0.3,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        Text(
                          '音频播放中',
                          style: AppTextStyles.role(
                            context,
                            color: s.onMediaFaint,
                            fontSize: AppTheme.metrics.fontSize13,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (!widget.isAudio && !_audioOnly)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _playerReady ? 0.0 : 1.0,
                duration: AppMotion.base,
                // 播放器就绪后静音封面层的动画 ticker：
                // 避免不可见的脉冲加载动画仍每帧驱动重绘（隐形动画泄漏）
                child: TickerMode(
                  enabled: !_playerReady,
                  child: _buildVideoCover(s),
                ),
              ),
            ),
          ),
        // 只听模式：纯黑底层铺满整个预览区，且必须位于视频与控件之下，
        // 这样中央播放/暂停、底部按钮和进度条都照旧可见、可点；
        // 若盖在控件之上，即使 IgnorePointer 也会把按钮视觉遮黑。
          if (_audioOnly)
            const Positioned.fill(child: ColoredBox(color: Colors.black)),
          // key 跟着波形模式走：media_kit 的控件主题不重建就不会切换
          // displaySeekBar，关掉波形后会出现「波形没了、原生条也没了」的空档
          IgnorePointer(
            ignoring: _swiping,
            child: KeyedSubtree(
              key: ValueKey<bool>(waveCover),
              child: videoWidget,
            ),
          ),
          // ── 右上角常驻下载速率角标 ────────────────────────────────────
          // 远程节点视频的加载速度要能一直看到（不只在缓冲圈出现时），
          // 因此独立于控制栏常驻。顶部已有「返回 + 标题 + 更多」玻璃条，
          // 角标统一放到它下方，桌面宽屏也不能与右上角更多按钮重叠。
          // 桌面播放器主动全屏时隐藏，避免挡画面。
          if ((!PlatformUtil.isDesktop || !_ownFullscreen) && !_mobileFullscreen)
            Positioned(
              right: AppTheme.metrics.kSpace12,
              top: videoStatsBadgeTopBelowTitleBar(
                viewPaddingTop: viewPad.top,
                titleBarTop: AppTheme.metrics.kSpace4,
                // 顶栏 PopupMenuButton 使用 icon 分支，实际高度受 IconButton
                // 最小交互尺寸约束，不随 scaleW(42) 缩小。
                titleBarHeight: kMinInteractiveDimension,
                gap: AppTheme.metrics.kSpace8,
              ),
              child: IgnorePointer(
                child: _VideoLoadingSpeed(
                  player: player,
                  asBadge: true,
                  remote: (widget.source ?? '').startsWith('http'),
                ),
              ),
            ),
          // ── 振幅进度条覆盖层 ──────────────────────────────────────────
          // 沉浸隐藏控制条后贴到屏幕底部；普通状态仍位于进度条上方。
          // 波形条内部走 ValueNotifier 局部重建，高频 position 不惊动整页。
          if (waveCover)
            Positioned(
              left: AppTheme.metrics.kSpace12,
              right: AppTheme.metrics.kSpace12,
              // 沉浸隐藏控制条后贴到屏幕底部；唤出控制条时仍位于其上方。
              bottom: _controlsHidden
                  ? bottomInset + AppTheme.metrics.kSpace12
                  : bottomInset + AppTheme.metrics.kSpace12 + buttonBarH,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace8,
                  vertical: AppTheme.metrics.kSpace4,
                ),
                // 半透暗底让波形在亮画面/亮主题下也站得住（同 backdropColor 的路子）
                decoration: BoxDecoration(
                  color: s.mediaStage.withValues(alpha: 0.35),
                  borderRadius: AppTheme.metrics.radius12,
                ),
                child: _VideoWaveformBar(
                  waveform: _waveform,
                  loading: _waveform == null,
                  posMs: _posMs,
                  durMs: _durMs,
                  isFullscreen: _mobileFullscreen || _ownFullscreen,
                  onSeek: (ms) => player.seek(Duration(milliseconds: ms)),
                ),
              ),
            ),
          // 音量面板（点击音量按钮展开）
          if (_showVolumePanel)
            Positioned(
              right: AppTheme.metrics.kSpace8,
              bottom: bottomInset + 12 + buttonBarH + 6,
              child: _VolumePanel(
                player: player,
                onClose: () => setState(() => _showVolumePanel = false),
              ),
            ),
          // 手势层：移动端同时支持「上下翻页 + 左右快进」；
          // 桌面端只开放水平快进（翻页在桌面端由箭头键承担，且拖拽要与框选共存）
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // 排除底部控制栏区域，避免拖动进度条时误触发快进
            bottom: bottomInset + 12 + buttonBarH + 24,
            child: _VideoSwipeListener(
              // 全屏时只保留水平快进，避免误触翻页把全屏状态带走
              horizontalOnly: !isMobile || _mobileFullscreen,
              onDragStart: () {
                setState(() => _swiping = true);
                widget.onDragStart();
              },
              onDragUpdate: widget.onDragUpdate,
              onDragEnd: (velocity, screenExtent) {
                widget.onDragEnd(velocity, screenExtent);
                setState(() => _swiping = false);
              },
              onDragCancel: () => setState(() => _swiping = false),
              screenExtent: () {
                final box = context.findRenderObject() as RenderBox;
                return box.size.height;
              },
              onSeekStart: _beginSeek,
              onSeekUpdate: _updateSeek,
              onSeekEnd: _commitSeek,
              onSeekCancel: _cancelSeek,
              screenWidth: () {
                final box = context.findRenderObject() as RenderBox;
                return box.size.width;
              },
            ),
          ),
          if (_audioOnly && _playerReady && _isPlaying && _playbackError == null)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.headphones_rounded,
                        color: s.onMediaTertiary,
                        size: scaleW(56),
                      ),
                      SizedBox(height: AppTheme.metrics.kSpace12),
                      Text(
                        '只听模式',
                        style: AppTextStyles.role(
                          context,
                          color: s.onMediaTertiary,
                          fontSize: AppTheme.metrics.fontSize13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // 中央加载/继续/重试放在手势层之上：暂停和错误按钮必须能收到点击。
          Positioned.fill(
            child: IgnorePointer(
              ignoring: resolveVideoCenterStatus(
                    hasFirstFrame: _playerReady,
                    isPlaying: _isPlaying,
                    isBuffering: _isBuffering,
                    hasError: _playbackError != null,
                  ) == VideoCenterStatus.hidden,
              child: _buildCenterStatusOverlay(player),
            ),
          ),
          // 水平拖动快进/快退反馈层
          if (_seeking)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: _seekAlign,
                  child: _SeekIndicator(
                    player: player,
                    target: _seekTarget,
                  ),
                ),
              ),
            ),
          // 「更多」由查看器顶栏统一渲染（title 右侧），避免与返回栏重叠，
          // 也避免这里的手势层抢点击；截图能力通过 onRegisterActions 暴露。
          if (_mobileFullscreen)
            Positioned(
              // 常驻右上角：沉浸模式下底部控制条和顶部返回栏都会隐藏，
              // 不能把退出全屏的唯一入口也一起藏掉。
              top: viewPad.top + AppTheme.metrics.kSpace8,
              right: appMetrics.kSpace8,
              child: _GlassIconButton(
                icon: Icons.fullscreen_exit_rounded,
                tooltip: '退出全屏',
                onTap: _toggleMobileFullscreen,
              ),
            ),
          // ── 移动端全屏的返回栏（父级返回栏此时已隐藏）────────────────
          // 同样压在最后，保证返回按钮不被手势层挡住
          if (_mobileFullscreen && !_controlsHidden)
            Positioned(
              top: viewPad.top + AppTheme.metrics.kSpace8,
              left: appMetrics.kSpace4,
              right: appMetrics.kSpace4,
              child: Row(
                children: [
                  _GlassIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: '退出全屏',
                    onTap: _toggleMobileFullscreen,
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace10),
                  Expanded(
                    child: Text(
                      widget.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        color: s.onMedia,
                        fontSize: AppTheme.metrics.fontSize13,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (widget.onCaptureCover != null)
                    Padding(
                      // 给常驻的右上角“退出全屏”按钮留出位置。
                      padding: const EdgeInsets.only(right: kMinInteractiveDimension),
                      child: _VideoMoreMenu(
                        busy: _capturingCover,
                        onCaptureCover: _captureCover,
                        onDelete: null,
                        deleteLabel: '',
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }
}

/// 查看器标题右侧「更多」：截取封面（仅视频）+ 删除物理文件。
class _VideoMoreMenu extends StatelessWidget {
  const _VideoMoreMenu({
    required this.busy,
    this.onCaptureCover,
    this.onDelete,
    required this.deleteLabel,
  });

  final bool busy;
  final Future<void> Function()? onCaptureCover;
  final Future<void> Function()? onDelete;
  final String deleteLabel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ClipRRect(
      borderRadius: AppTheme.metrics.radius22,
      child: ColoredBox(
        color: s.mediaScrimStrong,
        child: PopupMenuButton<String>(
          tooltip: '更多',
          enabled: !busy,
          icon: busy
              ? SizedBox(
                  width: AppTheme.metrics.iconSize20,
                  height: AppTheme.metrics.iconSize20,
                  child: CircularProgressIndicator(
                    strokeWidth: AppTheme.metrics.strokeRegular,
                    color: s.onMedia,
                  ),
                )
              : Icon(
                  Icons.more_vert_rounded,
                  color: s.onMedia.withValues(alpha: 0.85),
                  size: AppTheme.metrics.iconSize20,
                ),
          color: s.mediaScrimStrong,
          onSelected: (value) {
            if (value == 'capture_cover') {
              onCaptureCover?.call();
            } else if (value == 'delete_file') {
              onDelete?.call();
            }
          },
          itemBuilder: (_) => [
            if (onCaptureCover != null)
              PopupMenuItem<String>(
                value: 'capture_cover',
                labelTextStyle: WidgetStatePropertyAll(TextStyle(color: s.onMedia)),
                child: const Text('截取当前画面作为封面'),
              ),
            if (onDelete != null)
              PopupMenuItem<String>(
                value: 'delete_file',
                labelTextStyle: WidgetStatePropertyAll(TextStyle(color: s.danger.color)),
                child: Text(deleteLabel),
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoSwipeListener extends StatefulWidget {
  const _VideoSwipeListener({
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.screenExtent,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.onSeekCancel,
    required this.screenWidth,
    this.horizontalOnly = false,
  });

  // 垂直滑动 = 翻页
  final VoidCallback onDragStart;
  final void Function(double dy) onDragUpdate;
  final void Function(double velocity, double screenExtent) onDragEnd;
  final VoidCallback onDragCancel;
  final double Function() screenExtent;
  // 水平滑动 = 快进/快退
  final VoidCallback onSeekStart;
  final void Function(double dx) onSeekUpdate;
  final VoidCallback onSeekEnd;
  final VoidCallback onSeekCancel;
  final double Function() screenWidth;

  /// 只识别水平拖动（桌面端）：垂直方向不抢手势，翻页交给键盘方向键。
  final bool horizontalOnly;

  @override
  State<_VideoSwipeListener> createState() => _VideoSwipeListenerState();
}

class _VideoSwipeListenerState extends State<_VideoSwipeListener> {
  int? _activePointerId;
  double _lastX = 0.0;
  double _lastY = 0.0;
  double _accH = 0.0;
  double _accV = 0.0;
  DateTime? _lastMoveTime;
  double _lastVelocity = 0.0;
  static const double _kThreshold = 12.0;

  /// null = 尚未判定轴；true = 水平，false = 垂直。
  bool? _axis;
  bool get _horizontal => _axis == true;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointerId != null) return;
    _activePointerId = event.pointer;
    _lastX = event.position.dx;
    _lastY = event.position.dy;
    _accH = 0.0;
    _accV = 0.0;
    _lastMoveTime = null;
    _lastVelocity = 0.0;
    _axis = null;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId) return;
    final dx = event.position.dx - _lastX;
    final dy = event.position.dy - _lastY;
    _lastX = event.position.dx;
    _lastY = event.position.dy;

    final now = DateTime.now();
    if (_lastMoveTime != null) {
      final dt = now.difference(_lastMoveTime!).inMicroseconds;
      if (dt > 0) {
        final delta = _horizontal ? dx : dy;
        _lastVelocity = delta / (dt / 1e6);
      }
    }
    _lastMoveTime = now;

    if (_axis == null) {
      _accH += dx;
      _accV += dy;
      if (_accH.abs() > _kThreshold || _accV.abs() > _kThreshold) {
        // 首次超过阈值的方向定为拖动轴。
        // horizontalOnly 时垂直偏移直接放弃整个手势（桌面端不抢纵向拖动）。
        final horizontal = _accH.abs() >= _accV.abs();
        if (widget.horizontalOnly && !horizontal) {
          _reset();
          return;
        }
        _axis = horizontal;
        if (_horizontal) {
          widget.onSeekStart();
          widget.onSeekUpdate(_accH);
        } else {
          widget.onDragStart();
          widget.onDragUpdate(_accV);
        }
        _accH = 0.0;
        _accV = 0.0;
      }
    } else if (_horizontal) {
      widget.onSeekUpdate(dx);
    } else {
      widget.onDragUpdate(dy);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointerId) return;
    if (_axis == true) {
      widget.onSeekEnd();
    } else if (_axis == false) {
      widget.onDragEnd(_lastVelocity * 1000.0, widget.screenExtent());
    }
    _reset();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointerId) return;
    if (_axis == true) {
      widget.onSeekCancel();
    } else if (_axis == false) {
      widget.onDragCancel();
    }
    _reset();
  }

  void _reset() {
    _activePointerId = null;
    _accH = 0.0;
    _accV = 0.0;
    _lastVelocity = 0.0;
    _axis = null;
    _lastMoveTime = null;
  }
}

class _VideoSpeedButton extends StatelessWidget {
  const _VideoSpeedButton({required this.player});
  final VideoPlaybackSession player;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: player.stream.rate,
      initialData: player.state.rate,
      builder: (context, snapshot) {
        final s = AppSemantic.of(context);
        final rate = snapshot.data ?? 1.0;
        final label = (rate == rate.truncateToDouble()) ? '${rate.toInt()}x' : '${rate}x';
        return PopupMenuButton<double>(
          tooltip: '播放速度',
          padding: EdgeInsets.zero,
          // 速度菜单浮在播放画面上，底色必须是恒定的深遮罩而非主题表面
          color: s.mediaScrimStrong,
          itemBuilder: (_) => [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
              .map(
                (r) => PopupMenuItem<double>(
                  value: r,
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: r == rate ? s.accent : s.onMedia),
                  ),
                  child: Text(
                    (r == r.truncateToDouble()) ? '${r.toInt()}x' : '${r}x',
                  ),
                ),
              )
              .toList(),
          onSelected: player.setRate,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Text(
              label,
              style: AppTextStyles.role(context, color: s.onMedia, fontSize: AppTheme.metrics.fontSize13),
            ),
          ),
        );
      },
    );
  }
}

// ── 视频适应方式按钮（contain ↔ cover）─────────────────────────────────────

class _VideoFitButton extends StatelessWidget {
  const _VideoFitButton({required this.currentFit, required this.onToggle});
  final BoxFit currentFit;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final isCover = currentFit == BoxFit.cover;
    return IconButton(
      tooltip: isCover ? '适应屏幕' : '填充屏幕',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
      icon: Icon(
        isCover ? Icons.fit_screen_rounded : Icons.crop_rounded,
        color: s.onMedia,
        size: AppTheme.metrics.iconSize22 * 1.5,
      ),
      onPressed: onToggle,
    );
  }
}

// ── 视频音量按钮（点击展开音量面板）────────────────────────────────────

class _VideoVolumeButton extends StatelessWidget {
  const _VideoVolumeButton({
    required this.player,
    required this.panelOpen,
    required this.onTogglePanel,
  });
  final VideoPlaybackSession player;
  final bool panelOpen;
  final VoidCallback onTogglePanel;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: player.stream.volume,
      initialData: player.state.volume,
      builder: (context, snapshot) {
        final s = AppSemantic.of(context);
        final vol = snapshot.data ?? 100.0;
        final icon = vol == 0
            ? Icons.volume_off_rounded
            : (vol < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);
        return IconButton(
          tooltip: '音量',
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
          icon: Icon(icon, color: s.onMedia, size: AppTheme.metrics.iconSize22 * 1.5),
          onPressed: onTogglePanel,
          color: panelOpen ? AppSemantic.of(context).info.color : null,
        );
      },
    );
  }
}

// ── 音量滑块面板（面板形式，可拖动调节 + 静音）───────────────────────

class _VolumePanel extends StatelessWidget {
  const _VolumePanel({required this.player, required this.onClose});
  final VideoPlaybackSession player;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ClipRRect(
      borderRadius: AppTheme.metrics.radius12,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: AppGlass.blurSoft, sigmaY: AppGlass.blurSoft),
        child: Container(
          width: scaleW(220),
          padding: EdgeInsets.symmetric(
            horizontal: AppTheme.metrics.kSpace12,
            vertical: AppTheme.metrics.kSpace8,
          ),
          color: s.mediaStage.withValues(alpha: 0.62),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.volume_up_rounded,
                      color: s.onMediaSecondary,
                      size: AppTheme.metrics.iconSize20,
                    ),
                    onPressed: () => player.setVolume(100.0),
                  ),
                  Expanded(
                    child: StreamBuilder<double>(
                      stream: player.stream.volume,
                      initialData: player.state.volume,
                      builder: (context, snapshot) {
                        final vol = (snapshot.data ?? 100.0).clamp(0.0, 100.0);
                        return Slider(
                          value: vol,
                          min: 0,
                          max: 100,
                          activeColor: AppSemantic.of(context).info.color,
                          onChanged: player.setVolume,
                        );
                      },
                    ),
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace8),
                  GestureDetector(
                    onTap: onClose,
                    child: Icon(
                      Icons.close_rounded,
                      color: s.onMediaTertiary,
                      size: AppTheme.metrics.iconSize20,
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.center,
                child: StreamBuilder<double>(
                  stream: player.stream.volume,
                  initialData: player.state.volume,
                  builder: (context, snapshot) {
                    final vol = (snapshot.data ?? 100.0).round();
                    return Text(
                      '$vol%',
                      style: AppTextStyles.role(
                        context,
                        color: s.onMediaSecondary,
                        fontSize: AppTheme.metrics.fontSize13,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


// ── 振幅进度条覆盖层（视频预览）──────────────────────────────────────────

/// 视频预览的「振幅进度条」：复用音乐播放器的 [WaveformSeekBar]，
/// 用 ValueNotifier 只重建这一小条，不被高频 position 事件拖着整页重绘。
/// 波形还没提取好时挂转圈——切换后立刻有反馈，不用干等数据。
class _VideoWaveformBar extends StatelessWidget {
  const _VideoWaveformBar({
    required this.waveform,
    required this.loading,
    required this.posMs,
    required this.durMs,
    required this.isFullscreen,
    required this.onSeek,
  });

  /// 波形峰值（0~1）；null = 尚在提取
  final List<double>? waveform;

  /// 提取中：显示转圈占位
  final bool loading;

  /// 播放位置/总时长（毫秒）订阅源
  final ValueListenable<int> posMs;
  final ValueListenable<int> durMs;

  /// 点击/拖动跳转（毫秒）
  final ValueChanged<int> onSeek;

  /// 横屏全屏时压低波形高度。
  final bool isFullscreen;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final wave = waveform;
    final height = videoWaveformBarHeight(isFullscreen: isFullscreen);
    if (wave == null || loading) {
      // 提取中：转圈占位（配色跟波形自己一致，压在深底上才看得见）
      return SizedBox(
        height: height,
        child: Center(
          child: SizedBox(
            width: AppTheme.metrics.iconSize20,
            height: AppTheme.metrics.iconSize20,
            child: CircularProgressIndicator(
              strokeWidth: AppTheme.metrics.strokeRegular,
              color: s.info.color,
            ),
          ),
        ),
      );
    }
    // 位置/时长走 ValueNotifier：高频 position 只重建这条波形，不惊动整页
    return ValueListenableBuilder<int>(
      valueListenable: posMs,
      builder: (context, pos, _) => ValueListenableBuilder<int>(
        valueListenable: durMs,
        builder: (context, dur, _) => WaveformSeekBar(
          waveform: wave,
          positionMs: pos,
          durationMs: dur,
          onSeek: onSeek,
          activeColor: s.info.color,
          inactiveColor: s.onMedia.withValues(alpha: 0.30),
          // 视频画面上的波形自带描边感，条间距收紧一点显得密而清晰
          barGap: 1.0,
          height: height,
        ),
      ),
    );
  }
}

// ── 缓冲速度指示（播放画面中央）─────────────────────────────────────────

/// 加载/缓冲时在脉冲圈下方显示半透明下载速度小字（XX MB/s）。
///
/// 速度来自 libmpv 的 `demuxer-cache-state.raw-input-rate`（真实网络输入速率），
/// 并兼容 `cache-speed` 等旧字段。本地秒开场景延迟一拍再出字，避免闪跳；
/// Web/移动 WebPlayer 没有 NativePlayer，或属性读取失败时，静默退回纯脉冲圈。
class _VideoLoadingSpeed extends StatefulWidget {
  const _VideoLoadingSpeed({
    required this.player,
    this.asBadge = false,
    this.remote = false,
  });

  final VideoPlaybackSession player;

  /// 是否为 HTTP 节点媒体；只有远程源需要常驻速率角标。
  final bool remote;

  /// false = 挂在缓冲脉冲圈下方（只在缓冲时出现）；
  /// true = 常驻右上角角标（一直显示当前下载速率，供远程节点视频观察）。
  final bool asBadge;

  @override
  State<_VideoLoadingSpeed> createState() => _VideoLoadingSpeedState();
}

class _VideoLoadingSpeedState extends State<_VideoLoadingSpeed> {
  late StreamSubscription<bool> _bufferingSub;
  Timer? _pollTimer;
  final AsyncTaskGate _sampleGate = AsyncTaskGate();
  /// 当前是否处于缓冲中（inline 模式下决定小字显隐）
  bool _buffering = true;
  /// 当前速度文本；null 表示还没采到样本。
  /// 远程角标初始化为占位符，避免 mpv 属性尚未就绪时整个右上角组件消失。
  String? _speedText;
  /// 组件销毁标志：await 回来的结果要过这道闸才允许 setState
  bool _alive = true;

  static const _firstDelay = Duration(milliseconds: 400);
  static const _pollPeriod = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    if (widget.asBadge && widget.remote) _speedText = '—';
    _schedulePolling();
    _bufferingSub = widget.player.stream.buffering.listen((value) {
      if (!mounted) return;
      setState(() {
        _buffering = value;
        // 缓冲结束就把旧速度抹掉，下次重新进入缓冲时不闪出过期数字
        if (!value && !widget.asBadge) _speedText = null;
      });
      _schedulePolling();
    });
  }

  /// 角标常驻轮询；inline 模式只在缓冲时轮询。
  void _schedulePolling() {
    _pollTimer?.cancel();
    if (!widget.asBadge && !_buffering) return;
    final native = widget.player.mediaKitPlayer?.platform;
    final mpv = native is NativePlayer ? native : null;
    if (mpv == null && widget.player.engine != VideoEngineKind.avPlayer) return;
    // 首拍延迟出速度，避免本地文件一闪而过的缓冲把画面点缀成抽奖
    _pollTimer = Timer(_firstDelay, () {
      unawaited(_sampleSpeed(mpv));
      if (!mounted) return;
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(_pollPeriod, (_) => unawaited(_sampleSpeed(mpv)));
    });
  }

  Future<void> _sampleSpeed(NativePlayer? native) {
    return _sampleGate.run(() async {
      try {
        double? bps;
        if (native != null) {
          // 属性读取走 FFI；超时后不再等待，避免 mpv 阻塞时定时任务逐拍堆积。
          final raw = await native
              .getProperty('demuxer-cache-state')
              .timeout(const Duration(seconds: 1));
          if (raw.isEmpty) return;
          final json = jsonDecode(raw) as Map<String, dynamic>;
          bps = videoDownloadRateBytesPerSec(json);
        } else {
          bps = await widget.player.getDownloadRateBytesPerSec();
        }
        if (!mounted || !_alive || bps == null) return;
        final text = formatVideoDownloadRate(bps);
        if (text != _speedText) setState(() => _speedText = text);
      } catch (e) {
        // 属性暂不可用/换源竞态/读取超时：静默跳过这一拍
        if (native != null) debugPrint('[MVP] 读取 demuxer-cache-state 失败：$e');
      }
    });
  }

  @override
  void dispose() {
    _alive = false;
    _pollTimer?.cancel();
    _bufferingSub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    if (widget.asBadge) {
      if (!widget.remote) return const SizedBox.shrink();
      final text = _speedText ?? '—';
      // 右上角常驻角标：半透明深底 + 半透明文字，压在画面上读得到但不抢戏
      return Container(
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.metrics.kSpace8,
          vertical: AppTheme.metrics.kSpace4,
        ),
        decoration: BoxDecoration(
          color: s.mediaStage.withValues(alpha: 0.30),
          borderRadius: AppTheme.metrics.radius8,
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: AppTheme.metrics.fontSize12,
            color: s.onMedia.withValues(alpha: 0.60),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    }
    // 非角标模式只负责显示速率文字。加载圈由中央状态层统一绘制，
    // 这里再画一个会变成上下两个圈。
    if (!_buffering || _speedText == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: AppTheme.metrics.kSpace12),
      child: Text(
        _speedText!,
        style: TextStyle(
          fontSize: AppTheme.metrics.fontSize13,
          // 半透明小字：压在画面上不抢进度/标题的注意力
          color: s.onMedia.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}

// ── 振幅进度条切换按钮（底部控制栏）─────────────────────────────────────

class _VideoWaveButton extends StatelessWidget {
  const _VideoWaveButton({required this.active, required this.onToggle});

  /// 初始振幅模式（仅用于首帧）。真实高亮状态由 prefs 的 Rx 现读，见 build。
  final bool active;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    // ★ 不能只信传进来的 active：上游 media_kit_video 两套
    //   *VideoControlsTheme 的 updateShouldNotify 写反了
    //   （identical(normal, old.normal) && ... —— "主题没变才通知"），
    //   主题数据一变控制栏子树就不重建，切回普通进度条后 icon 仍亮着，
    //   必须退出重开才正常。
    //   这里用 Obx 直接订阅 prefs 里的 Rx，自己掌握重建时机，绕开库 bug。
    final prefs = getIt<MediaPrefsService>();
    return Obx(() {
      final on = prefs.videoWaveformSeek.value;
      return IconButton(
        tooltip: on ? '切回普通进度条' : '振幅进度条',
        icon: Icon(
          Icons.graphic_eq_rounded,
          // 开启时用 info 紫点亮，一眼看出当前处于哪种进度条
          color: on ? s.info.color : s.onMedia.withValues(alpha: 0.85),
          size: AppTheme.metrics.iconSize22 * 1.5,
        ),
        onPressed: onToggle,
      );
    });
  }
}

// ── 桌面端全屏按钮（窗口语义，非 route）────────────────────────────────

/// 桌面端底栏的全屏开关。
///
/// 图标按窗口真实最大化状态切换，而不是按"有没有全屏 route"——
/// 用户拖窗口缩小后窗口态立刻变回非全屏，图标也跟着变回去，不再自说自话。
class _VideoFullscreenButton extends StatefulWidget {
  const _VideoFullscreenButton({
    required this.onToggle,
    required this.onWindowStateChanged,
  });

  final Future<void> Function() onToggle;
  final ValueChanged<bool> onWindowStateChanged;

  @override
  State<_VideoFullscreenButton> createState() => _VideoFullscreenButtonState();
}

class _VideoFullscreenButtonState extends State<_VideoFullscreenButton> with WindowListener {
  /// 窗口是否已最大化（现查，不做跨组件共享的静态缓存）
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _refresh();
  }

  Future<void> _refresh() async {
    final value = await windowManager.isMaximized();
    if (!mounted) return;
    widget.onWindowStateChanged(value);
    if (value != _maximized) setState(() => _maximized = value);
  }

  // 用户用系统按钮/快捷键改窗口态时，图标和父级全屏归属一起更新。
  @override
  void onWindowMaximize() => _refresh();

  @override
  void onWindowUnmaximize() => _refresh();

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return IconButton(
      tooltip: _maximized ? '退出全屏' : '全屏',
      icon: Icon(
        _maximized ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
        color: s.onMedia.withValues(alpha: 0.85),
        size: AppTheme.metrics.iconSize22 * 1.5,
      ),
      onPressed: () async {
        await widget.onToggle();
        await _refresh();
      },
    );
  }
}
