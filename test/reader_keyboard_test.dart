import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/reader_keyboard.dart';

KeyDownEvent _key(LogicalKeyboardKey key) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.arrowDown,
  logicalKey: key,
  timeStamp: Duration.zero,
);

void main() {
  test('翻页键统一映射到阅读导航', () {
    for (final key in const <LogicalKeyboardKey>[
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.pageUp,
    ]) {
      expect(
        readerKeyboardAction(
          _key(key),
          controlPressed: false,
          shiftPressed: false,
        ),
        ReaderKeyboardAction.previousPage,
      );
    }
    for (final key in const <LogicalKeyboardKey>[
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.pageDown,
      LogicalKeyboardKey.space,
    ]) {
      expect(
        readerKeyboardAction(
          _key(key),
          controlPressed: false,
          shiftPressed: false,
        ),
        ReaderKeyboardAction.nextPage,
      );
    }
    expect(
      readerKeyboardAction(
        _key(LogicalKeyboardKey.space),
        controlPressed: false,
        shiftPressed: true,
      ),
      ReaderKeyboardAction.previousPage,
    );
  });

  test('Home End 与搜索快捷键独立映射', () {
    expect(
      readerKeyboardAction(
        _key(LogicalKeyboardKey.home),
        controlPressed: false,
        shiftPressed: false,
      ),
      ReaderKeyboardAction.chapterStart,
    );
    expect(
      readerKeyboardAction(
        _key(LogicalKeyboardKey.end),
        controlPressed: false,
        shiftPressed: false,
      ),
      ReaderKeyboardAction.chapterEnd,
    );
    for (final key in const <LogicalKeyboardKey>[
      LogicalKeyboardKey.keyF,
      LogicalKeyboardKey.f3,
    ]) {
      expect(
        readerKeyboardAction(
          _key(key),
          controlPressed: key == LogicalKeyboardKey.keyF,
          shiftPressed: false,
        ),
        ReaderKeyboardAction.search,
      );
    }
  });

  test('Ctrl 加减号调整字号且不触发翻页', () {
    for (final (key, action)
        in const <(LogicalKeyboardKey, ReaderKeyboardAction)>[
          (LogicalKeyboardKey.equal, ReaderKeyboardAction.increaseFont),
          (LogicalKeyboardKey.numpadAdd, ReaderKeyboardAction.increaseFont),
          (LogicalKeyboardKey.minus, ReaderKeyboardAction.decreaseFont),
          (
            LogicalKeyboardKey.numpadSubtract,
            ReaderKeyboardAction.decreaseFont,
          ),
        ]) {
      expect(
        readerKeyboardAction(
          _key(key),
          controlPressed: true,
          shiftPressed: false,
        ),
        action,
      );
    }
  });

  test('文字选择时保留方向键，Esc 仍优先退出或清除状态', () {
    expect(
      readerKeyboardAction(
        _key(LogicalKeyboardKey.arrowRight),
        controlPressed: false,
        shiftPressed: false,
        selectionActive: true,
      ),
      ReaderKeyboardAction.none,
    );
    expect(
      readerKeyboardAction(
        _key(LogicalKeyboardKey.escape),
        controlPressed: false,
        shiftPressed: false,
        selectionActive: true,
      ),
      ReaderKeyboardAction.escape,
    );
  });

  test('按键抬起与重复事件不重复翻页', () {
    final down = _key(LogicalKeyboardKey.arrowRight);
    expect(
      readerKeyboardAction(
        KeyUpEvent(
          physicalKey: down.physicalKey,
          logicalKey: down.logicalKey,
          timeStamp: Duration.zero,
        ),
        controlPressed: false,
        shiftPressed: false,
      ),
      ReaderKeyboardAction.none,
    );
    expect(
      readerKeyboardAction(
        KeyRepeatEvent(
          physicalKey: down.physicalKey,
          logicalKey: down.logicalKey,
          timeStamp: Duration.zero,
        ),
        controlPressed: false,
        shiftPressed: false,
      ),
      ReaderKeyboardAction.none,
    );
  });
}
