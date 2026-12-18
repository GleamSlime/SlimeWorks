import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/node/node_json.dart';

/// 目录汇总（任务页 / 悬浮面板 / iOS 只读共用）。
class CompressionAddDirectoryResult {
  const CompressionAddDirectoryResult({
    required this.directory,
    required this.created,
  });

  final CompressionDirectorySummary directory;
  final bool created;
}

class CompressionDirectorySummary {
  const CompressionDirectorySummary({
    this.id = '',
    this.path = '',
    this.name = '',
    this.config = const CompressionDirectoryConfig(path: ''),
    this.scanState = '',
    this.totalJobs = 0,
    this.completed = 0,
    this.processed = 0,
    this.succeeded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.needsAttention = 0,
    this.cancelled = 0,
    this.queued = 0,
    this.running = 0,
    this.pendingDelete = 0,
    this.totalBytes = 0,
    this.savedBytes = 0,
    this.progress = 0,
    this.error = '',
  });

  final String id;
  final String path;
  final String name;
  final CompressionDirectoryConfig config;

  /// 扫描状态：scanning / scanned / failed / ''。
  final String scanState;
  final int totalJobs;
  final int completed;

  /// 已处理终态数；completed 与 skipped 互斥，不能再把 completed 当总数相加。
  final int processed;
  final int succeeded;
  final int skipped;
  final int failed;
  final int needsAttention;
  final int cancelled;
  final int queued;
  final int running;
  final int pendingDelete;
  final int totalBytes;
  final int savedBytes;
  final double progress;
  final String error;

  bool get isScanning => scanState == 'scanning';
  bool get scanFailed => scanState == 'failed';

  /// 仍可取消的待处理文件数。
  int get cancellable => queued + running;

  String get displayName => name.isNotEmpty ? name : _baseName(path);

  /// 源文件策略的界面说明；不删除时成品保留 `.compressed` 名称。
  String get outputHint => config.sourcePolicy == CompressionSourcePolicy.keep
      ? '成品保留 .compressed 名称'
      : '符合条件时源文件被处理后成品改回原名';

  factory CompressionDirectorySummary.fromJson(Map<String, dynamic> json) {
    final path =
        json['root_path']?.toString() ?? json['path']?.toString() ?? '';
    final resolutionValue =
        json['max_long_edge'] ?? json['target_resolution'] ?? 0;
    final bitrateValue =
        json['video_bitrate_bps'] ?? json['target_video_bitrate'] ?? 0;
    final resizeEnabled = NodeJson.boolValue(
      json['resize_enabled'],
      fallback: NodeJson.boolValue(json['adjust_targets']),
    );
    final total = NodeJson.intValue(json['total'] ?? json['total_jobs']);
    final cancelled = NodeJson.intValue(json['cancelled']);
    final effectiveTotal = (total - cancelled).clamp(0, 1 << 62);
    final explicitlyProcessed =
        NodeJson.intValue(json['completed']) +
        NodeJson.intValue(json['skipped']) +
        NodeJson.intValue(json['failed']) +
        NodeJson.intValue(json['needs_attention']) +
        NodeJson.intValue(json['pending_delete']);
    final computedProgress = effectiveTotal > 0
        ? (explicitlyProcessed / effectiveTotal).clamp(0.0, 1.0)
        : 0.0;
    return CompressionDirectorySummary(
      id: json['id']?.toString() ?? json['directory_id']?.toString() ?? '',
      path: path,
      name: json['name']?.toString() ?? '',
      config: CompressionDirectoryConfig(
        path: path,
        preset: CompressionPreset.fromWire(json['preset']),
        includeAudio: NodeJson.boolValue(json['include_audio'], fallback: true),
        includeVideo: NodeJson.boolValue(json['include_video'], fallback: true),
        adjustTargets: resizeEnabled,
        targetResolution: CompressionResolution.fromWire(resolutionValue),
        targetVideoBitrate: CompressionVideoBitrate.fromWire(bitrateValue),
        sourcePolicy: CompressionSourcePolicy.fromWire(json['source_policy']),
      ),
      scanState: json['scan_state']?.toString() ?? '',
      totalJobs: total,
      completed: NodeJson.intValue(json['completed']),
      processed: NodeJson.intValue(
        json['processed'],
        fallback: explicitlyProcessed,
      ),
      succeeded: NodeJson.intValue(
        json['succeeded'],
        fallback:
            NodeJson.intValue(json['completed']) +
            NodeJson.intValue(json['pending_delete']),
      ),
      skipped: NodeJson.intValue(json['skipped']),
      failed: NodeJson.intValue(json['failed']),
      needsAttention: NodeJson.intValue(json['needs_attention']),
      cancelled: NodeJson.intValue(json['cancelled']),
      queued: NodeJson.intValue(json['queued']),
      running: NodeJson.intValue(json['running']),
      totalBytes: NodeJson.intValue(json['total_bytes']),
      savedBytes: NodeJson.intValue(json['saved_bytes']),
      progress: json['progress'] == null
          ? computedProgress
          : NodeJson.doubleValue(json['progress']).clamp(0.0, 1.0),
      pendingDelete: NodeJson.intValue(json['pending_delete']),
      error: json['scan_error']?.toString().isNotEmpty == true
          ? json['scan_error'].toString()
          : json['error']?.toString() ??
                json['error_summary']?.toString() ??
                '',
    );
  }
}

