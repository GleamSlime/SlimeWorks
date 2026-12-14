import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';

void main() {
  group('ReaderCurlGesture', () {
    test('左拖显示下一页，右拖显示上一页，进度随水平距离增加', () {
      final forward = ReaderCurlGesture();
      forward.down(const Offset(360, 400));
      expect(
        forward.move(
          const Offset(200, 402),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        ),
        isTrue,
      );
      expect(forward.direction, ReaderCurlDirection.forward);
      expect(forward.progress, closeTo(160 / 328, 0.001));

      final backward = ReaderCurlGesture();
      backward.down(const Offset(40, 400));
      expect(
        backward.move(
          const Offset(204, 398),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        ),
        isTrue,
      );
      expect(backward.direction, ReaderCurlDirection.backward);
      expect(backward.progress, closeTo(164 / 328, 0.001));
    });

    test('水平意图不明确或主要是纵向滚动时不接管', () {
      final gesture = ReaderCurlGesture();
      gesture.down(const Offset(200, 300));
      expect(
        gesture.move(
          const Offset(196, 360),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        ),
        isFalse,
      );
      expect(gesture.active, isFalse);
    });

    test('没有下一页或上一页时不接管对应方向', () {
      final gesture = ReaderCurlGesture();
      gesture.down(const Offset(360, 300));
      expect(
        gesture.move(
          const Offset(200, 300),
          width: 400,
          canTurnForward: false,
          canTurnBackward: true,
        ),
        isFalse,
      );
      expect(gesture.active, isFalse);

      gesture.reset();
      gesture.down(const Offset(40, 300));
      expect(
        gesture.move(
          const Offset(200, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: false,
        ),
        isFalse,
      );
    });

    test('拖过三分之一后慢速松手也翻页', () {
      final gesture = ReaderCurlGesture()
        ..down(const Offset(360, 300))
        ..move(
          const Offset(220, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        );
      expect(gesture.progress, greaterThan(1 / 3));
      expect(gesture.shouldCommit(velocityX: 0), isTrue);
    });

    test('短拖慢速松手回弹', () {
      final gesture = ReaderCurlGesture()
        ..down(const Offset(360, 300))
        ..move(
          const Offset(330, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        );
      expect(gesture.shouldCommit(velocityX: 0), isFalse);
    });

    test('未拖过阈值但快速向翻页方向甩动时提交', () {
      final gesture = ReaderCurlGesture()
        ..down(const Offset(360, 300))
        ..move(
          const Offset(330, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        );
      expect(gesture.shouldCommit(velocityX: -900), isTrue);
    });

    test('快速向反方向甩动时取消，即使拖动距离较长', () {
      final gesture = ReaderCurlGesture()
        ..down(const Offset(360, 300))
        ..move(
          const Offset(180, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        );
      expect(gesture.shouldCommit(velocityX: 900), isFalse);
    });

    test('进度限制在 0 到 1，取消后状态清空', () {
      final gesture = ReaderCurlGesture()
        ..down(const Offset(360, 300))
        ..move(
          const Offset(-200, 300),
          width: 400,
          canTurnForward: true,
          canTurnBackward: true,
        );
      expect(gesture.progress, 1);
      gesture.reset();
      expect(gesture.active, isFalse);
      expect(gesture.progress, 0);
      expect(gesture.direction, isNull);
    });
  });
}
