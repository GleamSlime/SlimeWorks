import 'package:flutter/scheduler.dart';

import 'package:slime_works/core/utils/logger.dart';

const Loggers _perfLogger = Loggers(name: '书库性能');

/// 书库列表的轻量性能监听。
///
/// 只做两件事，避免引入定时器或额外状态：
/// - 通过 [SchedulerBinding.addTimingsCallback] 收集真实帧的 build/raster 耗时；
/// - 统计每次列表构建产出的卡片数量，用来判断「打开大目录后重建量是否失控」。
///
/// 每 300 帧（约 5 秒）输出一条汇总；单帧 build 或 raster 超过 32ms 时立即输出
/// 一条掉帧现场。日志走统一 [Loggers]，会落到按天滚动的文件日志里。
class LibraryPerfMonitor {
  LibraryPerfMonitor({required this.totalItems, required this.displayedItems});

  final int Function() totalItems;
  final int Function() displayedItems;

  TimingsCallback? _callback;
  int _frames = 0;
  int _slowFrames = 0;
  int _itemBuilds = 0;
  double _buildSumMs = 0;
  double _rasterSumMs = 0;
  double _worstBuildMs = 0;
  double _worstRasterMs = 0;

  static const int _summaryFrameCount = 300;
  static const double _slowFrameThresholdMs = 32;

  void start() {
    if (_callback != null) return;
    _callback = _onTimings;
    SchedulerBinding.instance.addTimingsCallback(_callback!);
    _perfLogger.info('书库列表性能监听已启动');
  }

  void stop() {
    final callback = _callback;
    if (callback == null) return;
    SchedulerBinding.instance.removeTimingsCallback(callback);
    _callback = null;
    _flush('停止监听');
  }

  void onItemBuild() {
    _itemBuilds++;
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final buildMs = timing.buildDuration.inMicroseconds / 1000.0;
      final rasterMs = timing.rasterDuration.inMicroseconds / 1000.0;
      _frames++;
      _buildSumMs += buildMs;
      _rasterSumMs += rasterMs;
      if (buildMs > _worstBuildMs) _worstBuildMs = buildMs;
      if (rasterMs > _worstRasterMs) _worstRasterMs = rasterMs;

      if (buildMs > _slowFrameThresholdMs || rasterMs > _slowFrameThresholdMs) {
        _slowFrames++;
        // 抖动厉害时不要每帧刷屏：前 10 条逐帧记录，之后按每 30 帧采样。
        if (_slowFrames <= 10 || _slowFrames % 30 == 0) {
          _perfLogger.info(
            '掉帧现场 build=${buildMs.toStringAsFixed(1)}ms '
            'raster=${rasterMs.toStringAsFixed(1)}ms '
            'total=${totalItems()} displayed=${displayedItems()} '
            '累计掉帧=$_slowFrames 本次构建卡片=$_itemBuilds',
          );
        }
      }
    }
    if (_frames >= _summaryFrameCount) {
      _flush('周期汇总');
    }
  }

  void _flush(String reason) {
    if (_frames == 0) return;
    final avgBuild = _buildSumMs / _frames;
    final avgRaster = _rasterSumMs / _frames;
    _perfLogger.info(
      '$reason 帧=$_frames 掉帧=$_slowFrames '
      'build 平均=${avgBuild.toStringAsFixed(1)}ms 峰值=${_worstBuildMs.toStringAsFixed(1)}ms '
      'raster 平均=${avgRaster.toStringAsFixed(1)}ms 峰值=${_worstRasterMs.toStringAsFixed(1)}ms '
      'total=${totalItems()} displayed=${displayedItems()} '
      '区间内构建卡片=$_itemBuilds',
    );
    _frames = 0;
    _slowFrames = 0;
    _itemBuilds = 0;
    _buildSumMs = 0;
    _rasterSumMs = 0;
    _worstBuildMs = 0;
    _worstRasterMs = 0;
  }
}