/// 单个文件任务。
class CompressionJob {
  const CompressionJob({
    this.id = '',
    this.directoryId = '',
    this.directoryName = '',
    this.relativePath = '',
    this.sourcePath = '',
    this.fileName = '',
    this.state = CompressionJobState.queued,
    this.progress = 0,
    this.indeterminate = false,
    this.elapsedSeconds = 0,
    this.etaSeconds,
    this.speed,
    this.sourceBytes = 0,
    this.outputBytes,
    this.savedRatio,
    this.videoBitrateBefore,
    this.videoBitrateAfter,
    this.audioBitratesBefore = const <int>[],
    this.audioBitratesAfter = const <int>[],
    this.outputPath = '',
    this.error = '',
  });

  final String id;
  final String directoryId;
  final String directoryName;
  final String relativePath;
  final String sourcePath;
  final String fileName;
  final CompressionJobState state;

  /// 单文件进度 0~1；[indeterminate] 为 true 时（未知时长/异常 TS）不显示百分比。
  final double progress;
  final bool indeterminate;
  final int elapsedSeconds;

  /// 未知时保持 null，界面显示“估算中”。
  final int? etaSeconds;
  final double? speed;
  final int sourceBytes;
  final int? outputBytes;
  final double? savedRatio;

  /// 码率统一按 bit/s 存储，展示层再换算 kbps/Mbps。
  final int? videoBitrateBefore;
  final int? videoBitrateAfter;
  final List<int> audioBitratesBefore;
  final List<int> audioBitratesAfter;
  final String outputPath;
  final String error;

  String get displayName =>
      fileName.isNotEmpty ? fileName : _baseName(sourcePath);

  /// 节省率：仅已有成品的终态展示。失败、取消、运行中和无收益跳过的
  /// output_size 可能是临时文件/历史残留，不能当成最终成品体积。
  bool get hasRetainedOutput =>
      state == CompressionJobState.completed ||
      state == CompressionJobState.needsAttention ||
      state == CompressionJobState.pendingDeleteConfirmation;

  double? get effectiveSavedRatio {
    if (!hasRetainedOutput) return null;
    final server = savedRatio;
    if (server != null) return server;
    final out = outputBytes;
    if (out == null || sourceBytes <= 0) return null;
    return (sourceBytes - out) / sourceBytes;
  }

