import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';

/// 自适应压缩的展示格式化：体积、时长、ETA、码率、节省率。
///
/// 所有页面 / 悬浮面板 / iOS 只读共用这一份，避免同一条数值在两处按不同口径显示。
abstract final class CompressionFormat {
  /// 体积：B / KB / MB / GB，保留一位小数；未知显示 `—`。
  static String bytes(int? value) {
    if (value == null || value < 0) return '—';
    if (value < 1024) return '$value B';
    const units = <String>['KB', 'MB', 'GB', 'TB'];
    var size = value / 1024.0;
    var index = 0;
    while (size >= 1024 && index < units.length - 1) {
      size /= 1024;
      index++;
    }
    return '${size.toStringAsFixed(size >= 100 ? 0 : 1)} ${units[index]}';
  }

  /// 已耗时：`1:02:03` / `12:34` / `7 秒`。
  static String duration(int? seconds) {
    if (seconds == null || seconds < 0) return '—';
    final value = seconds.toInt();
    if (value < 60) return '$value 秒';
    final hours = value ~/ 3600;
    final minutes = (value % 3600) ~/ 60;
    final secs = value % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
    }
    return '$minutes:${secs.toString().padLeft(2, '0')}';
  }

  /// 剩余时间：未知一律“估算中”，不显示伪精确倒计时。
  static String eta(int? seconds) {
    if (seconds == null || seconds < 0) return '估算中';
    return duration(seconds);
  }

  /// 预计完成时刻（本地时区 `HH:mm`），未知显示“估算中”。
  static String clock(DateTime? value) {
    if (value == null) return '估算中';
    final local = value.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  /// 百分比（0~100）。
  static String percent(double? value) {
    if (value == null) return '—';
    return '${(value.clamp(0.0, 1.0) * 100).toStringAsFixed(0)}%';
  }

  /// 码率：按 bit/s 输入，展示 kbps / Mbps；无该轨显示 `—`（不显示 0 误导为已删除）。
  static String bitrate(int? bitsPerSecond) {
    if (bitsPerSecond == null || bitsPerSecond <= 0) return '—';
    if (bitsPerSecond >= 1000000) {
      return '${(bitsPerSecond / 1000000).toStringAsFixed(1)} Mbps';
    }
    return '${(bitsPerSecond / 1000).round()} kbps';
  }

  /// 多条音轨：`128 kbps · 320 kbps`；空列表显示 `—`。
  static String bitrateList(List<int>? values) {
    if (values == null || values.isEmpty) return '—';
    return values.map((value) => bitrate(value)).join(' · ');
  }

  /// 码率前后对比：`128 → 96 kbps`，缺失一侧显示 `—`。
  static String bitrateCompare(int? before, int? after) {
    if (before == null && after == null) return '—';
    return '${bitrate(before)} → ${bitrate(after)}';
  }

  /// 节省率：`12.5%`；未知显示 `—`。
  static String savedRatio(double? ratio) {
    if (ratio == null) return '—';
    return '${(ratio * 100).toStringAsFixed(1)}%';
  }

  /// 编码速度：`2.4x`；未知显示 `—`。
  static String speed(double? value) {
    if (value == null || value <= 0) return '—';
    return '${value.toStringAsFixed(1)}x';
  }

  /// 目录配置摘要：预设 · 音视频 · 尺寸 · 码率 · 源文件策略。
  static String directorySummary(CompressionDirectorySummary directory) {
    final config = directory.config;
    final parts = <String>[
      config.preset.label,
      _mediaLabel(config),
      if (config.adjustTargets) config.effectiveResolution.label,
      if (config.adjustTargets) config.effectiveVideoBitrate.label,
      config.sourcePolicy.label,
    ];
    return parts.join(' · ');
  }

  static String _mediaLabel(CompressionDirectoryConfig config) {
    if (config.includeAudio && config.includeVideo) return '音频+视频';
    if (config.includeVideo) return '仅视频';
    if (config.includeAudio) return '仅音频';
    return '未选择类型';
  }
}
