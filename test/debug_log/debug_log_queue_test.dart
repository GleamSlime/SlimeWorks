import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/debug_log/debug_log_models.dart';
import 'package:slime_works/core/services/debug_log/debug_log_queue.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';

DebugLogEvent event(String message) => DebugLogEvent(
  timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
  level: DebugLogLevel.info,
  category: 'test',
  message: message,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('开关默认关闭，设备 ID 稳定且可持久化', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = DebugLogSettings();
    await settings.init();
    expect(settings.enabled, isFalse);
    expect(settings.deviceId, startsWith('dev_'));
    final firstId = settings.deviceId;

    await settings.setEnabled(true);
    final restored = DebugLogSettings();
    await restored.init();
    expect(restored.enabled, isTrue);
    expect(restored.deviceId, firstId);
  });

  test('队列有界，超出容量丢弃最旧事件', () async {
    final queue = DebugLogQueue(
      sender: (_) async => true,
      maxEvents: 3,
      batchSize: 100,
    );
    queue.add(event('1'));
    queue.add(event('2'));
    queue.add(event('3'));
    queue.add(event('4'));
    expect(queue.pendingCount, 3);
    expect(queue.droppedEvents, 1);
    await queue.dispose(flushRemaining: false);
  });

  test('发送成功计数，失败退避且不抛异常', () async {
    var calls = 0;
    final queue = DebugLogQueue(
      sender: (batch) async {
        calls++;
        return false;
      },
      batchSize: 2,
      backoffBase: const Duration(minutes: 1),
    );
    queue.add(event('a'));
    await queue.flush();
    expect(calls, 1);
    expect(queue.consecutiveFailures, 1);
    expect(queue.pendingCount, 1);

    await queue.flush();
    expect(calls, 1, reason: '退避窗口内不能重试风暴');
    expect(queue.lastError, isEmpty);
    await queue.flush(force: true);
    expect(calls, 2, reason: '关闭 debug 时允许强制冲刷一次');
    await queue.dispose(flushRemaining: false);
  });

  test('手动发送会强制重试，并区分空队列、成功与失败', () async {
    var calls = 0;
    var accepted = true;
    final queue = DebugLogQueue(
      sender: (batch) async {
        calls++;
        return accepted;
      },
      backoffBase: const Duration(minutes: 1),
    );

    expect(await queue.flush(force: true), DebugLogFlushResult.empty);

    queue.add(event('a'));
    expect(await queue.flush(force: true), DebugLogFlushResult.sent);
    expect(queue.sentEvents, 1);

    queue.add(event('b'));
    accepted = false;
    expect(await queue.flush(force: true), DebugLogFlushResult.failed);
    expect(queue.pendingCount, 1);

    // 上一次失败设置了退避；用户再次点击“立即发送”必须允许立刻重试。
    accepted = true;
    expect(await queue.flush(force: true), DebugLogFlushResult.sent);
    expect(calls, 3);
    expect(queue.pendingCount, 0);
    await queue.dispose(flushRemaining: false);
  });

  test('发送成功后仍保留有界本机历史供离线查看', () async {
    final queue = DebugLogQueue(
      sender: (_) async => true,
      maxEvents: 2,
      maxHistoryEvents: 3,
      batchSize: 10,
    );
    queue.add(event('1'));
    queue.add(event('2'));
    queue.add(event('3'));
    queue.add(event('4'));
    expect(queue.pendingCount, 2);
    expect(queue.localHistory.map((e) => e.message), <String>['2', '3', '4']);
    expect(await queue.flush(force: true), DebugLogFlushResult.sent);
    expect(queue.pendingCount, 0);
    expect(queue.localHistory.map((e) => e.message), <String>['2', '3', '4']);
    await queue.dispose(flushRemaining: false);
  });

  test('批次按大小切分', () async {
    final batches = <int>[];
    final queue = DebugLogQueue(
      sender: (batch) async {
        batches.add(batch.length);
        return true;
      },
      batchSize: 2,
    );
    queue.add(event('a'));
    queue.add(event('b'));
    await Future<void>.delayed(Duration.zero);
    await queue.flush();
    expect(batches, contains(2));
    expect(queue.pendingCount, 0);
    await queue.dispose(flushRemaining: false);
  });
}