  factory CompressionJob.fromJson(Map<String, dynamic> json) {
    final duration =
        NodeJson.doubleValue(json['duration_seconds']) *
        (json['duration_seconds'] == null ? 0 : 1);
    final durationMs = NodeJson.intValue(json['media_duration_ms']);
    final bitrateVideo = NodeJson.asMap(
      json['video_bitrate'],
      camelToSnake: true,
    );
    final bitrateAudio = NodeJson.asMap(
      json['audio_bitrates'],
      camelToSnake: true,
    );
    final sourceAudio = _intList(bitrateAudio['source']);
    final outputAudio = _intList(bitrateAudio['output']);
    final percent = NodeJson.doubleValue(json['percent']);
    final progress = NodeJson.doubleValue(json['progress']);
    final activeMs = NodeJson.intValue(
      json['active_ms'] ?? json['elapsed_ms'],
    );
    final state = CompressionJobState.fromWire(json['state']);
    final normalizedPercent =
        state == CompressionJobState.pendingDeleteConfirmation
        ? 100.0
        : percent;
    return CompressionJob(
      id: json['id']?.toString() ?? json['job_id']?.toString() ?? '',
      directoryId: json['directory_id']?.toString() ?? '',
      directoryName: json['directory_name']?.toString() ?? '',
      relativePath:
          json['rel_path']?.toString() ??
          json['relative_path']?.toString() ??
          '',
      sourcePath: json['source_path']?.toString() ?? '',
      fileName: json['file_name']?.toString() ?? '',
      state: state,
      progress: (json['percent'] != null ? normalizedPercent / 100 : progress)
          .clamp(0.0, 1.0),
      // 不确定进度只认服务端显式标记：时长未知或异常 TS 由 Rust 侧判定，
      // 客户端不能凭 progress == 0 猜，否则排队任务会被画成跑马灯。
      indeterminate:
          NodeJson.boolValue(json['indeterminate']) ||
          NodeJson.boolValue(json['unknown_duration']) ||
          ((duration <= 0 && durationMs <= 0) &&
              NodeJson.boolValue(json['duration_unknown'])),
      elapsedSeconds: (json['active_ms'] ?? json['elapsed_ms']) != null
          ? (activeMs / 1000).round()
          : NodeJson.intValue(json['elapsed_seconds']),
      etaSeconds: json['eta_seconds'] == null
          ? null
          : NodeJson.intValue(json['eta_seconds']),
      speed: json['speed'] == null ? null : NodeJson.doubleValue(json['speed']),
      sourceBytes: NodeJson.intValue(
        json['source_size'] ?? json['source_bytes'],
      ),
      outputBytes: (json['output_size'] ?? json['output_bytes']) == null
          ? null
          : NodeJson.intValue(json['output_size'] ?? json['output_bytes']),
      savedRatio: (json['savings_ratio'] ?? json['saved_ratio']) == null
          ? null
          : NodeJson.doubleValue(json['savings_ratio'] ?? json['saved_ratio']),
      videoBitrateBefore: _intOrNull(
        bitrateVideo['source'] ?? json['video_bitrate_before'],
      ),
      videoBitrateAfter: _intOrNull(
        bitrateVideo['output'] ?? json['video_bitrate_after'],
      ),
      audioBitratesBefore: sourceAudio.isNotEmpty
          ? sourceAudio
          : _intList(json['audio_bitrates_before']),
      audioBitratesAfter: outputAudio.isNotEmpty
          ? outputAudio
          : _intList(json['audio_bitrates_after']),
      outputPath: json['output_path']?.toString() ?? '',
      error: json['error_message']?.toString().isNotEmpty == true
          ? json['error_message'].toString()
          : json['error']?.toString() ??
                json['error_summary']?.toString() ??
                '',
    );
  }
}

/// 全局任务状态（compression_get_status）。iOS 只读也调用同一份。
class CompressionStatus {
  const CompressionStatus({
    this.directories = const <CompressionDirectorySummary>[],
    this.activeJobs = const <CompressionJob>[],
    this.totalJobs = 0,
    this.effectiveTotal = 0,
    this.completed = 0,
    this.succeeded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.needsAttention = 0,
    this.cancelled = 0,
    this.queued = 0,
    this.running = 0,
    this.progress = 0,
    this.elapsedSeconds = 0,
    this.etaSeconds,
    this.etaAt,
    this.scanning = false,
    this.concurrency = 1,
    this.pendingDeleteCount = 0,
    this.revision = 0,
    this.serverTime,
    this.environmentMessage = '',
    this.ffmpegAvailable = true,
    this.diskWaiting = false,
  });

  final List<CompressionDirectorySummary> directories;
  final List<CompressionJob> activeJobs;
  final int totalJobs;

