import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/feedback/compression_task_adapter.dart';
import 'package:slime_works/core/feedback/extract_task_adapter.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/ncm_decrypt_task_adapter.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/task_dock_bootstrap.dart';
import 'package:slime_works/core/feedback/transcription_task_adapter.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/services/extract_service.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

class _RecordingQueue extends TranscriptionTaskQueue {
  String? cancelledId;

  @override
  void cancel(String taskId) {
    cancelledId = taskId;
  }
}

class _RecordingExtractAdapter extends ExtractTaskAdapter {
  _RecordingExtractAdapter(TaskCenter center)
    : super(service: ExtractService(), center: center);

  String? cancelledId;

  @override
  Future<void> cancel(String id) async {
    cancelledId = id;
  }
}

class _RecordingNcmAdapter extends NcmDecryptTaskAdapter {
  _RecordingNcmAdapter(TaskCenter center)
    : super(service: NcmDecryptService(), center: center);

  String? cancelledId;

  @override
  Future<void> cancel(String id) async {
    cancelledId = id;
  }
}

class _RecordingCompressionBackend implements CompressionBackend {
  String? cancelledDirectoryId;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    if (action == 'compression_cancel_directory') {
      cancelledDirectoryId = params['directory_id'] as String?;
    }
    if (action == 'compression_get_status') {
      return <String, dynamic>{'directories': <dynamic>[]};
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await getIt.reset();
  });

  test('cancelGlobalTask 按任务组 ID 分发到对应适配器', () async {
    final feedback = FeedbackCenter();
    final center = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    final queue = _RecordingQueue();
    final transcription = TranscriptionTaskAdapter(
      queue: queue,
      center: center,
    );
    final extract = _RecordingExtractAdapter(center);
    final ncm = _RecordingNcmAdapter(center);
    final backend = _RecordingCompressionBackend();
    final compression = CompressionTaskAdapter(
      service: CompressionService(localBackend: backend),
      center: center,
    );
    getIt.registerSingleton<TaskCenter>(center);
    getIt.registerSingleton<TranscriptionTaskAdapter>(transcription);
    getIt.registerSingleton<ExtractTaskAdapter>(extract);
    getIt.registerSingleton<NcmDecryptTaskAdapter>(ncm);
    getIt.registerSingleton<CompressionTaskAdapter>(compression);
    addTearDown(() async {
      compression.dispose();
      transcription.dispose();
      center.dispose();
      feedback.dispose();
      await Get.delete<CompressionStatusController>(force: true);
    });

    await cancelGlobalTask('transcription-task-1');
    expect(queue.cancelledId, 'task-1');

    await cancelGlobalTask('compression-dir-1');
    expect(backend.cancelledDirectoryId, 'dir-1');

    await cancelGlobalTask(ExtractTaskAdapter.groupId);
    expect(extract.cancelledId, ExtractTaskAdapter.groupId);

    await cancelGlobalTask(NcmDecryptTaskAdapter.groupId);
    expect(ncm.cancelledId, NcmDecryptTaskAdapter.groupId);

    await cancelGlobalTask('unknown-task');
    expect(queue.cancelledId, 'task-1');
    expect(backend.cancelledDirectoryId, 'dir-1');
  });

  test('启动拆分保持原恢复顺序且 main.dart 不超过 800 行', () {
    final mainSource = File('lib/main.dart').readAsStringSync();
    final bootstrapSource = File(
      'lib/core/feedback/task_dock_bootstrap.dart',
    ).readAsStringSync();

    expect(
      File('lib/main.dart').readAsLinesSync().length,
      lessThanOrEqualTo(800),
    );
    expect(
      mainSource.indexOf('bootstrapTaskDockBeforeUi()'),
      greaterThan(mainSource.indexOf('getIt<NodeSettingsService>().init()')),
    );
    expect(
      mainSource.indexOf('restoreTranscriptionQueue()'),
      greaterThan(mainSource.indexOf('getIt<AsrSettingsService>().init()')),
    );
    expect(
      bootstrapSource.indexOf('TaskCenter>().restore()'),
      lessThan(bootstrapSource.indexOf('TranscriptionTaskAdapter>')),
    );
    expect(
      bootstrapSource.indexOf('TranscriptionTaskAdapter>'),
      lessThan(bootstrapSource.indexOf('CompressionTaskAdapter>')),
    );
    expect(
      bootstrapSource.indexOf('CompressionTaskAdapter>'),
      lessThan(bootstrapSource.indexOf('MangaDownloadTaskAdapter>')),
    );
  });
}
