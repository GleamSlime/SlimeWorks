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
      expect(status.countLabel, '3/10');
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
      expect(CompressionFormat.bitrateCompare(5000000, 3000000), '5.0 Mbps → 3.0 Mbps');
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
        'target_resolution': '1080p',
        'target_video_bitrate': 'follow_preset',
        'source_policy': 'confirm_after_batch',
        'scan_state': 'scanning',
        'cancellable': 3,
        'queued': 3,
      });

      expect(directory.displayName, 'movies');
      expect(directory.config.preset, CompressionPreset.small);
      expect(directory.config.adjustTargets, isTrue);
      expect(directory.config.effectiveResolution, CompressionResolution.p1080);
      expect(directory.config.effectiveVideoBitrate, CompressionVideoBitrate.followPreset);
      expect(directory.config.sourcePolicy, CompressionSourcePolicy.confirmAfterBatch);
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
        'target_resolution': 'original',
        'target_video_bitrate': 'follow_preset',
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
      expect(json['target_resolution'], '720p');
      expect(json['target_video_bitrate'], '3m');
      expect(json['source_policy'], 'trash');
    });
  });

  group('目录路径预检', () {
    tearDown(() {
      CompressionPathRules.isWindowsProbe = () => false;
    });

    test('拒绝空路径、相对路径与文件系统根', () {
      expect(CompressionPathRules.validate('', existingPaths: const []), '请选择或输入目录路径');
      expect(CompressionPathRules.validate('media/a', existingPaths: const []), '请填写绝对路径');
      expect(CompressionPathRules.validate('/', existingPaths: const []), '不能把文件系统根目录作为压缩目录');
      expect(CompressionPathRules.validate('D:\\', existingPaths: const []), '不能把文件系统根目录作为压缩目录');
    });

    test('拦截重复目录与嵌套目录', () {
      expect(
        CompressionPathRules.validate('/media/a', existingPaths: ['/media/a/']),
        '该目录已在本批次中',
      );
      expect(
        CompressionPathRules.validate('/media/a/sub', existingPaths: ['/media/a']),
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
        CompressionPathRules.validate('D:\\Media\\A', existingPaths: ['d:\\media\\a']),
        '该目录已在本批次中',
      );
    });
  });

  group('客户端 action 契约', () {
    test('添加目录提交 directory 载荷并带 request_id', () async {
      final backend = _RecordingBackend()
        ..response = <String, dynamic>{
          'directory': <String, dynamic>{'id': 'd1', 'path': '/media'},
        };
      final service = CompressionService(localBackend: backend);

      final directory = await service.addDirectory(
        const CompressionDirectoryConfig(path: '/media'),
      );

      expect(backend.calls, hasLength(1));
      expect(backend.calls.single.action, 'compression_add_directory');
      final params = backend.calls.single.params;
      expect(params['directory'], isA<Map<String, dynamic>>());
      expect((params['directory'] as Map<String, dynamic>)['path'], '/media');
      expect(params['request_id'], startsWith('add-'));
      expect(directory.id, 'd1');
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
      await service.confirmDelete(batchId: 'b1', jobIds: ['j1', 'j2']);

      expect(backend.calls[0].action, 'compression_cancel_directory');
      expect(backend.calls[0].params['request_id'], startsWith('cancel-dir-'));
      expect(backend.calls[1].action, 'compression_confirm_delete');
      expect(backend.calls[1].params['batch_id'], 'b1');
      expect(backend.calls[1].params['job_ids'], ['j1', 'j2']);
      expect(backend.calls[1].params['request_id'], startsWith('confirm-delete-'));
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
