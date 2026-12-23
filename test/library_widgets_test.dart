import 'dart:io';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_head.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/collection/library/collection_library_screen.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_book_info_dialog.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:slime_works/pages/collection/library/components/library_home_view.dart';
import 'package:slime_works/pages/collection/library/components/library_search_panel.dart';
import 'package:slime_works/pages/collection/library/library_cached_books_screen.dart';
import 'package:slime_works/pages/collection/library/library_search_screen.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

class _StubNodeSettingsService extends NodeSettingsService {
  /// 记录操作菜单收藏是否真的把请求发到了节点。
  int favoriteCalls = 0;
  String? lastFavoriteNovelId;
  bool? lastFavoriteValue;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'remote-book',
        'title': '星海远航',
        'chapter_count': 2,
        'is_favorite': lastFavoriteValue ?? false,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async {
    return <Map<String, dynamic>>[];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeRecentNovels(
    NodeEndpoint node, {
    int limit = 50,
  }) async {
    return <Map<String, dynamic>>[];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelContent({
    required String nodeId,
    required String filePath,
  }) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{'title': '第一章', 'index': 0},
      <String, dynamic>{'title': '第二章', 'index': 1},
    ];
  }

  @override
  Future<String> fetchNodeChapterContent({
    required String nodeId,
    required String filePath,
    required int chapterIndex,
    bool inlineImages = false,
  }) async {
    return chapterIndex == 0 ? '合成科幻正文第一段。' : '合成科幻正文第二段。';
  }

  @override
  Future<void> updateNodeNovelProgress({
    required String nodeId,
    required String novelId,
    required double progress,
  }) async {}

  @override
  Future<void> setNodeNovelFavorite({
    required String nodeId,
    required String novelId,
    required bool isFavorite,
  }) async {
    favoriteCalls++;
    lastFavoriteNovelId = novelId;
    lastFavoriteValue = isFavorite;
  }
}

