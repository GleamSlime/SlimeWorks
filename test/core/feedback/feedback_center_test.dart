import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';

void main() {
  late FeedbackCenter center;

  setUp(() {
    // 本文件包含真实超时测试；其他页面测试由全局配置关闭自动计时。
    center = FeedbackCenter(autoDismissEnabled: true);
    FeedbackStore.overrideForTest(center);
  });

  tearDown(() {
    FeedbackStore.overrideForTest(null);
    center.dispose();
  });

  group('旧 showSnack 标题适配', () {
    test('按结果语义映射，部分成功不使用成功色', () {
      AppFeedback.legacyTitle('错误', '保存失败');
      expect(center.toasts.single.tone, FeedbackTone.error);
      center.dismissToast(center.toasts.single.id);

      AppFeedback.legacyTitle('失败', '保存失败');
      expect(center.toasts.single.tone, FeedbackTone.error);
      center.dismissToast(center.toasts.single.id);

      AppFeedback.legacyTitle('成功', '已保存');
      expect(center.toasts.single.tone, FeedbackTone.success);
      center.dismissToast(center.toasts.single.id);

      AppFeedback.legacyTitle('识别失败', '引擎不可用');
      expect(center.toasts.single.tone, FeedbackTone.error);
      center.dismissToast(center.toasts.single.id);

      AppFeedback.legacyTitle('部分成功', '2 项失败');
      expect(center.toasts.single.tone, FeedbackTone.warning);
      center.dismissToast(center.toasts.single.id);

      AppFeedback.legacyTitle('提示', '没有新内容');
      expect(center.toasts.single.tone, FeedbackTone.info);
    });
  });

  group('通知隐私', () {
    test('Toast 与历史隐藏地址、个人路径和常见凭据', () {
      AppFeedback.error(
        '请求失败 https://node.example.com/api?token=secret-value',
        body: '读取 /Users/example/Media/a.mkv 失败；/Volumes/Data/b.mp4',
        key: 'privacy',
      );

      final toast = center.toasts.single;
      final history = center.history.single;
      final allText =
          '${toast.title} ${toast.body} ${history.title} ${history.body}';
      expect(allText, isNot(contains('node.example.com')));
      expect(allText, isNot(contains('secret-value')));
      expect(allText, isNot(contains('/Users/example')));
      expect(allText, isNot(contains('/Volumes/Data')));
      expect(allText, contains('[地址已隐藏]'));
      expect(allText, contains('[路径已隐藏]'));
      center.dismissToast(toast.id);
    });

    test('授权头、驼峰字段和中文口令不会进入 Toast 或历史', () {
      const secrets = [
        'bearer-fake-token-123',
        'standalone-fake-token-456',
        'api-key-fake-789',
        'client-secret-fake-000',
        'chinese-password-fake-111',
        'chinese-token-fake-222',
      ];
      AppFeedback.error(
        '请求失败',
        body:
            'Authorization: Bearer ${secrets[0]}\n'
            'X-Auth: Bearer ${secrets[1]}\n'
            'apiKey=${secrets[2]}\n'
            'client_secret: ${secrets[3]}\n'
            '口令：${secrets[4]}\n'
            '令牌: ${secrets[5]}',
        key: 'credentials',
      );

      final toast = center.toasts.single;
      final history = center.history.single;
      final allText =
          '${toast.title} ${toast.body} ${history.title} ${history.body}';
      for (final secret in secrets) {
        expect(allText, isNot(contains(secret)));
      }
      expect(allText, contains('Authorization=***'));
      expect(allText, contains('Bearer ***'));
      center.dismissToast(toast.id);
    });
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
