import 'dart:io';

import 'package:slime_works/core/services/node/node_json.dart';

/// 压缩预设。wire 值与 Rust 侧 `compression_module` 的预设枚举一致。
enum CompressionPreset {
  quality('quality', '质量优先', '画质优先，已高效编码的源尽量直通'),
  speed('speed', '速度优先', '尽量缩短处理时间'),
  small('small', '文件小', '优先节省空间，不靠降分辨率制造压缩率'),
  keepAudio('audio_first', '保音质', '音轨尽量直通或无损转换');

  const CompressionPreset(this.wire, this.label, this.description);

  final String wire;
  final String label;
  final String description;

  static CompressionPreset fromWire(Object? value) {
    final wire = value?.toString();
    for (final preset in values) {
      if (preset.wire == wire) return preset;
    }
    return CompressionPreset.quality;
  }
}

/// 尺寸下拉档位（PRD Q8）。按长边等比约束，不放大、不拉伸。
enum CompressionResolution {
  original('original', '原始', 0),
  uhd4k('4k', '4K', 3840),
  qhd2k('2k', '2K', 2560),
  p1080('1080p', '1080p', 1920),
  p720('720p', '720p', 1280),
  p480('480p', '480p', 854),
  p360('360p', '360p', 640);

  const CompressionResolution(this.wire, this.label, this.maxLongEdge);

  final String wire;
  final String label;

  /// Rust 契约中的长边像素值；0 表示原始尺寸。
  final int maxLongEdge;

  static CompressionResolution fromWire(Object? value) {
    final wire = value?.toString();
    for (final item in values) {
      if (item.wire == wire || item.maxLongEdge.toString() == wire) return item;
    }
    return CompressionResolution.original;
  }
}

/// 视频码率下拉档位（PRD Q8）。[bitsPerSecond] 为 null 表示跟随预设。
enum CompressionVideoBitrate {
  followPreset('preset', '跟随预设', null),
  mbps12('12m', '12 Mbps', 12000000),
  mbps8('8m', '8 Mbps', 8000000),
  mbps5('5m', '5 Mbps', 5000000),
  mbps3('3m', '3 Mbps', 3000000),
  mbps2('2m', '2 Mbps', 2000000),
  mbps1('1m', '1 Mbps', 1000000),
  kbps800('800k', '800 kbps', 800000),
  kbps500('500k', '500 kbps', 500000);

  const CompressionVideoBitrate(this.wire, this.label, this.bitsPerSecond);

  final String wire;
  final String label;
  final int? bitsPerSecond;

  static CompressionVideoBitrate fromWire(Object? value) {
    final wire = value?.toString();
    for (final item in values) {
      if (item.wire == wire ||
          (item.bitsPerSecond?.toString() ?? '0') == wire) {
        return item;
      }
    }
    return CompressionVideoBitrate.followPreset;
  }
}

/// 源文件处理策略（PRD Q2）。顺序即界面下拉顺序，默认 [keep]。
enum CompressionSourcePolicy {
  keep('keep', '不删除'),
  delete('delete_permanent', '直接永久删除'),
  confirmAfterBatch('confirm_after_batch', '任务完成后全量二次确认'),
  deleteIfSavedAbove5Percent('delete_if_over_5', '高于 5% 可直接删'),
  trash('trash', '直接移入回收站');

  const CompressionSourcePolicy(this.wire, this.label);

  final String wire;
  final String label;

  /// 该策略是否会在任务过程中处理源文件。
  bool get mutatesSource => this != CompressionSourcePolicy.keep;

  static CompressionSourcePolicy fromWire(Object? value) {
    final wire = value?.toString();
    for (final item in values) {
      if (item.wire == wire) return item;
    }
    return CompressionSourcePolicy.keep;
  }
}

/// 文件任务状态机（PRD §4.2）。未知 wire 值统一落到 [needsAttention]，
/// 不让一个陌生状态把整页数据打空。
enum CompressionJobState {
  discovered('discovered', '已发现'),
  probing('probing', '探测中'),
  fingerprinting('fingerprinting', '计算指纹'),
  queued('queued', '排队中'),
  starting('starting', '启动中'),
  running('running', '压缩中'),
  verifying('verifying', '校验中'),
  finalizing('finalizing', '收尾中'),
  deletingSource('deleting_source', '删除源文件'),
  restoringName('restoring_name', '恢复原名'),
  pendingDeleteConfirmation('pending_delete_confirmation', '待确认删除'),
  completed('completed', '已完成'),
  skipped('skipped', '已跳过'),
  failed('failed', '失败'),
  cancelled('cancelled', '已取消'),
  needsAttention('needs_attention', '需人工处理');

  const CompressionJobState(this.wire, this.label);

  final String wire;
  final String label;