NovelMetadata _book(
  String id,
  String title, {
  NovelFormat format = NovelFormat.txt,
  List<String> tags = const <String>[],
}) => NovelMetadata(
  id: id,
  title: title,
  filePath: '/books/$id.txt',
  format: format,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: tags,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NovelLibraryViewModel vm;
  late _StubNodeSettingsService nodeService;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    vm = Get.put(NovelLibraryViewModel());
    NovelLibraryViewModel.coverExistenceChecker = (paths) async {
      return <String, bool>{for (final path in paths) path: false};
    };
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  Future<void> pumpLibraryWithSearchRoute(WidgetTester tester) async {
    registerPageServices();
    tester.view.physicalSize = kTestWindowSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/collection/library',
      routes: AppRoutes.preserveNavigationState([
        ShellRoute(
          builder: (context, state, child) => Column(
            children: [const DesktopTopBar(), Expanded(child: child)],
          ),
          routes: [
            GoRoute(
              path: '/collection/library',
              builder: (context, state) => const CollectionLibraryScreen(),
            ),
            GoRoute(
              path: '/collection/library/search',
              builder: (context, state) {
                final extra = state.extra;
                return LibrarySearchScreen(
                  request: extra is LibrarySearchRequest ? extra : null,
                );
              },
            ),
          ],
        ),
      ]),
    );
    final previousRouter = AppRoutes.router;
    AppRoutes.router = router;
    addTearDown(() {
      AppRoutes.router = previousRouter;
      router.dispose();
    });
    await tester.pumpWidget(
      MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: router,
        builder: (context, child) => Material(
          color: AppSemantic.of(context).canvas,
          child: FeedbackPortal(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('移动端书库根页签在顶栏内居中且总览卡不重复补留白', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    registerPageServices();
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    getIt<DesktopScreenProvider>().setWidth(390);
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      size: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final appBarRect = tester.getRect(find.byType(AppBar));
    final tabsRect = tester.getRect(find.byType(LibraryRootTabs));
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(LibraryRootTabs),
      ),
      findsOneWidget,
      reason: '根页签必须显示在移动端顶栏内',
    );
    expect(tabsRect.top, greaterThanOrEqualTo(appBarRect.top - 0.5));
    expect(tabsRect.bottom, lessThanOrEqualTo(appBarRect.bottom + 0.5));
    expect(
      tabsRect.center.dx,
      closeTo(390 / 2, 2.0),
      reason: '根页签应在顶栏水平居中',
    );
    expect(
      find.textContaining('当前书籍'),
      findsNothing,
      reason: '移动端顶栏不再显示当前书籍计数',
    );

    final titleRect = tester.getRect(find.text('我的书库'));
    final m = AppTheme.metrics;
    expect(
      titleRect.top - appBarRect.bottom,
      closeTo(m.kSpace24 + m.kSpace20, 1.0),
      reason: '总览卡顶部留出投影空间，不能重复叠加顶栏高度',
    );
  });

  testWidgets('桌面端书库根页签在顶栏正中显示', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
    );
    await tester.pumpAndSettle();

    final barRect = tester.getRect(find.byType(DesktopTopBar));
    final tabsRect = tester.getRect(find.byType(LibraryRootTabs));
    expect(
      find.descendant(
        of: find.byType(DesktopTopBar),
        matching: find.byType(LibraryRootTabs),
      ),
      findsOneWidget,
      reason: '根页签应显示在桌面顶栏内',
    );
    expect(
      tabsRect.center.dx,
      closeTo(barRect.center.dx, 1.0),
      reason: '根页签应在整条顶栏水平居中',
    );
    expect(tabsRect.top, greaterThanOrEqualTo(barRect.top - 0.5));
    expect(tabsRect.bottom, lessThanOrEqualTo(barRect.bottom + 0.5));
    expect(
      find.textContaining('当前书籍'),
      findsNothing,
      reason: '桌面顶栏不再显示当前书籍计数',
    );
  });

  testWidgets('根页签固定在顶栏内，内容滚动后仍可见可点', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    registerPageServices();
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    getIt<DesktopScreenProvider>().setWidth(390);
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      size: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final appBarRect = tester.getRect(find.byType(AppBar));
    final tabsRect = tester.getRect(find.byType(LibraryRootTabs));
    final capsule = tester.widget<Container>(
      find.byKey(const ValueKey('library-root-tabs-capsule')),
    );
    final decoration = capsule.decoration! as BoxDecoration;
    expect(
      decoration.color!.a,
      lessThan(1.0),
      reason: '页签胶囊应保持半透明，不能是实心不透明背景',
    );

    final titleBefore = tester.getRect(find.text('我的书库'));
    expect(
      titleBefore.top,
      greaterThanOrEqualTo(appBarRect.bottom),
      reason: '正文首屏应在顶栏下方开始',
    );
    await tester.drag(find.byType(LibraryHomeView), const Offset(0, -220));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final titleAfter = tester.getRect(find.text('我的书库'));
    expect(
      titleAfter.top,
      lessThan(titleBefore.top),
      reason: '内容应能滚动到透明顶栏下方',
    );
    expect(
      tester.getRect(find.byType(LibraryRootTabs)).top,
      closeTo(tabsRect.top, 0.5),
      reason: '内容滚动时页签应固定在顶栏内',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('library-root-tab-grid')),
      findsOneWidget,
      reason: '内容滚动后顶栏页签仍可点击切换',
    );
  });

  testWidgets('缓存页签在本页切换，仅书籍页签显示工具栏', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    registerPageServices();
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    final cacheDir = Directory.systemTemp.createTempSync('slime_library_tab_');
    addTearDown(() {
      if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
    });
    getIt.registerSingleton<BookCacheService>(
      BookCacheService(rootDirOverride: cacheDir.path),
    );
    getIt<DesktopScreenProvider>().setWidth(390);
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      size: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 首页不显示书籍工具栏，但顶栏高度保持稳定。
    expect(find.byKey(const ValueKey('clear-library-button')), findsNothing);
    final homeAppBarHeight = tester.getRect(find.byType(AppBar)).height;

    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('缓存'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('library-root-tab-cached')),
      findsOneWidget,
      reason: '缓存页签应在书库本页切换',
    );
    expect(find.byType(LibraryCachedBooksView), findsOneWidget);
    expect(
      find.byType(LibraryCachedBooksScreen),
      findsNothing,
      reason: '点击缓存页签不能新开独立缓存页面',
    );
    expect(find.byKey(const ValueKey('clear-library-button')), findsNothing);
    expect(
      tester.getRect(find.byType(AppBar)).height,
      closeTo(homeAppBarHeight, 0.5),
      reason: '首页与缓存页签切换时顶栏高度不能变化',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('library-root-tab-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('clear-library-button')), findsOneWidget);
    expect(
      tester.getRect(find.byType(AppBar)).height,
      closeTo(homeAppBarHeight, 0.5),
      reason: '切换书籍页签时顶栏高度不能变化',
    );
  });

  testWidgets('顶部页签切换时指示器平滑移动且内容淡入切换', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final indicator = find.byKey(const ValueKey('library-root-tab-indicator'));
    expect(indicator, findsOneWidget);
    final initialLeft = tester.getRect(indicator).left;
    expect(
      find.byKey(const ValueKey('library-root-tab-home')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pump();
    // 顶栏配置经 ScreenChrome 帧后发布到全局顶栏，再推进一帧让滑块开始动画。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 70));
    final midLeft = tester.getRect(indicator).left;
    expect(
      midLeft,
      greaterThan(initialLeft),
      reason: '指示器应在切换过程中平滑移动，而不是瞬间跳变',
    );
    await tester.pump(const Duration(milliseconds: 350));
    final finalLeft = tester.getRect(indicator).left;
    expect(finalLeft, greaterThan(midLeft));
    expect(
      find.byKey(const ValueKey('library-root-tab-grid')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-root-tab-home')),
      findsNothing,
    );
  });

  testWidgets('最近阅读加载中展示骨架而不是空态', (tester) async {
    vm.recentReadingLoading.value = true;
    await pumpAppPage(
      tester,
      Scaffold(
        body: LibraryHomeView(
          viewModel: vm,
          onBrowseAll: () {},
          onRefresh: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('library-home-recent-skeleton')),
      findsOneWidget,
    );
    expect(find.textContaining('还没有阅读记录'), findsNothing);

    vm.recentReadingLoading.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('library-home-recent-skeleton')),
      findsNothing,
    );
    expect(find.textContaining('书库还是空的'), findsOneWidget);
  });

  testWidgets('进入书库文件夹后顶栏返回键出现，退出后消失', (tester) async {
    vm.folders.assignAll([
      NovelFolder(id: 'folder-a', name: '隐秘文件夹', createdAt: 0, order: 0),
    ]);
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
    );
    // 书库有持续的加载/进度动画，不能用 pumpAndSettle 等待静止。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey('library-folder-back')), findsNothing);

    vm.enterFolder('folder-a');
    await tester.pump();
    await tester.pump();
    expect(vm.currentFolderId.value, 'folder-a');
    final publishedChrome = tester.widget<ScreenChrome>(find.byType(ScreenChrome));
    expect(publishedChrome.data.leading, isNotNull);
    expect(find.byKey(const ValueKey('library-folder-back')), findsOneWidget);
    expect(find.text('隐秘文件夹'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('library-folder-back')));
    await tester.pump();
    await tester.pump();
    expect(vm.currentFolderId.value, isNull);
    expect(find.byKey(const ValueKey('library-folder-back')), findsNothing);
  });

  testWidgets('书籍详情临时揭开后重新开启隐私会立即重新锁定', (tester) async {
    final prefs = MediaPrefsService();
    getIt.registerSingleton<MediaPrefsService>(prefs);
    prefs.privacyMode.value = true;
    final book = _book('book-a', '不能泄露的书名');

    await pumpAppPage(
      tester,
      Scaffold(
        body: LibraryBookInfoDialog(metadata: book, viewModel: vm),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('不能泄露的书名'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('privacy-reveal-book-info')));
    await tester.pump();
    expect(find.text('不能泄露的书名'), findsOneWidget);

    prefs.privacyMode.value = false;
    await tester.pump();
    prefs.privacyMode.value = true;
    await tester.pump();
    expect(find.text('不能泄露的书名'), findsNothing);
    expect(find.text('隐私内容'), findsWidgets);
  });

  testWidgets('搜索结果点击后选中状态与打开回调一致', (tester) async {
    vm.novels.assignAll([_book('one', '星海漫游'), _book('two', '遥远星海')]);
    vm.openLibrarySearch();
    vm.setLibrarySearchQuery('星海');
    NovelMetadata? opened;
    await pumpAppPage(
      tester,
      Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: LibrarySearchPanel(
            viewModel: vm,
            onOpen: (book) => opened = book,
          ),
        ),
      ),
    );

    expect(find.text('找到 2 本书籍'), findsOneWidget);
    expect(find.text('星海漫游'), findsOneWidget);
    await tester.tap(find.text('遥远星海'));
    await tester.pump();
    expect(opened?.id, 'two');
    expect(vm.selectedLibrarySearchId.value, 'two');
    expect(vm.selectedLibrarySearchIndex, 1);
    expect(vm.librarySearchHistory, <String>['星海']);
  });

  testWidgets('空查询显示历史，悬浮导航切换上下结果并可关闭', (tester) async {
    vm.novels.assignAll([_book('one', '星海一'), _book('two', '星海二')]);
    vm.openLibrarySearch();
    vm.librarySearchHistory.assignAll(['旧词', '星海']);
    await pumpAppPage(
      tester,
      Scaffold(
        body: Column(
          children: [
            LibrarySearchPanel(viewModel: vm, onOpen: (_) {}),
            LibrarySearchNavigator(
              viewModel: vm,
              onNavigate: vm.selectLibrarySearchAt,
            ),
          ],
        ),
      ),
    );
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '旧词'), findsOneWidget);

    await tester.tap(find.widgetWithText(ActionChip, '星海'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('library-search-position')),
      findsOneWidget,
    );
    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('library-search-next')));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(vm.selectedLibrarySearchId.value, 'one');
    vm.selectedLibrarySearchId.value = 'ghost';
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('library-search-next')));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(vm.selectedLibrarySearchId.value, 'one');
    await tester.tap(find.byKey(const ValueKey<String>('library-search-next')));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(vm.selectedLibrarySearchId.value, 'two');

    await tester.tap(find.byTooltip('关闭搜索结果'));
    await tester.pumpAndSettle();
    expect(vm.isLibrarySearchActive.value, isFalse);
    expect(find.text('搜索历史'), findsOneWidget);
    expect(vm.searchQuery.value, isEmpty);
  });

  testWidgets('全文模式展示扫描进度、取消与未搜索空态', (tester) async {
    vm.novels.assignAll([_book('one', '星海漫游')]);
    vm.openLibrarySearch();
    vm.setLibrarySearchQuery('深海');
    vm.setLibrarySearchContentMode(true);
    await pumpAppPage(
      tester,
      Scaffold(
        body: LibrarySearchPanel(viewModel: vm, onOpen: (_) {}),
      ),
    );

    expect(find.text('找到 0 本书籍'), findsOneWidget);
    expect(find.text('没有找到包含关键词的书籍，按回车重新搜索'), findsOneWidget);

    vm.isSearching.value = true;
    vm.searchCompleted.value = 3;
    vm.searchTotal.value = 10;
    vm.searchProgress.value = 0.3;
    await tester.pump();
    expect(find.text('正在搜索正文... 30%（3 / 10）'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('正在逐本扫描正文，请稍候'), findsOneWidget);
  });

  testWidgets('远程模式隐藏书库工具栏的本机互传入口', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: 'M2',
        apiBaseUrl: 'https://example.invalid/slime/work',
      ),
    );
    nodeService.activeNodeId.value = 'node-a';
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('clear-library-button')), findsOneWidget);

    final transferButton = find.byWidgetPredicate(
      (widget) =>
          widget is DesktopHeadToolsButton &&
          widget.icon is DrawIcon &&
          (widget.icon! as DrawIcon).icon == StrokeIcons.deviceHub,
    );
    expect(transferButton, findsNothing);
  });

  testWidgets('书库搜索工具条可切换书名/全文范围', (tester) async {
    vm.novels.assignAll([_book('one', '星海漫游')]);
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpLibraryWithSearchRoute(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    // 搜索改成独立页面，页内仍提供书名/全文范围切换
    expect(find.byType(AppPillTabBar), findsOneWidget);
    expect(find.text('书名'), findsOneWidget);
    expect(find.text('全文'), findsOneWidget);
    final Finder indicator = find.byKey(const ValueKey('app-pill-tab-indicator'));
    final double initialLeft = tester.getRect(indicator).left;

    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();
    expect(tester.getRect(indicator).left, greaterThan(initialLeft));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索正文，回车开始',
      ),
      findsOneWidget,
    );
  });

  testWidgets('搜索书籍后返回书籍列表仍展示书籍', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    vm.novels.assignAll([
      _book('a', '星海漫游'),
      _book('b', '星海远航'),
    ]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpLibraryWithSearchRoute(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('星海漫游'), findsOneWidget);
    expect(find.byType(LibraryBookCard), findsNWidgets(2));

    // 模拟旧入口把隐藏搜索词/空全文结果留在主列表，网格先变为空。
    vm.openLibrarySearch();
    vm.searchByContent.value = true;
    vm.searchQuery.value = '遗留搜索词';
    vm.contentSearchResults.clear();
    expect(vm.filteredItems, isEmpty);

    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索书名',
      ),
      '星海',
    );
    await tester.pumpAndSettle();
    expect(find.text('找到 2 本书籍'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(LibrarySearchScreen), findsNothing);
    expect(vm.searchQuery.value, isEmpty);
    expect(vm.searchByContent.value, isFalse);
    expect(find.text('星海漫游'), findsOneWidget);
    expect(find.text('星海远航'), findsOneWidget);
    expect(find.byType(LibraryBookCard), findsNWidgets(2));
  });

  testWidgets('进入书库主列表时清除旧入口遗留的隐藏搜索状态', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    vm.novels.assignAll([
      _book('a', '星海漫游'),
      _book('b', '星海远航'),
    ]);
    // 模拟从旧书库页/标签搜索切回后仍残留的搜索条件。
    vm.openLibrarySearch();
    vm.searchByContent.value = true;
    vm.searchQuery.value = '不存在的旧关键词';
    vm.contentSearchResults.clear();
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpLibraryWithSearchRoute(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();
    expect(vm.searchQuery.value, isEmpty);
    expect(vm.searchByContent.value, isFalse);
    expect(find.byType(LibraryBookCard), findsNWidgets(2));
  });

  testWidgets('带预填关键词打开独立搜索页自动给出结果', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    vm.novels.assignAll([
      _book('a', '星海漫游'),
      _book('b', '星海远航'),
    ]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpLibraryWithSearchRoute(tester);
    unawaited(
      AppRoutes.router!.push<void>(
        '/collection/library/search',
        extra: const LibrarySearchRequest(keyword: '星海'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LibrarySearchScreen), findsOneWidget);
    expect(find.text('找到 2 本书籍'), findsOneWidget);
    expect(find.text('星海漫游'), findsOneWidget);
  });

  testWidgets('搜索结果页支持格式/分类/标签组合筛选并保留空结果态', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    vm.novels.assignAll([
      _book(
        'a',
        '星海一',
        format: NovelFormat.txt,
        tags: const <String>['科幻', '热血'],
      ),
      _book(
        'b',
        '星海二',
        format: NovelFormat.epub,
        tags: const <String>['玄幻'],
      ),
      _book(
        'c',
        '星海三',
        format: NovelFormat.pdf,
        tags: const <String>['科幻'],
      ),
    ]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpLibraryWithSearchRoute(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索书名',
      ),
      '星海',
    );
    await tester.pumpAndSettle();
    expect(find.text('找到 3 本书籍'), findsOneWidget);
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('格式'), findsOneWidget);
    expect(find.text('分类'), findsOneWidget);
    expect(find.text('标签'), findsOneWidget);

    // 格式筛选：仅保留 EPUB
    await tester.tap(find.byKey(const ValueKey('library-search-format-epub')));
    await tester.pumpAndSettle();
    expect(find.text('找到 1 本书籍'), findsOneWidget);
    expect(find.text('星海二'), findsOneWidget);
    expect(find.text('星海一'), findsNothing);

    // 与标签组合：EPUB + 科幻 → 空结果态
    await tester.tap(find.byKey(const ValueKey('library-search-filter-tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-search-tag-科幻')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('找到 0 本书籍'), findsOneWidget);
    expect(find.text('没有找到匹配的书籍'), findsOneWidget);

    // 清空后按分类（类型分类）筛选
    await tester.tap(find.byKey(const ValueKey('library-search-filter-clear')));
    await tester.pumpAndSettle();
    expect(find.text('找到 3 本书籍'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('library-search-filter-category')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('library-search-category-genre:玄幻')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('找到 1 本书籍'), findsOneWidget);
    expect(find.text('星海二'), findsOneWidget);

    // 离开搜索页再进入：上次的格式/分类/标签筛选不应残留并裁空结果。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索书名',
      ),
      '星海',
    );
    await tester.pumpAndSettle();
    expect(find.text('找到 3 本书籍'), findsOneWidget);
  });

  for (final dark in <bool>[false, true]) {
    testWidgets('无封面文件夹使用主题文字前景（${dark ? '暗色' : '亮色'}）', (tester) async {
      final folder = NovelFolder(
        id: 'empty-folder',
        name: '空文件夹',
        createdAt: 0,
        order: 0,
      );
      await pumpAppPage(
        tester,
        Center(
          child: SizedBox(
            width: 220,
            height: 220,
            child: LibraryFolderCard(
              folder: folder,
              viewModel: vm,
              isSelected: false,
              isSelecting: false,
              onDoubleTap: () {},
              onLongPress: () {},
              onTap: () {},
            ),
          ),
        ),
        dark: dark,
      );
      final semantics = AppSemantic.of(tester.element(find.text('空文件夹')));
      final title = tester.widget<Text>(find.text('空文件夹'));
      final count = tester.widget<Text>(find.text('0 本'));
      expect(title.style?.color, semantics.textPrimary);
      expect(count.style?.color, semantics.textSecondary.withAlpha(220));
    });
  }

  testWidgets('搜索页打开结果有过渡动画，返回后关键词与结果仍在', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    vm.librarySearchHistory.clear();
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    await vm.refreshRemoteNovels();
    await pumpLibraryWithSearchRoute(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(LibraryRootTabs),
        matching: find.text('书籍'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索书名',
      ),
      '星海',
    );
    await tester.pumpAndSettle();
    expect(find.text('找到 1 本书籍'), findsOneWidget);
    await tester.tap(find.text('星海远航'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final reader = find.byType(RemoteNovelReaderPage);
    expect(reader, findsOneWidget);
    final readerRoute = ModalRoute.of(tester.element(reader));
    expect(readerRoute?.settings.name, kNovelReaderRoutePath);
    expect(
      readerRoute?.navigator,
      Navigator.of(tester.element(reader), rootNavigator: true),
    );
    final enterFade = tester.widget<FadeTransition>(
      find.ancestor(of: reader, matching: find.byType(FadeTransition)).first,
    );
    expect(enterFade.opacity.value, greaterThan(0));
    expect(enterFade.opacity.value, lessThan(1));
    await tester.pumpAndSettle();

    Navigator.of(tester.element(reader)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final exitFade = tester.widget<FadeTransition>(
      find.ancestor(of: reader, matching: find.byType(FadeTransition)).first,
    );
    expect(exitFade.opacity.value, greaterThan(0));
    expect(exitFade.opacity.value, lessThan(1));
    await tester.pumpAndSettle();

    // 返回搜索页：关键词与结果都还在，历史也已记录
    expect(find.text('星海远航'), findsOneWidget);
    expect(vm.librarySearchHistory, contains('星海'));
    expect(
      tester
          .widget<TextField>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is TextField && widget.decoration?.hintText == '搜索书名',
            ),
          )
          .controller
          ?.text,
      '星海',
    );

    // 再返回书库书籍列表：远程书籍列表仍应正常展示
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(LibrarySearchScreen), findsNothing);
    expect(find.byType(LibraryBookCard), findsOneWidget);
  });

  testWidgets('章节缓存更新后书卡从占位符刷新为真实章节数', (tester) async {
    final metadata = _book('chapter-book', '合成科幻书');
    await pumpAppPage(
      tester,
      Center(
        child: SizedBox(
          width: 220,
          height: 340,
          child: LibraryBookCard(metadata: metadata, viewModel: vm),
        ),
      ),
    );
    expect(find.text('章节 --'), findsOneWidget);
    vm.chapterCountMap[metadata.id] = 37;
    await tester.pump();
    expect(find.text('章节 --'), findsNothing);
    expect(find.text('章节 37'), findsOneWidget);
  });

  testWidgets('书卡片不再显示收藏图标，右键菜单收藏仍能写回节点并同步状态', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    await vm.refreshRemoteNovels();
    await pumpAppPage(tester, const CollectionLibraryScreen(), withTopBar: true);
    await tester.pumpAndSettle();
    // 默认页签是首页，切到书籍后再检查书卡片。
    await tester.tap(find.text('书籍').first);
    await tester.pumpAndSettle();
    expect(find.byType(LibraryBookCard), findsOneWidget);

    // 卡片左上角不再有收藏角标/收藏入口，只保留右上角格式标签等原有角标。
    expect(
      find.descendant(
        of: find.byType(LibraryBookCard),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DrawIcon &&
              (widget.icon == StrokeIcons.star ||
                  widget.icon == StrokeIcons.starBorder ||
                  widget.icon == StrokeIcons.favorite ||
                  widget.icon == StrokeIcons.favoriteBorder),
        ),
      ),
      findsNothing,
      reason: '卡片上的收藏入口已按截图移除，收藏改由操作菜单提供',
    );

    final cardRect = tester.getRect(find.byType(LibraryBookCard));
    await _openBookMenu(tester, cardRect.center);
    expect(
      find.byKey(const ValueKey('media-menu-quick-favorite')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('media-menu-quick-favorite')));
    await _settleBookMenu(tester);

    expect(
      nodeService.favoriteCalls,
      1,
      reason: '操作菜单里的收藏必须把收藏写回节点，而不是静默无响应',
    );
    expect(nodeService.lastFavoriteNovelId, 'remote-book');
    expect(nodeService.lastFavoriteValue, isTrue);
    expect(vm.remoteNovels.single.isFavorite, isTrue);

    // 再次打开菜单应显示取消收藏，并能同步取消状态。
    final updatedRect = tester.getRect(find.byType(LibraryBookCard));
    await _openBookMenu(tester, updatedRect.center);
    expect(
      find.byKey(const ValueKey('media-menu-quick-favorite')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('media-menu-quick-favorite')));
    await _settleBookMenu(tester);
    expect(nodeService.favoriteCalls, 2);
    expect(nodeService.lastFavoriteValue, isFalse);
    expect(vm.remoteNovels.single.isFavorite, isFalse);
  });
}

Future<void> _openBookMenu(WidgetTester tester, Offset center) async {
  final gesture = await tester.startGesture(
    center,
    buttons: kSecondaryButton,
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await _settleBookMenu(tester);
}

Future<void> _settleBookMenu(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}