  /// 有效总数：仅取消任务不进入分母；跳过/失败仍属于已处理结果。
  final int effectiveTotal;
  final int completed;
  final int succeeded;
  final int skipped;
  final int failed;
  final int needsAttention;
  final int cancelled;
  final int queued;
  final int running;
  final double progress;
  final int elapsedSeconds;
  final int? etaSeconds;
  final DateTime? etaAt;
  final bool scanning;
  final int concurrency;
  final int pendingDeleteCount;
  final int revision;
  final DateTime? serverTime;
  final String environmentMessage;
  final bool ffmpegAvailable;
  final bool diskWaiting;

  bool get hasTasks =>
      totalJobs > 0 || directories.isNotEmpty || activeJobs.isNotEmpty;
  bool get hasPendingDelete => pendingDeleteCount > 0;

  /// 是否仍有运行/排队/扫描等需要持续刷新的活动。
  bool get isActive =>
      scanning || running > 0 || queued > 0 || activeJobs.isNotEmpty;

  /// 浮窗 `已处理/有效总数`；与 Rust progressPercent 使用同一组终态。
  int get processed =>
      completed + skipped + failed + needsAttention + pendingDeleteCount;

  String get countLabel => '$processed/$effectiveTotal';

  factory CompressionStatus.fromJson(Map<String, dynamic> rawJson) {
    final json = NodeJson.normalizeCamelCase(rawJson);
    final environment = NodeJson.asMap(json['environment'], camelToSnake: true);
    final etaSeconds = json['eta_seconds'] == null
        ? null
        : NodeJson.intValue(json['eta_seconds']);
    final totals = NodeJson.asMap(json['totals'], camelToSnake: true);
    final effectiveTotal = NodeJson.intValue(
      json['effective_total'],
      fallback:
          (NodeJson.intValue(totals['total']) -
                  NodeJson.intValue(totals['cancelled']))
              .clamp(0, 1 << 62),
    );
    final totalJobs = NodeJson.intValue(
      json['total_jobs'],
      fallback: NodeJson.intValue(totals['total']),
    );
    final activeMs = NodeJson.intValue(totals['active_ms']);
    return CompressionStatus(
      directories: NodeJson.mapList(
        json['dirs'] ?? json['directories'],
        camelToSnake: true,
      ).map(CompressionDirectorySummary.fromJson).toList(growable: false),
      activeJobs: NodeJson.mapList(
        json['running_jobs'] ?? json['active_jobs'],
        camelToSnake: true,
      ).map(CompressionJob.fromJson).toList(growable: false),
      totalJobs: totalJobs,
      effectiveTotal: effectiveTotal > 0 ? effectiveTotal : totalJobs,
      completed: NodeJson.intValue(totals['completed'] ?? json['completed']),
      succeeded: NodeJson.intValue(
        totals['succeeded'] ?? json['succeeded'],
        fallback:
            NodeJson.intValue(totals['completed'] ?? json['completed']) +
            NodeJson.intValue(
              totals['pending_delete'] ?? json['pending_delete_count'],
            ),
      ),
      skipped: NodeJson.intValue(totals['skipped'] ?? json['skipped']),
      failed: NodeJson.intValue(totals['failed'] ?? json['failed']),
      needsAttention: NodeJson.intValue(
        totals['needs_attention'] ?? json['needs_attention'],
      ),
      cancelled: NodeJson.intValue(totals['cancelled'] ?? json['cancelled']),
      queued: NodeJson.intValue(totals['queued'] ?? json['queued']),
      running: NodeJson.intValue(totals['running'] ?? json['running']),
      progress: (NodeJson.doubleValue(json['progress_percent']) / 100).clamp(
        0.0,
        1.0,
      ),
      elapsedSeconds: totals.containsKey('active_ms')
          ? (activeMs / 1000).round()
          : NodeJson.intValue(json['elapsed_seconds']),
      etaSeconds: etaSeconds != null && etaSeconds >= 0 ? etaSeconds : null,
      etaAt: _dateOrNull(json['eta_at']),
      scanning:
          NodeJson.boolValue(json['scanning']) ||
          NodeJson.mapList(
            json['dirs'],
            camelToSnake: true,
          ).any((dir) => dir['scan_state'] == 'scanning'),
      concurrency: NodeJson.intValue(
        json['concurrency'],
        fallback: 1,
      ).clamp(1, 4),
      pendingDeleteCount: NodeJson.intValue(
        totals['pending_delete'] ?? json['pending_delete_count'],
      ),
      revision: NodeJson.intValue(json['data_version'] ?? json['revision']),
      serverTime: _dateOrNull(json['server_time']),
      environmentMessage: environment['message']?.toString() ?? '',
      ffmpegAvailable: NodeJson.boolValue(
        environment['ffmpeg_available'],
        fallback: true,
      ),
      diskWaiting: NodeJson.boolValue(environment['disk_waiting']),
    );
  }
}

