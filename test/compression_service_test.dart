import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';

class _RecordingBackend implements CompressionBackend {
  final List<({String action, Map<String, dynamic> params})> calls = [];
  Object? response;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    calls.add((action: action, params: params));
    return response;
  }
}

void main() {
  group('本机 FFI 参数适配', () {
    test('snake_case 目录 ID 必须读取真实值，不能返回字段名', () {
      expect(
        LocalCompressionBackend.readStringParam(const {
          'directory_id': 'dir_1',
        }, 'directoryId'),
        'dir_1',
      );
      expect(
        LocalCompressionBackend.readStringParam(const {
          'jobId': 'job_1',
        }, 'jobId'),
        'job_1',
      );
      expect(
        LocalCompressionBackend.readStringParam(const {}, 'directoryId'),
        '',
      );
    });
  });

  group('压缩 DTO 容错解析', () {
    test('状态字段兼容字符串数字，未知状态落 needs_attention', () {
      final status = CompressionStatus.fromJson(<String, dynamic>{
        'total_jobs': '12',
        'effective_total': '10',
        'completed': '3',
        'failed': 1,
        'queued': '4',
        'running': '1',
        'progress': '0.35',
        'eta_seconds': '-1',
        'concurrency': '9',
        'scanning': 'true',
        'pending_delete_count': '2',
        'active_jobs': [
          {'id': 'job_1', 'state': 'running', 'progress': '0.5'},
          {'id': 'job_2', 'state': 'something_new'},
        ],
      });

      expect(status.totalJobs, 12);
      expect(status.effectiveTotal, 10);
      expect(status.countLabel, '6/10');
      expect(status.etaSeconds, isNull, reason: '负数 ETA 视为未知');
      expect(status.concurrency, 4, reason: '并发越界收敛到 4');
      expect(status.scanning, isTrue);
      expect(status.hasPendingDelete, isTrue);
      expect(status.activeJobs[0].state, CompressionJobState.running);
      expect(
        status.activeJobs[1].state,
        CompressionJobState.needsAttention,
        reason: '未知状态不能让整页数据变空',
      );
    });

    test('无 effective_total 时退回 total_jobs，避免分母为 0', () {
      final status = CompressionStatus.fromJson(<String, dynamic>{
        'total_jobs': 5,
        'completed': 2,
      });
      expect(status.effectiveTotal, 5);
      expect(status.countLabel, '2/5');
    });

    test('任务结果解析码率与节省率，缺失音轨不显示 0', () {
      final job = CompressionJob.fromJson(<String, dynamic>{
        'job_id': 'j1',
        'state': 'completed',
        'source_bytes': 1000,
        'output_bytes': 800,
        'video_bitrate_before': '5000000',
        'video_bitrate_after': 3000000,
        'audio_bitrates_before': [128000, '192000'],
        'audio_bitrates_after': <Object>[],
      });

      expect(job.id, 'j1');
      expect(job.state, CompressionJobState.completed);
      expect(job.effectiveSavedRatio, closeTo(0.2, 1e-9));
      expect(CompressionFormat.bitrate(job.videoBitrateBefore), '5.0 Mbps');
      expect(
        CompressionFormat.bitrateCompare(5000000, 3000000),
        '5.0 Mbps → 3.0 Mbps',
      );
      expect(CompressionFormat.bitrateList(job.audioBitratesAfter), '—');
      expect(CompressionFormat.savedRatio(job.effectiveSavedRatio), '20.0%');
    });

    test('目录配置从 wire 值还原，勾选状态按目标推断', () {
      final directory = CompressionDirectorySummary.fromJson(<String, dynamic>{
        'id': 'd1',
        'path': '/media/movies',
        'preset': 'small',
        'include_audio': true,
        'include_video': true,
        'resize_enabled': true,
        'max_long_edge': 1920,
        'video_bitrate_bps': 0,
        'source_policy': 'confirm_after_batch',
        'scan_state': 'scanning',
        'cancellable': 3,
        'queued': 3,
      });

      expect(directory.displayName, 'movies');
      expect(directory.config.preset, CompressionPreset.small);
      expect(directory.config.adjustTargets, isTrue);
      expect(directory.config.effectiveResolution, CompressionResolution.p1080);
      expect(
        directory.config.effectiveVideoBitrate,
        CompressionVideoBitrate.followPreset,
      );
      expect(
        directory.config.sourcePolicy,
        CompressionSourcePolicy.confirmAfterBatch,
      );
      expect(directory.cancellable, 3);
      expect(directory.isScanning, isTrue);
    });
  });

  group('目录配置提交', () {
    test('未勾选调整时尺寸/码率保持原始与跟随预设', () {
      const config = CompressionDirectoryConfig(path: ' /media/a ');
      expect(config.toJson(), <String, dynamic>{
        'path': '/media/a',
        'preset': 'quality',
        'include_audio': true,
        'include_video': true,
        'resize_enabled': false,
        'max_long_edge': 0,
        'video_bitrate_bps': 0,
        'source_policy': 'keep',
      });
    });

    test('勾选后按所选档位提交', () {
      const config = CompressionDirectoryConfig(
        path: '/media',
        preset: CompressionPreset.speed,
        adjustTargets: true,
        targetResolution: CompressionResolution.p720,
        targetVideoBitrate: CompressionVideoBitrate.mbps3,
        sourcePolicy: CompressionSourcePolicy.trash,
      );
      final json = config.toJson();
      expect(json['max_long_edge'], 1280);
      expect(json['video_bitrate_bps'], 3000000);
      expect(json['source_policy'], 'trash');
    });
  });

  group('目录路径预检', () {
    tearDown(() {
      CompressionPathRules.isWindowsProbe = () => false;
    });

    test('拒绝空路径、相对路径与文件系统根', () {
      expect(
        CompressionPathRules.validate('', existingPaths: const []),
        '请选择或输入目录路径',
      );
      expect(
        CompressionPathRules.validate('media/a', existingPaths: const []),
        '请填写绝对路径',
      );
      expect(
        CompressionPathRules.validate('/', existingPaths: const []),
        '不能把文件系统根目录作为压缩目录',
      );
      expect(
        CompressionPathRules.validate('D:\\', existingPaths: const []),
        '不能把文件系统根目录作为压缩目录',
      );
    });

    test('拦截重复目录与嵌套目录', () {
      expect(
        CompressionPathRules.validate('/media/a', existingPaths: ['/media/a/']),
        '该目录已在本批次中',
      );
      expect(
        CompressionPathRules.validate(
          '/media/a/sub',
          existingPaths: ['/media/a'],
        ),
        contains('包含关系'),
      );
      expect(
        CompressionPathRules.validate('/media', existingPaths: ['/media/a']),
        contains('包含关系'),
      );
      expect(
        CompressionPathRules.validate('/media/b', existingPaths: ['/media/a']),
        isNull,
      );
    });

    test('Windows 下大小写视为同一目录', () {
      CompressionPathRules.isWindowsProbe = () => true;
      expect(
        CompressionPathRules.validate(
          'D:\\Media\\A',
          existingPaths: ['d:\\media\\a'],
        ),
        '该目录已在本批次中',
      );
    });
  });

  group('客户端 action 契约', () {
    test('能力接口读取 Rust camelCase 字段，已安装的 FFmpeg 不误报缺失', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'available': true,
          'ffmpegPath': '/opt/homebrew/bin/ffmpeg',
          'ffprobePath': '/opt/homebrew/bin/ffprobe',
          'ffmpegVersion': 'ffmpeg version 9.0.2',
          'encoders': ['libx264', 'aac', 'libx265'],
          'trashSupported': true,
          'concurrencyMin': 2,
          'concurrencyMax': 3,
          'rulesVersion': 7,
          'schemaVersion': 12,
          'sourcePolicies': ['keep', 'trash'],
        };
      final service = CompressionService(localBackend: backend);

      final caps = await service.fetchCapabilities();

      expect(backend.calls.single.action, 'compression_get_capabilities');
      expect(caps.ffmpegAvailable, isTrue);
      expect(caps.ffprobeAvailable, isTrue);
      expect(caps.ffmpegVersion, 'ffmpeg version 9.0.2');
      expect(caps.ready, isTrue);
      expect(caps.minConcurrency, 2);
      expect(caps.maxConcurrency, 3);
      expect(caps.rulesVersion, 7);
      expect(caps.schemaVersion, 12);
      expect(caps.supportsPolicy(CompressionSourcePolicy.trash), isTrue);
    });

    test('新节点单独上报 ffprobe 缺失时不能被整体 available 覆盖', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'available': false,
          'ffmpegAvailable': true,
          'ffprobeAvailable': false,
          'ffmpegVersion': 'ffmpeg version 9.0.2',
          'ffprobeVersion': '',
          'encoders': ['libx264', 'aac'],
          'concurrencyMin': 1,
          'concurrencyMax': 4,
        };
      final service = CompressionService(localBackend: backend);

      final caps = await service.fetchCapabilities();

      expect(caps.ffmpegAvailable, isTrue);
      expect(caps.ffprobeAvailable, isFalse);
      expect(caps.ready, isFalse);
    });

    test('跳过/失败的临时体积不冒充成品，完成任务保留真实压缩率', () async {
      final page = CompressionJobPage.fromJson({
        'jobs': [
          {
            'id': 'job-1',
            'directoryId': 'dir-1',
            'state': 'skipped',
            'sourceSize': 4091689880,
            'outputSize': 4091689919,
            'savingsRatio': -39 / 4091689880,
            'errorMessage': '压缩无收益',
          },
          {
            'id': 'job-2',
            'directoryId': 'dir-1',
            'state': 'failed',
            'sourceSize': 100,
            'outputSize': 90,
            'savingsRatio': 0.1,
          },
          {
            'id': 'job-3',
            'directoryId': 'dir-1',
            'state': 'completed',
            'sourceSize': 1000,
            'outputSize': 800,
            'savingsRatio': 0,
          },
        ],
      });
      final skipped = page.jobs[0];
      final failed = page.jobs[1];
      final completed = page.jobs[2];

      expect(skipped.effectiveSavedRatio, isNull);
      expect(failed.effectiveSavedRatio, isNull);
      expect(completed.effectiveSavedRatio, 0);
      expect(completed.hasRetainedOutput, isTrue);
    });

    test('重复添加已有目录返回 created=false，不伪装成新任务', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'created': false,
          'directory': {'id': 'dir-1', 'rootPath': '/media/a'},
        };
      final service = CompressionService(localBackend: backend);

      final result = await service.addDirectory(
        const CompressionDirectoryConfig(path: '/media/a'),
      );

      expect(result.created, isFalse);
      expect(result.directory.id, 'dir-1');
    });

    test('重试目录返回实际重新排队数量', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{'retried': 4};
      final service = CompressionService(localBackend: backend);

      final retried = await service.retryDirectory('dir-1');

      expect(retried, 4);
      expect(backend.calls.single.params['directory_id'], 'dir-1');
    });

    test('目录文件列表请求携带 directoryId 与终态筛选', () async {
      final backend = _RecordingBackend();
      final service = CompressionService(localBackend: backend);

      await service.listJobs(
        directoryId: 'dir-1',
        states: {CompressionJobState.skipped, CompressionJobState.completed},
      );

      final call = backend.calls.single;
      expect(call.action, 'compression_list_jobs');
      expect(call.params['directory_id'], 'dir-1');
      expect(call.params['states'], ['skipped', 'completed']);
    });

    test('服务端报告缺少必需编码器时即使两个工具存在也不能提交', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'available': false,
          'ffmpegAvailable': true,
          'ffprobeAvailable': true,
          'ffmpegVersion': 'ffmpeg version 9.0.2',
          'ffprobeVersion': 'ffprobe version 9.0.2',
          'encoders': ['libx264'],
          'missingEncoders': ['aac'],
          'concurrencyMin': 1,
          'concurrencyMax': 4,
        };
      final service = CompressionService(localBackend: backend);

      final caps = await service.fetchCapabilities();

      expect(caps.ffmpegAvailable, isTrue);
      expect(caps.ffprobeAvailable, isTrue);
      expect(caps.missingEncoders, ['aac']);
      expect(caps.ready, isFalse);
    });

    test('添加目录提交顶层配置并带 request_id', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'directory': <String, dynamic>{'id': 'd1', 'rootPath': '/media'},
        };
      final service = CompressionService(localBackend: backend);

      final result = await service.addDirectory(
        const CompressionDirectoryConfig(path: '/media'),
      );

      expect(backend.calls, hasLength(1));
      expect(backend.calls.single.action, 'compression_add_directory');
      final params = backend.calls.single.params;
      expect(params['path'], '/media');
      expect(params['preset'], 'quality');
      expect(params['source_policy'], 'keep');
      expect(params['resize_enabled'], isFalse);
      expect(params['request_id'], startsWith('add-'));
      expect(result.directory.id, 'd1');
    });

    test('设置并发越界收敛到 1–4', () async {
      final backend = _RecordingBackend()..response = <String, dynamic>{};
      final service = CompressionService(localBackend: backend);

      await service.setConcurrency(9);
      await service.setConcurrency(0);

      expect(backend.calls[0].params['concurrency'], 4);
      expect(backend.calls[1].params['concurrency'], 1);
      expect(backend.calls[0].action, 'compression_set_concurrency');
    });

    test('取消目录与确认删除都带幂等 request_id', () async {
      final backend = _RecordingBackend()..response = <String, dynamic>{};
      final service = CompressionService(localBackend: backend);

      await service.cancelDirectory('d1');
      await service.confirmDelete(directoryId: 'd1', jobIds: ['j1', 'j2']);

      expect(backend.calls[0].action, 'compression_cancel_directory');
      expect(backend.calls[0].params['request_id'], startsWith('cancel-dir-'));
      expect(backend.calls[1].action, 'compression_confirm_delete');
      expect(backend.calls[1].params['directory_id'], 'd1');
      expect(backend.calls[1].params['job_ids'], ['j1', 'j2']);
      expect(
        backend.calls[1].params['request_id'],
        startsWith('confirm-delete-'),
      );
    });

    test('旧节点 unsupported 被识别为不可重试错误', () async {
      final backend = _ThrowingBackend(
        Exception('unsupported action: compression_get_status'),
      );
      final service = CompressionService(localBackend: backend);

      await expectLater(
        service.fetchStatus(),
        throwsA(
          isA<CompressionException>()
              .having((error) => error.unsupported, 'unsupported', isTrue)
              .having((error) => error.retryable, 'retryable', isFalse),
        ),
      );
    });
  });

  group('真实 Node camelCase 响应', () {
    test('总览、目录与活动任务映射到 UI 字段', () {
      final status = CompressionStatus.fromJson({
        'concurrency': 2,
        'dataVersion': 27,
        'etaSeconds': 42,
        'progressPercent': 62.5,
        'totals': {
          'total': 4,
          'completed': 3,
          'skipped': 1,
          'failed': 0,
          'cancelled': 0,
          'queued': 0,
          'running': 0,
          'pendingDelete': 2,
          'activeMs': 13312,
          'totalBytes': 43123251,
          'savedBytes': 24098963,
        },
        'dirs': [
          {
            'id': 'dir1',
            'rootPath': '/media/测试目录',
            'scanState': 'done',
            'preset': 'speed',
            'sourcePolicy': 'delete_if_over_5',
            'includeAudio': true,
            'includeVideo': true,
            'resizeEnabled': true,
            'maxLongEdge': 1280,
            'videoBitrateBps': 3000000,
            'total': 4,
            'pendingDelete': 2,
          },
        ],
        'runningJobs': [
          {
            'id': 'job1',
            'directoryId': 'dir1',
            'fileName': '你好.world.mp4',
            'relPath': '你好.world.mp4',
            'state': 'running',
            'percent': 45.5,
            'speed': 2.4,
            'activeMs': 12500,
            'etaSeconds': 20,
            'mediaDurationMs': 120000,
            'sourceSize': 1000000,
          },
        ],
      });

      expect(status.totalJobs, 4);
      expect(status.effectiveTotal, 4);
      expect(status.completed, 3);
      expect(status.skipped, 1);
      expect(status.pendingDeleteCount, 2);
      expect(status.progress, closeTo(0.625, 0.0001));
      expect(status.elapsedSeconds, 13);
      expect(status.etaSeconds, 42);
      expect(status.revision, 27);
      expect(status.directories.single.path, '/media/测试目录');
      expect(
        status.directories.single.config.sourcePolicy,
        CompressionSourcePolicy.deleteIfSavedAbove5Percent,
      );
      expect(
        status.directories.single.config.targetResolution,
        CompressionResolution.p720,
      );
      expect(
        status.directories.single.config.targetVideoBitrate,
        CompressionVideoBitrate.mbps3,
      );
      final job = status.activeJobs.single;
      expect(job.progress, closeTo(0.455, 0.0001));
      expect(job.elapsedSeconds, 13);
      expect(job.etaSeconds, 20);
      expect(job.relativePath, '你好.world.mp4');
    });

    test('已处理计数包含跳过、失败、待确认，目录进度不依赖缺失字段', () {
      final status = CompressionStatus.fromJson({
        'totals': {
          'total': 6,
          'completed': 1,
          'skipped': 2,
          'failed': 1,
          'needsAttention': 0,
          'pendingDelete': 2,
          'cancelled': 0,
        },
        'dirs': [
          {
            'id': 'dir1',
            'rootPath': '/media/a',
            'total': 6,
            'completed': 1,
            'skipped': 2,
            'failed': 1,
            'pendingDelete': 2,
            'cancelled': 0,
          },
        ],
      });

      expect(status.effectiveTotal, 6);
      expect(status.processed, 6);
      expect(status.countLabel, '6/6');
      expect(status.succeeded, 3);
      expect(status.directories.single.succeeded, 3);
      expect(status.directories.single.progress, 1);
    });

    test('等待全量删除确认的任务显示满进度', () {
      final job = CompressionJob.fromJson({
        'id': 'job1',
        'state': 'pending_delete_confirmation',
        'percent': 91.3,
      });
      expect(job.state, CompressionJobState.pendingDeleteConfirmation);
      expect(job.progress, 1);
    });

    test('完成任务的体积、码率、错误和分页字段可读取', () {
      final page = CompressionJobPage.fromJson({
        'offset': 0,
        'limit': 100,
        'hasMore': true,
        'jobs': [
          {
            'id': 'job1',
            'fileName': 'a.mp4',
            'state': 'completed',
            'sourceSize': 20319023,
            'outputSize': 14290540,
            'savingsRatio': 0.2966915,
            'activeMs': 6622,
            'videoBitrate': {'source': 583771, 'output': 390785},
            'audioBitrates': {
              'source': [48712],
              'output': [48712],
            },
            'outputPath': '/media/a.compressed.mp4',
          },
        ],
      });
      final job = page.jobs.single;
      expect(job.sourceBytes, 20319023);
      expect(job.outputBytes, 14290540);
      expect(job.savedRatio, closeTo(0.29669, 0.00001));
      expect(job.videoBitrateBefore, 583771);
      expect(job.videoBitrateAfter, 390785);
      expect(job.audioBitratesBefore, [48712]);
      expect(job.audioBitratesAfter, [48712]);
      expect(job.elapsedSeconds, 7);
      expect(job.outputPath, endsWith('a.compressed.mp4'));
      expect(page.nextCursor, '100');
    });
  });

  group('展示格式化', () {
    test('体积、时长、ETA 与码率', () {
      expect(CompressionFormat.bytes(null), '—');
      expect(CompressionFormat.bytes(512), '512 B');
      expect(CompressionFormat.bytes(1536), '1.5 KB');
      expect(CompressionFormat.duration(45), '45 秒');
      expect(CompressionFormat.duration(125), '2:05');
      expect(CompressionFormat.duration(3725), '1:02:05');
      expect(CompressionFormat.eta(null), '估算中');
      expect(CompressionFormat.percent(0.456), '46%');
      expect(CompressionFormat.bitrate(null), '—');
      expect(CompressionFormat.bitrate(0), '—');
      expect(CompressionFormat.bitrate(128000), '128 kbps');
      expect(CompressionFormat.speed(2.44), '2.4x');
    });
  });
}

class _ThrowingBackend implements CompressionBackend {
  _ThrowingBackend(this.error);

  final Object error;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    throw error;
  }
}
