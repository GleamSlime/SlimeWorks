import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/transcription_task_adapter.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';

class _FakeQueue extends TranscriptionTaskQueue {
  String? cancelledId;

  @override
  void cancel(String taskId) {
    cancelledId = taskId;
  }
}

void main() {
  test('语音队列快照映射为任务组，取消使用原任务 ID', () {
    final queue = _FakeQueue();
    final feedback = FeedbackCenter();
    final center = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(hours: 1),
    );
    final adapter = TranscriptionTaskAdapter(queue: queue, center: center);
    addTearDown(adapter.dispose);
    addTearDown(center.dispose);
    addTearDown(feedback.dispose);

    final task = TranscriptionTask(
      id: 'task-1',
      audioFilePath: '/private/media/a.m4a',
      displayName: 'A',
      kind: SpeechJobKind.subtitle,
    );
    queue.tasks.add(task);
    task.state.value = TranscriptionTaskState.queued;

    final group = center.visibleTasks.single;
    expect(group.id, 'transcription-task-1');
    expect(group.status, AppTaskStatus.queued);
    expect(group.detail, '等待执行 · 字幕识别');
    expect(group.detail, isNot(contains('/private')));

    adapter.cancel(group.id);
    expect(queue.cancelledId, 'task-1');
  });
}