/// 文件任务分页结果。
class CompressionJobPage {
  const CompressionJobPage({
    this.jobs = const <CompressionJob>[],
    this.nextCursor = '',
  });

  final List<CompressionJob> jobs;
  final String nextCursor;

  bool get hasMore => nextCursor.isNotEmpty;

  factory CompressionJobPage.fromJson(Map<String, dynamic> rawJson) {
    final json = NodeJson.normalizeCamelCase(rawJson);
    final hasMore = NodeJson.boolValue(json['has_more']);
    final offset = NodeJson.intValue(json['offset']);
    final limit = NodeJson.intValue(json['limit'], fallback: 100);
    final nextCursor =
        json['next_cursor']?.toString() ?? (hasMore ? '${offset + limit}' : '');
    return CompressionJobPage(
      jobs: NodeJson.mapList(
        json['jobs'] ?? json['items'],
        camelToSnake: true,
      ).map(CompressionJob.fromJson).toList(growable: false),
      nextCursor: nextCursor,
    );
  }
}

/// 全量二次确认批次的可删除候选。
class CompressionDeleteCandidate {
  const CompressionDeleteCandidate({
    this.jobId = '',
    this.sourcePath = '',
    this.outputPath = '',
    this.sourceBytes = 0,
    this.outputBytes = 0,
    this.savedRatio = 0,
  });

  final String jobId;
  final String sourcePath;
  final String outputPath;
  final int sourceBytes;
  final int outputBytes;
  final double savedRatio;

  factory CompressionDeleteCandidate.fromJson(Map<String, dynamic> json) {
    return CompressionDeleteCandidate(
      jobId: json['job_id']?.toString() ?? json['id']?.toString() ?? '',
      sourcePath: json['source_path']?.toString() ?? '',
      outputPath: json['output_path']?.toString() ?? '',
      sourceBytes: NodeJson.intValue(
        json['source_size'] ?? json['source_bytes'],
      ),
      outputBytes: NodeJson.intValue(
        json['output_size'] ?? json['output_bytes'],
      ),
      savedRatio: NodeJson.doubleValue(
        json['savings_ratio'] ?? json['saved_ratio'],
      ),
    );
  }
}

class CompressionDeleteBatch {
  const CompressionDeleteBatch({
    this.batchId = '',
    this.items = const <CompressionDeleteCandidate>[],
  });

  final String batchId;
  final List<CompressionDeleteCandidate> items;

  factory CompressionDeleteBatch.fromJson(Map<String, dynamic> json) {
    return CompressionDeleteBatch(
      batchId: json['batch_id']?.toString() ?? '',
      items: NodeJson.mapList(
        json['items'] ?? json['candidates'],
        camelToSnake: true,
      ).map(CompressionDeleteCandidate.fromJson).toList(growable: false),
    );
  }
}

String _baseName(String path) {
  final normalized = path.replaceAll(RegExp(r'[/\\]+$'), '');
  if (normalized.isEmpty) return path;
  final index = normalized.lastIndexOf(RegExp(r'[/\\]'));
  return index < 0 ? normalized : normalized.substring(index + 1);
}

int? _intOrNull(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

List<int> _intList(Object? value) {
  if (value is! List) return const <int>[];
  return value.map(_intOrNull).whereType<int>().toList(growable: false);
}

DateTime? _dateOrNull(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  final text = value.toString().trim();
  if (text.isEmpty) return null;
  final asInt = int.tryParse(text);
  if (asInt != null) {
    // 兼容秒/毫秒两种服务端时间戳写法。
    final millis = asInt > 100000000000 ? asInt : asInt * 1000;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }
  return DateTime.tryParse(text);
}
