import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    as fwfh_core;
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/pages/collection/library/components/remote_reader_chapter_body.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

import 'helpers/page_golden.dart';

class _MemoryAnnotationRepository implements NovelAnnotationRepository {
  final Map<String, NovelAnnotation> items = <String, NovelAnnotation>{};
  int _sequence = 0;

  @override
  Future<List<NovelAnnotation>> list(String novelId) async {
    return items.values
        .where((annotation) => annotation.novelId == novelId)
        .toList();
  }

  @override
  Future<NovelAnnotation> upsert(NovelAnnotation annotation) async {
    final saved = annotation.id.isEmpty
        ? annotation.copyWith(id: 'annotation-${++_sequence}')
        : annotation;
    items[saved.id] = saved;
    return saved;
  }

  @override
  Future<void> delete(String annotationId) async {
    items.remove(annotationId);
  }
}

class _SlowListRepository extends _MemoryAnnotationRepository {
  final Completer<List<NovelAnnotation>> pending =
      Completer<List<NovelAnnotation>>();

  @override
  Future<List<NovelAnnotation>> list(String novelId) => pending.future;
}

NovelMetadata _book() => NovelMetadata(
  id: 'novel-annotation-test',
  title: '批注测试书',
  filePath: '/mock/annotation.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.one,
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: const [],
);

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

NovelAnnotation _annotation({
  String id = 'a1',
  String quote = 'world',
  int start = 6,
  int end = 11,
  NovelAnnotationKind kind = NovelAnnotationKind.highlight,
  String? note,
  DateTime? updatedAt,
}) => NovelAnnotation(
  id: id,
  novelId: 'novel-annotation-test',
  chapterId: 'chapter-0',
  chapterIndex: 0,
  start: start,
  end: end,
  quote: quote,
  kind: kind,
  color: ReaderAnnotationColors.palette.first.toARGB32(),
  note: note,
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: updatedAt ?? DateTime.utc(2026, 1, 1),
);