  bool get isActive => switch (this) {
    CompressionJobState.starting ||
    CompressionJobState.running ||
    CompressionJobState.verifying ||
    CompressionJobState.finalizing ||
    CompressionJobState.deletingSource ||
    CompressionJobState.restoringName => true,
    _ => false,
  };

  bool get isTerminal => switch (this) {
    CompressionJobState.completed ||
    CompressionJobState.skipped ||
    CompressionJobState.failed ||
    CompressionJobState.cancelled => true,
    _ => false,
  };

  static CompressionJobState fromWire(Object? value) {
    final wire = value?.toString();
    for (final state in values) {
      if (state.wire == wire) return state;
    }
    return CompressionJobState.needsAttention;
  }
}

/// 环境探测结果（compression_get_capabilities）。
class CompressionCapabilities {
  const CompressionCapabilities({
    this.ffmpegAvailable = false,
    this.ffprobeAvailable = false,
    this.ffmpegVersion = '',
    this.ffprobeVersion = '',
    this.encoders = const <String>[],
    this.missingEncoders = const <String>[],
    this.trashSupported = false,
    this.minConcurrency = 1,
    this.maxConcurrency = 4,
    this.rulesVersion = 0,
    this.schemaVersion = 0,
    this.sourcePolicies = const <CompressionSourcePolicy>[],
  });

  final bool ffmpegAvailable;
  final bool ffprobeAvailable;
  final String ffmpegVersion;
  final String ffprobeVersion;
  final List<String> encoders;
  final List<String> missingEncoders;
  final bool trashSupported;
  final int minConcurrency;
  final int maxConcurrency;
  final int rulesVersion;
  final int schemaVersion;
  final List<CompressionSourcePolicy> sourcePolicies;

  /// 是否具备启动压缩的最低环境条件。
  /// 新节点的 overall available 还包含必需编码器检查；旧节点没有分项时，
  /// 仅靠两个可执行文件存在会漏掉 libx264/aac 缺失，因此同时看 missingEncoders。
  bool get ready =>
      ffmpegAvailable && ffprobeAvailable && missingEncoders.isEmpty;

  /// 当前节点/平台是否允许某个源文件策略；未上报策略清单时按默认规则判断。
  bool supportsPolicy(CompressionSourcePolicy policy) {
    if (policy == CompressionSourcePolicy.trash) {
      return trashSupported &&
          (sourcePolicies.isEmpty || sourcePolicies.contains(policy));
    }
    if (sourcePolicies.isEmpty) return true;
    return sourcePolicies.contains(policy);
  }

  factory CompressionCapabilities.fromJson(Map<String, dynamic> json) {
    final policies = NodeJson.stringList(
      json['source_policies'],
    ).map(CompressionSourcePolicy.fromWire).toSet().toList(growable: false);
    final env = NodeJson.asMap(json['environment'], camelToSnake: true);
    // 旧版压缩服务只返回 overall `available` 与 `concurrencyMin/Max`。
    // 分项字段不存在时必须回退到这些真实契约，不能按缺省 false 把已安装的
    // FFmpeg/FFprobe 显示成“缺失”。
    final legacyAvailable = json['available'] ?? env['available'];
    final minConcurrency = NodeJson.intValue(
      json['concurrency_min'] ??
          json['min_concurrency'] ??
          env['concurrency_min'] ??
          env['min_concurrency'],
      fallback: 1,
    );
    final maxConcurrency = NodeJson.intValue(
      json['concurrency_max'] ??
          json['max_concurrency'] ??
          env['concurrency_max'] ??
          env['max_concurrency'],
      fallback: 4,
    );
    return CompressionCapabilities(
      ffmpegAvailable: NodeJson.boolValue(
        json['ffmpeg_available'] ?? env['ffmpeg_available'] ?? legacyAvailable,
      ),
      ffprobeAvailable: NodeJson.boolValue(
        json['ffprobe_available'] ??
            env['ffprobe_available'] ??
            legacyAvailable,
      ),
      ffmpegVersion:
          (json['ffmpeg_version'] ?? env['ffmpeg_version'])?.toString() ?? '',
      ffprobeVersion:
          (json['ffprobe_version'] ?? env['ffprobe_version'])?.toString() ?? '',
      encoders: NodeJson.stringList(json['encoders']),
      missingEncoders: NodeJson.stringList(
        json['missing_encoders'] ?? env['missing_encoders'],
      ),
      trashSupported: NodeJson.boolValue(
        json['trash_supported'],
        fallback: NodeJson.boolValue(env['trash_supported']),
      ),
      minConcurrency: minConcurrency < 1 ? 1 : minConcurrency,
      maxConcurrency: maxConcurrency < minConcurrency
          ? minConcurrency
          : maxConcurrency,
      rulesVersion: NodeJson.intValue(json['rules_version']),
      schemaVersion: NodeJson.intValue(json['schema_version']),
      sourcePolicies: policies,
    );
  }
}

