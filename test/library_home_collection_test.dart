import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';
import 'package:slime_works/pages/collection/library/components/library_home_view.dart';
import 'package:slime_works/pages/collection/library/library_home_collection_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

NovelMetadata _book(
  String id,
  String title, {
  bool isFavorite = false,
  int? lastReadAt,
  double progress = 0,
}) => NovelMetadata(
  id: id,
  title: title,
  author: '作者甲',
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: progress,
  lastReadAt: lastReadAt,
  isFavorite: isFavorite,
  tags: const <String>['科幻'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  test('首页列表类型标识解析并在未知值时回退收藏', () {
    for (final kind in LibraryHomeCollectionKind.values) {
      expect(
        LibraryHomeCollectionKind.fromRouteValue(kind.routeValue),
        kind,
      );
    }
    expect(
      LibraryHomeCollectionKind.fromRouteValue('unknown'),
      LibraryHomeCollectionKind.favorites,
    );
    expect(LibraryHomeCollectionKind.fromRouteValue(null), LibraryHomeCollectionKind.favorites);
  });

  test('收藏与最近阅读数据源包含全部本机/远程记录且不裁剪完整列表', () {
    final vm = Get.put(NovelLibraryViewModel());
    final now = DateTime.now().millisecondsSinceEpoch;
    final books = <NovelMetadata>[
      for (var i = 0; i < NovelLibraryViewModel.readingHistoryLimit + 5; i++)
        _book(
          'remote-book-$i',
          '最近读的书$i',
          lastReadAt: now - i * 1000,
          isFavorite: i.isEven,
        ),
    ];
    vm.novels.assignAll([_book('local-fav', '本机收藏', isFavorite: true)]);
    vm.remoteNovels.assignAll(books);

    expect(vm.favoriteNovels.map((n) => n.id), contains('local-fav'));
    expect(vm.favoriteNovels.every((n) => n.isFavorite), isTrue);
    expect(vm.allReadingHistory.length, books.length);
    expect(
      vm.readingHistory.length,
      NovelLibraryViewModel.readingHistoryLimit,
    );
    expect(vm.allReadingHistory.first.id, 'remote-book-0');
  });

  test('阅读时间最长按累计时长倒序且过滤未阅读书籍', () {
    final books = <NovelMetadata>[
      _book('a', 'A'),
      _book('b', 'B'),
      _book('c', 'C'),
      _book('d', 'D'),
    ];
    final seconds = <String, int>{'a': 100, 'b': 7200, 'c': 600};
    final result = libraryMostReadBooks(books, (id) => seconds[id] ?? 0);
    expect(result.map((n) => n.id).toList(), <String>['b', 'c', 'a']);
  });

  testWidgets('首页展示我的收藏区块与三个更多入口', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    final now = DateTime.now().millisecondsSinceEpoch;
    vm.novels.assignAll(<NovelMetadata>[
      _book('fav', '收藏之书', isFavorite: true, lastReadAt: now),
      _book('recent', '最近读的书', lastReadAt: now - 1000, progress: 0.3),
    ]);
    final stats = NovelReadingStatsService();
    stats.readingSeconds['fav'] = 600;
    stats.readingSeconds['recent'] = 7200;
    getIt.registerSingleton<NovelReadingStatsService>(stats);

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
      size: const Size(1200, 2600),
    );
    await tester.pumpAndSettle();

    // 首页小组件默认也含「我的收藏」，区块标题与小组件标题同时存在。
    expect(find.text('我的收藏'), findsWidgets);
    expect(find.text('收藏之书'), findsWidgets);
    expect(
      find.byKey(const ValueKey('library-home-more-我的收藏')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-home-more-最近阅读')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-home-more-阅读时间最长')),
      findsOneWidget,
    );
  });

  testWidgets('我的收藏完整页只展示收藏书籍', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    vm.novels.assignAll(<NovelMetadata>[
      _book('fav-a', '收藏甲', isFavorite: true),
      _book('plain-b', '普通乙'),
    ]);
    vm.remoteNovels.assignAll(<NovelMetadata>[
      _book('remote:c:raw-c', '远程收藏丙', isFavorite: true),
    ]);
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.favorites,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-collection-item-fav-a')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home-collection-item-remote:c:raw-c')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('home-collection-item-plain-b')), findsNothing);
    expect(find.text('共 2 本'), findsOneWidget);
  });

  testWidgets('我的收藏完整页移动端顶部避开 AppBar', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    vm.novels.assignAll(<NovelMetadata>[
      _book('fav-a', '收藏甲', isFavorite: true),
    ]);
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(390);

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.favorites,
      ),
      size: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final appBarRect = tester.getRect(find.byType(AppBar));
    final summaryRect = tester.getRect(
      find.byKey(const ValueKey('home-collection-summary')),
    );
    expect(
      summaryRect.top,
      greaterThanOrEqualTo(appBarRect.bottom - 0.5),
      reason: '列表顶部安全距离必须避开顶栏，不能被 AppBar 盖住',
    );
  });

  testWidgets('阅读时间最长完整页按累计时长排序并展示时长', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    vm.novels.assignAll(<NovelMetadata>[
      _book('short', '读得少'),
      _book('long', '读得最久'),
      _book('mid', '读得中等'),
      _book('none', '未阅读'),
    ]);
    final stats = NovelReadingStatsService();
    stats.readingSeconds['short'] = 600;
    stats.readingSeconds['long'] = 7200;
    stats.readingSeconds['mid'] = 1800;
    getIt.registerSingleton<NovelReadingStatsService>(stats);

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.mostRead,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('共 3 本'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-collection-item-none')), findsNothing);
    expect(
      tester.getTopLeft(find.text('读得最久')).dy,
      lessThan(tester.getTopLeft(find.text('读得中等')).dy),
    );
    expect(
      tester.getTopLeft(find.text('读得中等')).dy,
      lessThan(tester.getTopLeft(find.text('读得少')).dy),
    );
    expect(find.textContaining('累计阅读 2 小时'), findsOneWidget);
  });

  testWidgets('最近阅读完整页按最后阅读时间倒序', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    final now = DateTime.now().millisecondsSinceEpoch;
    vm.novels.assignAll(<NovelMetadata>[
      _book('old', '较早读的书', lastReadAt: now - 86400000),
      _book('new', '刚刚读的书', lastReadAt: now),
      _book('mid', '中间读的书', lastReadAt: now - 3600000),
      _book('unread', '还没读的书'),
    ]);
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.recent,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('共 3 本'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-collection-item-unread')), findsNothing);
    expect(
      tester.getTopLeft(find.text('刚刚读的书')).dy,
      lessThan(tester.getTopLeft(find.text('中间读的书')).dy),
    );
    expect(
      tester.getTopLeft(find.text('中间读的书')).dy,
      lessThan(tester.getTopLeft(find.text('较早读的书')).dy),
    );
  });

  testWidgets('完整页上拉加载下一页直至没有更多', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    vm.novels.assignAll(<NovelMetadata>[
      for (var i = 0; i < 55; i++)
        _book('b$i', '收藏书$i', isFavorite: true),
    ]);
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.favorites,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('共 55 本'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home-collection-item-b50')),
      findsNothing,
    );

    final listFinder = find.byKey(const ValueKey('home-collection-list'));
    for (var i = 0; i < 4; i++) {
      await tester.drag(listFinder, const Offset(0, -12000));
      await tester.pumpAndSettle();
    }

    expect(
      find.byKey(const ValueKey('home-collection-no-more')),
      findsOneWidget,
    );
    expect(find.text('没有更多了'), findsOneWidget);
  });

  testWidgets('收藏为空时展示空状态', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    vm.novels.assignAll(<NovelMetadata>[_book('plain', '普通书')]);
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );

    await pumpAppPage(
      tester,
      const LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.favorites,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-collection-empty')), findsOneWidget);
    expect(find.text('还没有收藏的书籍'), findsOneWidget);
  });
}
