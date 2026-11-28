import 'package:flutter/services.dart';

enum ReaderKeyboardAction {
  previousPage,
  nextPage,
  chapterStart,
  chapterEnd,
  search,
  increaseFont,
  decreaseFont,
  escape,
  none,
}

ReaderKeyboardAction readerKeyboardAction(
  KeyEvent event, {
  required bool controlPressed,
  required bool shiftPressed,
  bool selectionActive = false,
}) {
  if (event is! KeyDownEvent) return ReaderKeyboardAction.none;

  if (controlPressed) {
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      return ReaderKeyboardAction.search;
    }
    if (event.logicalKey == LogicalKeyboardKey.equal ||
        event.logicalKey == LogicalKeyboardKey.numpadAdd) {
      return ReaderKeyboardAction.increaseFont;
    }
    if (event.logicalKey == LogicalKeyboardKey.minus ||
        event.logicalKey == LogicalKeyboardKey.numpadSubtract) {
      return ReaderKeyboardAction.decreaseFont;
    }
    return ReaderKeyboardAction.none;
  }

  if (event.logicalKey == LogicalKeyboardKey.escape) {
    return ReaderKeyboardAction.escape;
  }
  if (event.logicalKey == LogicalKeyboardKey.f3) {
    return ReaderKeyboardAction.search;
  }
  if (selectionActive) return ReaderKeyboardAction.none;

  switch (event.logicalKey) {
    case LogicalKeyboardKey.arrowUp:
    case LogicalKeyboardKey.arrowLeft:
    case LogicalKeyboardKey.pageUp:
      return ReaderKeyboardAction.previousPage;
    case LogicalKeyboardKey.arrowDown:
    case LogicalKeyboardKey.arrowRight:
    case LogicalKeyboardKey.pageDown:
      return ReaderKeyboardAction.nextPage;
    case LogicalKeyboardKey.space:
      return shiftPressed
          ? ReaderKeyboardAction.previousPage
          : ReaderKeyboardAction.nextPage;
    case LogicalKeyboardKey.home:
      return ReaderKeyboardAction.chapterStart;
    case LogicalKeyboardKey.end:
      return ReaderKeyboardAction.chapterEnd;
    default:
      return ReaderKeyboardAction.none;
  }
}
