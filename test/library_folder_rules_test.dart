import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';
import 'package:slime_works/pages/collection/library/collection_library_screen.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_folder_cover_mixin.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 1x1 透明 PNG，供 Image.file 正常解码。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeDetailsService extends NovelDetailsService {
  @override
  Future<NovelDetailsData> fetch(NovelMetadata novel) async =>
      NovelDetailsData(
        novelId: novel.id,
        readingSeconds: 0,
        wordCount: 0,
        chapterCount: 0,
        chapters: const <NovelChapterSummary>[],
      );
}

NovelMetadata _book(
  String id, {
  required String folderId,
  NovelFormat format = NovelFormat.epub,
  String? coverPath,
}) {
  return NovelMetadata(
    id: id,
    title: id,
    filePath: '/lib/$id.${format.name}',
    format: format,
    fileSize: BigInt.from(1024),
    modifiedAt: 0,
    addedAt: 0,
    progress: 0,
    isFavorite: false,
    tags: const <String>[],
    folderId: folderId,
    coverPath: coverPath,
  );
}

NovelFolder _folder(String id, {String? name, String? parentId}) =>
    NovelFolder(
      id: id,
      name: name ?? id,
      createdAt: 0,
      order: 0,
      parentId: parentId,
    );

Widget _wrapFolderCard(NovelLibraryViewModel vm, NovelFolder folder) {
  return Center(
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
  );
}

List<Image> _mountedImages(WidgetTester tester) =>
    tester.widgetList<Image>(find.byType(Image)).toList();

