import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/node/node_json.dart';

/// 目录汇总（任务页 / 悬浮面板 / iOS 只读共用）。
class CompressionDirectorySummary {
  const CompressionDirectorySummary({
    this.id = '',
    this.path = '',
    this.name = '',
    this.config = const CompressionDirectoryConfig(path: ''),
    this.scanState = '',
    this.totalJobs = 0,
    this.completed = 0,
    this.succeeded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.cancelled = 0,
    this.queued = 0,
    this.running = 0,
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
  final int succeeded;
  final int skipped;
  final int failed;
  final int cancelled;
  final int queued;
  final int running;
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
    final path = json['path']?.toString() ?? '';
    final resolution = json['target_resolution']?.toString() ?? 'original';
    final bitrate = json['target_video_bitrate']?.toString() ?? 'follow_preset';
    return CompressionDirectorySummary(
      id: json['id']?.toString() ?? json['directory_id']?.toString() ?? '',
      path: path,
      name: json['name']?.toString() ?? '',
      config: CompressionDirectoryConfig(
        path: path,
        preset: CompressionPreset.fromWire(json['preset']),
        includeAudio: NodeJson.boolValue(json['include_audio'], fallback: true),
        includeVideo: NodeJson.boolValue(json['include_video'], fallback: true),
        adjustTargets: NodeJson.boolValue(json['adjust_targets']) ||
            resolution != 'original' ||
            bitrate != 'follow_preset',
        targetResolution: CompressionResolution.fromWire(resolution),
        targetVideoBitrate: CompressionVideoBitrate.fromWire(bitrate),
        sourcePolicy: CompressionSourcePolicy.fromWire(json['source_policy']),
      ),
      scanState: json['scan_state']?.toString() ?? '',
      totalJobs: NodeJson.intValue(json['total_jobs']),
      completed: NodeJson.intValue(json['completed']),
      succeeded: NodeJson.intValue(
        json['succeeded'],
        fallback: NodeJson.intValue(json['completed']),
      ),
      skipped: NodeJson.intValue(json['skipped']),
      failed: NodeJson.intValue(json['failed']),
      cancelled: NodeJson.intValue(json['cancelled']),
      queued: NodeJson.intValue(json['queued']),
      running: NodeJson.intValue(json['running']),
      totalBytes: NodeJson.intValue(json['total_bytes']),
      savedBytes: NodeJson.intValue(json['saved_bytes']),
      progress: NodeJson.doubleValue(json['progress']).clamp(0.0, 1.0),
      error: json['error']?.toString() ?? json['error_summary']?.toString() ?? '',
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

  String get displayName => fileName.isNotEmpty ? fileName : _baseName(sourcePath);

  /// 节省率：服务端给了就用服务端值，否则按体积差计算；无输出体积时返回 null。
  double? get effectiveSavedRatio {
    final server = savedRatio;
    if (server != null) return server;
    final out = outputBytes;
    if (out == null || sourceBytes <= 0) return null;
    return (sourceBytes - out) / sourceBytes;
  }

  factory CompressionJob.fromJson(Map<String, dynamic> json) {
    final duration = NodeJson.doubleValue(json['duration_seconds']);
    return CompressionJob(
      id: json['id']?.toString() ?? json['job_id']?.toString() ?? '',
      directoryId: json['directory_id']?.toString() ?? '',
      directoryName: json['directory_name']?.toString() ?? '',
      relativePath: json['relative_path']?.toString() ?? '',
      sourcePath: json['source_path']?.toString() ?? '',
      fileName: json['file_name']?.toString() ?? '',
      state: CompressionJobState.fromWire(json['state']),
      progress: NodeJson.doubleValue(json['progress']).clamp(0.0, 1.0),
      // 不确定进度只认服务端显式标记：时长未知或异常 TS 由 Rust 侧判定，
      // 客户端不能凭 progress == 0 猜，否则排队任务会被画成跑马灯。
      indeterminate: NodeJson.boolValue(json['indeterminate']) ||
          NodeJson.boolValue(json['unknown_duration']) ||
          (duration <= 0 && NodeJson.boolValue(json['duration_unknown'])),
      elapsedSeconds: NodeJson.intValue(json['elapsed_seconds']),
      etaSeconds: json['eta_seconds'] == null ? null : NodeJson.intValue(json['eta_seconds']),
      speed: json['speed'] == null ? null : NodeJson.doubleValue(json['speed']),
      sourceBytes: NodeJson.intValue(json['source_bytes']),
      outputBytes: json['output_bytes'] == null ? null : NodeJson.intValue(json['output_bytes']),
      savedRatio: json['saved_ratio'] == null ? null : NodeJson.doubleValue(json['saved_ratio']),
      videoBitrateBefore: _intOrNull(json['video_bitrate_before']),
      videoBitrateAfter: _intOrNull(json['video_bitrate_after']),
      audioBitratesBefore: _intList(json['audio_bitrates_before']),
      audioBitratesAfter: _intList(json['audio_bitrates_after']),
      outputPath: json['output_path']?.toString() ?? '',
      error: json['error']?.toString() ?? json['error_summary']?.toString() ?? '',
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

  /// 有效总数：取消/跳过后不进入分母，避免 `N/N` 卡死。
  final int effectiveTotal;
  final int completed;
  final int succeeded;
  final int skipped;
  final int failed;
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

  bool get hasTasks => totalJobs > 0 || directories.isNotEmpty || activeJobs.isNotEmpty;
  bool get hasPendingDelete => pendingDeleteCount > 0;

  /// 是否仍有运行/排队/扫描等需要持续刷新的活动。
  bool get isActive => scanning || running > 0 || queued > 0 || activeJobs.isNotEmpty;

  /// 浮窗 `已处理/有效总数`。
  String get countLabel => '$completed/$effectiveTotal';

  factory CompressionStatus.fromJson(Map<String, dynamic> json) {
    final environment = NodeJson.asMap(json['environment']);
    final etaSeconds = json['eta_seconds'] == null
        ? null
        : NodeJson.intValue(json['eta_seconds']);
    final effectiveTotal = NodeJson.intValue(json['effective_total']);
    final totalJobs = NodeJson.intValue(json['total_jobs']);
    return CompressionStatus(
      directories: NodeJson.mapList(json['directories'])
          .map(CompressionDirectorySummary.fromJson)
          .toList(growable: false),
      activeJobs: NodeJson.mapList(json['active_jobs'])
          .map(CompressionJob.fromJson)
          .toList(growable: false),
      totalJobs: totalJobs,
      effectiveTotal: effectiveTotal > 0 ? effectiveTotal : totalJobs,
      completed: NodeJson.intValue(json['completed']),
      succeeded: NodeJson.intValue(
        json['succeeded'],
        fallback: NodeJson.intValue(json['completed']),
      ),
      skipped: NodeJson.intValue(json['skipped']),
      failed: NodeJson.intValue(json['failed']),
      cancelled: NodeJson.intValue(json['cancelled']),
      queued: NodeJson.intValue(json['queued']),
      running: NodeJson.intValue(json['running']),
      progress: NodeJson.doubleValue(json['progress']).clamp(0.0, 1.0),
      elapsedSeconds: NodeJson.intValue(json['elapsed_seconds']),
      etaSeconds: etaSeconds != null && etaSeconds >= 0 ? etaSeconds : null,
      etaAt: _dateOrNull(json['eta_at']),
      scanning: NodeJson.boolValue(json['scanning']),
      concurrency: NodeJson.intValue(json['concurrency'], fallback: 1).clamp(1, 4),
      pendingDeleteCount: NodeJson.intValue(json['pending_delete_count']),
      revision: NodeJson.intValue(json['revision']),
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
  const CompressionJobPage({this.jobs = const <CompressionJob>[], this.nextCursor = ''});

  final List<CompressionJob> jobs;
  final String nextCursor;

  bool get hasMore => nextCursor.isNotEmpty;

  factory CompressionJobPage.fromJson(Map<String, dynamic> json) {
    return CompressionJobPage(
      jobs: NodeJson.mapList(json['jobs'] ?? json['items'])
          .map(CompressionJob.fromJson)
          .toList(growable: false),
      nextCursor: json['next_cursor']?.toString() ?? '',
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
      sourceBytes: NodeJson.intValue(json['source_bytes']),
      outputBytes: NodeJson.intValue(json['output_bytes']),
      savedRatio: NodeJson.doubleValue(json['saved_ratio']),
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
      items: NodeJson.mapList(json['items'] ?? json['candidates'])
          .map(CompressionDeleteCandidate.fromJson)
          .toList(growable: false),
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
