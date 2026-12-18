// 回归 #119：默认分页下无图 HTML 章节必须保留块级结构与样式。
//
// 旧实现会把无图 HTML 整章经 readerHtmlVisibleText 展平成无块级分隔的纯文本，
// 导致段落连排、标题/加粗/引用/列表样式全部丢失。这里同时锁定分页器契约与
// ReaderContent 首屏/翻页/含图页/滚动模式，避免以后又退回展平路径。
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_paginator.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_page_view.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

import 'helpers/page_golden.dart';

const _bodyStyle = TextStyle(fontSize: 16, height: 1.8);
const _pageSize = Size(358, 812);
const _onePixelPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

NovelMetadata _book(String id) => NovelMetadata(
  id: id,
  title: 'HTML 分页测试',
  filePath: '/lib/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.one,
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: const [],
);

NovelReaderViewModel _viewModel(String id, String content) {
  final vm = NovelReaderViewModel(_book(id))
    ..chapters.addAll([
      NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
    ])
    ..currentChapterIndex.value = 0
    ..currentContent.value = content;
  return vm;
}

/// 无图富文本章节：含标题、加粗/斜体、引用、列表与多段正文。
String _richImagelessHtml({int paragraphs = 28}) {
  final buffer = StringBuffer('<h2>第一章 山谷与钟楼</h2>');
  for (var i = 0; i < paragraphs; i++) {
    if (i == 0) {
      buffer.write(
        '<p data-paragraph-id="1">第1段：<strong>加粗重点</strong>与'
        '<em>斜体强调</em>用于验证行内样式保留。</p>',
      );
    } else if (i == 4) {
      buffer.write('<blockquote>引用块：山风穿过钟楼，读书声落在石阶上。</blockquote>');
    } else if (i == 8) {
      buffer.write('<ul><li>列表甲：晨雾</li><li>列表乙：松枝</li></ul>');
    } else {
      buffer.write(
        '<p data-paragraph-id="${i + 1}">第${i + 1}段：'
        '山间的风把整片竹林都吹得沙沙作响，这是用于验证无图 HTML 章节'
        '分页与首屏渲染的正文内容。</p>',
      );
    }
  }
  return buffer.toString();
}

String _imageHtml() {
  final buffer = StringBuffer('<h2>插图章节</h2>');
  buffer.write(
    '<p>图前说明：这张图必须继续走 HtmlWidget 图片分页路径。</p>'
    '<img src="data:image/png;base64,$_onePixelPngBase64" '
    'width="120" height="120"/>',
  );
  for (var i = 0; i < 24; i++) {
    buffer.write(
      '<p>第${i + 1}段：含图 HTML 分页回归正文，确保图片与后续段落'
      '仍能被切成多页且不丢节点。</p>',
    );
  }
  return buffer.toString();
}

Future<void> _pumpReader(
  WidgetTester tester,
  NovelReaderViewModel vm, {
  bool paginated = true,
  Size size = const Size(390, 844),
  bool curlPageTurn = true,
}) async {
  await pumpAppPage(
    tester,
    Scaffold(
      body: ReaderContent(
        controller: vm,
        paginated: paginated,
        curlPageTurn: curlPageTurn,
      ),
    ),
    size: size,
    designSize: size,
  );
  await tester.pumpAndSettle();
}

String _currentPageHtml(WidgetTester tester) {
  final htmlWidgets = tester.widgetList<HtmlWidget>(
    find.byType(HtmlWidget, skipOffstage: true),
  );
  expect(htmlWidgets, isNotEmpty);
  return htmlWidgets.first.html;
}

/// 收集真实渲染树中的文字片段与生效样式，用于验证标题/加粗样式与块间距。
Iterable<({String text, TextStyle? style})> _styledTextLeaves(
  InlineSpan span, [
  TextStyle? inherited,
]) sync* {
  if (span is! TextSpan) return;
  final style = inherited == null ? span.style : inherited.merge(span.style);
  final text = span.text;
  if (text != null && text.isNotEmpty) yield (text: text, style: style);
  for (final child in span.children ?? const <InlineSpan>[]) {
    yield* _styledTextLeaves(child, style);
  }
}

