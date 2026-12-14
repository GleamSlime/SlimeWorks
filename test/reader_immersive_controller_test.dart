import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/reader_immersive_controller.dart';

void main() {
  test('空闲 30 秒后进入沉浸，29 秒时仍保持显示', () {
    fakeAsync((async) {
      var entered = 0;
      final controller = ReaderImmersiveController(onEnter: () => entered++);
      addTearDown(controller.dispose);

      controller.scheduleIdle();
      async.elapse(const Duration(seconds: 29));
      expect(entered, 0);
      async.elapse(const Duration(seconds: 1));
      expect(entered, 1);
    });
  });

  test('文字选择或面板打开时不计时，结束后重新空闲 30 秒', () {
    fakeAsync((async) {
      var entered = 0;
      final controller = ReaderImmersiveController(onEnter: () => entered++);
      addTearDown(controller.dispose);

      controller.setSelectionActive(true);
      controller.scheduleIdle();
      async.elapse(const Duration(seconds: 60));
      expect(entered, 0);

      controller.setSelectionActive(false);
      async.elapse(const Duration(seconds: 29));
      expect(entered, 0);
      async.elapse(const Duration(seconds: 1));
      expect(entered, 1);

      controller.setPanelOpen(true);
      controller.exit();
      async.elapse(const Duration(seconds: 60));
      expect(entered, 1);
      controller.setPanelOpen(false);
      async.elapse(const Duration(seconds: 30));
      expect(entered, 2);
    });
  });

  test('用户操作重新计时，翻页立即进入沉浸并取消旧计时', () {
    fakeAsync((async) {
      var entered = 0;
      var exited = 0;
      final controller = ReaderImmersiveController(
        onEnter: () => entered++,
        onExit: () => exited++,
      );
      addTearDown(controller.dispose);

      controller.scheduleIdle();
      async.elapse(const Duration(seconds: 20));
      controller.userActivity();
      async.elapse(const Duration(seconds: 20));
      expect(entered, 0);
      async.elapse(const Duration(seconds: 10));
      expect(entered, 1);

      controller.userActivity();
      expect(exited, 1);
      controller.pageTurned();
      expect(entered, 2);
      async.elapse(const Duration(seconds: 60));
      expect(entered, 2);
    });
  });

  test('正文错误时不自动进入沉浸', () {
    fakeAsync((async) {
      var entered = 0;
      final controller = ReaderImmersiveController(
        onEnter: () => entered++,
        canEnter: () => false,
      );
      addTearDown(controller.dispose);

      controller.scheduleIdle();
      async.elapse(const Duration(seconds: 30));
      expect(entered, 0);
    });
  });
}
