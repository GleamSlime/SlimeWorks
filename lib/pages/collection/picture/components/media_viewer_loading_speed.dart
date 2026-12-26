part of 'media_viewer_page.dart';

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
