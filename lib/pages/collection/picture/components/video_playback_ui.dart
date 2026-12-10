import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

import 'video_playback_session.dart';

/// 进度条当前值；新视频 duration 未就绪时也必须落在合法范围内。
double videoSliderValueMs({
  double? scrubMs,
  required int positionMs,
  required int durationMs,
}) {
  final max = durationMs > 0 ? durationMs.toDouble() : 1.0;
  return (scrubMs ?? positionMs.toDouble()).clamp(0.0, max).toDouble();
}

/// 播放器底部控制栏的统一高度。
///
/// 第三方播放/暂停按钮默认按 48px 触控目标布局；自定义按钮也使用同一档，
/// 避免图标本身被放大到 33px，却仍受默认紧凑约束而造成视觉跳动。
double get videoControlButtonSize => AppTheme.metrics.iconSize28;
double get videoControlBarHeight => AppTheme.metrics.kSpace48;

/// 速度、填充和窗口操作收起后，底部控制栏在窄窗口也只占一行。
double get videoControlBarHeightForWidth => videoControlBarHeight;

/// 单行视频控制栏。时间区域可收缩，按钮保持原触控尺寸；
/// [trailing] 最后一项由调用方放全屏，保证它位于操作区最右侧。
class VideoControlBar extends StatelessWidget {
  const VideoControlBar({
    super.key,
    required this.leading,
    required this.actions,
    this.trailing = const [],
  });

  final List<Widget> leading;
  final List<Widget> actions;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final timeIndicator = leading.length > 1 ? leading.last : null;
    return SizedBox(
      height: videoControlBarHeight,
      child: Row(
        children: [
          ...leading.take(leading.length > 1 ? leading.length - 1 : leading.length),
          if (timeIndicator != null)
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: timeIndicator,
              ),
            ),
          const Spacer(),
          ...actions,
          ...trailing,
        ],
      ),
    );
  }
}

/// 监听状态分支提供的 TickerMode 可见性；首次挂载不回调，只处理后续变化。
class VideoRouteVisibility extends StatefulWidget {
  const VideoRouteVisibility({
    super.key,
    required this.onVisibilityChanged,
    required this.child,
  });

  final ValueChanged<bool> onVisibilityChanged;
  final Widget child;

  @override
  State<VideoRouteVisibility> createState() => _VideoRouteVisibilityState();
}

class _VideoRouteVisibilityState extends State<VideoRouteVisibility> {
  bool? _enabled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_enabled == enabled) return;
    final previous = _enabled;
    _enabled = enabled;
    if (previous != null) widget.onVisibilityChanged(enabled);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 查看器右上角“更多”：播放设置与文件操作共用一个入口。
/// 全屏属于窗口主导航，始终单独放在控制栏最右侧。
class VideoPlaybackMoreMenu extends StatelessWidget {
  const VideoPlaybackMoreMenu({
    super.key,
    this.rate = 1.0,
    this.readRate,
    this.fit = BoxFit.contain,
    this.readFit,
    this.showFit = false,
    this.windowLabel = '',
    this.onRateSelected,
    this.onToggleFit,
    this.onWindow,
    this.busy = false,
    this.onCaptureCover,
    this.onDelete,
    this.deleteLabel = '',
  });

  final double rate;
  final ValueGetter<double>? readRate;
  final BoxFit fit;
  final ValueGetter<BoxFit>? readFit;
  final bool showFit;
  final String windowLabel;
  final ValueChanged<double>? onRateSelected;
  final VoidCallback? onToggleFit;
  final VoidCallback? onWindow;
  final bool busy;
  final Future<void> Function()? onCaptureCover;
  final Future<void> Function()? onDelete;
  final String deleteLabel;

  static const List<double> rates = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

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
          color: s.mediaScrimStrong,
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
          onSelected: (value) async {
            if (value == 'capture_cover') {
              await onCaptureCover?.call();
            } else if (value == 'delete_file') {
              await onDelete?.call();
            } else if (value == 'fit') {
              onToggleFit?.call();
            } else if (value == 'window') {
              onWindow?.call();
            } else if (value == 'rate') {
              final selected = await showMenu<double>(
                context: context,
                color: s.mediaScrimStrong,
                position: const RelativeRect.fromLTRB(160, 0, 0, 0),
                items: [
                  for (final value in rates)
                    PopupMenuItem<double>(
                      value: value,
                      child: Text(
                        formatVideoRate(value),
                        style: TextStyle(
                          color: value == (readRate?.call() ?? rate)
                              ? s.accent
                              : s.onMedia,
                        ),
                      ),
                    ),
                ],
              );
              if (selected != null) onRateSelected?.call(selected);
            }
          },
          itemBuilder: (_) {
            final currentRate = readRate?.call() ?? rate;
            final currentFit = readFit?.call() ?? fit;
            return [
              if (onRateSelected != null)
                PopupMenuItem<String>(
                  value: 'rate',
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: s.onMedia),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('播放速度'),
                      Text(
                        formatVideoRate(currentRate),
                        style: TextStyle(color: s.onMediaSecondary),
                      ),
                    ],
                  ),
                ),
              if (showFit)
                PopupMenuItem<String>(
                  value: 'fit',
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: s.onMedia),
                  ),
                  child: Text(
                    currentFit == BoxFit.cover ? '适应屏幕' : '填充屏幕',
                  ),
                ),
              if (onWindow != null)
                PopupMenuItem<String>(
                  value: 'window',
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: s.onMedia),
                  ),
                  child: Text(windowLabel),
                ),
              if (onCaptureCover != null || onDelete != null)
                const PopupMenuDivider(),
              if (onCaptureCover != null)
                PopupMenuItem<String>(
                  value: 'capture_cover',
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: s.onMedia),
                  ),
                  child: const Text('截取当前画面作为封面'),
                ),
              if (onDelete != null)
                PopupMenuItem<String>(
                  value: 'delete_file',
                  labelTextStyle: WidgetStatePropertyAll(
                    TextStyle(color: s.danger.color),
                  ),
                  child: Text(deleteLabel),
                ),
            ];
          },
        ),
      ),
    );
  }
}

