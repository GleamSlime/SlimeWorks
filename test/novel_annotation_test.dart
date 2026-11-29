import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    final selectableWidget = tester.widget<SelectableText>(selectable);
    selectableWidget.onSelectionChanged!(
      const TextSelection(baseOffset: 6, extentOffset: 11),
      SelectionChangedCause.longPress,
    );
    final editable = tester.state<EditableTextState>(
      find.descendant(of: selectable, matching: find.byType(EditableText)),
    );
    final menu = selectableWidget.contextMenuBuilder!(
      tester.element(selectable),
      editable,
    );

    await pumpAppPage(
      tester,
      Scaffold(body: menu),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();

    expect(repository.items, hasLength(1));
    expect(repository.items.values.single.kind, NovelAnnotationKind.bookmark);
    expect(repository.items.values.single.quote, 'world');
    await unmountPage(tester);
    vm.onClose();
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
    await tester.pumpAndSettle();
    final menu = region.widget.contextMenuBuilder!(
      tester.element(find.byType(SelectionArea)),
      region.selectableRegion,
    );
    await pumpAppPage(
      tester,
      Scaffold(body: menu),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    expect(repository.items.values.single.start, 0);
    expect(repository.items.values.single.end, 12);
    expect(repository.items.values.single.quote, 'Hello world!');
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
    expect(find.text('书签原文'), findsOneWidget);
    expect(find.text('想法原文'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '想法'));
    await tester.pumpAndSettle();
    expect(find.text('书签原文'), findsNothing);
    expect(find.text('想法原文'), findsOneWidget);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '新想法');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.items['thought']!.note, '新想法');

    await tester.tap(find.text('想法原文'));
    await tester.pumpAndSettle();
    expect(jumped?.id, 'thought');
    await unmountPage(tester);
  });
}
