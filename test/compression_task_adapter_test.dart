import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/compression_task_adapter.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

class _FakeCompressionBackend implements CompressionBackend {
  final List<String> cancelledDirectories = [];
  final List<String> cancelledJobs = [];

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    if (action == 'compression_cancel_directory') {
      cancelledDirectories.add(params['directory_id']?.toString() ?? '');
    }
    if (action == 'compression_cancel_job') {
      cancelledJobs.add(params['job_id']?.toString() ?? '');
    }
    return <String, dynamic>{};
  }
}

void main() {
  late CompressionStatusController controller;
  late CompressionTaskAdapter adapter;
  late TaskCenter center;
  late _FakeCompressionBackend backend;

  setUp(() {
    Get.reset();
    backend = _FakeCompressionBackend();
    final service = CompressionService(localBackend: backend);
    controller = CompressionStatusController(service);
    Get.put(controller, permanent: true);
    center = TaskCenter(feedback: FeedbackCenter());
    adapter = CompressionTaskAdapter(service: service, center: center);
  });

  tearDown(() {
    adapter.dispose();
    center.dispose();
    Get.reset();
  });

  test('目录映射为长期任务组，支持查看与整组取消', () async {
    controller.status.value = CompressionStatus.fromJson({
      'dirs': [
        {
          'id': 'dir1',
          'rootPath': '/media/a',
          'total': 4,
          'completed': 1,
          'skipped': 1,
          'running': 1,
          'queued': 1,
        },
      ],
      'totals': {'total': 4, 'running': 1, 'queued': 1},
    });
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.id, 'compression-dir1');
    expect(task.status, AppTaskStatus.running);
    expect(task.route, '/adaptive-compression');
    expect(task.autoRemove, isFalse);
    expect(task.canCancel, isTrue);
    expect(task.doneItems, 2);
    expect(task.totalItems, 4);

    await adapter.cancel('compression-dir1');
    expect(backend.cancelledDirectories, ['dir1']);
    await adapter.cancel('transcription-other');
    expect(backend.cancelledDirectories, hasLength(1));
  });

  test('目录消失或节点切换时移除旧任务，完成记录不自动清理', () async {
    controller.status.value = CompressionStatus.fromJson({
      'dirs': [
        {'id': 'dir1', 'rootPath': '/media/a', 'total': 1, 'completed': 1},
      ],
      'totals': {'total': 1, 'completed': 1},
    });
    await Future<void>.delayed(Duration.zero);
    final task = center.visibleTasks.single;
    expect(task.status, AppTaskStatus.done);
    expect(center.visibleTasks, hasLength(1));

    controller.status.value = const CompressionStatus();
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);
  });

  test('运行中文件映射为逐条进度明细，展示 ETA 并支持单文件取消', () async {
    controller.status.value = CompressionStatus.fromJson({
      'dirs': [
        {
          'id': 'dir1',
          'rootPath': '/media/a',
          'total': 2,
          'running': 1,
          'queued': 1,
        },
      ],
      'runningJobs': [
        {
          'jobId': 'job1',
          'directoryId': 'dir1',
          'directoryName': 'a',
          'fileName': 'movie.mp4',
          'percent': 42.5,
          'elapsedMs': 65000,
          'etaSeconds': 30,
          'speed': 1.5,
          'sourceSize': 1000,
        },
        {
          'jobId': 'job2',
          'directoryId': 'dir-other',
          'fileName': 'other.mp4',
          'percent': 10,
        },
      ],
      'totals': {'total': 2, 'running': 1, 'queued': 1},
      'etaSeconds': 60,
    });
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.detail, contains('预计剩余 01:00'));
    expect(task.items, hasLength(1));
    final item = task.items.single;
    expect(item.id, 'job1');
    expect(item.title, 'movie.mp4');
    expect(item.progress, closeTo(0.425, 0.001));
    expect(item.detail, contains('43%'));
    expect(item.detail, contains('已用 01:05'));
    expect(item.detail, contains('预计剩余 00:30'));
    expect(item.detail, contains('1.50x'));
    expect(item.canCancel, isTrue);

    item.onCancel?.call();
    await Future<void>.delayed(Duration.zero);
    expect(backend.cancelledJobs, ['job1']);
  });

  test('手动移除后同目录开始新一轮压缩时重新显示', () async {
    Map<String, dynamic> directory({required int running}) => {
      'id': 'dir1',
      'rootPath': '/media/a',
      'total': 1,
      'completed': running == 0 ? 1 : 0,
      'running': running,
      'queued': running == 0 ? 0 : 1,
    };
    controller.status.value = CompressionStatus.fromJson({
      'dirs': [directory(running: 0)],
      'totals': {'total': 1, 'completed': 1},
    });
    await Future<void>.delayed(Duration.zero);
    center.remove('compression-dir1');
    expect(center.visibleTasks, isEmpty);

    controller.status.value = CompressionStatus.fromJson({
      'dirs': [directory(running: 1)],
      'totals': {'total': 1, 'running': 1},
    });
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.id, 'compression-dir1');
    expect(center.visibleTasks.single.status, AppTaskStatus.running);
  });
}