String formatVideoRate(double rate) =>
    rate == rate.truncateToDouble() ? '${rate.toInt()}x' : '${rate}x';

/// 桌面全屏以窗口真实最大化为准。
///
/// 用户手动取消最大化后，即使 [ownFullscreen] 还没来得及清除，下一次点击
/// 也必须是重新进入，而不是执行退出分支。查看器自身已进入沉浸模式，因此
/// “最大化 + 沉浸”仍视为正在全屏，保留第一次点击退出的行为。
bool shouldExitDesktopFullscreen({
  required bool maximized,
  required bool ownFullscreen,
  required bool immersive,
}) {
  return maximized && (ownFullscreen || immersive);
}

/// 系统窗口已经离开最大化时，本页不再拥有“主动全屏”状态。
bool shouldKeepDesktopFullscreenOwnership({
  required bool maximized,
  required bool ownFullscreen,
}) {
  return maximized || !ownFullscreen;
}

/// 速率角标位于查看器顶栏下方，避免与右上角“更多”按钮重叠。
double videoStatsBadgeTopBelowTitleBar({
  required double viewPaddingTop,
  required double titleBarTop,
  required double titleBarHeight,
  required double gap,
}) {
  return viewPaddingTop + titleBarTop + titleBarHeight + gap;
}

/// 视频播放期间保持屏幕常亮，暂停/退出时恢复系统自动锁屏。
///
/// 同状态重复调用会被合并；桌面端或旧宿主没有该方法时静默忽略，
/// 不能因为系统通道缺失而影响播放。
class VideoKeepScreenOnController {
  VideoKeepScreenOnController({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('slime_works/media_session');

  final MethodChannel _channel;
  bool? _enabled;

  Future<void> setEnabled(bool enabled) async {
    if (_enabled == enabled) return;
    _enabled = enabled;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // 非移动端没有这个通道。
    } on PlatformException {
      // 系统不支持时不影响播放。
    }
  }
}

/// 视频波形条高度：竖屏保留 28，横屏沉浸全屏时压低，避免遮住画面。
double videoWaveformBarHeight({required bool isFullscreen}) {
  return isFullscreen ? 20 : 28;
}

/// 本地封面字段可能指向媒体文件本身，不能当图片读取。
bool isNowPlayingArtworkSource(String? source) {
  if (source == null || source.isEmpty) return false;
  if (source.startsWith('http://') || source.startsWith('https://')) return true;
  final rawPath = source.startsWith('file://')
      ? (Uri.tryParse(source)?.path ?? source)
      : source;
  final dot = rawPath.lastIndexOf('.');
  if (dot < 0) return false;
  const imageExtensions = {
    'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif',
  };
  return imageExtensions.contains(rawPath.substring(dot + 1).toLowerCase());
}

/// 播放器退后台策略。
///
/// media_kit 的 `Video` 默认在 `paused/detached` 时主动 pause；iOS 已声明
/// `UIBackgroundModes: audio`，视频退到后台（含锁屏）时应继续出声，
/// 否则用户一切后台就停。Android/桌面保持默认，避免后台偷偷播放。
typedef VideoBackgroundPlaybackPolicy = ({
  bool pauseUponEnteringBackground,
  bool activateAudioSessionOnPlay,
});

VideoBackgroundPlaybackPolicy videoBackgroundPlaybackPolicy(
  TargetPlatform platform,
) {
  final isIOS = platform == TargetPlatform.iOS;
  return (
    pauseUponEnteringBackground: !isIOS,
    activateAudioSessionOnPlay: isIOS,
  );
}

/// AVPlayer 打开失败或首帧超时后，是否应换 mpv 再试一次。
///
/// 已出画/播放后的单次解码或网络抖动不重建播放器；已经回退过也不再循环。
bool shouldFallbackFromAvPlayback({
  required VideoEngineKind engine,
  required bool alreadyUsed,
  required bool hasFirstFrame,
  required bool isPlaying,
}) {
  return engine == VideoEngineKind.avPlayer &&
      !alreadyUsed &&
      !hasFirstFrame &&
      !isPlaying;
}

/// 原生 `enterPip` 返回结果。
typedef PipStartOutcome = ({bool started, String? message});

/// 同时兼容三种返回：旧版 Bool、新版 `{ok,message}`、空返回。
PipStartOutcome parsePipStartResult(Object? result) {
  if (result is bool) {
    return (started: result, message: result ? null : '系统画中画未能启动');
  }
  if (result is Map) {
    final started = result['ok'] == true;
    final rawMessage = result['message'];
    final message = rawMessage?.toString();
    return (
      started: started,
      message: started ? null : (message ?? '系统画中画未能启动'),
    );
  }
  return (started: false, message: '系统画中画未返回结果');
}

/// 锁屏封面的「只发送一次」追踪器。
///
/// 播放器每 5 秒同步一次进度；如果每次都携带封面字节，MethodChannel 会
/// 反复拷贝整张图，Android 还会反复解码 Bitmap。长时间播放时这是稳定的
/// 内存/CPU 负担。封面只在首次就绪、换源或重建播放器后发送。
class NowPlayingArtworkTracker {
  Uint8List? _pending;
  Uint8List? _sent;

