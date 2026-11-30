import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';

import 'helpers/page_golden.dart';

const _phoneSize = Size(390, 844);
const _desktopSize = Size(1440, 900);
const _testPixel =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

String _longChapter(String prefix) {
  final buffer = StringBuffer();
  for (var i = 0; i < 80; i++) {
    buffer.writeln('$prefix${i + 1}。山间的风把整片竹林都吹得沙沙作响，这是很久以前的故事了。');
  }
  return buffer.toString();
}

String _overflowingImageChapter({int pageCount = 12}) {
  return List.generate(pageCount, (page) {
    final text = List.filled(180, '第${page + 1}页图文').join();
    return '<p>$text<img src="$_testPixel" height="80"/></p>';
  }).join();
}

String _singleOverflowingImageChapter() {
  final text = List.filled(180, '单页图文').join();
  return '<div>$text<img src="$_testPixel" height="320"/></div>';
}

Future<void> _selectWithKeyboard(
  WidgetTester tester,
  EditableTextState editable,
  int start,
  int length,
) async {
  editable.widget.controller.selection = TextSelection.collapsed(offset: start);
  await tester.pump();
  editable.widget.focusNode.requestFocus();
  await tester.pump();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  for (var i = 0; i < length; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
  }
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

String _readerText(WidgetTester tester) => tester
    .widget<SelectableText>(find.byType(SelectableText).first)
    .textSpan!
    .toPlainText();

int _totalPages(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.byKey(const ValueKey<String>('reader-page-indicator')),
  );
  final match = RegExp(r'\d+/(\d+)').firstMatch(text.data!);
  return int.parse(match!.group(1)!);
}

int _currentPage(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.byKey(const ValueKey<String>('reader-page-indicator')),
  );
  final match = RegExp(r'(\d+)/\d+').firstMatch(text.data!);
  return int.parse(match!.group(1)!);
}

ScrollController _imagePageController(WidgetTester tester, int page) {
  final scrollView = tester.widget<SingleChildScrollView>(
    find
        .descendant(
          of: find.byKey(ValueKey<String>('remote-reader-image-page-$page')),
          matching: find.byType(SingleChildScrollView),
        )
        .first,
  );
  return scrollView.controller!;
}

double _scrollFraction(ScrollController controller) {
  final position = controller.position;
  if (position.maxScrollExtent <= 0) return 0;
  return position.pixels / position.maxScrollExtent;
}

Offset _editableTextPoint(WidgetTester tester, int offset) {
  final editable = tester.state<EditableTextState>(
    find.byType(EditableText).first,
  );
  return editable.renderEditable.localToGlobal(
    editable.renderEditable
            .getLocalRectForCaret(TextPosition(offset: offset))
            .center +
        const Offset(1, 0),
  );
}

Offset _paragraphTextPoint(WidgetTester tester, String paragraph, int offset) {
  for (final render in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    final text = render.text.toPlainText();
    final start = text.indexOf(paragraph);
    if (start < 0) continue;
    final position = TextPosition(offset: start + offset);
    final point =
        render.getOffsetForCaret(position, Rect.zero) +
        Offset(1, render.getFullHeightForCaret(position) / 2);
    return render.localToGlobal(point);
  }
  throw StateError('未找到正文段落：$paragraph');
}

