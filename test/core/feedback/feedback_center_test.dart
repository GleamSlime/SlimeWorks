import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';

void main() {
  late FeedbackCenter center;

  setUp(() {
    center = FeedbackCenter();
  });

  tearDown(() {
    center.dispose();
  });

  group('Toast 队列', () {
    test('相同 dedupeKey 原位合并并增加重复次数', () {
      center.showToast(
        const FeedbackToast(
          key: 'save',
          tone: FeedbackTone.success,
          title: '已保存',
        ),
      );
      center.showToast(
        const FeedbackToast(
          key: 'save',
          tone: FeedbackTone.success,
          title: '已保存',
        ),
      );

      expect(center.toasts.length, 1);
      expect(center.toasts.single.repeatCount, 2);
      expect(center.history.length, 1);
    });

    test('最多三条活动 Toast，其余只进入历史', () {
      for (var i = 0; i < 5; i++) {
        center.showToast(
          FeedbackToast(
            key: 'toast-$i',
            title: '提示 $i',
            duration: const Duration(seconds: 30),
          ),
        );
      }

      expect(center.toasts.length, 3);
      expect(center.toasts.first.title, '提示 4');
      expect(center.history.length, 5);
      expect(center.foldedToastCount, 2);
    });

    test('普通超时后移除，手动关闭同时取消定时器', () async {
      center.showToast(
        const FeedbackToast(
          key: 'short',
          title: '短暂提示',
          duration: Duration(milliseconds: 50),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(center.toasts, isEmpty);

      center.showToast(
        const FeedbackToast(
          key: 'manual',
          title: '手动关闭',
          duration: Duration(seconds: 30),
        ),
      );
      final id = center.toasts.single.id;
      center.dismissToast(id);
      expect(center.toasts, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(center.toasts, isEmpty);
    });

    test('模态打开时暂存，全部关闭后恢复且不丢历史', () {
      center.showToast(const FeedbackToast(key: 'before', title: 'Before'));
      center.setModalOpen(true);
      center.showToast(const FeedbackToast(key: 'during', title: 'During'));

      expect(center.toasts, isEmpty);
      expect(center.pendingToastCount, 2);
      expect(center.history.length, 2);

      center.setModalOpen(false);
      expect(center.pendingToastCount, 0);
      expect(center.toasts.map((item) => item.title), ['During', 'Before']);
    });
  });

  test('局部 Toast 独立计时，且不会因全局模态打开被暂存', () async {
    final owner = Object();
    center.showToast(
      FeedbackToast(
        title: '局部保存成功',
        scope: FeedbackScope.local,
        localOwner: owner,
        duration: const Duration(milliseconds: 30),
      ),
    );
    center.setModalOpen(true);
    expect(center.toastsForOwner(owner), hasLength(1));
    expect(center.pendingToastCount, 0);

    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(center.toastsForOwner(owner), isEmpty);
    center.setModalOpen(false);
  });

  group('全局 Message', () {
    test('同 key 原位更新，最多两条，其余进入历史', () {
      center.showMessage(
        const FeedbackMessage(
          key: 'node',
          tone: FeedbackTone.error,
          title: '节点断开',
        ),
      );
      center.showMessage(
        const FeedbackMessage(
          key: 'node',
          tone: FeedbackTone.warning,
          title: '正在重连',
        ),
      );
      expect(center.messages.length, 1);
      expect(center.messages.single.title, '正在重连');

      center.showMessage(const FeedbackMessage(key: 'm2', title: 'M2'));
      center.showMessage(const FeedbackMessage(key: 'm3', title: 'M3'));

      expect(center.messages.length, 2);
      expect(center.foldedMessageCount, 1);
      expect(center.history.where((item) => item.title == '正在重连'), isNotEmpty);
    });

    test('常驻 Message 不自动消失，duration 大于零时到期关闭', () async {
      center.showMessage(const FeedbackMessage(key: 'sticky', title: '权限不足'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(center.messages.single.title, '权限不足');

      center.showMessage(
        const FeedbackMessage(
          key: 'saved',
          title: '已保存',
          duration: Duration(milliseconds: 20),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(center.messages.any((item) => item.key == 'saved'), isFalse);
    });

    test('clearMessage 只关闭指定 key，不影响其他消息', () {
      center.showMessage(const FeedbackMessage(key: 'a', title: 'A'));
      center.showMessage(const FeedbackMessage(key: 'b', title: 'B'));
      center.clearMessage('a');
      expect(center.messages.map((item) => item.key), ['b']);
    });
  });

  test('通知历史最多保留 30 条且未读数可清零', () {
    for (var i = 0; i < 35; i++) {
      center.showToast(
        FeedbackToast(
          key: 'history-$i',
          title: '历史 $i',
          duration: const Duration(seconds: 30),
        ),
      );
    }
    expect(center.history.length, 30);
    expect(center.unreadCount, 30);
    center.markAllRead();
    expect(center.unreadCount, 0);

    center.showToast(
      const FeedbackToast(
        key: 'after-read',
        title: '新通知',
        duration: Duration(seconds: 30),
      ),
    );
    expect(center.unreadCount, 1);

    center.markAllRead();
    for (var i = 0; i < 35; i++) {
      center.showToast(
        FeedbackToast(
          key: 'next-$i',
          title: '后续 $i',
          duration: const Duration(seconds: 30),
        ),
      );
    }
    expect(center.unreadCount, 30);

    center.clearHistory();
    expect(center.history, isEmpty);
  });
}
