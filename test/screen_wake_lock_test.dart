import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/screen_wake_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('屏幕常亮由所有持有方共享，全部释放后才恢复自动锁屏', () async {
    final states = <bool>[];
    final lock = ScreenWakeLock(
      setEnabled: (enabled) async {
        states.add(enabled);
      },
    );
    final reader = ScreenWakeLockToken(lock);
    final video = ScreenWakeLockToken(lock);

    await reader.acquire();
    await video.acquire();
    await reader.release();
    expect(states, [true], reason: '视频仍在持有常亮时，阅读器退出不能直接关闭');

    await video.release();
    expect(states, [true, false]);
  });

  test('开启尚未完成时释放，关闭必须排在开启之后', () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    final states = <bool>[];
    final lock = ScreenWakeLock(
      setEnabled: (enabled) async {
        if (enabled) {
          started.complete();
          await gate.future;
        }
        states.add(enabled);
      },
    );
    final token = ScreenWakeLockToken(lock);

    final acquiring = token.acquire();
    await started.future;
    final releasing = token.release();
    gate.complete();
    await Future.wait([acquiring, releasing]);

    expect(states, [true, false]);
  });

  testWidgets('阅读器挂载期间保持常亮，销毁页面时释放', (tester) async {
    final states = <bool>[];
    final lock = ScreenWakeLock(
      setEnabled: (enabled) async {
        states.add(enabled);
      },
    );

    await tester.pumpWidget(
      ScreenWakeLockScope(lock: lock, child: const SizedBox.expand()),
    );
    expect(states, [true]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(states, [true, false]);
  });
}