Future<({NovelReaderViewModel vm, NovelAnnotationController controller})>
_mountGestureReader(
  WidgetTester tester,
  Size size, {
  bool paginated = false,
  String content = 'Hello world!',
  _MemoryAnnotationRepository? repository,
  List<double>? progress,
  bool settle = true,
}) async {
  final controller = NovelAnnotationController(
    repository: repository ?? _MemoryAnnotationRepository(),
    novelId: 'novel-annotation-test',
  );
  final vm = NovelReaderViewModel(_book())
    ..chapters.addAll([
      NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
    ])
    ..currentContent.value = content;
  await controller.load();
  await pumpAppPage(
    tester,
    Scaffold(
      body: ReaderContent(
        controller: vm,
        annotationController: controller,
        paginated: paginated,
        onProgressChanged: progress?.add,
      ),
    ),
    size: size,
    designSize: size,
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  return (vm: vm, controller: controller);
}

Offset _textPoint(WidgetTester tester, int offset) {
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  final editable = tester
      .widgetList<EditableText>(find.byType(EditableText))
      .firstWhere((widget) {
        final rect = tester.getRect(find.byWidget(widget));
        return rect.right > 0 && rect.left < width;
      });
  final state = tester.state<EditableTextState>(find.byWidget(editable));
  final render = state.renderEditable;
  return render.localToGlobal(
    render.getLocalRectForCaret(TextPosition(offset: offset)).center +
        const Offset(1, 0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('RK 顶栏保留返回收藏更多且不显示分享', (tester) async {
    await pumpAppPage(
      tester,
      const Scaffold(body: ReaderTopBar()),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byTooltip('收藏'), findsOneWidget);
    expect(find.byTooltip('更多'), findsOneWidget);
    expect(find.byTooltip('分享'), findsNothing);
    await unmountPage(tester);
  });

  test('批注 JSON 往返保持字段，选区裁剪同步修正偏移', () {
    final annotation = _annotation(
      kind: NovelAnnotationKind.thought,
      note: '想法',
    );
    final decoded = NovelAnnotation.fromJson(annotation.toJson());
    expect(decoded.toJson(), annotation.toJson());

    final selection = ReaderAnnotationSelection(
      chapterIndex: 2,
      chapterId: 'chapter-2',
      start: 10,
      end: 15,
      quote: '　 hello  ',
    );
    final trimmed = selection.trimmed()!;
    expect(trimmed.start, 12);
    expect(trimmed.end, 17);
    expect(trimmed.quote, 'hello');
  });

  test('HTML 批注只包裹目标文本并保持可见文本不变', () {
    const html = '<p>Hello <b>world</b>!</p>';
    final rendered = applyReaderAnnotationsToHtml(html, [_annotation()]);
    expect(rendered, contains('data-reader-annotation="a1"'));
    expect(rendered, contains('>world</span>'));
    expect(readerHtmlVisibleText(rendered), 'Hello world!');
  });

  test('HTML 换行计入批注坐标，重绘不会裁掉换行后的文字', () {
    const html = '<p>a<br>b</p>';
    final rendered = applyReaderAnnotationsToHtml(html, [
      _annotation(start: 2, end: 3, quote: 'b'),
    ]);
    expect(readerHtmlVisibleText(html), 'a\nb');
    expect(readerHtmlVisibleText(rendered), 'a\nb');
    expect(rendered, contains('>b</span>'));
  });

  test('HTML 折叠空白映射回原始选区偏移', () {
    const html = '<p>Hello   world</p>';
    final map = ReaderHtmlTextMap.fromHtml(html);
    expect(map.text, 'Hello world');
    for (var offset = 0; offset <= map.text.length; offset++) {
      map.sourceOffset(offset);
    }
    expect(map.sourceOffset(6), 8);
    expect(map.sourceOffset(11), 13);
    expect(readerHtmlVisibleText(html).substring(8, 13), 'world');
  });

  test('HTML 映射保留换行、实体与 pre 空白的 UTF-16 边界', () {
    final map = ReaderHtmlTextMap.fromHtml(
      '<p>a<br>b &amp; c</p><pre>d  e</pre>',
    );
    expect(map.text, 'a\nb & cd  e');
    for (var offset = 0; offset <= map.text.length; offset++) {
      expect(map.sourceOffset(offset), inInclusiveRange(0, map.text.length));
    }
    expect(map.sourceOffset(2), 2);
    expect(map.sourceOffset(6), 6);
    expect(map.sourceOffset(8), 8);
  });

  test('慢列表加载不会覆盖加载期间刚保存的批注', () async {
    final repository = _SlowListRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final loading = controller.load();
    controller.setSelection(
      const ReaderAnnotationSelection(
        chapterIndex: 0,
        chapterId: 'chapter-0',
        start: 6,
        end: 11,
        quote: 'world',
      ),
    );
    final saved = await controller.createBookmark();
    repository.pending.complete([]);
    await loading;
    expect(controller.annotations.map((annotation) => annotation.id), [
      saved.id,
    ]);
  });

  test('纯文本批注与搜索高亮共存，重叠范围优先最新批注', () {
    final older = _annotation(id: 'older');
    final newer = _annotation(id: 'newer', updatedAt: DateTime.utc(2026, 1, 2));
    final spans = decorateReaderTextSpans(
      [
        TextSpan(
          text: 'Hello world!',
          style: const TextStyle(backgroundColor: Colors.yellow),
        ),
      ],
      baseOffset: 0,
      annotations: [older, newer],
    );
    expect(spans.map((span) => span.toPlainText()).join(), 'Hello world!');
    final world = spans.singleWhere((span) => span.toPlainText() == 'world');
    expect((world as TextSpan).style!.backgroundColor, isNotNull);
  });

  test('控制器完成书签、划线、想法、改色和删除', () async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    controller.setSelection(
      const ReaderAnnotationSelection(
        chapterIndex: 0,
        chapterId: 'chapter-0',
        start: 6,
        end: 11,
        quote: 'world',
      ),
    );

    final bookmark = await controller.createBookmark();
    expect(bookmark.kind, NovelAnnotationKind.bookmark);
    controller.setSelection(
      const ReaderAnnotationSelection(
        chapterIndex: 0,
        chapterId: 'chapter-0',
        start: 6,
        end: 11,
        quote: 'world',
      ),
    );
    final highlight = await controller.createHighlight(0xFFBBD7FF);
    controller.setSelection(
      const ReaderAnnotationSelection(
        chapterIndex: 0,
        chapterId: 'chapter-0',
        start: 6,
        end: 11,
        quote: 'world',
      ),
    );
    final thought = await controller.createThought(
      color: 0xFFD9C2FF,
      note: '备注',
    );
    final updated = await controller.updateThought(
      annotationId: thought.id,
      note: '修改后的备注',
    );
    expect(updated.note, '修改后的备注');
    await controller.updateColor(annotationId: highlight.id, color: 0xFFFFC2C2);
    expect(repository.items[highlight.id]!.color, 0xFFFFC2C2);
    expect(controller.count, 3);

    await controller.delete(bookmark.id);
    expect(controller.count, 2);
    expect(repository.items.containsKey(bookmark.id), isFalse);
  });

  testWidgets('选中正文后点击浮动工具栏书签会持久化', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';

    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    final selectable = find.byType(SelectableText);
    final editable = tester.state<EditableTextState>(
      find.descendant(of: selectable, matching: find.byType(EditableText)),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();

    expect(repository.items, hasLength(1));
    expect(repository.items.values.single.kind, NovelAnnotationKind.bookmark);
    expect(repository.items.values.single.quote, 'world');
    expect(controller.pendingSelection, isNull);
    expect(editable.textEditingValue.selection.isCollapsed, isTrue);
    expect(find.text('收藏'), findsNothing);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('选区折叠后自动气泡立即消失', (tester) async {
    final controller = NovelAnnotationController(
      repository: _MemoryAnnotationRepository(),
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 0, 5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('收藏'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.pendingSelection, isNull);
    expect(find.text('收藏'), findsNothing);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('气泡五色圆点选择后创建对应划线', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('划线颜色').at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('划线'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.color, 0xFF478CF0);
    expect(repository.items.values.single.quote, 'world');
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('已有划线可在气泡中改色且不会误删', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('划线'));
    await tester.pumpAndSettle();
    expect(repository.items, hasLength(1));

    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('删除划线'), findsOneWidget);
    await tester.tap(find.byTooltip('划线颜色').first);
    await tester.pumpAndSettle();
    expect(repository.items, hasLength(1));
    expect(repository.items.values.single.color, 0xFFEC5764);
    expect(find.text('删除划线'), findsOneWidget);
    await tester.tap(find.text('删除划线'));
    await tester.pumpAndSettle();
    expect(repository.items, isEmpty);
    expect(find.text('删除划线'), findsNothing);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('气泡想法对话框保存后保留原选区引用', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('写想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '记住这段');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.kind, NovelAnnotationKind.thought);
    expect(repository.items.values.single.note, '记住这段');
    expect(repository.items.values.single.quote, 'world');
    expect(controller.pendingSelection, isNull);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('气泡复制写入剪贴板并清除选区', (tester) async {
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final controller = NovelAnnotationController(
      repository: _MemoryAnnotationRepository(),
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = 'Hello world!';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, 'world');
    expect(editable.textEditingValue.selection.isCollapsed, isTrue);
    expect(find.text('复制'), findsNothing);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('分页 EPUB HTML 后续页面仍能渲染批注标记', (tester) async {
    final paragraphs = List.generate(
      120,
      (i) => '<p>第$i段：这是用于验证分页后批注偏移的正文内容，长度足够翻到下一页。</p>',
    );
    final html =
        '${paragraphs.join()}<p>末页目标标记</p>'
        '<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=" height="40"/>';
    final map = ReaderHtmlTextMap.fromHtml(html);
    final start = map.text.indexOf('末页目标标记');
    expect(start, greaterThanOrEqualTo(0));
    final repository = _MemoryAnnotationRepository();
    final saved = _annotation(
      id: 'last-page',
      quote: '末页目标标记',
      start: start,
      end: start + '末页目标标记'.length,
    );
    await repository.upsert(saved);
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: html,
      repository: repository,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    final pageView = tester.widget<PageView>(
      find.byKey(const ValueKey<String>('local-reader-pages')),
    );
    var found = false;
    for (var page = 0; page < content.pageCount; page++) {
      pageView.controller!.jumpToPage(page);
      await tester.pumpAndSettle();
      final annotated = find.byWidgetPredicate(
        (w) => w is HtmlWidget && w.html.contains('slime-annotation:last-page'),
      );
      if (annotated.evaluate().isNotEmpty) {
        found = true;
        break;
      }
    }
    expect(found, isTrue);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('远程分页 HTML 后续页面批注按整章偏移正确渲染', (tester) async {
    const first = '<p>第一页正文内容。</p>';
    const second = '<p>第二页批注标记。</p>';
    final fullHtml = '$first$second';
    final map = ReaderHtmlTextMap.fromHtml(fullHtml);
    final start = map.text.indexOf('批注标记');
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(
      _annotation(
        id: 'remote-page',
        quote: '批注标记',
        start: start,
        end: start + '批注标记'.length,
      ),
    );
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    await controller.load();
    await pumpAppPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => buildRemoteChapterBody(
            context,
            second,
            preserveWhitespace: true,
            fullContent: fullHtml,
            fullContentMap: () => map,
            annotations: controller.forChapter(0),
            annotationController: controller,
            chapterIndex: 0,
            chapterId: 'chapter-0',
            baseOffset: ReaderHtmlTextMap.fromHtml(first).text.length,
            selectionNotifier: SelectionListenerNotifier(),
          ),
        ),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) =>
            (w is HtmlWidget &&
                w.html.contains('slime-annotation:remote-page')) ||
            (w is fwfh_core.HtmlWidget &&
                w.html.contains('slime-annotation:remote-page')),
      ),
      findsOneWidget,
    );
    await unmountPage(tester);
  });

  testWidgets('HTML 跨节点批注通过浮动菜单保存', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = '<p>Hello <b>world</b>!</p>';

    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('收藏'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.start, 0);
    expect(repository.items.values.single.end, 12);
    expect(repository.items.values.single.quote, 'Hello world!');
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('HTML 连续空格拖选保存折叠后的可见文本坐标', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final reader = await _mountGestureReader(
      tester,
      const Size(1200, 900),
      content: '<p>Hello   world</p>',
      repository: repository,
    );
    // 起止点都按字形量出来，不写死像素：这条用例验的是"连续空格折叠后坐标仍然
    // 落在可见文本上"，拖多远只是手段；写死 55px 会在换字族 / 字号后盖不住 world。
    Offset caretInBody(int offset, {double nudge = 0}) {
      for (final render in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        final text = render.text.toPlainText();
        if (!text.contains('Hello world')) continue;
        final position = TextPosition(offset: offset);
        return render.localToGlobal(
          render.getOffsetForCaret(position, Rect.zero) +
              Offset(nudge, render.getFullHeightForCaret(position) / 2),
        );
      }
      throw StateError('未找到 HTML 正文');
    }

    final gesture = await tester.startGesture(
      caretInBody(6, nudge: 1),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryButton,
    );
    await gesture.moveTo(caretInBody(11, nudge: -1));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();

    final saved = repository.items.values.single;
    expect(saved.quote, 'world');
    expect(saved.start, 6);
    expect(saved.end, 11);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('超长 TXT 虚拟滚动正文选区同样自动显示气泡', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = List.filled(200010, 'a').join();
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsOneWidget);
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText).first,
        matching: find.byType(EditableText),
      ),
    );
    await _selectWithKeyboard(tester, editable, 6, 5);
    expect(
      editable.textEditingValue.selection,
      const TextSelection(baseOffset: 6, extentOffset: 11),
    );
    expect(controller.pendingSelection, isNotNull);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(controller.pendingSelection, isNotNull);
    expect(find.text('收藏'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.quote, 'aaaaa');
    expect(repository.items.values.single.start, 6);
    expect(repository.items.values.single.end, 11);
    expect(controller.pendingSelection, isNull);
    expect(find.text('收藏'), findsNothing);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('HTML 换行选区保存的引用与渲染坐标一致', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value = '<p>a<br>b</p>';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, annotationController: controller),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final region = tester.state<SelectionAreaState>(find.byType(SelectionArea));
    region.selectableRegion.selectAll();
    await tester.pumpAndSettle();
    expect(controller.pendingSelection?.quote, 'a\nb');
    final saved = await controller.createBookmark();
    expect(saved.start, 0);
    expect(saved.end, 3);
    expect(saved.quote, 'a\nb');
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('批注面板支持筛选、编辑想法和跳转', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(
      _annotation(
        id: 'bookmark',
        quote: '书签原文',
        kind: NovelAnnotationKind.bookmark,
      ),
    );
    await repository.upsert(
      _annotation(
        id: 'thought',
        quote: '想法原文',
        kind: NovelAnnotationKind.thought,
        note: '旧想法',
      ),
    );
    final controller = NovelAnnotationController(
      repository: repository,
      novelId: 'novel-annotation-test',
    );
    NovelAnnotation? jumped;

    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderAnnotationPanel(
          controller: controller,
          chapterTitle: (_) => '第一章',
          onJump: (annotation) async => jumped = annotation,
        ),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧想法'), findsOneWidget);

    await tester.tap(find.text('划线'));
    await tester.pumpAndSettle();
    expect(find.text('书签原文'), findsOneWidget);
    expect(find.text('旧想法'), findsNothing);

    await tester.tap(find.text('笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '新想法');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.items['thought']!.note, '新想法');

    await tester.tap(find.text('想法原文'));
    await tester.pumpAndSettle();
    expect(jumped?.id, 'thought');
    await unmountPage(tester);
  });

  testWidgets('桌面鼠标真实拖选只显示一个划线气泡', (tester) async {
    final reader = await _mountGestureReader(tester, const Size(1200, 900));
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    final gesture = await tester.startGesture(
      _textPoint(tester, 6),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryButton,
    );
    await gesture.moveBy(_textPoint(tester, 11) - _textPoint(tester, 6));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(editable.textEditingValue.selection.isCollapsed, isFalse);
    expect(reader.controller.pendingSelection?.quote, 'world');
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('桌面分页划词后点两侧空白仍能翻页并收起选区', (tester) async {
    final reader = await _mountGestureReader(
      tester,
      const Size(1440, 900),
      paginated: true,
      content:
          'Hello world!\n${List.filled(300, '桌面分页划词后点空白必须还能继续翻页。').join()}',
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(2));
    final area = tester.getRect(find.byType(ReaderContent));

    Future<void> dragSelectWorld() async {
      final gesture = await tester.startGesture(
        _textPoint(tester, 6),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      );
      await gesture.moveBy(_textPoint(tester, 11) - _textPoint(tester, 6));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    // 先翻到第 2 页再划词：选区存在时点左侧空白应当收起气泡并翻回上一页
    await tester.tapAt(Offset(area.right - area.width * 0.05, area.center.dy));
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);

    await dragSelectWorld();
    expect(reader.controller.pendingSelection, isNotNull);
    expect(find.text('复制'), findsOneWidget);

    await tester.tapAt(Offset(area.left + area.width * 0.05, area.center.dy));
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);
    expect(reader.controller.pendingSelection, isNull);
    expect(find.text('复制'), findsNothing);

    await dragSelectWorld();
    expect(reader.controller.pendingSelection, isNotNull);
    await tester.tapAt(Offset(area.right - area.width * 0.05, area.center.dy));
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);
    expect(reader.controller.pendingSelection, isNull);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('移动端长按拖选只显示一个划线气泡', (tester) async {
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: 'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}',
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(SelectableText),
        matching: find.byType(EditableText),
      ),
    );
    final gesture = await tester.startGesture(_textPoint(tester, 6));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    await gesture.moveBy(
      _textPoint(tester, 11) - _textPoint(tester, 6) - const Offset(2, 0),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(editable.textEditingValue.selection.isCollapsed, isFalse);
    expect(reader.controller.pendingSelection?.quote, contains('world'));
    expect(content.currentPage, 0);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('写想法'), findsOneWidget);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('点击正文划线标记会恢复原选区并重开气泡', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(_annotation());
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: 'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}',
      repository: repository,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));

    final point = _textPoint(tester, 10);
    await tester.tapAt(point);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(content.currentPage, 0);
    expect(reader.controller.pendingSelection?.quote, 'world');
    expect(find.text('删除划线'), findsOneWidget);
    expect(repository.items, hasLength(1));
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('点击正文想法标记打开详情并可编辑', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(
      _annotation(kind: NovelAnnotationKind.thought, note: '旧想法'),
    );
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: 'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}',
      repository: repository,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));

    final point = _textPoint(tester, 10);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);
    expect(find.text('旧想法'), findsOneWidget);
    await tester.tap(find.text('编辑想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '新想法');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.note, '新想法');
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('末页想法标记点击与横拖都不会触发翻页', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final chapter = '${List.filled(180, '前面的分页正文。').join()}\nHello world!';
    await repository.upsert(
      _annotation(
        kind: NovelAnnotationKind.thought,
        note: '末页想法',
        start: chapter.length - 6,
        end: chapter.length - 1,
      ),
    );
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: chapter,
      repository: repository,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    while (content.currentPage < content.pageCount - 1) {
      content.turnPage(1);
      await tester.pumpAndSettle();
    }
    final lastPage = content.currentPage;
    expect(lastPage, greaterThan(0));
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    final point = _textPoint(
      tester,
      editable.controller.text.indexOf('world') + 2,
    );
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(content.currentPage, lastPage);
    expect(find.text('末页想法'), findsOneWidget);
    Navigator.of(tester.element(find.text('末页想法'))).pop();
    await tester.pumpAndSettle();

    final dragEditable = tester.widget<EditableText>(find.byType(EditableText));
    final dragPoint = _textPoint(
      tester,
      dragEditable.controller.text.indexOf('world') + 2,
    );
    final gesture = await tester.startGesture(dragPoint);
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(content.currentPage, lastPage);
    expect(repository.items, hasLength(1));

    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('正文分页末页横拖可请求下一章', (tester) async {
    final vm = NovelReaderViewModel(_book())
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
        NovelChapter(id: 'chapter-1', title: '第二章', index: BigInt.one),
      ])
      ..currentContent.value =
          'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}';
    var nextChapterRequests = 0;
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(
          controller: vm,
          paginated: true,
          onSwipeToNextChapter: () => nextChapterRequests++,
        ),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    content.turnPage(content.pageCount - 1);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ReaderContent), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(nextChapterRequests, 1);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('点击正文书签标记打开详情且不会删除', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(_annotation(kind: NovelAnnotationKind.bookmark));
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: 'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}',
      repository: repository,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));

    final point = _textPoint(tester, 10);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);
    expect(repository.items, hasLength(1));
    expect(find.text('书签'), findsOneWidget);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('CRLF 移动端分页保留桌面批注的 UTF-16 坐标', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(_annotation(start: 7, end: 12));
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: 'Hello\r\nworld!\r\n${List.filled(80, '分页正文内容足够长。').join()}',
      repository: repository,
    );

    await tester.tapAt(_textPoint(tester, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(reader.controller.pendingSelection?.quote, 'world');
    expect(reader.controller.pendingSelection?.start, 7);
    expect(reader.controller.pendingSelection?.end, 12);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('多页章进入单页章保存章节内进度而不是下一章边界', (tester) async {
    final progress = <double>[];
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: List.filled(400, '分页正文内容足够长。').join(),
      progress: progress,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    final pageView = tester.widget<PageView>(
      find.byKey(const ValueKey<String>('local-reader-pages')),
    );
    pageView.controller!.jumpToPage(content.pageCount - 1);
    await tester.pumpAndSettle();
    expect(progress.last, 1.0);

    reader.vm.chapters.add(
      NovelChapter(id: 'chapter-1', title: '短章', index: BigInt.one),
    );
    reader.vm.currentChapterIndex.value = 1;
    reader.vm.currentContent.value = '短章正文';
    await tester.pumpAndSettle();

    expect(content.pageCount, 1);
    expect(content.currentPage, 0);
    expect(progress.last, 0.0);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('超长 HTML 虚拟滚动的正文标记仍可点击', (tester) async {
    final repository = _MemoryAnnotationRepository();
    await repository.upsert(
      _annotation(
        quote: '标记',
        start: 3,
        end: 5,
        kind: NovelAnnotationKind.thought,
        note: '虚拟正文想法',
      ),
    );
    final reader = await _mountGestureReader(
      tester,
      const Size(1200, 900),
      content: '<p>abc标记${'x' * 210000}</p>',
      repository: repository,
      settle: false,
    );

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is HtmlWidget && w.html.contains('slime-annotation:'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('标记', findRichText: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('虚拟正文想法'), findsOneWidget);
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('相同正文的新章节按章节进度恢复而不沿用旧页码', (tester) async {
    final text = '相同章节正文\n${List.filled(400, '分页内容足够长。').join()}';
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: text,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    final pageView = tester.widget<PageView>(
      find.byKey(const ValueKey<String>('local-reader-pages')),
    );
    final previousPage = content.pageCount - 1;
    pageView.controller!.jumpToPage(previousPage);
    await tester.pumpAndSettle();
    expect(content.currentPage, previousPage);

    reader.vm.chapters.add(
      NovelChapter(id: 'chapter-1', title: '第二章', index: BigInt.one),
    );
    reader.vm.currentChapterFraction = 0.2;
    reader.vm.currentChapterIndex.value = 1;
    await tester.pumpAndSettle();

    final expected = (0.2 * (content.pageCount - 1)).round();
    expect(content.currentPage, expected);
    expect(content.currentPage, lessThan(previousPage));
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('单个超高含图 HTML 节点通过页内滚动完整显示', (tester) async {
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content:
          '<div>${List.filled(120, '足够长的正文。').join()}'
          '<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=" style="width:100px;height:1000px"/></div>',
    );
    final scrollables = tester.widgetList<Scrollable>(find.byType(Scrollable));
    expect(
      scrollables.any((scrollable) => scrollable.axis == Axis.vertical),
      isTrue,
      reason: '无法拆分的超高 HTML 节点必须允许页内滚动，不能裁掉内容',
    );
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('桌面 EPUB 批注跳转锚定真实标记而不是线性估算', (tester) async {
    final repository = _MemoryAnnotationRepository();
    final annotation = await repository.upsert(
      _annotation(quote: 'target', start: 0, end: 6),
    );
    final reader = await _mountGestureReader(
      tester,
      const Size(1200, 900),
      content:
          '<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=" style="width:100px;height:1000px"/>'
          '<p>target</p>',
      repository: repository,
    );
    reader.controller.jumpTarget.value = annotation;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final target = find.text('target', findRichText: true);
    expect(target, findsOneWidget);
    final rect = tester.getRect(target);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(900));
    await unmountPage(tester);
    reader.vm.onClose();
  });

  testWidgets('文本章切到含图章仍真实分页且翻页按钮不崩溃', (tester) async {
    final text = '文本正文\n${List.filled(100, '分页内容足够长。').join()}';
    final reader = await _mountGestureReader(
      tester,
      const Size(390, 844),
      paginated: true,
      content: text,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));

    reader.vm.chapters.add(
      NovelChapter(id: 'chapter-1', title: '图文章', index: BigInt.one),
    );
    reader.vm.currentChapterIndex.value = 1;
    reader.vm.currentContent.value =
        '${List.generate(40, (index) => '<p>图文正文${index + 1}，分页内容足够长。</p>').join()}'
        '<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="/>';
    await tester.pumpAndSettle();

    expect(content.pageCount, greaterThan(1));
    expect(
      find.byKey(const ValueKey<String>('local-reader-pages')),
      findsOneWidget,
    );
    content.turnPage(1);
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);

    reader.vm.currentChapterIndex.value = 0;
    reader.vm.currentChapterFraction = 0.5;
    reader.vm.currentContent.value = text;
    await tester.pumpAndSettle();
    expect(content.pageCount, greaterThan(1));
    expect(content.currentPage, (0.5 * (content.pageCount - 1)).round());
    await unmountPage(tester);
    reader.vm.onClose();
  });
}