Future<void> _selectWithPointer(
  WidgetTester tester,
  Offset start, {
  required bool mouse,
  bool longPress = false,
  Offset? end,
}) async {
  final gesture = await tester.startGesture(
    start,
    kind: mouse ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
    buttons: kPrimaryButton,
  );
  if (longPress) {
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
  }
  await gesture.moveBy(end ?? const Offset(40, 0));
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

Future<_StubNodeSettingsService> _mountReader(
  WidgetTester tester, {
  double progress = 0,
  String firstChapter = '',
  String secondChapter = '第二章正文很短。',
  bool failFavorite = false,
  bool resetPreferences = true,
  bool dark = false,
  Size size = _phoneSize,
  Future<void> Function()? onFavoriteChanged,
}) async {
  if (resetPreferences) {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  }
  await getIt.reset();
  final service = _StubNodeSettingsService(
    firstChapter: firstChapter.isEmpty ? _longChapter('甲') : firstChapter,
    secondChapter: secondChapter,
    failFavorite: failFavorite,
  );
  getIt.registerSingleton<NodeSettingsService>(service);

  final metadata = NovelMetadata(
    id: 'remote:node-1:raw-book',
    title: '分页测试书',
    filePath: '/books/test.txt',
    format: NovelFormat.txt,
    fileSize: BigInt.from(1024),
    modifiedAt: 0,
    addedAt: 0,
    progress: progress,
    isFavorite: false,
    tags: const <String>[],
  );
  await pumpAppPage(
    tester,
    RemoteNovelReaderPage(
      metadata: metadata,
      nodeId: 'node-1',
      nodeName: '测试节点',
      onFavoriteChanged: onFavoriteChanged,
    ),
    size: size,
    designSize: size,
    dark: dark,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  return service;
}

Future<void> _ensureReaderChromeVisible(WidgetTester tester) async {
  final more = find.byTooltip('更多');
  final viewport = tester.getSize(find.byType(RemoteNovelReaderPage));
  if (tester.getCenter(more).dy < 0) {
    await tester.tapAt(Offset(viewport.width / 2, viewport.height * 0.45));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }
}

Future<void> _openRemoteSearch(
  WidgetTester tester, {
  bool settle = true,
}) async {
  await _ensureReaderChromeVisible(tester);
  await tester.tap(find.byTooltip('更多'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }
  await tester.tap(find.text('搜索正文'));
  if (settle) await tester.pumpAndSettle();
}

Future<void> _openRemoteCatalog(WidgetTester tester) async {
  await _ensureReaderChromeVisible(tester);
  await tester.tap(find.text('目录'));
  await tester.pumpAndSettle();
}

Future<void> _openRemoteSettings(WidgetTester tester) async {
  await _ensureReaderChromeVisible(tester);
  await tester.tap(find.text('设置'));
  await tester.pumpAndSettle();
}

Future<void> _expectSelectedChapter(WidgetTester tester, String title) async {
  await _openRemoteCatalog(tester);
  final index = title == '第二章' ? 1 : 0;
  final text = tester.widget<Text>(
    find
        .descendant(
          of: find.byKey(ValueKey<String>('reader-catalog-chapter-$index')),
          matching: find.byType(Text),
        )
        .first,
  );
  expect(text.style?.fontWeight, FontWeight.w600);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _tapReader(WidgetTester tester, double x) async {
  await tester.tapAt(Offset(x, _phoneSize.height * 0.45));
  await tester.pumpAndSettle();
}

Future<void> _readerWheel(
  WidgetTester tester,
  Offset delta, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) async {
  await tester.sendEventToBinding(
    PointerScrollEvent(
      kind: kind,
      device: 1,
      position: tester.getCenter(_readerGestures),
      scrollDelta: delta,
      timeStamp: tester.binding.clock.now().difference(DateTime(2000)),
    ),
  );
  await tester.pumpAndSettle();
}

List<Offset> _toolbarOffsets(WidgetTester tester) {
  return tester
      .widgetList<AnimatedSlide>(find.byType(AnimatedSlide))
      .map((slide) => slide.offset)
      .toList();
}

final _readerGestures = find.byKey(
  const ValueKey<String>('remote-reader-gestures'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('正文按真实排版分页，中央点击与左右手势都能翻页', (tester) async {
    await _mountReader(tester);

    expect(
      find.byKey(const ValueKey<String>('remote-reader-pages')),
      findsOneWidget,
    );
    expect(_totalPages(tester), greaterThan(1));
    final firstText = _readerText(tester);
    expect(
      tester.getSize(find.byType(SelectableText).first).width,
      greaterThan(300),
    );

    await _tapReader(tester, _phoneSize.width / 2);
    final slides = tester
        .widgetList<AnimatedSlide>(find.byType(AnimatedSlide))
        .toList();
    expect(slides.any((slide) => slide.offset.dy < 0), isTrue);
    expect(slides.any((slide) => slide.offset.dy > 0), isTrue);

    await _tapReader(tester, _phoneSize.width / 2);
    final restoredSlides = tester
        .widgetList<AnimatedSlide>(find.byType(AnimatedSlide))
        .toList();
    expect(
      restoredSlides.every((slide) => slide.offset == Offset.zero),
      isTrue,
    );

    await _tapReader(tester, _phoneSize.width * 0.9);
    expect(_currentPage(tester), 2);
    final secondText = _readerText(tester);
    expect(secondText, isNot(firstText));

    await tester.drag(_readerGestures, const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(_currentPage(tester), 3);

    await tester.drag(_readerGestures, const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(_currentPage(tester), 2);
  });

  testWidgets('600px 宽度仍保留移动端滑动翻页', (tester) async {
    await _mountReader(tester, size: const Size(600, 900));
    final initial = _currentPage(tester);

    await tester.drag(_readerGestures, const Offset(-420, 0));
    await tester.pumpAndSettle();

    expect(_currentPage(tester), initial + 1);
    expect(find.byType(AnimatedSlide), findsWidgets);
  });

  testWidgets('上下滑动不切换沉浸工具栏，也不翻页', (tester) async {
    await _mountReader(tester);
    final offsets = _toolbarOffsets(tester);
    final page = _currentPage(tester);

    await tester.drag(_readerGestures, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(_toolbarOffsets(tester), offsets);
    expect(_currentPage(tester), page);

    await tester.drag(_readerGestures, const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(_toolbarOffsets(tester), offsets);
    expect(_currentPage(tester), page);
  });

  testWidgets('沉浸工具栏切换不改变分页、当前页与正文', (tester) async {
    await _mountReader(tester);
    final totalPages = _totalPages(tester);
    final currentPage = _currentPage(tester);
    final text = _readerText(tester);

    await _tapReader(tester, _phoneSize.width / 2);
    expect(_toolbarOffsets(tester).any((offset) => offset.dy != 0), isTrue);
    expect(_totalPages(tester), totalPages);
    expect(_currentPage(tester), currentPage);
    expect(_readerText(tester), text);

    await _tapReader(tester, _phoneSize.width / 2);
    expect(_toolbarOffsets(tester), everyElement(Offset.zero));
    expect(_totalPages(tester), totalPages);
    expect(_currentPage(tester), currentPage);
  });

  testWidgets('拖动时页面跟手位移，末页继续滑动切下一章', (tester) async {
    final service = await _mountReader(tester);
    final pageView = tester.widget<PageView>(
      find.byKey(const ValueKey<String>('remote-reader-pages')),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(_readerGestures),
    );
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    final controller = pageView.controller!;
    expect(controller.page, greaterThan(0.0));
    expect(controller.page, lessThan(1.0));
    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(_currentPage(tester), 2);

    final pages = _totalPages(tester);
    for (var i = _currentPage(tester); i < pages; i++) {
      await _tapReader(tester, _phoneSize.width * 0.9);
    }
    expect(_currentPage(tester), pages);

    await tester.drag(_readerGestures, const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(service.chapterRequests.last, 1);
    await _expectSelectedChapter(tester, '第二章');
    expect(_currentPage(tester), 1);

    await tester.drag(_readerGestures, const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(service.chapterRequests.last, 0);
    await _expectSelectedChapter(tester, '第一章');
    expect(_currentPage(tester), pages);
  });

  testWidgets('首末页继续滑动会切章，进入上一章时落在末页', (tester) async {
    final service = await _mountReader(tester);
    final firstChapterPages = _totalPages(tester);

    for (
      var i = 0;
      i < firstChapterPages + 2 && service.chapterRequests.last == 0;
      i++
    ) {
      await _tapReader(tester, _phoneSize.width * 0.9);
    }

    expect(service.chapterRequests.last, 1);
    await _expectSelectedChapter(tester, '第二章');
    expect(_currentPage(tester), 1);
    expect(_totalPages(tester), 1);

    await _tapReader(tester, _phoneSize.width * 0.1);
    expect(service.chapterRequests.last, 0);
    expect(_currentPage(tester), firstChapterPages);
    expect(_totalPages(tester), firstChapterPages);
  });

  testWidgets('页码胶囊左右箭头分别翻页并可跨章往返', (tester) async {
    final service = await _mountReader(tester);
    final firstChapterPages = _totalPages(tester);
    expect(firstChapterPages, greaterThan(1));

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(_currentPage(tester), 2);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(_currentPage(tester), 1);

    for (var page = 1; page < firstChapterPages; page++) {
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(service.chapterRequests.last, 1);
    await _expectSelectedChapter(tester, '第二章');
    expect(_currentPage(tester), 1);

    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(service.chapterRequests.last, 0);
    await _expectSelectedChapter(tester, '第一章');
    expect(_currentPage(tester), firstChapterPages);
    await unmountPage(tester);
  });

  testWidgets('正文相同的相邻章节也会重置到正确的首末页', (tester) async {
    final sameChapter = _longChapter('相同');
    await _mountReader(tester, secondChapter: sameChapter);
    final pages = _totalPages(tester);

    for (var i = 1; i < pages; i++) {
      await _tapReader(tester, _phoneSize.width * 0.9);
    }
    await _tapReader(tester, _phoneSize.width * 0.9);
    await _expectSelectedChapter(tester, '第二章');
    expect(_currentPage(tester), 1);

    await _tapReader(tester, _phoneSize.width * 0.1);
    await _expectSelectedChapter(tester, '第一章');
    expect(_currentPage(tester), pages);
  });

  testWidgets('恢复章内进度并在关页时写回真实页码', (tester) async {
    final service = await _mountReader(tester, progress: 0.12);
    final pages = _totalPages(tester);
    final current = _currentPage(tester);
    expect(current, greaterThan(1));
    expect(current, lessThan(pages));

    await unmountPage(tester);
    final expected = ((current - 1) / (pages - 1)) / 2;
    expect(service.progressWrites, isNotEmpty);
    expect(service.progressWrites.last, closeTo(expected, 0.000001));
  });

  testWidgets('搜索历史与结果重开保留，悬浮导航可上下切换', (tester) async {
    final service = await _mountReader(tester);
    await _openRemoteSearch(tester);
    await tester.enterText(find.byType(TextField), '山间');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('命中一'), findsOneWidget);
    expect(find.text('命中二'), findsOneWidget);

    await tester.tap(find.text('命中一'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('reader-search-navigator')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('reader-search-position')),
          )
          .data,
      '1/2',
    );

    await tester.tap(find.byTooltip('下一个搜索结果'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('reader-search-position')),
          )
          .data,
      '2/2',
    );
    expect(_currentPage(tester), greaterThan(1));

    await _openRemoteSearch(tester);
    expect(find.text('命中一'), findsOneWidget);
    expect(find.text('命中二'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '山间'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await unmountPage(tester);
    await _mountReader(tester, resetPreferences: false);
    await _openRemoteSearch(tester);
    expect(find.widgetWithText(ActionChip, '山间'), findsOneWidget);
    expect(service.searchKeywords, isNotEmpty);
    expect(service.searchKeywords, everyElement('山间'));
  });

  testWidgets('桌面端搜索结果保留悬浮上下切换导航', (tester) async {
    await _mountReader(tester, size: _desktopSize);
    await _openRemoteSearch(tester);
    await tester.enterText(find.byType(TextField), '山间');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('命中一'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('reader-search-navigator')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('reader-search-position')),
          )
          .data,
      '1/2',
    );

    await tester.tap(find.byTooltip('下一个搜索结果'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('reader-search-position')),
          )
          .data,
      '2/2',
    );

    await tester.tap(find.byTooltip('关闭搜索结果'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('reader-search-navigator')),
      findsNothing,
    );
  });

  testWidgets('搜索请求乱序返回时，旧响应不能覆盖新结果', (tester) async {
    final service = await _mountReader(tester);
    final oldRequest = Completer<List<Map<String, dynamic>>>();
    final newRequest = Completer<List<Map<String, dynamic>>>();
    service.searchOverrides['旧词'] = oldRequest;
    service.searchOverrides['新词'] = newRequest;

    await _openRemoteSearch(tester);
    await tester.enterText(find.byType(TextField), '旧词');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '新词');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    newRequest.complete(<Map<String, dynamic>>[
      <String, dynamic>{
        'chapter_index': 0,
        'chapter_title': '第一章',
        'snippet': '新结果',
        'position': 0,
      },
    ]);
    await tester.pumpAndSettle();
    expect(find.text('新结果'), findsOneWidget);

    oldRequest.complete(<Map<String, dynamic>>[
      <String, dynamic>{
        'chapter_index': 0,
        'chapter_title': '第一章',
        'snippet': '旧结果',
        'position': 0,
      },
    ]);
    await tester.pumpAndSettle();
    expect(find.text('新结果'), findsOneWidget);
    expect(find.text('旧结果'), findsNothing);
    expect(find.widgetWithText(ActionChip, '新词'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '旧词'), findsNothing);
  });

  testWidgets('HTML 与表情章节按节点字符下标定位搜索命中', (tester) async {
    final before = List.generate(
      80,
      (i) => '<p>😀第${i + 1}段，山间的风穿过竹林。</p>',
    ).join();
    final after = List.generate(
      80,
      (i) => '<p>第${i + 81}段，远处传来脚步声。</p>',
    ).join();
    final html = '<p>$before山间目标$after</p>';
    final clean = html.replaceAll(RegExp(r'<[^>]+>', dotAll: true), '');
    final position = clean.indexOf('山间目标');
    final service = await _mountReader(tester, firstChapter: html);
    service.searchResultsOverride = <Map<String, dynamic>>[
      <String, dynamic>{
        'chapter_index': 0,
        'chapter_title': '第一章',
        'snippet': '命中目标',
        'position': position,
      },
    ];

    await _openRemoteSearch(tester);
    await tester.enterText(find.byType(TextField), '山间目标');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('命中目标'));
    await tester.pumpAndSettle();

    final pages = _totalPages(tester);
    final fraction = position / clean.runes.length;
    final expected = (fraction * (pages - 1)).round();
    expect(_currentPage(tester), inInclusiveRange(expected, expected + 1));
    expect(_currentPage(tester), greaterThan(1));
  });

  testWidgets('连续跳转搜索结果时，旧章节响应不能覆盖新章节', (tester) async {
    final service = await _mountReader(tester);
    final first = Completer<String>();
    final second = Completer<String>();
    service.chapterOverrides[0] = first;
    service.chapterOverrides[1] = second;
    service.secondResultChapter = 1;

    Future<void> pumpFrames() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> openResults() async {
      await _openRemoteSearch(tester, settle: false);
      await pumpFrames();
      await tester.enterText(find.byType(TextField), '山间');
      await tester.tap(find.text('搜索'));
      await pumpFrames();
    }

    await openResults();
    await tester.tap(find.text('命中一'));
    await pumpFrames();
    await openResults();
    await tester.tap(find.text('命中二'));
    await pumpFrames();

    second.complete('第二章正文很短。');
    await pumpFrames();
    expect(_readerText(tester), '第二章正文很短。');

    first.complete(_longChapter('旧响应'));
    await pumpFrames();
    expect(_readerText(tester), '第二章正文很短。');
    expect(service.progressWrites, <double>[0.5]);
  });

  testWidgets('远程收藏立即播放动画，成功后通知书库刷新', (tester) async {
    var refreshes = 0;
    final service = await _mountReader(
      tester,
      onFavoriteChanged: () async {
        refreshes++;
      },
    );
    expect(
      find.descendant(
        of: find.byTooltip('收藏'),
        matching: find.byType(AnimatedSwitcher),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();

    expect(service.favoriteWrites, <bool>[true]);
    expect(refreshes, 1);
    expect(find.byTooltip('取消收藏'), findsOneWidget);
  });

  testWidgets('远程收藏失败回滚图标并显示错误', (tester) async {
    final service = await _mountReader(tester, failFavorite: true);

    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();

    expect(service.favoriteWrites, <bool>[true]);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(find.textContaining('收藏操作失败'), findsOneWidget);
  });

  testWidgets('翻页立即保存进度，重新打开恢复到同一页', (tester) async {
    final service = await _mountReader(tester);
    final initial = _currentPage(tester);
    await _tapReader(tester, _phoneSize.width * 0.9);
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.progressWrites.last, greaterThan(0));
    await unmountPage(tester);
    final saved = service.progressWrites.last;

    await _mountReader(tester, progress: saved, resetPreferences: false);
    expect(_currentPage(tester), initial + 1);
  });

  testWidgets('单页章节保存章节起点，不跳到下一章', (tester) async {
    final service = await _mountReader(tester);
    await _openRemoteCatalog(tester);
    await tester.tap(find.text('第二章'));
    await tester.pumpAndSettle();
    await unmountPage(tester);

    expect(service.progressWrites.last, 0.5);
  });

  testWidgets('字号设置会重排页数，目录显示当前位置和已读章节', (tester) async {
    final service = await _mountReader(tester);
    final initialPages = _totalPages(tester);

    await _openRemoteSettings(tester);
    final sliders = tester
        .widgetList<ReaderSettingsSlider>(find.byType(ReaderSettingsSlider))
        .toList();
    sliders[0].onChanged(0.5);
    sliders[1].onChanged(1);
    await tester.pumpAndSettle();
    expect(_totalPages(tester), greaterThan(initialPages));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await _openRemoteCatalog(tester);
    expect(
      find.byKey(const ValueKey<String>('reader-catalog-position')),
      findsOneWidget,
    );
    expect(
      find.textContaining('正在阅读 · 1/${_totalPages(tester)} 页'),
      findsWidgets,
    );

    await tester.tap(find.text('第二章'));
    await tester.pumpAndSettle();
    expect(service.chapterRequests.last, 1);

    await _openRemoteCatalog(tester);
    expect(
      find.byKey(const ValueKey<String>('reader-catalog-read-0')),
      findsOneWidget,
    );
    expect(find.text('已读'), findsOneWidget);
  });

  testWidgets('远程第二页选区按全文原始偏移保存批注', (tester) async {
    final chapter = _longChapter('甲');
    final service = await _mountReader(tester, firstChapter: chapter);
    final firstPageLength = _readerText(tester).length;
    await _tapReader(tester, _phoneSize.width * 0.9);
    expect(_currentPage(tester), 2);

    final quote = _readerText(tester).substring(0, 5);
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText).first,
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 0, quote.length);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('收藏'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();

    final saved = service.annotationUpserts.single;
    expect(saved['quote'], quote);
    expect(saved['start'], chapter.indexOf(quote, firstPageLength));
    expect(saved['start'], greaterThanOrEqualTo(firstPageLength));
    expect(saved['novel_id'], 'raw-book');
    await unmountPage(tester);
  });

  testWidgets('选中正文自动显示书签、五色划线、想法和复制气泡', (tester) async {
    await _mountReader(tester);
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText).first,
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 0, 5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.byTooltip('划线颜色'), findsNWidgets(5));
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('远程桌面 TXT 鼠标拖选自动显示唯一气泡', (tester) async {
    await _mountReader(
      tester,
      firstChapter: 'Hello world!',
      size: _desktopSize,
    );

    await _selectWithPointer(
      tester,
      _editableTextPoint(tester, 6),
      end: _editableTextPoint(tester, 11) - _editableTextPoint(tester, 6),
      mouse: true,
    );

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
  });

  testWidgets('远程移动端 TXT 长按拖选不翻页且只显示一个气泡', (tester) async {
    await _mountReader(
      tester,
      firstChapter: 'Hello world!\n${_longChapter('分页')}',
    );
    final page = _currentPage(tester);

    await _selectWithPointer(
      tester,
      _editableTextPoint(tester, 6),
      end: _editableTextPoint(tester, 11) - _editableTextPoint(tester, 6),
      mouse: false,
      longPress: true,
    );

    expect(_currentPage(tester), page);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
  });

  testWidgets('远程桌面 EPUB 鼠标拖选自动显示唯一气泡', (tester) async {
    await _mountReader(
      tester,
      firstChapter: '<p>Hello <b>world</b>!</p>',
      size: _desktopSize,
    );

    await _selectWithPointer(
      tester,
      _paragraphTextPoint(tester, 'Hello world!', 6),
      end:
          _paragraphTextPoint(tester, 'Hello world!', 11) -
          _paragraphTextPoint(tester, 'Hello world!', 6),
      mouse: true,
    );

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
  });

  testWidgets('远程 EPUB 连续空格拖选保存折叠后的 UTF-16 坐标', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>Hello   world</p>',
      size: _desktopSize,
    );
    await _selectWithPointer(
      tester,
      _paragraphTextPoint(tester, 'Hello world', 6),
      end:
          _paragraphTextPoint(tester, 'Hello world', 11) -
          _paragraphTextPoint(tester, 'Hello world', 6),
      mouse: true,
    );
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts.single['quote'], 'world');
    expect(service.annotationUpserts.single['start'], 6);
    expect(service.annotationUpserts.single['end'], 11);
    await unmountPage(tester);
  });

  testWidgets('远程移动端 EPUB 长按拖选保留分页且只显示一个气泡', (tester) async {
    await _mountReader(
      tester,
      firstChapter: '<p>Hello world!</p><p>${_longChapter('EPUB')}</p>',
    );
    final page = _currentPage(tester);
    expect(_totalPages(tester), greaterThan(1));

    await _selectWithPointer(
      tester,
      _editableTextPoint(tester, 6),
      end: _editableTextPoint(tester, 11) - _editableTextPoint(tester, 6),
      mouse: false,
      longPress: true,
    );

    expect(_currentPage(tester), page);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
  });

  testWidgets('远程移动端多段 HTML 批注坐标与桌面可见文本一致', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>abc</p><p>def</p><p>${_longChapter('段落')}</p>',
    );
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText).first,
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 3, 3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('划线'));
    await tester.pumpAndSettle();

    expect(service.annotationUpserts.single['quote'], 'def');
    expect(service.annotationUpserts.single['start'], 3);
    expect(service.annotationUpserts.single['end'], 6);
    await unmountPage(tester);
  });

  testWidgets('远程移动端含图 EPUB 按真实页布局分页', (tester) async {
    await _mountReader(
      tester,
      firstChapter:
          '${List.generate(40, (index) => '<p>远程图文${index + 1}，分页内容足够长。</p>').join()}'
          '<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="/>',
    );

    expect(_totalPages(tester), greaterThan(1));
    expect(_currentPage(tester), 1);
    expect(
      find.byKey(const ValueKey<String>('remote-reader-pages')),
      findsOneWidget,
    );
    await unmountPage(tester);
  });

  testWidgets('远程移动端含图 EPUB 各页独立滚动且重排保留比例', (tester) async {
    await _mountReader(tester, firstChapter: _overflowingImageChapter());
    expect(_totalPages(tester), greaterThan(1));

    final firstController = _imagePageController(tester, 0);
    expect(firstController.position.maxScrollExtent, greaterThan(0));
    firstController.jumpTo(firstController.position.maxScrollExtent * 0.35);
    await tester.pumpAndSettle();
    expect(_scrollFraction(firstController), closeTo(0.35, 0.01));

    await _tapReader(tester, _phoneSize.width * 0.9);
    expect(_currentPage(tester), 2);
    final secondController = _imagePageController(tester, 1);
    expect(secondController, isNot(same(firstController)));
    expect(secondController.position.pixels, 0);
    secondController.jumpTo(secondController.position.maxScrollExtent * 0.6);
    await tester.pumpAndSettle();

    await _tapReader(tester, _phoneSize.width * 0.1);
    expect(_currentPage(tester), 1);
    expect(_imagePageController(tester, 0), same(firstController));
    expect(_scrollFraction(firstController), closeTo(0.35, 0.01));

    await _openRemoteSettings(tester);
    final sliders = tester
        .widgetList<ReaderSettingsSlider>(find.byType(ReaderSettingsSlider))
        .toList();
    sliders[0].onChanged(0.5);
    sliders[1].onChanged(1);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(_currentPage(tester), 1);
    expect(
      _scrollFraction(_imagePageController(tester, 0)),
      closeTo(0.35, 0.03),
    );
    await unmountPage(tester);
  });

  testWidgets('远程移动端单页含图 EPUB 保存并恢复章内滚动', (tester) async {
    final chapter = _singleOverflowingImageChapter();
    final service = await _mountReader(tester, firstChapter: chapter);
    expect(_totalPages(tester), 1);

    final controller = _imagePageController(tester, 0);
    expect(controller.position.maxScrollExtent, greaterThan(0));
    controller.jumpTo(controller.position.maxScrollExtent * 0.55);
    await tester.pumpAndSettle();
    expect(_scrollFraction(controller), closeTo(0.55, 0.01));

    await unmountPage(tester);
    expect(service.progressWrites, isNotEmpty);
    final saved = service.progressWrites.last;
    expect(saved, closeTo(0.275, 0.002));

    await _mountReader(
      tester,
      firstChapter: chapter,
      progress: saved,
      resetPreferences: false,
    );
    expect(_totalPages(tester), 1);
    expect(
      _scrollFraction(_imagePageController(tester, 0)),
      closeTo(0.55, 0.02),
    );
    await unmountPage(tester);
  });

  testWidgets('远程移动端右侧正文标记点击不触发翻页', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>${'x' * 40}MARK</p><p>${_longChapter('标记')}</p>',
    );
    final page = _currentPage(tester);
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText).first,
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 40, 4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts.single['quote'], 'MARK');

    await tester.tapAt(_editableTextPoint(tester, 42));
    await tester.pumpAndSettle();
    expect(_currentPage(tester), page);
    expect(service.annotations, hasLength(1));
    expect(find.text('书签'), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('远程 HTML 正文选区自动显示气泡并保存书签', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>Hello <b>world</b>!</p>',
      size: _desktopSize,
    );
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('收藏'), findsOneWidget);
    expect(find.byTooltip('划线颜色'), findsNWidgets(5));
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts.single['quote'], 'Hello world!');
    expect(service.annotationUpserts.single['start'], 0);
    expect(service.annotationUpserts.single['end'], 12);
    expect(find.text('收藏'), findsNothing);
    await unmountPage(tester);
  });

  testWidgets('远程 HTML 划线标记点击后重开原选区气泡', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>Hello <b>world</b>!</p>',
      size: _desktopSize,
    );
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('划线'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts, hasLength(1));
    final chromeOffsets = _toolbarOffsets(tester);

    await tester.tap(find.text('world'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('删除划线'), findsOneWidget);
    expect(_toolbarOffsets(tester), chromeOffsets);
    await tester.tap(find.byTooltip('划线颜色').at(1));
    await tester.pumpAndSettle();
    expect(service.annotations, hasLength(1));
    expect(service.annotations.values.single['color'], 0xFF8165F5);
    expect(find.text('删除划线'), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('远程 HTML 想法标记打开详情并可编辑', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>Hello <b>world</b>!</p>',
      size: _desktopSize,
    );
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('写想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '远程想法');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts, hasLength(1));

    await tester.tap(find.text('world'));
    await tester.pumpAndSettle();
    expect(find.text('远程想法'), findsOneWidget);
    await tester.tap(find.text('编辑想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '修改后的远程想法');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(service.annotationUpserts.last['note'], '修改后的远程想法');
    await unmountPage(tester);
  });

  testWidgets('远程 HTML 书签标记点击后打开详情且保留', (tester) async {
    final service = await _mountReader(
      tester,
      firstChapter: '<p>Hello <b>world</b>!</p>',
      size: _desktopSize,
    );
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(service.annotations, hasLength(1));

    await tester.tap(find.textContaining('Hello'));
    await tester.pumpAndSettle();
    expect(service.annotations, hasLength(1));
    expect(find.text('书签'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('无图片 HTML 章节转成纯文本后同样分页', (tester) async {
    await _mountReader(
      tester,
      firstChapter: '<P>${_longChapter('HTML')}&#128512;</P>',
    );

    expect(_totalPages(tester), greaterThan(1));
    final page = _readerText(tester);
    expect(page, isNot(contains('<P>')));
    expect(page, contains('HTML1。'));
  });

  group('桌面阅读交互', () {
    ScrollableState desktopScroll(WidgetTester tester) =>
        tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SingleChildScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );

    testWidgets('滚轮连续滚动，小增量不瞬移且横向触控板同样有效', (tester) async {
      await _mountReader(tester, size: _desktopSize);
      final scroll = desktopScroll(tester);
      expect(scroll.position.pixels, 0);
      expect(
        find.byKey(const ValueKey<String>('remote-reader-pages')),
        findsNothing,
      );

      await _readerWheel(tester, const Offset(0, 20));
      final smallOffset = scroll.position.pixels;
      expect(smallOffset, greaterThan(0));
      expect(smallOffset, lessThan(40));
      await _readerWheel(tester, const Offset(0, 50));
      expect(scroll.position.pixels, greaterThan(smallOffset));
      final forwardOffset = scroll.position.pixels;

      await _readerWheel(
        tester,
        const Offset(-80, 0),
        kind: PointerDeviceKind.trackpad,
      );
      expect(scroll.position.pixels, greaterThan(forwardOffset));
      final trackpadOffset = scroll.position.pixels;

      await _readerWheel(tester, const Offset(0, -80));
      expect(scroll.position.pixels, lessThan(trackpadOffset));
      expect(
        find.byKey(const ValueKey<String>('remote-reader-pages')),
        findsNothing,
      );
    });

    testWidgets('键盘平滑翻页，Home End 与章节边界继续导航', (tester) async {
      final service = await _mountReader(tester, size: _desktopSize);
      final scroll = desktopScroll(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final animatedOffset = scroll.position.pixels;
      expect(animatedOffset, greaterThan(0));
      expect(
        animatedOffset,
        lessThan(scroll.position.viewportDimension * 0.88),
      );
      await tester.pumpAndSettle();
      final pageOffset = scroll.position.pixels;
      expect(pageOffset, greaterThan(animatedOffset));

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(pageOffset));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, lessThan(scroll.position.maxScrollExtent));

      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(scroll.position.pixels, greaterThan(0));
      await tester.pumpAndSettle();
      expect(
        scroll.position.pixels,
        closeTo(scroll.position.maxScrollExtent, 1),
      );

      expect(service.chapterRequests, <int>[0, 1]);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final endOffset = scroll.position.pixels;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(service.chapterRequests, <int>[0, 1]);
      expect(scroll.position.pixels, endOffset);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(service.chapterRequests, <int>[0, 1]);
      expect(scroll.position.pixels, 0);
    });

    testWidgets('Ctrl+滚轮与加减号调整字号', (tester) async {
      await _mountReader(tester, size: _desktopSize);
      double fontSize() => tester
          .widget<SelectableText>(find.byType(SelectableText).first)
          .style!
          .fontSize!;
      final initial = fontSize();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await _readerWheel(tester, const Offset(0, -120));
      expect(fontSize(), initial + 1);
      final increaseHandled = await tester.sendKeyDownEvent(
        LogicalKeyboardKey.equal,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.equal);
      await tester.pumpAndSettle();
      expect(increaseHandled, isTrue);
      expect(fontSize(), initial + 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.pumpAndSettle();
      expect(fontSize(), initial + 1);
      await _readerWheel(tester, const Offset(-120, 0));
      expect(fontSize(), initial + 1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });

    testWidgets('Ctrl+F 打开搜索，关闭后快捷键焦点恢复', (tester) async {
      await _mountReader(tester, size: _desktopSize);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('桌面中央点击切换沉浸，鼠标横拖不翻页', (tester) async {
      await _mountReader(tester, size: _desktopSize);
      final scroll = desktopScroll(tester);
      expect(_toolbarOffsets(tester), everyElement(Offset.zero));
      expect(find.byTooltip('更多'), findsOneWidget);

      await tester.tapAt(tester.getCenter(_readerGestures));
      await tester.pumpAndSettle();
      expect(_toolbarOffsets(tester), isNot(everyElement(Offset.zero)));
      expect(find.byTooltip('更多'), findsOneWidget);
      expect(scroll.position.pixels, 0);

      await tester.tapAt(tester.getCenter(_readerGestures));
      await tester.pumpAndSettle();
      expect(_toolbarOffsets(tester), everyElement(Offset.zero));

      await tester.drag(_readerGestures, const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, 0);
    });

    testWidgets('桌面正文限制为 820 宽并在阅读区居中', (tester) async {
      await _mountReader(tester, size: _desktopSize);
      final text = find.byType(SelectableText).first;
      expect(tester.getSize(text).width, lessThanOrEqualTo(820));
      expect(tester.getTopLeft(text).dx, closeTo(310, 1));
    });

    testWidgets('含图片章节自然滚动，End 触底后保位追加下一章', (tester) async {
      const pixel =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final html =
          '<p>${_longChapter('插图')}</p><img src="$pixel" /><p>${_longChapter('图后')}</p>';
      final service = await _mountReader(
        tester,
        firstChapter: html,
        size: _desktopSize,
      );
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(SingleChildScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));

      await _readerWheel(tester, const Offset(0, 160));
      expect(scrollable.position.pixels, greaterThan(0));
      expect(service.chapterRequests, <int>[0]);

      final targetBeforeAppend = scrollable.position.maxScrollExtent;
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, closeTo(targetBeforeAppend, 1));
      expect(service.chapterRequests, <int>[0, 1]);
      expect(find.text('第二章'), findsOneWidget);
    });

    testWidgets('触底追加下一章且保留正文与滚动锚点，末章不重复请求', (tester) async {
      final service = await _mountReader(tester, size: _desktopSize);
      final pending = Completer<String>();
      service.chapterOverrides[1] = pending;
      final scroll = desktopScroll(tester);
      final firstText = find.byType(SelectableText).first;
      final anchorBefore =
          tester.getTopLeft(firstText).dy + scroll.position.pixels;
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(service.chapterRequests, <int>[0, 1]);
      expect(find.text('第二章'), findsNothing);
      scroll.position.notifyListeners();
      await tester.pump();
      scroll.position.notifyListeners();
      await tester.pump();
      expect(service.chapterRequests, <int>[0, 1]);

      pending.complete('第二章追加正文，前一章仍然保留。');
      await tester.pumpAndSettle();
      expect(find.text('第二章'), findsOneWidget);
      expect(find.text('第二章追加正文，前一章仍然保留。'), findsOneWidget);
      expect(service.chapterRequests, <int>[0, 1]);
      final anchorAfter =
          tester.getTopLeft(firstText).dy + scroll.position.pixels;
      expect(anchorAfter, closeTo(anchorBefore, 0.1));
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(service.chapterRequests, <int>[0, 1]);
    });

    testWidgets('下一章加载失败保留正文并可重试', (tester) async {
      final service = await _mountReader(tester, size: _desktopSize);
      service.chapterFailures[1] = 1;
      final scroll = desktopScroll(tester);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(service.chapterRequests, <int>[0, 1]);
      expect(find.textContaining('加载下一章失败'), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(service.chapterRequests, <int>[0, 1, 1]);
      expect(find.text('第二章'), findsOneWidget);
      expect(find.textContaining('加载下一章失败'), findsNothing);
    });

    testWidgets('桌面窗口重排保留章内位置，布局切换不丢当前正文', (tester) async {
      final service = await _mountReader(tester, size: _desktopSize);
      final scroll = desktopScroll(tester);
      scroll.position.jumpTo(scroll.position.maxScrollExtent * 0.45);
      await tester.pumpAndSettle();
      final fractionBefore =
          scroll.position.pixels / scroll.position.maxScrollExtent;

      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(
        scroll.position.pixels / scroll.position.maxScrollExtent,
        closeTo(fractionBefore, 0.03),
      );

      tester.view.physicalSize = _phoneSize;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('remote-reader-pages')),
        findsOneWidget,
      );
      tester.view.physicalSize = _desktopSize;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('remote-reader-pages')),
        findsNothing,
      );
      expect(find.byType(SelectableText), findsOneWidget);
      expect(scroll.position.pixels, greaterThan(0));
      expect(service.chapterRequests, <int>[0]);
    });

    testWidgets('移动端切到第二章后放大窗口继续显示当前章', (tester) async {
      final service = await _mountReader(tester);
      for (var i = 0; i < 80 && service.chapterRequests.length < 2; i++) {
        await _tapReader(tester, _phoneSize.width * 0.9);
      }
      expect(service.chapterRequests, <int>[0, 1]);

      tester.view.physicalSize = _desktopSize;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('remote-reader-pages')),
        findsNothing,
      );
      expect(find.text('第二章'), findsWidgets);
      expect(find.text('第二章正文很短。'), findsOneWidget);
      expect(desktopScroll(tester).position.hasContentDimensions, isTrue);
      expect(service.chapterRequests, <int>[0, 1]);
      await unmountPage(tester);
    });

    testWidgets('恢复章内进度时不误触发续章请求', (tester) async {
      final service = await _mountReader(
        tester,
        progress: 0.45,
        size: _desktopSize,
      );
      await tester.pumpAndSettle();
      final scroll = desktopScroll(tester);
      expect(scroll.position.pixels, greaterThan(0));
      expect(scroll.position.pixels, lessThan(scroll.position.maxScrollExtent));
      expect(service.chapterRequests, <int>[0]);
    });
  });
}

class _StubNodeSettingsService extends NodeSettingsService {
  _StubNodeSettingsService({
    required this.firstChapter,
    this.secondChapter = '第二章正文很短。',
    this.failFavorite = false,
  });

  final String firstChapter;
  final String secondChapter;
  final bool failFavorite;
  final List<int> chapterRequests = <int>[];
  final List<double> progressWrites = <double>[];
  final List<bool> favoriteWrites = <bool>[];
  final List<String> searchKeywords = <String>[];
  int secondResultChapter = 0;
  List<Map<String, dynamic>>? searchResultsOverride;
  final Map<String, Completer<List<Map<String, dynamic>>>> searchOverrides =
      <String, Completer<List<Map<String, dynamic>>>>{};
  final Map<int, Completer<String>> chapterOverrides =
      <int, Completer<String>>{};
  final Map<int, int> chapterFailures = <int, int>{};
  final List<Map<String, dynamic>> annotationUpserts = <Map<String, dynamic>>[];
  final Map<String, Map<String, dynamic>> annotations =
      <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const <String, dynamic>{},
  }) async {
    switch (action) {
      case 'list_novel_annotations':
        return <String, dynamic>{'data': annotations.values.toList()};
      case 'upsert_novel_annotation':
        final annotation = Map<String, dynamic>.from(
          jsonDecode(params['annotation_json'] as String) as Map,
        );
        final existingId = annotation['id'] as String?;
        annotation['id'] = existingId?.isNotEmpty == true
            ? existingId
            : 'remote-annotation-${annotationUpserts.length + 1}';
        annotationUpserts.add(annotation);
        annotations[annotation['id'] as String] = annotation;
        return <String, dynamic>{'data': annotation};
      case 'delete_novel_annotation':
        annotations.remove(params['annotation_id']);
        return <String, dynamic>{'data': true};
      default:
        throw StateError('未实现的节点 action: $action');
    }
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelContent({
    required String nodeId,
    required String filePath,
  }) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{'title': '第一章', 'index': 0},
      <String, dynamic>{'title': '第二章', 'index': 1},
    ];
  }

  @override
  Future<String> fetchNodeChapterContent({
    required String nodeId,
    required String filePath,
    required int chapterIndex,
  }) async {
    chapterRequests.add(chapterIndex);
    final pending = chapterOverrides[chapterIndex];
    if (pending != null) return pending.future;
    final failures = chapterFailures[chapterIndex] ?? 0;
    if (failures > 0) {
      chapterFailures[chapterIndex] = failures - 1;
      throw StateError('合成网络故障');
    }
    return chapterIndex == 0 ? firstChapter : secondChapter;
  }

  @override
  Future<List<Map<String, dynamic>>> searchInNodeNovel({
    required String nodeId,
    required String filePath,
    required String keyword,
  }) async {
    searchKeywords.add(keyword);
    final pending = searchOverrides[keyword];
    if (pending != null) return pending.future;
    if (searchResultsOverride != null) return searchResultsOverride!;
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'chapter_index': 0,
        'chapter_title': '第一章',
        'snippet': '命中一',
        'position': 0,
      },
      <String, dynamic>{
        'chapter_index': secondResultChapter,
        'chapter_title': '第二章',
        'snippet': '命中二',
        'position': firstChapter.length ~/ 2,
      },
    ];
  }

  @override
  Future<void> setNodeNovelFavorite({
    required String nodeId,
    required String novelId,
    required bool isFavorite,
  }) async {
    favoriteWrites.add(isFavorite);
    if (failFavorite) throw StateError('节点离线');
  }

  @override
  Future<void> updateNodeNovelProgress({
    required String nodeId,
    required String novelId,
    required double progress,
  }) async {
    progressWrites.add(progress);
  }
}
