import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('未结束任务持久化并在新队列恢复为排队', () async {
    SharedPreferences.setMockInitialValues({});
    final first = TranscriptionTaskQueue(autoStart: false);
    final task = first.enqueueSubtitle(
      mediaFilePath: '/tmp/demo.mp4',
      language: 'zh',
      displayName: '演示视频',
    );
    await first.flushPersistence();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('transcription_task_queue_v1'), contains(task.id));

    final restored = TranscriptionTaskQueue(autoStart: false);
    await restored.restore();
    expect(restored.tasks.length, 1);
    expect(restored.tasks.single.id, task.id);
    expect(restored.tasks.single.displayName, '演示视频');
    expect(restored.tasks.single.kind, SpeechJobKind.subtitle);
    expect(restored.tasks.single.state.value, TranscriptionTaskState.queued);
    expect(restored.hasActiveTasks, isTrue);

    restored.cancel(task.id);
    await restored.flushPersistence();
    expect(prefs.getString('transcription_task_queue_v1'), '[]');
  });

  test('远程节点字幕任务持久化 nodeId 并在恢复后保留', () async {
    SharedPreferences.setMockInitialValues({});
    final first = TranscriptionTaskQueue(autoStart: false);
    final task = first.enqueueSubtitle(
      mediaFilePath: '/volume/demo.mp3',
      language: 'ko',
      displayName: '远程音频',
      nodeId: 'node-remote-1',
    );
    expect(task.isRemoteNode, isTrue);
    await first.flushPersistence();

    final restored = TranscriptionTaskQueue(autoStart: false);
    await restored.restore();
    expect(restored.tasks.length, 1);
    expect(restored.tasks.single.id, task.id);
    expect(restored.tasks.single.nodeId, 'node-remote-1');
    expect(restored.tasks.single.isRemoteNode, isTrue);
    expect(restored.tasks.single.language, 'ko');
  });

  test('损坏的队列持久化数据被忽略且不阻塞启动', () async {
    SharedPreferences.setMockInitialValues({
      'transcription_task_queue_v1': '{broken json',
    });
    final queue = TranscriptionTaskQueue(autoStart: false);
    await queue.restore();
    expect(queue.tasks, isEmpty);
    expect(queue.hasActiveTasks, isFalse);
  });
}
