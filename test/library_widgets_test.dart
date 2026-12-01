import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/pages/collection/library/collection_library_screen.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:slime_works/pages/collection/library/components/library_search_panel.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

class _StubNodeSettingsService extends NodeSettingsService {
  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(NodeEndpoint node) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'remote-book',
        'title': '星海远航',
        'chapter_count': 2,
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
  }) async {
    return chapterIndex == 0 ? '合成科幻正文第一段。' : '合成科幻正文第二段。';
  }

  @override
  Future<void> updateNodeNovelProgress({
    required String nodeId,
    required String novelId,
    required double progress,
  }) async {}
}

NovelMetadata _book(String id, String title) => NovelMetadata(
  id: id,
  title: title,
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: const <String>[],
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
      Scaffold(body: LibrarySearchPanel(viewModel: vm, onOpen: (_) {})),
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

  testWidgets('书库搜索工具条可切换书名/全文范围', (tester) async {
    vm.novels.assignAll([_book('one', '星海漫游')]);
    await tester.runAsync(() => vm.onInitAsync());
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('搜索书籍'));
    await tester.pumpAndSettle();
    expect(find.text('书名'), findsOneWidget);
    expect(find.text('全文'), findsOneWidget);

    await tester.tap(find.text('全文'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == '搜索正文，回车开始',
      ),
      findsOneWidget,
    );
    expect(vm.searchByContent.value, isTrue);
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

  testWidgets('搜索打开有过渡动画，返回后查询、面板和选中结果仍在', (tester) async {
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
    await pumpAppPage(
      tester,
      const CollectionLibraryScreen(),
      withTopBar: true,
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
    final panel = find.byKey(const ValueKey<String>('library-search-panel'));
    expect(panel, findsOneWidget);
    await tester.tap(find.descendant(of: panel, matching: find.text('星海远航')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final reader = find.byType(RemoteNovelReaderPage);
    expect(reader, findsOneWidget);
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

    expect(vm.isLibrarySearchActive.value, isTrue);
    expect(vm.searchQuery.value, '星海');
    expect(vm.selectedLibrarySearchId.value, 'remote:node-a:remote-book');
    expect(
      find.byKey(const ValueKey<String>('library-search-panel')),
      findsOneWidget,
    );
    expect(find.text('星海远航'), findsWidgets);
    expect(find.text('1/1'), findsOneWidget);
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
}
