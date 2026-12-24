import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_catalog_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_more_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_panel_host.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

import 'helpers/page_golden.dart';

NovelMetadata _panelBook(String id) => NovelMetadata(
  id: id,
  title: '测试书',
  filePath: '/mock/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.one,
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HTML 选区使用折叠空白后的坐标并裁剪首尾空白', () {
    const html = '<p>Hello   world</p>';
    final mapped = readerHtmlRangeOffsets(
      const SelectedContentRange(startOffset: 0, endOffset: 11),
      html,
    )!;
    expect(mapped.quote, 'Hello world');
    expect(mapped.start, 0);
    expect(mapped.end, 11);
    final annotation = NovelAnnotation(
      id: 'a',
      novelId: 'n',
      chapterId: 'c',
      chapterIndex: 0,
      start: 6,
      end: 11,
      quote: 'world',
      kind: NovelAnnotationKind.highlight,
      color: 0xFF478CF0,
      note: null,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final applied = applyReaderAnnotationsToHtml(
      html,
      readerHtmlSourceAnnotations(
        html: html,
        annotations: [annotation],
        visibleBaseOffset: 0,
      ),
    );
    expect(applied, contains('data-reader-annotation="a"'));
    expect(applied, contains('>world</span>'));
    const firstPage = '<p>Hello</p>';
    const secondPage = '<p>Hello   world</p>';
    final pageApplied = applyReaderAnnotationsToHtml(
      secondPage,
      readerHtmlSourceAnnotations(
        html: '$firstPage$secondPage',
        annotations: [annotation.copyWith(start: 11, end: 16)],
        visibleBaseOffset: 5,
      ),
    );
    expect(pageApplied, contains('>world</span>'));
  });

  test('HTML 选区忽略标签与脚本并保留换行', () {
    const html = '<p>a<br><b>b</b></p><script>ignored()</script>';
    final mapped = readerHtmlRangeOffsets(
      const SelectedContentRange(startOffset: 0, endOffset: 3),
      html,
    )!;
    expect(mapped.quote, 'a\nb');
    final map = ReaderHtmlTextMap.fromHtml(html);
    expect(map.text.substring(mapped.start, mapped.end), 'a\nb');
    expect(map.sourceOffset(1), 1);
    expect(map.sourceOffset(3), 3);
    expect(
      readerHtmlRangeOffsets(
        const SelectedContentRange(startOffset: 0, endOffset: 1),
        '   ',
      ),
      isNull,
    );
  });

  test('书签在正文中有可见标记且与划线样式区分', () {
    const html = '<p>Hello world</p>';
    final bookmark = NovelAnnotation(
      id: 'b1',
      novelId: 'n',
      chapterId: 'c',
      chapterIndex: 0,
      start: 6,
      end: 11,
      quote: 'world',
      kind: NovelAnnotationKind.bookmark,
      color: 0xFF478CF0,
      note: null,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final rendered = applyReaderAnnotationsToHtml(html, [bookmark]);
    // 仍要保留节点，否则正文里失去书签的点击定位入口
    expect(rendered, contains('data-reader-annotation="b1"'));
    // 用户选完文字打书签必须看得见；用点线区分划线的实线
    expect(rendered, contains('2px dotted'));
    expect(rendered, isNot(contains('2px solid')));

    final spans = decorateReaderTextSpans(
      [const TextSpan(text: 'Hello world')],
      baseOffset: 0,
      annotations: [bookmark],
    );
    expect(spans.map((span) => (span as TextSpan).text).join(), 'Hello world');
    final marked = spans
        .cast<TextSpan>()
        .where((span) => span.text == 'world')
        .single;
    expect(marked.style?.decoration, TextDecoration.underline);
    expect(marked.style?.decorationStyle, TextDecorationStyle.dotted);
    expect(marked.style?.decorationColor, const Color(0xFF478CF0));
    expect(marked.style?.backgroundColor, isNull);
  });

  test('整章映射可复用且与逐次解析结果一致', () {
    const html = '<p>Hello   <b>world</b></p><p>second<br>line</p>';
    final annotations = [
      NovelAnnotation(
        id: 'h1',
        novelId: 'n',
        chapterId: 'c',
        chapterIndex: 0,
        start: 6,
        end: 11,
        quote: 'world',
        kind: NovelAnnotationKind.highlight,
        color: 0xFF478CF0,
        note: null,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ];
    final expected = readerHtmlSourceAnnotations(
      html: html,
      annotations: annotations,
      visibleBaseOffset: 0,
    );
    final cached = readerHtmlSourceAnnotations(
      html: html,
      textMap: ReaderHtmlTextMap.fromHtml(html),
      annotations: annotations,
      visibleBaseOffset: 6,
    );
    expect(
      cached.map((annotation) => annotation.start - annotation.end),
      expected.map((annotation) => annotation.start - annotation.end),
      reason: '复用映射只应省掉解析，换算结果必须和原路径一致',
    );
    expect(
      readerHtmlSourceAnnotations(
        html: html,
        annotations: const [],
        visibleBaseOffset: 0,
      ),
      isEmpty,
    );
  });

  test('可见偏移映射在段落空白折叠处保持连续', () {
    final map = ReaderHtmlTextMap.fromHtml(
      '<p>Hello   <b>world</b></p><p>next line</p>',
    );
    expect(map.text, 'Hello worldnext line');
    // 映射坐标是「文本节点拼接坐标」：Hello(0-5) 空格(5-8) world(8-13) next line(13-22)
    expect(map.sourceOffset(0), 0);
    expect(map.sourceOffset(5), 5);
    expect(map.sourceOffset(6), 8);
    expect(map.sourceOffset(map.text.length), 22);
  });

  testWidgets('目录防抖搜索正文并可定位重复结果', (tester) async {
    final vm =
        NovelReaderViewModel(
            NovelMetadata(
              id: 'panel-search',
              title: '测试书',
              filePath: '/mock/panel.txt',
              format: NovelFormat.txt,
              fileSize: BigInt.one,
              modifiedAt: 0,
              addedAt: 0,
              progress: 0,
              isFavorite: false,
              tags: const [],
            ),
          )
          ..chapters.addAll(
            List.generate(
              20,
              (i) => NovelChapter(
                id: 'c$i',
                title: '第$i章 ${List.filled(20, '长标题').join()}',
                index: BigInt.from(i),
              ),
            ),
          );
    final annotations = NovelAnnotationController(
      repository: const LocalNovelAnnotationRepository(),
      novelId: 'panel-search',
    );
    final queries = <String>[];
    vm.currentChapterIndex.value = 19;
    ReaderSearchResult? selected;
    await pumpAppPage(
      tester,
      ReaderCatalogPanel.local(
        controller: vm,
        annotationController: annotations,
        chapterTitle: (index) => vm.chapters[index].title,
        onAnnotationJump: (_) async {},
        onSearch: (keyword) async {
          queries.add(keyword);
          return [
            ReaderSearchResult(
              chapterIndex: 1,
              chapterTitle: '第一章',
              snippet: '同一片段',
              position: 0,
            ),
            ReaderSearchResult(
              chapterIndex: 1,
              chapterTitle: '第一章',
              snippet: '同一片段',
              resultIndex: 1,
            ),
          ];
        },
        onSearchSelected: (result) => selected = result,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('reader-catalog-chapter-19')),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), '重复');
    await tester.pump(const Duration(milliseconds: 499));
    expect(queries, isEmpty);
    await tester.pump(const Duration(milliseconds: 501));
    await tester.pumpAndSettle();
    expect(queries, ['重复']);
    expect(
      find.byKey(const ValueKey('reader-catalog-result-1')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('reader-catalog-result-1')));
    expect(selected?.resultIndex, 1);
    expect(annotations.count, 0);
  });

  testWidgets('搜索面板拖拽柄与正文共用纸张色外壳并由外壳裁剪', (tester) async {
    const paper = Color(0xFFF7F2E8);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showReaderSearchPanel(
                  context: context,
                  onSearch: (_) async => const [],
                  history: const [],
                  paperColor: paper,
                  onSelected: (_) {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final material = tester.widget<Material>(
      find.descendant(of: find.byType(BottomSheet), matching: find.byType(Material)).first,
    );
    expect(material.color, paper);
    expect(material.clipBehavior, Clip.antiAlias);
    expect(
      find.descendant(
        of: find.byType(ReaderSearchPanel),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
  });

  testWidgets('目录搜索框不再叠加内层输入框填充背景', (tester) async {
    final vm = NovelReaderViewModel(_panelBook('panel-search-bg'));
    final annotations = NovelAnnotationController(
      repository: const LocalNovelAnnotationRepository(),
      novelId: 'panel-search-bg',
    );
    await pumpAppPage(
      tester,
      ReaderCatalogPanel.local(
        controller: vm,
        annotationController: annotations,
        chapterTitle: (index) => '第${index + 1}章',
        onAnnotationJump: (_) async {},
      ),
    );
    await tester.pumpAndSettle();

    final decoration = tester.widget<TextField>(find.byType(TextField)).decoration!;
    expect(decoration.filled, isFalse);
    expect(decoration.border, InputBorder.none);
    expect(decoration.enabledBorder, InputBorder.none);
    expect(decoration.focusedBorder, InputBorder.none);
  });

  testWidgets('目录/书签页签使用公共胶囊条并可切换', (tester) async {
    final vm = NovelReaderViewModel(_panelBook('panel-tabs'));
    final annotations = NovelAnnotationController(
      repository: const LocalNovelAnnotationRepository(),
      novelId: 'panel-tabs',
    );
    await pumpAppPage(
      tester,
      ReaderCatalogPanel.local(
        controller: vm,
        annotationController: annotations,
        chapterTitle: (index) => '第${index + 1}章',
        onAnnotationJump: (_) async {},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppPillTabBar), findsOneWidget);
    final Finder indicator = find.byKey(const ValueKey('app-pill-tab-indicator'));
    expect(indicator, findsOneWidget);
    final double initialLeft = tester.getRect(indicator).left;
    await tester.tap(find.text('书签'));
    await tester.pumpAndSettle();
    expect(find.text('暂无书签'), findsOneWidget);
    expect(tester.getRect(indicator).left, greaterThan(initialLeft));
    vm.onClose();
  });

  testWidgets('笔记浮层只保留宿主顶部的一个拖拽柄', (tester) async {
    final hostKey = GlobalKey<ReaderPanelHostState>();
    final annotations = NovelAnnotationController(
      repository: const LocalNovelAnnotationRepository(),
      novelId: 'panel-notes-handle',
    );
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: ReaderPanelHost(
              panelKey: hostKey,
              paperColor: AppReaderPaper.snow,
              builders: {
                ReaderPanelKind.notes: (_) => ReaderAnnotationPanel(
                  controller: annotations,
                  chapterTitle: (index) => '第${index + 1}章',
                  onJump: (_) async {},
                ),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    hostKey.currentState!.show(ReaderPanelKind.notes);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('reader-panel-drag-handle')),
      findsOneWidget,
    );
    final innerBars = tester.widgetList<Container>(
      find.descendant(
        of: find.byType(ReaderAnnotationPanel),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Container) return false;
          final constraints = widget.constraints;
          final decoration = widget.decoration;
          if (constraints == null || decoration is! BoxDecoration) return false;
          if (decoration.borderRadius == null) return false;
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          return width.isFinite &&
              (width - scaleW(36)).abs() < 0.5 &&
              height.isFinite &&
              height <= scaleW(8);
        }),
      ),
    );
    expect(innerBars, isEmpty, reason: '内层笔记面板不应再绘制第二个拖拽指示条');
  });

  testWidgets('设置与书籍详情浮层只有顶部圆角且底部不重复留白', (tester) async {
    final hostKey = GlobalKey<ReaderPanelHostState>();
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(bottom: 34),
              viewPadding: const EdgeInsets.only(bottom: 34),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: ReaderPanelHost(
              panelKey: hostKey,
              paperColor: AppReaderPaper.snow,
              builders: {
                ReaderPanelKind.settings: (_) => ColoredBox(
                  color: AppReaderPaper.snow,
                  child: ReaderSettingsSheet(
                    fontSize: 16,
                    lineHeightPixels: 24,
                    paperColor: AppReaderPaper.snow,
                    onFontSizeChanged: (_) {},
                    onLineHeightChanged: (_) {},
                    onPaperColorChanged: (_) {},
                  ),
                ),
                ReaderPanelKind.more: (_) => const ReaderMorePanel(
                  title: '测试书',
                  actions: [],
                ),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder nestedTopRadius() => find.byWidgetPredicate(
      (widget) =>
          widget is ClipRRect &&
          widget.borderRadius ==
              const BorderRadius.vertical(top: Radius.circular(20)),
    );
    for (final kind in [
      ReaderPanelKind.settings,
      ReaderPanelKind.more,
    ]) {
      hostKey.currentState!.show(kind);
      await tester.pumpAndSettle();
      expect(nestedTopRadius(), findsNothing, reason: '$kind 不应再嵌套第二排顶部圆角');
      final sheet = tester.widget<Container>(
        find.byKey(const ValueKey<String>('reader-panel-sheet')),
      );
      expect(
        (sheet.decoration! as BoxDecoration).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(20)),
      );
      final content = kind == ReaderPanelKind.settings
          ? find.byType(ReaderSettingsSheet)
          : find.byType(ReaderMorePanel);
      expect(
        MediaQuery.paddingOf(tester.element(content)).bottom,
        0,
        reason: '宿主已避让底栏安全区，面板内容不应再次消费底部安全区',
      );
    }

    hostKey.currentState!.show(ReaderPanelKind.settings);
    await tester.pumpAndSettle();
    final scroll = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(
      scroll.padding,
      EdgeInsets.fromLTRB(scaleW(16), scaleW(16), scaleW(16), scaleW(8)),
    );

    hostKey.currentState!.show(ReaderPanelKind.more);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Padding &&
            widget.padding ==
                EdgeInsets.fromLTRB(
                  AppTheme.metrics.kSpace12,
                  AppTheme.metrics.kSpace20,
                  AppTheme.metrics.kSpace12,
                  AppTheme.metrics.kSpace8,
                ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('远程更多面板支持 Base64 封面', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderMorePanel(
            title: '测试书',
            coverPath:
                'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            coverFromFile: false,
            actions: const [],
          ),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<MemoryImage>());
  });

  testWidgets('面板内直接切换目录笔记设置且返回键先关闭', (tester) async {
    final key = GlobalKey<ReaderPanelHostState>();
    var settings = 0;
    var notes = 0;
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: ReaderPanelHost(
              panelKey: key,
              paperColor: AppReaderPaper.parchment,
              builders: {
                ReaderPanelKind.catalog: (_) => const Text('目录面板'),
                ReaderPanelKind.notes: (_) => Text('笔记面板 $notes'),
                ReaderPanelKind.settings: (_) => Text('设置面板 $settings'),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPanelHost), findsOneWidget);
    expect(key.currentState, isNotNull);

    key.currentState!.open(ReaderPanelKind.catalog);
    await tester.pumpAndSettle();
    expect(find.text('目录面板'), findsOneWidget);
    key.currentState!.open(ReaderPanelKind.notes);
    await tester.pumpAndSettle();
    expect(find.text('笔记面板 0'), findsOneWidget);
    expect(find.text('目录面板'), findsNothing);
    expect(
      find.ancestor(of: find.text('笔记面板 0'), matching: find.byType(SafeArea)),
      findsWidgets,
    );
    key.currentState!.open(ReaderPanelKind.settings);
    await tester.pumpAndSettle();
    expect(find.text('设置面板 0'), findsOneWidget);
    key.currentState!.open(ReaderPanelKind.settings);
    await tester.pumpAndSettle();
    expect(key.currentState!.isOpen, isFalse);
    key.currentState!.open(ReaderPanelKind.catalog);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(key.currentState!.isOpen, isFalse);
    expect(find.text('设置面板 0'), findsNothing);
  });

  testWidgets('点击底栏导航只保留一个底栏并同步选中态', (tester) async {
    final key = GlobalKey<ReaderPanelHostState>();
    ReaderPanelKind? active;
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Stack(
                fit: StackFit.expand,
                children: [
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: ReaderBottomBar(
                      backgroundColor: AppReaderPaper.snow,
                      selectedIndex: ReaderPanelHost.selectedIndexFor(active),
                      onCatalogPressed: () =>
                          key.currentState?.open(ReaderPanelKind.catalog),
                      onNotesPressed: () =>
                          key.currentState?.open(ReaderPanelKind.notes),
                      onSettingsPressed: () =>
                          key.currentState?.open(ReaderPanelKind.settings),
                    ),
                  ),
                  ReaderPanelHost(
                    panelKey: key,
                    paperColor: AppReaderPaper.snow,
                    onPanelChanged: (panel) {
                      if (active != panel) setState(() => active = panel);
                    },
                    builders: {
                      ReaderPanelKind.catalog: (_) => const Text('目录面板'),
                      ReaderPanelKind.notes: (_) => const Text('笔记面板'),
                      ReaderPanelKind.settings: (_) => const Text('设置面板'),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder nav(String label) => find.descendant(
      of: find.byType(ReaderBottomBar),
      matching: find.text(label),
    );
    int selectedIndex() => tester
        .widget<ReaderBottomBar>(find.byType(ReaderBottomBar))
        .selectedIndex;

    await tester.tap(nav('目录'));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderBottomBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ReaderPanelHost),
        matching: find.byType(ReaderBottomBar),
      ),
      findsNothing,
    );
    expect(find.text('目录面板'), findsOneWidget);
    expect(selectedIndex(), 0);

    await tester.tap(nav('笔记'));
    await tester.pumpAndSettle();
    expect(find.text('笔记面板'), findsOneWidget);
    expect(find.text('目录面板'), findsNothing);
    expect(selectedIndex(), 1);

    await tester.tap(nav('笔记'));
    await tester.pumpAndSettle();
    expect(find.text('笔记面板'), findsNothing);
    expect(selectedIndex(), -1);
  });

  testWidgets('面板顶部下拉可关闭', (tester) async {
    final key = GlobalKey<ReaderPanelHostState>();
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: ReaderPanelHost(
              panelKey: key,
              paperColor: AppReaderPaper.parchment,
              builders: {
                ReaderPanelKind.catalog: (_) => const Text('目录面板'),
                ReaderPanelKind.notes: (_) => const Text('笔记面板'),
                ReaderPanelKind.settings: (_) => const Text('设置面板'),
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    key.currentState!.show(ReaderPanelKind.catalog);
    await tester.pumpAndSettle();
    expect(key.currentState!.isOpen, isTrue);

    await tester.drag(
      find.byKey(const ValueKey<String>('reader-panel-drag-handle')),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(key.currentState!.isOpen, isFalse);
  });

  testWidgets('面板拖拽时渐隐，轻拖松手复位且保持打开', (tester) async {
    final key = GlobalKey<ReaderPanelHostState>();
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: ReaderPanelHost(
              panelKey: key,
              paperColor: AppReaderPaper.parchment,
              builders: {ReaderPanelKind.catalog: (_) => const Text('目录面板')},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    key.currentState!.show(ReaderPanelKind.catalog);
    await tester.pumpAndSettle();

    final handle = find.byKey(
      const ValueKey<String>('reader-panel-drag-handle'),
    );
    final origin = tester.getTopLeft(handle);
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 140));
    await tester.pump();
    final dragging = tester.getTopLeft(handle);
    expect(dragging.dy, greaterThan(origin.dy + 100));
    final opacities = tester.widgetList<Opacity>(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('reader-panel-sheet')),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacities.any((opacity) => opacity.opacity < 1), isTrue);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(key.currentState!.isOpen, isTrue);
    expect(tester.getTopLeft(handle).dy, closeTo(origin.dy, 0.5));
  });

  testWidgets('左右边缘滑动都能触发返回', (tester) async {
    var backs = 0;
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: ReaderEdgeBackGesture(
                    fromLeft: true,
                    onBack: () => backs++,
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: ReaderEdgeBackGesture(
                    fromLeft: false,
                    onBack: () => backs++,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.dragFrom(const Offset(4, 300), const Offset(100, 0));
    await tester.pumpAndSettle();
    expect(backs, 1);
    // 右缘位置按真实画布宽算：测试默认窗口不是设计稿的 390 宽
    final width = tester.getSize(find.byType(Scaffold)).width;
    await tester.dragFrom(Offset(width - 4, 300), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(backs, 2);
  });

  testWidgets('标题整块热区都能触发点击', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: ReaderTopBar(title: '测试书名', onTitlePressed: () => taps++),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(ReaderTopBar));
    // 点标题文字上方的留白区域，验证热区铺满了 AppBar 高度
    await tester.tapAt(Offset(rect.center.dx, rect.top + 4));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