/// 一个目录的压缩配置（添加/更新目录时提交）。
class CompressionDirectoryConfig {
  const CompressionDirectoryConfig({
    required this.path,
    this.preset = CompressionPreset.quality,
    this.includeAudio = true,
    this.includeVideo = true,
    this.adjustTargets = false,
    this.targetResolution = CompressionResolution.original,
    this.targetVideoBitrate = CompressionVideoBitrate.followPreset,
    this.sourcePolicy = CompressionSourcePolicy.keep,
  });

  final String path;
  final CompressionPreset preset;
  final bool includeAudio;
  final bool includeVideo;

  /// 是否勾选“调整尺寸/视频码率”；未勾选时两个下拉不生效。
  final bool adjustTargets;
  final CompressionResolution targetResolution;
  final CompressionVideoBitrate targetVideoBitrate;
  final CompressionSourcePolicy sourcePolicy;

  CompressionResolution get effectiveResolution =>
      adjustTargets ? targetResolution : CompressionResolution.original;

  CompressionVideoBitrate get effectiveVideoBitrate =>
      adjustTargets ? targetVideoBitrate : CompressionVideoBitrate.followPreset;

  CompressionDirectoryConfig copyWith({
    String? path,
    CompressionPreset? preset,
    bool? includeAudio,
    bool? includeVideo,
    bool? adjustTargets,
    CompressionResolution? targetResolution,
    CompressionVideoBitrate? targetVideoBitrate,
    CompressionSourcePolicy? sourcePolicy,
  }) {
    return CompressionDirectoryConfig(
      path: path ?? this.path,
      preset: preset ?? this.preset,
      includeAudio: includeAudio ?? this.includeAudio,
      includeVideo: includeVideo ?? this.includeVideo,
      adjustTargets: adjustTargets ?? this.adjustTargets,
      targetResolution: targetResolution ?? this.targetResolution,
      targetVideoBitrate: targetVideoBitrate ?? this.targetVideoBitrate,
      sourcePolicy: sourcePolicy ?? this.sourcePolicy,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path.trim(),
    'preset': preset.wire,
    'include_audio': includeAudio,
    'include_video': includeVideo,
    'resize_enabled': adjustTargets,
    'max_long_edge': effectiveResolution.maxLongEdge,
    'video_bitrate_bps': effectiveVideoBitrate.bitsPerSecond ?? 0,
    'source_policy': sourcePolicy.wire,
  };
}

/// 目录路径校验：与 Rust 侧同口径的客户端预检，最终仍由 Rust 校验。
abstract final class CompressionPathRules {
  /// 平台探测可替换，便于测试覆盖 Windows 路径规则。
  static bool Function() isWindowsProbe = () => Platform.isWindows;

  /// 路径是否等于文件系统根（根目录禁止作为压缩根）。
  static bool isFilesystemRoot(String path) {
    final trimmed = path.trim();
    if (trimmed == '/') return true;
    final value = trimmed.replaceAll(RegExp(r'[/\\]+$'), '');
    if (value.isEmpty) return false; // 空串由“必填”校验负责
    return RegExp(r'^[a-zA-Z]:$').hasMatch(value);
  }

  static bool looksAbsolute(String path) {
    final value = path.trim();
    if (value.isEmpty) return false;
    return RegExp(r'^([a-zA-Z]:[\\/]|/|\\\\)').hasMatch(value);
  }

  /// 规范化：去掉尾部斜杠，分隔符统一为 `/`。
  static String normalize(String path) {
    var value = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
    if (value.isEmpty) return '';
    return value.replaceAll('\\', '/');
  }

  static String _compareKey(String path) {
    final normalized = normalize(path);
    // Windows 路径大小写不敏感；其余平台保持原样。
    return isWindowsProbe() ? normalized.toLowerCase() : normalized;
  }

  /// 返回校验错误文案；通过返回 null。
  ///
  /// [existingPaths] 是本批次内已添加的目录，用于拦截重复与嵌套。
  static String? validate(
    String path, {
    required List<String> existingPaths,
    bool allowNested = false,
  }) {
    if (path.trim().isEmpty) return '请选择或输入目录路径';
    if (!looksAbsolute(path)) return '请填写绝对路径';
    if (isFilesystemRoot(path)) return '不能把文件系统根目录作为压缩目录';
    final key = _compareKey(path);
    for (final existing in existingPaths) {
      final other = _compareKey(existing);
      if (other.isEmpty) continue;
      if (other == key) return '该目录已在本批次中';
      if (!allowNested &&
          (key.startsWith('$other/') || other.startsWith('$key/'))) {
        return '与已添加目录存在包含关系，请去掉重复的那一行';
      }
    }
    return null;
  }
}
