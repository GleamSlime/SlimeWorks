// 分页引擎的正确性验证。
//
// 分页是「微信读书式左右翻页」的地基：切错页会直接表现成
// 「翻页后重复一段字」或「漏字」。这里用可判定的性质来验证，
// 不依赖具体字号/机型的像素值。
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart'
    show Align, Image, MediaQuery, MediaQueryData;
import 'package:material_ui/material_ui.dart'
    show
        Center,
        ClampingScrollPhysics,
        MaterialApp,
        Scaffold,
        ScrollController,
        SizedBox,
        SingleChildScrollView,
        ValueKey;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_paginator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const style = TextStyle(fontSize: 16, height: 1.8);
  const pageSize = Size(360, 600);

  /// 造一段有足够长度的中文（分页至少要能切出多页）
  String makeText(int paragraphs) {
    final buf = StringBuffer();
    for (var i = 0; i < paragraphs; i++) {
      buf.writeln('第${i + 1}段。山间的风把整片竹林都吹得沙沙作响，这是很久以前的故事了。');
    }
    return buf.toString();
  }

  test('切页后拼回去必须与原文一致（不丢字、不重复字）', () {
    final text = makeText(30);
    final pages = ReaderPaginator.paginate(
      text: text,
      size: pageSize,
      style: style,
    );

    expect(pages.length, greaterThan(1), reason: '这段文字应该被切成多页');

    // ★ 最关键的性质：所有页拼起来 == 原文（去掉各自尾部空白）
    final rejoined = pages.join('').replaceAll(RegExp(r'\s'), '');
    final original = text.replaceAll(RegExp(r'\s'), '');
    expect(rejoined, original, reason: '拼回去必须与原文逐字一致；不一致说明切点把字劈开或漏了字');
  });

  test('每页内容高度都不得超过页高', () {
    final text = makeText(30);
    final pages = ReaderPaginator.paginate(
      text: text,
      size: pageSize,
      style: style,
    );

    for (var i = 0; i < pages.length; i++) {
      final painter = TextPainter(
        text: TextSpan(text: pages[i], style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: pageSize.width);
      expect(
        painter.height,
        lessThanOrEqualTo(pageSize.height + 1),
        reason:
            '第 ${i + 1} 页高度 ${painter.height} 超过页高 ${pageSize.height}，'
            '渲染时会被裁掉一截',
      );
      painter.dispose();
    }
  });

  test('每页偏移指向规范化原文，页尾裁剪不累积漂移', () {
    final text = makeText(30);
    final pages = ReaderPaginator.paginateWithOffsets(
      text: text,
      size: pageSize,
      style: style,
    );
    expect(pages.length, greaterThan(1));
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    for (final page in pages) {
      expect(normalized.substring(page.startOffset), startsWith(page.text));
    }
    for (var index = 1; index < pages.length; index++) {
      expect(
        pages[index].startOffset,
        greaterThan(pages[index - 1].startOffset),
      );
    }
  });

  test('空文本返回单页空串，不返回空列表', () {
    final pages = ReaderPaginator.paginate(
      text: '',
      size: pageSize,
      style: style,
    );
    expect(pages.length, 1);
    expect(pages.first, '');
  });

  test('短文本只占一页，不做无意义切分', () {
    final pages = ReaderPaginator.paginate(
      text: '只有一句话。',
      size: pageSize,
      style: style,
    );
    expect(pages.length, 1);
    expect(pages.first.trim(), '只有一句话。');
  });

  test('固定宽图片在窄栏中等比缩小，只有高度的长图保留原尺寸语义', () {
    final wide = html_parser
        .parseFragment('<img width="1200" height="300"/>')
        .firstChild!;
    final wideStyles = readerHtmlBlockStyles(
      wide as dom.Element,
      lineHeight: 1.4,
      fontSize: 16,
    );
    expect(wideStyles?['max-width'], '100%');
    expect(wideStyles?['height'], 'auto');

    final tall = html_parser.parseFragment('<img height="1600"/>').firstChild!;
    final tallStyles = readerHtmlBlockStyles(
      tall as dom.Element,
      lineHeight: 1.4,
      fontSize: 16,
    );
    expect(tallStyles?['max-width'], '100%');
    expect(tallStyles?.containsKey('height'), isFalse);

    expect(readerHtmlImageHeight(wide, viewportWidth: 300), 75);
    expect(readerHtmlImageHeight(tall, viewportWidth: 300), 1600);
  });

  test('超高图片不会被截成页内假高度，后续段落仍单独成页', () {
    const html = '<p>前文</p><img width="100" height="1000"/><p>后文</p>';
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: pageSize,
      style: style,
    );
    expect(pages, hasLength(3));
    expect(readerHtmlVisibleText(pages[1].text), isEmpty);
    expect(readerHtmlVisibleText(pages[2].text), '后文');
    expect(pages.last.startOffset, 2);
  });

  test('外层 div 包住整章时仍逐段切页，不能把整章塞进一个页内滚动区', () {
    final paragraphs = List.generate(
      80,
      (i) =>
          '<p>第${i + 1}段。'
          '这是一段用于复现 EPUB 外层容器导致整章无法拆分的正文，'
          '每一段都应该参与真实高度测量并在页边界处断开。</p>',
    ).join();
    final html = '<div><div class="chapter">$paragraphs</div></div>';

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: pageSize,
      style: style,
    );

    expect(pages.length, greaterThan(3), reason: '80 段正文必须拆成多页');
    final expected = ReaderHtmlTextMap.fromHtml(html).text;
    final actual = pages
        .map((page) => ReaderHtmlTextMap.fromHtml(page.text).text)
        .join();
    expect(actual, expected, reason: '递归拆分后仍不能丢字或重复文字');
    for (final page in pages) {
      final analyzed = analyzeReaderHtml(page.text);
      expect(analyzed.visibleText.length, lessThan(expected.length));
    }
  });

  testWidgets('固定宽图片在窄栏中实际渲染不超出栏宽', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: HtmlWidget(
                '<img src="data:image/png;base64,'
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
                '" width="1200" height="300"/>',
                textStyle: style,
                customStylesBuilder: (element) => readerHtmlBlockStyles(
                  element,
                  lineHeight: 1.4,
                  fontSize: 16,
                ),
                renderMode: RenderMode.column,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final image = tester.getRect(find.byType(Image));
    expect(image.width, lessThanOrEqualTo(300));
    expect(image.height, closeTo(75, 1));
  });

  test('HTML 预处理统一缩放属性和内联样式中的宽高', () {
    final prepared = prepareReaderHtmlForWidth(
      '<img width="1200" height="300" '
      'style="width:1200px;height:300px"/>',
      maxWidth: 300,
    );
    expect(prepared, contains('width="300"'));
    expect(prepared, contains('height="75"'));
    final image =
        html_parser.parseFragment(prepared).firstChild! as dom.Element;
    expect(image.attributes['width'], '300');
    expect(image.attributes['height'], '75');
    expect(image.attributes['style'], contains('width:300px'));
    expect(image.attributes['style'], contains('height:75px'));

    final tall = prepareReaderHtmlForWidth(
      '<img height="1600"/>',
      maxWidth: 300,
    );
    final tallImage =
        html_parser.parseFragment(tall).firstChild! as dom.Element;
    expect(tallImage.attributes['height'], '1600');
  });

  testWidgets('内联固定宽高的图片在窄栏中仍按比例缩放', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: HtmlWidget(
                prepareReaderHtmlForWidth(
                  '<img src="data:image/png;base64,'
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
                  '" style="width:1200px;height:300px"/>',
                  maxWidth: 300,
                ),
                textStyle: style,
                customStylesBuilder: (element) => readerHtmlBlockStyles(
                  element,
                  lineHeight: 1.4,
                  fontSize: 16,
                ),
                renderMode: RenderMode.column,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final image = tester.getRect(find.byType(Image));
    expect(image.width, lessThanOrEqualTo(300));
    expect(image.height, closeTo(75, 1));
  });

  testWidgets('相邻段落不重复计入 margin 导致页底大片空白', (tester) async {
    final paragraphs = List.generate(24, (i) => '<p>短段落$i。</p>').join();
    const viewport = Size(590, 562);
    const htmlStyle = TextStyle(fontSize: 20, height: 1.4);
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: '<div>$paragraphs</div>',
      size: viewport,
      style: htmlStyle,
    );

    // 旧估算把每个 p 的 1em 上边距与 16px 下边距重复计算，第一页只放 8 段，
    // 底部留下约 180px 空白；修正后应放入 11 段且不需要页内滚动。
    expect(pages.length, greaterThan(1));
    expect(
      RegExp(r'<p\b').allMatches(pages.first.text).length,
      greaterThanOrEqualTo(11),
    );

    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: viewport.width,
            height: viewport.height,
            child: SingleChildScrollView(
              controller: controller,
              child: HtmlWidget(
                pages.first.text,
                textStyle: htmlStyle,
                customStylesBuilder: (element) => readerHtmlBlockStyles(
                  element,
                  lineHeight: 1.4,
                  fontSize: 20,
                ),
                renderMode: RenderMode.column,
                enableCaching: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(controller.position.maxScrollExtent, lessThanOrEqualTo(1));
  });

  testWidgets('段尾 br 不多算一整行，避免正文提前翻页留下空白', (tester) async {
    const viewport = Size(396, 500);
    const htmlStyle = TextStyle(fontSize: 20, height: 1.4, letterSpacing: 0.5);
    final html =
        '<div>${List.generate(14, (i) => '<p>短段落$i<br></p>').join()}</div>';

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: viewport,
      style: htmlStyle,
    );
    final firstPageParagraphs = RegExp(
      r'<p\b(?!\s+data-reader-page-ancestor)',
    ).allMatches(pages.first.text).length;
    expect(
      firstPageParagraphs,
      greaterThanOrEqualTo(9),
      reason: '段尾 br 不会额外占一行；旧估算每段多算 28px，导致第一页只放 6 段',
    );

    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: viewport.width,
            height: viewport.height,
            child: SingleChildScrollView(
              controller: controller,
              child: HtmlWidget(
                pages.first.text,
                textStyle: htmlStyle,
                customStylesBuilder: (element) => readerHtmlBlockStyles(
                  element,
                  lineHeight: 1.4,
                  fontSize: 20,
                ),
                renderMode: RenderMode.column,
                enableCaching: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.position.maxScrollExtent, lessThanOrEqualTo(1));
  });

  test('单独的 br 段落按一个空行估算，不按两行计算', () {
    const viewport = Size(396, 500);
    const htmlStyle = TextStyle(fontSize: 20, height: 1.4, letterSpacing: 0.5);
    final html =
        '<div>${List.generate(12, (i) => i.isEven ? '<p>短段落$i</p>' : '<p><br></p>').join()}</div>';

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: viewport,
      style: htmlStyle,
    );
    final firstPageBlocks = RegExp(
      r'<p\b(?!\s+data-reader-page-ancestor)',
    ).allMatches(pages.first.text).length;
    expect(
      firstPageBlocks,
      greaterThanOrEqualTo(9),
      reason: '每个空 br 段落实际约 20px 字号高度；旧估算按两行 56px，会提前换页',
    );
  });

  testWidgets('仅含全角空格的段落仍占一行和段后间距，不能按零高度分页', (tester) async {
    tester.view.physicalSize = const Size(428, 926);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const viewport = Size(401.7, 688);
    const htmlStyle = TextStyle(fontSize: 19, height: 1.473684);
    final html = List.generate(12, (i) => '<p>第$i句对白</p><p>　</p>').join();

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: viewport,
      style: htmlStyle,
      scaler: const TextScaler.linear(0.8235294),
    );
    final firstPageBlocks = RegExp(
      r'<p\b(?!\s+data-reader-page-ancestor)',
    ).allMatches(pages.first.text).length;
    expect(
      firstPageBlocks,
      lessThan(24),
      reason: '旧估算漏掉空段后会把 24 块全部放入一页；修复后必须重新切页',
    );

    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: viewport.width,
            height: viewport.height,
            child: SingleChildScrollView(
              controller: controller,
              child: MediaQuery(
                data: const MediaQueryData(
                  textScaler: TextScaler.linear(0.8235294),
                ),
                child: HtmlWidget(
                  pages.first.text,
                  textStyle: htmlStyle,
                  customStylesBuilder: (element) => readerHtmlBlockStyles(
                    element,
                    lineHeight: 1.473684,
                    fontSize: 19,
                  ),
                  renderMode: RenderMode.column,
                  enableCaching: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.position.maxScrollExtent, lessThanOrEqualTo(1));
  });

  test('无尺寸属性的 JPEG 按真实宽高比预留高度，避免图片页纵向溢出', () {
    final appSegment = <int>[
      0xFF,
      0xE0,
      0x01,
      0x60,
      ...List<int>.filled(350, 0x41),
    ];
    final jpeg = <int>[
      0xFF, 0xD8,
      ...appSegment,
      0xFF, 0xC0, 0x00, 0x11, 0x08,
      0x03, 0xB6, // 950
      0x02, 0x82, // 642
      0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
      0xFF, 0xD9,
    ];
    final uri = 'data:image/jpeg;base64,${base64Encode(jpeg)}';
    final html =
        '<p><img alt="006" src="$uri"><br></p>'
        '${List.generate(6, (i) => '<p>正文段落$i</p>').join()}';

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: const Size(401.7, 688.3),
      style: const TextStyle(fontSize: 19, height: 1.473684),
      scaler: const TextScaler.linear(0.8235294),
    );
    final firstPageParagraphs = RegExp(
      r'<p\b(?!\s+data-reader-page-ancestor)',
    ).allMatches(pages.first.text).length;

    expect(pages.length, greaterThan(1));
    expect(
      firstPageParagraphs,
      lessThanOrEqualTo(2),
      reason: '642×950 图片在 401.7 宽下约高 594.5px，旧估算按 401.7px 会塞入全部 7 段',
    );
  });

  testWidgets('标题、分割线和长图混排时不能漏算标题高度导致页内滚动', (tester) async {
    tester.view.physicalSize = const Size(428, 926);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final jpeg = <int>[
      0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08,
      0x06, 0xF4, // 1780
      0x04, 0xE8, // 1256
      0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
      0xFF, 0xD9,
    ];
    final uri = 'data:image/jpeg;base64,${base64Encode(jpeg)}';
    final html =
        '<title></title><h1 style="text-align: center;">&nbsp;插图</h1>'
        '<hr class="sigil_split_marker"><div data-reader-page-ancestor="true" '
        'style="margin:0;padding:0;"><br></div>'
        '<h2 style="text-align: center;">第一卷</h2>'
        '<div data-reader-page-ancestor="true" style="margin:0;padding:0;">'
        '<img alt="01" src="$uri"></div>';
    const viewport = Size(401.7, 688.3);
    const htmlStyle = TextStyle(fontSize: 19, height: 1.473684);
    const scaler = TextScaler.linear(0.8235294);

    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: viewport,
      style: htmlStyle,
      scaler: scaler,
    );
    expect(pages.length, greaterThan(1));
    expect(pages.first.text, isNot(contains('<img')));
    expect(pages.elementAt(1).text, contains('<img'));

    for (final page in pages.take(2)) {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: viewport.width,
              height: viewport.height,
              child: SingleChildScrollView(
                controller: controller,
                child: MediaQuery(
                  data: const MediaQueryData(textScaler: scaler),
                  child: HtmlWidget(
                    page.text,
                    textStyle: htmlStyle,
                    customStylesBuilder: (element) => readerHtmlBlockStyles(
                      element,
                      lineHeight: 1.473684,
                      fontSize: 19,
                    ),
                    renderMode: RenderMode.column,
                    enableCaching: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        controller.position.maxScrollExtent,
        lessThanOrEqualTo(1),
        reason:
            '页面包含：${page.text.replaceAll(RegExp(r'data:image/[^"]+'), '<image>')}',
      );
    }
  });

  test('混合行内样式的段落不会因词间空格丢失而导致整章回退', () {
    final paragraphs = List.generate(
      40,
      (i) =>
          '<p>第$i段 Hello <b>world</b> and <em>friends</em>。'
          '这是一段足够长的正文，用于验证多个混合行内样式段落仍能正常分页。</p>',
    ).join();
    final html = '<div class="chapter">$paragraphs</div>';
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: pageSize,
      style: style,
    );

    expect(pages.length, greaterThan(1), reason: '不能因拼回文本不一致回退成整章一页');
    final actual = pages
        .map((page) => ReaderHtmlTextMap.fromHtml(page.text).text)
        .join();
    expect(actual, ReaderHtmlTextMap.fromHtml(html).text);
  });

  test('超长 span 段落仍应继续拆分且不丢文字', () {
    final text = List.generate(40, (i) => '这是第$i句超长段落正文。').join();
    final html = '<div><p><span class="c">$text</span></p></div>';
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: pageSize,
      style: style,
    );
    final actual = pages
        .map((page) => ReaderHtmlTextMap.fromHtml(page.text).text)
        .join();
    expect(actual, ReaderHtmlTextMap.fromHtml(html).text);
    expect(pages.length, greaterThan(1));
  });

  testWidgets('外层 div 章节的每个分页都不应再出现页内纵向滚动', (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final paragraphs = List.generate(
      50,
      (i) =>
          '<p>第${i + 1}段。'
          '这是用于验证分页后不需要继续向下滚动的正文内容。</p>',
    ).join();
    final html = '<div>$paragraphs</div>';
    const viewport = Size(360, 500);
    final pages = ReaderPaginator.paginateHtmlWithOffsets(
      html: html,
      size: viewport,
      style: style,
    );
    expect(pages.length, greaterThan(1));

    for (var i = 0; i < pages.length; i++) {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: viewport.width,
                height: viewport.height,
                child: SingleChildScrollView(
                  key: ValueKey(i),
                  controller: scrollController,
                  physics: const ClampingScrollPhysics(),
                  child: HtmlWidget(
                    pages[i].text,
                    textStyle: style,
                    customStylesBuilder: (element) => readerHtmlBlockStyles(
                      element,
                      lineHeight: 1.8,
                      fontSize: 16,
                    ),
                    renderMode: RenderMode.column,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        scrollController.position.maxScrollExtent,
        lessThanOrEqualTo(1),
        reason:
            '第 ${i + 1}/${pages.length} 页仍有 '
            '${scrollController.position.maxScrollExtent}px '
            '藏在页内滚动区，说明它没有被真正切分',
      );
    }
  });

  test('跨窗口分页不丢字，且每页仍不超过页高', () async {
    // 分段排版后，窗口衔接处的页不能重复/漏字，也不能把超页的字塞进一页
    final text = makeText(900);
    expect(text.length, greaterThan(ReaderPaginator.windowChars * 2));
    final pages = await ReaderPaginator.paginateWithOffsetsAsync(
      text: text,
      size: pageSize,
      style: style,
    );
    expect(pages.length, greaterThan(1));
    final rejoined = pages
        .map((page) => page.text)
        .join()
        .replaceAll(RegExp(r'\s'), '');
    expect(rejoined, text.replaceAll(RegExp(r'\s'), ''));

    for (var i = 0; i < pages.length; i++) {
      final painter = TextPainter(
        text: TextSpan(text: pages[i].text, style: style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: pageSize.width);
      expect(
        painter.height,
        lessThanOrEqualTo(pageSize.height + 1),
        reason: '第 ${i + 1} 页超过页高，说明窗口衔接处算错了页边界',
      );
      painter.dispose();
    }
  });

  test('异步分页支持取消，取消后不再返回页面', () async {
    final text = makeText(900);
    final pages = await ReaderPaginator.paginateWithOffsetsAsync(
      text: text,
      size: pageSize,
      style: style,
      isCancelled: () => true,
    );
    expect(pages, isEmpty);
  });

  test('字号变大时页数必须变多（分页真的跟着排版走）', () {
    final text = makeText(30);
    final small = ReaderPaginator.paginate(
      text: text,
      size: pageSize,
      style: const TextStyle(fontSize: 14, height: 1.6),
    );
    final large = ReaderPaginator.paginate(
      text: text,
      size: pageSize,
      style: const TextStyle(fontSize: 24, height: 1.8),
    );
    expect(
      large.length,
      greaterThan(small.length),
      reason: '字号调大后每页能放的字变少，页数必须增加',
    );
  });

  test('桌面行宽随窗口铺开，既不顶边也不铺满整屏', () {
    // 1440 宽窗口：820 死卡会留出 310 的空白，改成按比例铺开后是 201.6
    expect(desktopReaderMaxContentWidth(1440), closeTo(1036.8, 0.1));
    expect(desktopReaderHorizontalPadding(1440), closeTo(201.6, 0.1));
    // 1920 宽窗口仍有行长上限，避免整屏一行读到眼酸
    expect(desktopReaderMaxContentWidth(1920), 1320);
    expect(desktopReaderHorizontalPadding(1920), closeTo(300, 0.1));
    // 窄窗口保持基础行宽，但两侧至少各留 56 的呼吸，不会把正文顶到边
    expect(desktopReaderMaxContentWidth(900), closeTo(788, 0.1));
    expect(desktopReaderHorizontalPadding(900), closeTo(56, 0.1));
    expect(desktopReaderMaxContentWidth(600), lessThan(600));
  });

  test('长按后 tracker 保持选择状态，复位后才允许下一次翻页手势', () async {
    final tracker = ReaderPageDragTracker();
    tracker.onPointerDown(
      const PointerDownEvent(pointer: 7),
      hasSelection: false,
    );
    await Future<void>.delayed(
      kLongPressTimeout + const Duration(milliseconds: 10),
    );

    expect(tracker.selectionGesture, isTrue);
    expect(
      tracker.onPointerMove(
        const PointerMoveEvent(pointer: 7, position: Offset(80, 20)),
      ),
      isFalse,
    );
    tracker.reset();
    expect(tracker.selectionGesture, isFalse);

    tracker.onPointerDown(
      const PointerDownEvent(pointer: 8, timeStamp: Duration.zero),
      hasSelection: false,
    );
    expect(tracker.selectionGesture, isFalse);
    tracker.reset();
  });

  test('滚轮翻页：阈值累积、方向翻转与冷却期不连翻', () {
    final turns = <int>[];
    final pager = ReaderWheelPageTurner(turnPage: turns.add);
    void scroll(double dy, int atMs) => pager.handle(
      PointerScrollEvent(
        timeStamp: Duration(milliseconds: atMs),
        scrollDelta: Offset(0, dy),
      ),
    );

    scroll(40, 0); // 未达阈值，不翻页
    expect(turns, isEmpty);
    scroll(40, 20); // 累积过阈值 → 翻一页
    expect(turns, <int>[1]);
    scroll(300, 60); // 紧随其后的惯性滚动落在冷却期内
    expect(turns, <int>[1]);
    scroll(300, 500); // 冷却结束，继续滚继续翻
    expect(turns, <int>[1, 1]);
    scroll(-300, 1000); // 反向滚动回上一页
    expect(turns, <int>[1, 1, -1]);
    pager.reset();
  });
}
