import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/pages/collection/library/components/library_search_book_matches.dart';
import 'package:slime_works/pages/collection/library/library_search_screen.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

void main() {
  tearDown(() async {
    await getIt.reset();
  });

  testWidgets('书籍搜索结果显示封面、文件大小和醒目的收藏状态', (tester) async {
    final metadata = NovelMetadata(
      id: 'novel-1',
      title: '搜索结果里的书',
      filePath: '/books/novel.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(2 * 1024 * 1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0.2,
      isFavorite: true,
      tags: const ['奇幻'],
      coverPath:
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibrarySearchResultTile(metadata: metadata, onTap: () {}),
        ),
      ),
    );

    expect(find.textContaining('2.00 MB'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-search-favorite')),
      findsOneWidget,
    );
    expect(find.text('已收藏'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is DrawIcon && widget.icon == StrokeIcons.favorite,
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('library-search-cover')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library-search-cover')),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
  });

  testWidgets('隐私模式不显示收藏标记或标题文字封面', (tester) async {
    final prefs = MediaPrefsService();
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(prefs);
    }
    prefs.privacyMode.value = true;
    final metadata = NovelMetadata(
      id: 'novel-private',
      title: '不能泄露的书名',
      filePath: '/books/private.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: true,
      tags: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibrarySearchResultTile(metadata: metadata, onTap: () {}),
        ),
      ),
    );

    expect(find.text('已收藏'), findsNothing);
    expect(find.byKey(const ValueKey('library-search-favorite')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library-search-cover')),
        matching: find.byType(Image),
      ),
      findsNothing,
    );
    expect(find.text('不能泄露的书名'), findsNothing);
  });

  testWidgets('全文搜索卡片右侧提供展开按钮且不触发打开书籍', (tester) async {
    var opened = 0;
    var toggled = 0;
    final metadata = NovelMetadata(
      id: 'novel-expand',
      title: '可展开结果',
      filePath: '/books/expand.epub',
      format: NovelFormat.epub,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: false,
      tags: const [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibrarySearchResultTile(
            metadata: metadata,
            onTap: () => opened++,
            expandable: true,
            onToggleExpand: () => toggled++,
          ),
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey('library-search-toggle-novel-expand')),
    );
    expect(toggled, 1);
    expect(opened, 0);
  });

  testWidgets('展开后的正文概览显示章节、摘要并高亮关键词', (tester) async {
    final match = LibrarySearchBookMatch.fromNodePayload(<String, dynamic>{
      'chapter_index': 2,
      'chapter_title': '第三章 风起',
      'position': 42,
      'snippet': '这是包含关键词的正文摘要',
    });
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibrarySearchExpandedPanel(
            keyword: '关键词',
            loading: false,
            matches: [match],
            error: null,
            onTapMatch: (_) => tapped++,
          ),
        ),
      ),
    );

    expect(find.text('第三章 风起'), findsOneWidget);
    expect(find.textContaining('关键词', findRichText: true), findsWidgets);
    final richTexts = tester
        .widgetList<RichText>(find.byType(RichText))
        .where((w) => w.text.toPlainText().contains('关键词'));
    expect(richTexts, isNotEmpty);
    final span = richTexts.first.text as TextSpan;
    final highlighted = (span.children ?? const <InlineSpan>[])
        .whereType<TextSpan>()
        .where((s) => s.text == '关键词');
    expect(highlighted, isNotEmpty);

    await tester.tap(find.text('第三章 风起'));
    expect(tapped, 1);
  });

  testWidgets('没有图片封面的书籍显示标题文字封面', (tester) async {
    final metadata = NovelMetadata(
      id: 'novel-no-cover',
      title: '星海远航',
      filePath: '/books/none.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: false,
      tags: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibrarySearchResultTile(metadata: metadata, onTap: () {}),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library-search-cover')),
        matching: find.byType(NovelTextCover),
      ),
      findsOneWidget,
    );
  });
}