/// 校验网格按 [columns]×[rows] 铺满：单格宽高与行列位置符合预期。
void _expectGridGeometry(
  WidgetTester tester, {
  required int columns,
  required int rows,
  required int imageCount,
}) {
  final gridFinder = find.byKey(const ValueKey('folder-cover-grid'));
  expect(gridFinder, findsOneWidget);
  final gridRect = tester.getRect(gridFinder);
  final images = _mountedImages(tester);
  expect(images, hasLength(imageCount));
  for (var index = 0; index < images.length; index++) {
    final rect = tester.getRect(find.byWidget(images[index]));
    final col = index % columns;
    final row = index ~/ columns;
    expect(
      rect.left,
      closeTo(gridRect.left + col * gridRect.width / columns, 0.6),
    );
    expect(
      rect.top,
      closeTo(gridRect.top + row * gridRect.height / rows, 0.6),
    );
    expect(rect.width, closeTo(gridRect.width / columns, 0.6));
    expect(rect.height, closeTo(gridRect.height / rows, 0.6));
  }
  final cellCount = columns * rows;
  for (var index = 0; index < cellCount; index++) {
    expect(
      find.byKey(ValueKey('folder-cover-cell-$index')),
      findsOneWidget,
      reason: '网格应铺满 $columns×$rows 共 $cellCount 格',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NovelLibraryViewModel vm;
  late Directory tmpDir;
  var coverSeq = 0;

  String writeCover() {
    final path = '${tmpDir.path}/cover_${coverSeq++}.png';
    File(path).writeAsBytesSync(_tinyPng);
    return path;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    getIt.registerSingleton<NovelDetailsService>(_FakeDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    vm = Get.put(NovelLibraryViewModel());
    NovelLibraryViewModel.coverExistenceChecker = (paths) async => <String, bool>{
      for (final path in paths) path: File(path).existsSync(),
    };
    NovelFolderCoverCachePaths.appDataDirOverride = null;
    NovelFolderCoverCacheMixin.localCoverEnsurer = (_) async {};
    NovelFolderCoverCacheMixin.remoteCoverEnsurer = (_, _, _) async =>
        <String, dynamic>{};
    NovelFolderCoverCacheMixin.ensureRetryCooldown = const Duration(seconds: 5);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    tmpDir = Directory.systemTemp.createTempSync('library_folder_rules_test_');
    NovelFolderCoverCachePaths.appDataDirOverride = tmpDir.path;
  });

  tearDown(() async {
    NovelFolderCoverCachePaths.appDataDirOverride = null;
    NovelFolderCoverCacheMixin.localCoverEnsurer = null;
    NovelFolderCoverCacheMixin.remoteCoverEnsurer = null;
    NovelFolderCoverCacheMixin.ensureRetryCooldown = const Duration(seconds: 5);
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  testWidgets('文件夹内只有一本 EPUB 时封面铺满整张卡片', (tester) async {
    final folder = _folder('single', name: '单本夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      _book('only-epub', folderId: folder.id, coverPath: writeCover()),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    expect(find.text('1 本'), findsOneWidget);
    _expectGridGeometry(tester, columns: 1, rows: 1, imageCount: 1);
  });

  testWidgets('文件夹内两本时封面左右各占 1/2', (tester) async {
    final folder = _folder('two', name: '两本夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      _book('epub-1', folderId: folder.id, coverPath: writeCover()),
      _book('epub-2', folderId: folder.id, coverPath: writeCover()),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    expect(find.text('2 本'), findsOneWidget);
    _expectGridGeometry(tester, columns: 2, rows: 1, imageCount: 2);
  });

  testWidgets('文件夹内三本时封面三列各占 1/3 并铺满整高', (tester) async {
    final folder = _folder('three', name: '三本夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      for (var i = 0; i < 3; i++)
        _book('epub-3-$i', folderId: folder.id, coverPath: writeCover()),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    _expectGridGeometry(tester, columns: 3, rows: 1, imageCount: 3);
  });

  testWidgets('文件夹内四本时按 2×2 铺满', (tester) async {
    final folder = _folder('four', name: '四本夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      for (var i = 0; i < 4; i++)
        _book('epub-4-$i', folderId: folder.id, coverPath: writeCover()),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    _expectGridGeometry(tester, columns: 2, rows: 2, imageCount: 4);
  });

  testWidgets('文件夹内五本及以上按 3×2 铺满，空位使用占位格', (tester) async {
    final folder = _folder('five', name: '五本夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      for (var i = 0; i < 5; i++)
        _book('epub-5-$i', folderId: folder.id, coverPath: writeCover()),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    _expectGridGeometry(tester, columns: 3, rows: 2, imageCount: 5);
    expect(
      find.byKey(const ValueKey('folder-cover-cell-5')),
      findsOneWidget,
      reason: '第六格应保留占位格',
    );
  });

  testWidgets('混合格式按实际书籍数量铺格且无封面书籍保留占位', (tester) async {
    final folder = _folder('mixed', name: '混合夹');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      _book('mixed-epub', folderId: folder.id, coverPath: writeCover()),
      _book('mixed-txt', folderId: folder.id, format: NovelFormat.txt),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    expect(find.text('2 本'), findsOneWidget);
    _expectGridGeometry(tester, columns: 2, rows: 1, imageCount: 1);
    expect(
      find.byKey(const ValueKey('folder-cover-cell-1')),
      findsOneWidget,
      reason: 'TXT 无封面时应保留第二格占位',
    );
  });

  testWidgets('空文件夹不渲染封面网格且不崩溃', (tester) async {
    final folder = _folder('empty', name: '空文件夹');
    vm.folders.assignAll([folder]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    expect(find.text('空文件夹'), findsOneWidget);
    expect(find.text('0 本'), findsOneWidget);
    expect(_mountedImages(tester), isEmpty);
    expect(find.byKey(const ValueKey('folder-cover-grid')), findsNothing);
  });

  Future<GoRouter> pumpLibraryRoute(WidgetTester tester) async {
    registerPageServices();
    tester.view.physicalSize = kTestWindowSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/collection/library',
      routes: [
        ShellRoute(
          builder: (context, state, child) =>
              Column(children: [const DesktopTopBar(), Expanded(child: child)]),
          routes: [
            GoRoute(
              path: '/collection/library',
              builder: (context, state) => const CollectionLibraryScreen(),
              routes: [
                GoRoute(
                  path: 'book-detail',
                  builder: (context, state) => LibraryBookDetailScreen(
                    novel: state.extra! as NovelMetadata,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return router;
  }

  testWidgets('单本书籍文件夹点击直接进入该书籍详情，不进入文件夹列表', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    final folder = _folder('single-folder', name: '单本目录');
    final onlyBook = _book('only-book', folderId: folder.id);
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([onlyBook]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));

    await pumpLibraryRoute(tester);
    await tester.tap(find.text('书籍').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LibraryFolderCard));
    await tester.pumpAndSettle();

    expect(
      vm.getSingleFolderBook(folder.id)?.id,
      onlyBook.id,
      reason: '点击前应能找到唯一书籍',
    );
    expect(
      find.byType(LibraryBookDetailScreen),
      findsOneWidget,
      reason: '应打开书籍详情页',
    );
    expect(vm.currentFolderId.value, isNull, reason: '不应进入文件夹列表');
    final detailRoute = ModalRoute.of(
      tester.element(find.byType(LibraryBookDetailScreen)),
    );
    expect(detailRoute?.settings.name, 'book-detail');
  });

  testWidgets('多本书籍文件夹点击仍进入文件夹列表', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    final folder = _folder('multi-folder', name: '多本目录');
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      _book('multi-book-1', folderId: folder.id),
      _book('multi-book-2', folderId: folder.id),
    ]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));

    final router = await pumpLibraryRoute(tester);
    await tester.tap(find.text('书籍').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LibraryFolderCard));
    await tester.pumpAndSettle();

    expect(vm.currentFolderId.value, folder.id);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/collection/library',
    );
    expect(find.byType(LibraryBookDetailScreen), findsNothing);
  });

  testWidgets('空文件夹点击仍进入文件夹列表', (tester) async {
    await tester.runAsync(() => vm.onInitAsync());
    final folder = _folder('empty-folder', name: '空目录');
    vm.folders.assignAll([folder]);
    Get.put(SidebarController());
    addTearDown(() => Get.delete<SidebarController>(force: true));

    await pumpLibraryRoute(tester);
    await tester.tap(find.text('书籍').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LibraryFolderCard));
    await tester.pumpAndSettle();

    expect(vm.currentFolderId.value, folder.id);
  });

  test('单本文件夹查询含子树且空/多本返回 null', () {
    vm.folders.assignAll([
      _folder('parent'),
      _folder('child', parentId: 'parent'),
      _folder('multi'),
      _folder('empty'),
    ]);
    final childBook = _book('child-book', folderId: 'child');
    vm.novels.assignAll([
      childBook,
      _book('multi-a', folderId: 'multi'),
      _book('multi-b', folderId: 'multi'),
    ]);

    expect(vm.getSingleFolderBook('parent')?.id, childBook.id);
    expect(vm.getSingleFolderBook('child')?.id, childBook.id);
    expect(vm.getSingleFolderBook('multi'), isNull);
    expect(vm.getSingleFolderBook('empty'), isNull);
  });

  test('远程文件夹懒加载只载入一本时，汇总书量大于 1 不触发单本直达', () {
    const rawFolderId = 'raw-folder';
    const nodeId = 'node-a';
    const syntheticFolderId = 'remote-folder:$nodeId:$rawFolderId';
    final remoteBookId = 'remote:$nodeId:remote-book-1';
    vm.remoteNovels.assignAll([
      _book(remoteBookId, folderId: rawFolderId),
    ]);
    vm.remoteNovelNodeId.assignAll({remoteBookId: nodeId});
    vm.remoteFolderRows.assignAll({
      syntheticFolderId: {'name': '远程大目录', 'novel_count': 76947},
    });

    expect(vm.getFolderNovelCount(syntheticFolderId), 76947);
    expect(
      vm.getSingleFolderBook(syntheticFolderId),
      isNull,
      reason: '已加载书籍只是子树一部分时，不能误判为单本文件夹直达详情',
    );
  });

  test('远程文件夹汇总书量为 1 时允许单本直达', () {
    const rawFolderId = 'raw-single';
    const nodeId = 'node-a';
    const syntheticFolderId = 'remote-folder:$nodeId:$rawFolderId';
    final remoteBookId = 'remote:$nodeId:remote-book-only';
    vm.remoteNovels.assignAll([
      _book(remoteBookId, folderId: rawFolderId),
    ]);
    vm.remoteNovelNodeId.assignAll({remoteBookId: nodeId});
    vm.remoteFolderRows.assignAll({
      syntheticFolderId: {'name': '远程单本目录', 'novel_count': 1},
    });

    expect(vm.getSingleFolderBook(syntheticFolderId)?.id, remoteBookId);
  });
}
