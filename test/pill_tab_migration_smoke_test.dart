import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/manga/components/manga_block_words_dialog.dart';
import 'package:slime_works/pages/novel_library/novel_library_page.dart';
import 'package:slime_works/pages/theme_preview_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 远程书库桩：只提供一本书，让旧书库页的搜索范围页签可见。
class _RemoteNovelNodeService extends NodeSettingsService {
  @override
  Future<void> init({bool startLocalServer = true}) async {}

  @override
  bool get isRemoteMode => true;

  @override
  List<NodeEndpoint> get dataRemoteNodes => const <NodeEndpoint>[
    NodeEndpoint(id: 'node-a', name: '桩节点', apiBaseUrl: 'http://127.0.0.1:1'),
  ];

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) async {
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'n1',
        'title': '远程书一',
        'file_path': '/node/books/1.txt',
        'format': 'txt',
        'progress': 0.0,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async => const <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchNodeRecentNovels(
    NodeEndpoint node, {
    int limit = 50,
  }) async => const <Map<String, dynamic>>[];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    Get.reset();
  });

  tearDown(() async {
    Get.reset();
    await getIt.reset();
  });

  testWidgets('书籍库搜索范围页签使用公共胶囊条并可切换', (tester) async {
    getIt.registerSingleton<NodeSettingsService>(_RemoteNovelNodeService());

    await pumpAppPage(
      tester,
      const NovelLibraryPage(),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    addTearDown(() async {
      await unmountPage(tester);
      Get.delete<NovelLibraryViewModel>(force: true);
    });

    expect(tester.takeException(), isNull);
    expect(Get.find<NovelLibraryViewModel>().filteredItems.length, greaterThan(0));
    expect(find.text('远程书一'), findsWidgets);
    expect(find.byType(AppPillTabBar), findsOneWidget);
    final Finder indicator = find.byKey(const ValueKey('app-pill-tab-indicator'));
    final double initialLeft = tester.getRect(indicator).left;

    await tester.tap(find.text('全文'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(Get.find<NovelLibraryViewModel>().searchByContent.value, isTrue);
    expect(tester.getRect(indicator).left, greaterThan(initialLeft));
    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is TextField && widget.decoration?.hintText == '搜索书籍内容...',
      ),
      findsOneWidget,
    );
  });

  testWidgets('设计系统总览页签使用公共胶囊条并可切换', (tester) async {
    await pumpAppPage(
      tester,
      const ThemePreviewScreen(),
      size: const Size(1200, 900),
      designSize: const Size(1200, 900),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AppPillTabBar), findsOneWidget);
    final Finder indicator = find.byKey(const ValueKey('app-pill-tab-indicator'));
    final double initialLeft = tester.getRect(indicator).left;

    await tester.tap(
      find.descendant(
        of: find.byType(AppPillTabBar),
        matching: find.text('排版'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(indicator).left, greaterThan(initialLeft));
    expect(find.text('SlimeWorks 设计系统 Aa 0123456789'), findsWidgets);
  });

  testWidgets('漫画屏蔽词对话框页签使用公共胶囊条并可切换', (tester) async {
    MangaBlockWordsService.invalidateCache();
    await pumpAppPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (BuildContext context) => Center(
            child: ElevatedButton(
              onPressed: () => showMangaBlockWordsDialog(context),
              child: const Text('打开屏蔽词'),
            ),
          ),
        ),
      ),
      size: const Size(500, 600),
      designSize: const Size(500, 600),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开屏蔽词'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AppPillTabBar), findsOneWidget);
    expect(find.text('标题屏蔽'), findsOneWidget);
    final Finder indicator = find.byKey(const ValueKey('app-pill-tab-indicator'));
    final double initialLeft = tester.getRect(indicator).left;

    await tester.tap(find.text('分类屏蔽'));
    await tester.pumpAndSettle();
    expect(tester.getRect(indicator).left, greaterThan(initialLeft));
    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is TextField && widget.decoration?.hintText == '输入分类名称后按回车',
      ),
      findsOneWidget,
    );
  });
}
