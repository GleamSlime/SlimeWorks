import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/pages/collection/library/library_cached_books_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

class _FakeDetailsService extends NovelDetailsService {
  @override
  Future<NovelDetailsData> fetch(NovelMetadata novel) async => NovelDetailsData(
    novelId: novel.id,
    readingSeconds: 0,
    wordCount: 1200,
    chapterCount: 1,
    chapters: const <NovelChapterSummary>[
      NovelChapterSummary(index: 0, title: '第一章'),
    ],
  );
}

NovelMetadata _book(
  String id,
  String filePath, {
  String title = '测试之书',
  String? author = '作者甲',
  double progress = 0.4,
  List<String> tags = const <String>['科幻', '冒险'],
}) => NovelMetadata(
  id: id,
  title: title,
  author: author,
  filePath: filePath,
  format: NovelFormat.epub,
  fileSize: BigInt.from(2048),
  modifiedAt: 0,
  addedAt: 0,
  progress: progress,
  isFavorite: false,
  tags: tags,
);

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: '等待书籍缓存异步状态超时');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('slime_book_cache_ui_');
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    getIt.registerSingleton<NovelDetailsService>(_FakeDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    // 详情页下载按钮已移到桌面顶栏，顶栏渲染需要 GetX 侧栏控制器。
    Get.put<SidebarController>(SidebarController());
  });

  tearDown(() async {
    Get.delete<SidebarController>(force: true);
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  BookCacheService registerCacheService({
    NovelRemoteFileDownloader? downloader,
  }) {
    final service = BookCacheService(
      rootDirOverride: '${tempDir.path}/cache',
      remoteFileDownloader: downloader,
    );
    getIt.registerSingleton<BookCacheService>(service);
    return service;
  }

  testWidgets('详情页下载按钮三态切换且释放缓存不删除原始文件', (tester) async {
    final source = File('${tempDir.path}/detail.epub')
      ..writeAsStringSync('origin-content');
    final service = registerCacheService();
    final novel = _book('detail-1', source.path);

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: novel),
      withTopBar: true,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-download')), findsOneWidget);
    expect(find.byTooltip('下载并缓存书籍'), findsOneWidget);
    expect(find.text('下载'), findsNothing, reason: '顶栏只显示下载图标');

    await tester.tap(find.byKey(const ValueKey('detail-download')));
    await _pumpUntil(tester, () => service.isCached('detail-1'));
    await tester.pump();
    expect(find.byTooltip('已下载，点击释放缓存'), findsOneWidget);
    expect(find.text('已下载'), findsNothing, reason: '完成态仅用单个图标表示');
    expect(source.existsSync(), isTrue);
    expect(source.readAsStringSync(), 'origin-content');

    await tester.tap(find.byKey(const ValueKey('detail-download')));
    await _pumpUntil(tester, () => !service.isCached('detail-1'));
    await tester.pump();
    expect(find.byTooltip('下载并缓存书籍'), findsOneWidget);
    expect(source.existsSync(), isTrue);
  });

  testWidgets('详情页远程下载中显示进度状态，完成后变为已下载', (tester) async {
    final started = Completer<void>();
    final finish = Completer<void>();
    final service = registerCacheService(
      downloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            onProgress?.call(5, 10);
            if (!started.isCompleted) started.complete();
            await finish.future;
            File(savePath).writeAsStringSync('remote-book');
            onProgress?.call(10, 10);
          },
    );
    final novel = _book('remote:node-a:raw-1', '/remote/raw-1.epub');

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: novel),
      withTopBar: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-download')));
    await _pumpUntil(tester, () => started.isCompleted);
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').contains('下载中'),
      ),
      findsOneWidget,
    );

    finish.complete();
    await _pumpUntil(tester, () => service.isCached(novel.id));
    await tester.pump();
    expect(find.byTooltip('已下载，点击释放缓存'), findsOneWidget);
  });

  testWidgets('外部删除缓存后详情页状态同步回未下载', (tester) async {
    final source = File('${tempDir.path}/sync.epub')
      ..writeAsStringSync('sync-content');
    final service = registerCacheService();
    final novel = _book('sync-1', source.path);
    await tester.runAsync(() => service.cacheBook(novel));

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: novel),
      withTopBar: true,
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('已下载，点击释放缓存'), findsOneWidget);

    await tester.runAsync(() => service.remove(novel.id));
    await tester.pump();
    expect(find.byTooltip('下载并缓存书籍'), findsOneWidget);
  });

  testWidgets('已缓存列表展示单本/总大小，支持左滑删除与多选批量删除', (tester) async {
    final first = File('${tempDir.path}/first.epub')
      ..writeAsBytesSync(List<int>.filled(2048, 1));
    final second = File('${tempDir.path}/second.epub')
      ..writeAsBytesSync(List<int>.filled(1024, 2));
    final service = registerCacheService();
    final firstNovel = _book('first', first.path, title: '第一本');
    final secondNovel = _book('second', second.path, title: '第二本');
    await tester.runAsync(() async {
      await service.cacheBook(firstNovel);
      await service.cacheBook(secondNovel);
    });

    await pumpAppPage(tester, const LibraryCachedBooksScreen());
    await tester.pumpAndSettle();

    expect(find.text('已缓存 2 本'), findsOneWidget);
    expect(
      find.text('总大小 ${formatFileSize(BigInt.from(3072))}'),
      findsOneWidget,
    );
    expect(
      find.textContaining(formatFileSize(BigInt.from(2048))),
      findsWidgets,
    );
    expect(find.text('第一本'), findsOneWidget);
    expect(find.text('第二本'), findsOneWidget);

    // 左滑删除第一本
    await tester.drag(
      find.byKey(const ValueKey('cached-book-first')),
      const Offset(-900, 0),
    );
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => !service.isCached('first'));
    await tester.pump();
    expect(find.text('已缓存 1 本'), findsOneWidget);
    expect(find.text('第一本'), findsNothing);
    expect(first.existsSync(), isTrue);

    // 多选批量删除剩余一本
    await tester.tap(find.byKey(const ValueKey('cached-books-select-toggle')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('cached-book-check-second')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('cached-book-check-second')));
    await tester.pump();
    expect(find.text('删除选中 (1)'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('cached-books-delete-selected')),
    );
    await tester.pump();
    await _pumpUntil(tester, () => service.cachedBooks.isEmpty);
    await tester.pump();
    expect(find.text('还没有缓存书籍'), findsOneWidget);
    expect(second.existsSync(), isTrue);
  });

  testWidgets('共享书籍列表卡片展示作者、标签与阅读进度', (tester) async {
    final metadata = _book(
      'shared-1',
      '/books/shared.epub',
      author: '作者乙',
      tags: const <String>['科幻', '冒险'],
      progress: 0.4,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryBookListTile(
            metadata: metadata,
            reason: '相似标签：科幻',
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.textContaining('作者乙'), findsOneWidget);
    expect(find.text('科幻 · 冒险'), findsOneWidget);
    expect(find.text('在读'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    expect(find.text('相似标签：科幻'), findsOneWidget);
    expect(find.textContaining('2.00 KB'), findsOneWidget);
  });
}