  /// 返回本次更新需要携带的封面；已成功发送或没有封面时返回 null。
  Uint8List? artworkForUpdate(Uint8List? artwork) {
    if (artwork == null || identical(artwork, _sent)) return null;
    return _pending = artwork;
  }

  /// 通道调用成功后确认：同一封面之后不再重复传输。
  void markArtworkSent(Uint8List? artwork) {
    if (artwork == null || !identical(artwork, _pending)) return;
    _sent = artwork;
    _pending = null;
  }

  /// 换源或重建播放器后重置，允许新封面重新发送。
  void reset() {
    _pending = null;
    _sent = null;
  }
}

/// 防止定时异步任务重入：上一次没结束时直接跳过本次。
///
/// 返回的 Future 在任务被跳过时立即完成，调用方无需区分是否真正执行。
class AsyncTaskGate {
  bool _running = false;

  Future<void> run(Future<void> Function() task) async {
    if (_running) return;
    _running = true;
    try {
      await task();
    } finally {
      _running = false;
    }
  }
}

/// mpv 预读与网络超时参数；秒数为 null 时使用无限预读且不设网络超时。
typedef VideoPreloadPolicy = ({
  int forwardBytes,
  int backBytes,
  int? cacheSecs,
  int? readaheadSecs,
  int? networkTimeoutSecs,
});

VideoPreloadPolicy videoPreloadPolicy({
  required bool isRemote,
  bool isMobile = false,
}) {
  if (isMobile) {
    // 手机内存远小于桌面，且长时间连续播放会让 demuxer 缓存持续增长。
    // 本地文件读取很快，不需要为「整段预读」牺牲内存：128MiB 前向 +
    // 32MiB 回退已经足够覆盖拖动和 IO 抖动；远程源保留 60 秒预读目标，
    // 但同样受字节上限约束，避免高码率片把缓存顶到数百 MB。
    return (
      forwardBytes: 128 * 1024 * 1024,
      backBytes: 32 * 1024 * 1024,
      cacheSecs: isRemote ? 60 : 30,
      readaheadSecs: isRemote ? 60 : 30,
      networkTimeoutSecs: isRemote ? 15 : null,
    );
  }
  if (isRemote) {
    return (
      forwardBytes: 256 * 1024 * 1024,
      backBytes: 64 * 1024 * 1024,
      cacheSecs: 60,
      readaheadSecs: 60,
      networkTimeoutSecs: 15,
    );
  }
  return (
    forwardBytes: 2 * 1024 * 1024 * 1024,
    backBytes: 512 * 1024 * 1024,
    cacheSecs: null,
    readaheadSecs: null,
    networkTimeoutSecs: null,
  );
}

/// 视频中央区域应呈现的状态。
///
/// media_kit 的 `buffering` 初始值可能为 false，不能单独用它判断首帧加载；
/// 首帧未到、真正缓冲、用户暂停和加载失败必须分开处理。
enum VideoCenterStatus { hidden, loading, paused, error }

VideoCenterStatus resolveVideoCenterStatus({
  required bool hasFirstFrame,
  required bool isPlaying,
  required bool isBuffering,
  required bool hasError,
}) {
  if (hasError) return VideoCenterStatus.error;
  if (!hasFirstFrame || isBuffering) return VideoCenterStatus.loading;
  if (!isPlaying) return VideoCenterStatus.paused;
  return VideoCenterStatus.hidden;
}

/// 只听模式保留整个 media_kit 控件子树，只在画面与控件之间插入黑色层。
///
/// 黑色层必须 [IgnorePointer]：它不能拦截中央播放、底部按钮或手势层。
Widget buildVideoControls({required Widget controls, required bool audioOnly}) {
  if (!audioOnly) return controls;
  return Stack(
    fit: StackFit.expand,
    children: [
      const Positioned.fill(
        child: IgnorePointer(child: ColoredBox(color: Colors.black)),
      ),
      Positioned.fill(child: controls),
    ],
  );
}