Iterable<({String text, TextStyle? style})> _renderedTextLeaves(
  WidgetTester tester,
) => tester
    .widgetList<RichText>(find.byType(RichText))
    .expand((rich) => _styledTextLeaves(rich.text));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('无图富文本 HTML 分页器保留块级标签与可见文本，不退回整章一页', () {
    final html = _richImagelessHtml();
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: _pageSize,
      style: _bodyStyle,
    );

    expect(pages.length, greaterThan(1), reason: '长章节必须切出多页');
    expect(
      pages.map((page) => page.text).join(),
      contains('<h2>第一章 山谷与钟楼</h2>'),
      reason: '标题标签必须保留在页面 HTML 中',
    );
    final firstPage = pages.first.text;
    expect(firstPage, contains('<h2'));
    expect(firstPage, contains('<strong>加粗重点</strong>'));
    expect(firstPage, contains('<em>斜体强调</em>'));
    expect(firstPage, contains('<p'));
    expect(
      firstPage,
      isNot(contains('第28段')),
      reason: '长章节必须切页，不能把整章 HTML 塞进第一页',
    );
    // 拼回可见文本必须与整章一致，且引用/列表标签在对应分页中保留。
    final actual = pages
        .map((page) => ReaderHtmlTextMap.fromHtml(page.text).text)
        .join();
    expect(actual, ReaderHtmlTextMap.fromHtml(html).text);
    expect(
      pages.any((page) => page.text.contains('<blockquote')),
      isTrue,
      reason: '引用块结构不能在分页时丢失',
    );
    expect(
      pages.any((page) => page.text.contains('<ul')),
      isTrue,
      reason: '列表结构不能在分页时丢失',
    );
  });

  testWidgets('无图 HTML 章节默认分页首屏使用 HtmlWidget 保留块级结构', (tester) async {
    final vm = _viewModel('html-paged-first-screen', _richImagelessHtml());
    await _pumpReader(tester, vm);

    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    expect(content.currentPage, 0);
    expect(find.byType(HtmlWidget), findsWidgets);
    expect(
      find.byType(SelectableText),
      findsNothing,
      reason: '无图 HTML 不能退回 readerHtmlVisibleText 的纯文本分页路径',
    );

    final firstPageHtml = _currentPageHtml(tester);
    expect(firstPageHtml, contains('<h2>第一章 山谷与钟楼</h2>'));
    expect(firstPageHtml, contains('<strong>加粗重点</strong>'));
    expect(firstPageHtml, contains('<em>斜体强调</em>'));
    expect(firstPageHtml, contains('<p'));
    expect(
      firstPageHtml,
      isNot(contains('第28段')),
      reason: '首屏只应包含第一页，后续段落留给后续页',
    );
    final headingFinder = find.textContaining('第一章 山谷与钟楼', findRichText: true);
    final paragraphFinder = find.textContaining('第1段', findRichText: true);
    expect(headingFinder, findsWidgets, reason: '首屏应真实渲染标题文本');
    expect(paragraphFinder, findsWidgets, reason: '首屏应真实渲染正文段落');
    // 标题与正文是独立块：标题在上方且字号更大，不能像旧展平路径那样连排。
    final headingTop = tester.getTopLeft(headingFinder.first);
    final paragraphTop = tester.getTopLeft(paragraphFinder.first);
    expect(
      paragraphTop.dy,
      greaterThan(headingTop.dy + 8),
      reason: '标题与正文必须按块换行，而不是拼接在同一行',
    );
    final leaves = _renderedTextLeaves(tester).toList();
    final headingLeaf = leaves.firstWhere(
      (leaf) => leaf.text.contains('第一章 山谷与钟楼'),
    );
    expect(
      headingLeaf.style?.fontSize,
      greaterThan(16),
      reason: 'h2 标题样式应保留并大于正文字号',
    );
    expect(
      headingLeaf.style?.fontWeight?.value,
      greaterThanOrEqualTo(FontWeight.bold.value),
      reason: 'h2 标题应保持加粗样式',
    );
    final boldLeaf = leaves.firstWhere((leaf) => leaf.text.contains('加粗重点'));
    expect(
      boldLeaf.style?.fontWeight?.value,
      greaterThanOrEqualTo(FontWeight.w600.value),
      reason: 'strong 行内加粗样式应保留',
    );
    expect(tester.takeException(), isNull);

    // 翻页交互复用现有 ReaderCurlPageView：程序翻页后仍渲染 HTML 页。
    content.turnPage(1);
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);
    final secondPageHtml = _currentPageHtml(tester);
    expect(secondPageHtml, isNot(firstPageHtml));
    expect(secondPageHtml, contains('<p'));

    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('无图 HTML 分页仍支持横向滑动翻页', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final vm = _viewModel('html-paged-swipe', _richImagelessHtml());
    await _pumpReader(tester, vm, curlPageTurn: false);

    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    expect(content.currentPage, 0);

    await tester.drag(find.byType(ReaderContent), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(content.currentPage, 1, reason: 'HTML 分页仍应支持横向滑动翻页');
    expect(_currentPageHtml(tester), contains('<p'));
    expect(find.byType(HtmlWidget), findsWidgets);

    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('桌面双栏 HTML 分页保留 HtmlWidget 渲染', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final vm = _viewModel('html-paged-desktop', _richImagelessHtml());
    await _pumpReader(tester, vm, size: const Size(1440, 900));

    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(0));
    expect(find.byType(HtmlWidget), findsWidgets);
    expect(find.byType(SelectableText), findsNothing);
    expect(_currentPageHtml(tester), contains('<h2'));

    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('含图 HTML 章节继续走 HtmlWidget 图片分页（回归）', (tester) async {
    final vm = _viewModel('html-paged-image', _imageHtml());
    await _pumpReader(tester, vm);

    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    expect(find.byType(HtmlWidget), findsWidgets);
    expect(find.byType(SelectableText), findsNothing);
    final firstPageHtml = _currentPageHtml(tester);
    expect(firstPageHtml, contains('<img'));
    expect(firstPageHtml, contains('data:image/png;base64,'));
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('滚动模式仍整章使用 HtmlWidget，保留全部块级结构（回归）', (tester) async {
    final html = _richImagelessHtml();
    final vm = _viewModel('html-scroll', html);
    await _pumpReader(tester, vm, paginated: false);

    expect(find.byType(ReaderCurlPageView), findsNothing);
    expect(find.byType(HtmlWidget), findsOneWidget);
    final data = tester.widget<HtmlWidget>(find.byType(HtmlWidget)).html;
    expect(data, contains('<h2>第一章 山谷与钟楼</h2>'));
    expect(data, contains('<strong>加粗重点</strong>'));
    expect(data, contains('<blockquote'));
    expect(data, contains('<ul>'));
    expect(data, contains('第28段'));
    expect(find.textContaining('第28段', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
    vm.onClose();
  });
}
