import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/node_feedback.dart';

void main() {
  late FeedbackCenter feedback;

  setUp(() async {
    feedback = FeedbackCenter();
    FeedbackStore.overrideForTest(feedback);
    await GetIt.instance.reset();
  });

  tearDown(() {
    FeedbackStore.overrideForTest(null);
    feedback.dispose();
  });

  test('节点断线显示常驻警告，知道了可关闭，恢复后自动清理', () async {
    NodeFeedback.showUnavailable(nodeId: 'n1', nodeName: '书房节点');

    final message = feedback.messages.single;
    expect(message.title, '书房节点 连接中断');
    expect(message.tone, FeedbackTone.warning);
    expect(message.duration, isNull);
    expect(message.actions.single.label, '知道了');

    await message.actions.single.onPressed?.call();
    expect(feedback.messages, isEmpty);

    NodeFeedback.showUnavailable(nodeId: 'n1', nodeName: '书房节点');
    expect(feedback.messages, hasLength(1));
    NodeFeedback.clearUnavailable('n1');
    expect(feedback.messages, isEmpty);
  });

  test('不同节点的离线消息互不覆盖', () {
    NodeFeedback.showUnavailable(nodeId: 'n1', nodeName: '书房节点');
    NodeFeedback.showUnavailable(nodeId: 'n2', nodeName: '客厅节点');

    expect(feedback.messages.map((message) => message.title), [
      '书房节点 连接中断',
      '客厅节点 连接中断',
    ]);

    NodeFeedback.clearUnavailable('n1');
    expect(feedback.messages.single.title, '客厅节点 连接中断');
  });
}
