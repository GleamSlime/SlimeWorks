import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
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
