// 分页引擎的正确性验证。
//
// 分页是「微信读书式左右翻页」的地基：切错页会直接表现成
// 「翻页后重复一段字」或「漏字」。这里用可判定的性质来验证，
// 不依赖具体字号/机型的像素值。
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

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
    final rejoined = pages.map((page) => page.text).join().replaceAll(
      RegExp(r'\s'),
      '',
    );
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
