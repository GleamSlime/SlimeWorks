import 'package:material_ui/material_ui.dart';

/// mpv 预读与网络超时参数；秒数为 null 时使用无限预读且不设网络超时。
typedef VideoPreloadPolicy = ({
  int forwardBytes,
  int backBytes,
  int? cacheSecs,
  int? readaheadSecs,
  int? networkTimeoutSecs,
});

VideoPreloadPolicy videoPreloadPolicy({required bool isRemote}) {
  if (!isRemote) {
    return (
      forwardBytes: 2 * 1024 * 1024 * 1024,
      backBytes: 512 * 1024 * 1024,
      cacheSecs: null,
      readaheadSecs: null,
      networkTimeoutSecs: null,
    );
  }
  return (
    forwardBytes: 256 * 1024 * 1024,
    backBytes: 64 * 1024 * 1024,
    cacheSecs: 60,
    readaheadSecs: 60,
    networkTimeoutSecs: 15,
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
