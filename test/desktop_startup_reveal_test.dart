import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/components/window/desktop_startup_reveal.dart';

void main() {
  group('桌面启动窗口显示', () {
    test('窗口位置和首帧都完成后才显示', () async {
      final events = <String>[];
      final reveal = DesktopStartupReveal(
        placementReady: Future<void>.delayed(
          const Duration(milliseconds: 10),
          () => events.add('placed'),
        ),
        firstFrameReady: () async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          events.add('frame');
        },
        showWindow: () async => events.add('shown'),
      );

      await reveal.showWhenReady();

      expect(events, <String>['placed', 'frame', 'shown']);
    });

    test('窗口恢复失败不阻塞首帧后的显示', () async {
      var shown = false;
      final reveal = DesktopStartupReveal(
        placementReady: Future<void>.error(StateError('prefs failed')),
        firstFrameReady: () async {},
        showWindow: () async => shown = true,
        placementTimeout: const Duration(milliseconds: 20),
      );

      await reveal.showWhenReady();

      expect(shown, isTrue);
    });

    test('首帧等待超时后兜底显示，避免窗口永久隐藏', () async {
      var shown = false;
      final reveal = DesktopStartupReveal(
        placementReady: Future<void>.value(),
        firstFrameReady: () => Completer<void>().future,
        showWindow: () async => shown = true,
        firstFrameTimeout: const Duration(milliseconds: 20),
      );

      await reveal.showWhenReady();

      expect(shown, isTrue);
    });

    test('重复调用只执行一次显示', () async {
      var showCount = 0;
      final reveal = DesktopStartupReveal(
        placementReady: Future<void>.value(),
        firstFrameReady: () async {},
        showWindow: () async => showCount++,
      );

      await Future.wait<void>([reveal.showWhenReady(), reveal.showWhenReady()]);

      expect(showCount, 1);
    });
  });
}
