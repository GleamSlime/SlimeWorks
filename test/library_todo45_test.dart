import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/library/components/library_move_folder_dialog.dart';
import 'package:slime_works/pages/collection/library/components/library_selection_bar.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 记录移动/删除节点动作的节点服务桩。
class _RecordingNodeService extends NodeSettingsService {
  final calls = <(String, Map<String, dynamic>)>[];

  void _record(String action, Map<String, dynamic> params) {
    calls.add((action, params));
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) async =>
      <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async => <Map<String, dynamic>>[];

  @override
  Future<void> deleteNodeNovelFolder({
    required String nodeId,
    required String folderId,
  }) async => _record('delete_novel_folder', {
    'node_id': nodeId,
    'folder_id': folderId,
  });

  @override
  Future<void> moveNodeNovelToFolder({
    required String nodeId,
    required String novelId,
    String? folderId,
  }) async => _record('move_novel_to_folder', {
    'node_id': nodeId,
    'novel_id': novelId,
    'folder_id': folderId,
  });
}

NovelMetadata _book(String id, {String? folderId}) => NovelMetadata(
  id: id,
  title: '测试书$id',
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  folderId: folderId,
  tags: const <String>[],
);

NovelFolder _folder(String id, {String? name, String? parentId}) =>
    NovelFolder(
      id: id,
      name: name ?? id,
      createdAt: 0,
      order: 0,
      parentId: parentId,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingNodeService nodeService;
  late NovelLibraryViewModel vm;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    nodeService = _RecordingNodeService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    NovelLibraryViewModel.coverExistenceChecker =
        (paths) async => <String, bool>{for (final path in paths) path: false};
    vm = NovelLibraryViewModel();
  });

  tearDown(() async {
    await getIt.reset();
  });

  group('批量删除入口', () {
    testWidgets('确认框明确书籍/文件夹级联范围', (tester) async {
      vm.folders.assignAll(<NovelFolder>[_folder('f1', name: '文件夹')]);
      vm.novels.assignAll(<NovelMetadata>[_book('b1')]);
      vm.selectedIds.addAll(<String>['b1', 'f1']);

      await pumpAppPage(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmDeleteSelected(context, vm),
              child: const Text('批量删除'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('批量删除'));
      await tester.pumpAndSettle();

      expect(find.textContaining('2 个项目'), findsOneWidget);
      expect(find.textContaining('1 本书籍、1 个文件夹'), findsOneWidget);
      expect(find.textContaining('阅读进度、统计、批注与本地缓存'), findsOneWidget);
      expect(find.textContaining('仅移除文件夹本身，其中书籍移回根目录'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(vm.selectedIds.length, 2);
    });

    testWidgets('确认后执行批量删除并调用节点删除', (tester) async {
      const remoteFolderId = 'remote-folder:node-a:f-remote';
      vm.selectedIds.add(remoteFolderId);

      await pumpAppPage(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmDeleteSelected(context, vm),
              child: const Text('批量删除'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('批量删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除').last);
      await tester.pumpAndSettle();

      expect(
        nodeService.calls.where((call) => call.$1 == 'delete_novel_folder'),
        hasLength(1),
      );
      expect(
        nodeService.calls.last.$2['folder_id'],
        'f-remote',
      );
      expect(vm.selectedIds, isEmpty);
    });

    test('书库页与选择栏共用批量删除确认入口，不再有占位提示', () {
      final screenSrc = File(
        'lib/pages/collection/library/collection_library_screen.dart',
      ).readAsStringSync();
      final barSrc = File(
        'lib/pages/collection/library/components/library_selection_bar.dart',
      ).readAsStringSync();

      expect(screenSrc.contains('confirmDeleteSelected'), isTrue);
      expect(screenSrc.contains('批量删除功能尚未实现'), isFalse);
      expect(screenSrc.contains('_showDeleteNotImplemented'), isFalse);
      expect(barSrc.contains('confirmDeleteSelected'), isTrue);
    });
  });

  group('移动到文件夹', () {
    testWidgets('选择框按文件夹树展示根文件夹并返回目标 id', (tester) async {
      vm.folders.assignAll(<NovelFolder>[
        _folder('f1', name: '目标文件夹'),
        _folder('child', name: '子文件夹', parentId: 'f1'),
      ]);
      String? picked;

      await pumpAppPage(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await showLibraryMoveFolderDialog(
                  context,
                  viewModel: vm,
                );
              },
              child: const Text('打开移动框'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开移动框'));
      await tester.pumpAndSettle();

      expect(find.text('移动到文件夹'), findsOneWidget);
      expect(find.text('目标文件夹'), findsOneWidget);
      expect(find.text('子文件夹'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('library-move-folder-f1')));
      await tester.pumpAndSettle();
      expect(picked, 'f1');
    });

    testWidgets('选择框在非根目录时提供移回根目录并排除当前文件夹', (tester) async {
      vm.folders.assignAll(<NovelFolder>[
        _folder('f1', name: '当前文件夹'),
        _folder('f2', name: '其他文件夹', parentId: 'f1'),
      ]);
      String? picked;

      await pumpAppPage(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await showLibraryMoveFolderDialog(
                  context,
                  viewModel: vm,
                  contextFolderId: 'f1',
                  currentFolderId: 'f1',
                );
              },
              child: const Text('打开子目录移动框'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开子目录移动框'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('library-move-folder-root')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library-move-folder-f1')), findsNothing);
      expect(find.text('其他文件夹'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('library-move-folder-root')),
      );
      await tester.pumpAndSettle();
      expect(picked, kLibraryMoveToRootValue);
    });

    testWidgets('多选操作栏通过共享选择框提交目标文件夹', (tester) async {
      const remoteNovelId = 'remote:node-a:book-1';
      vm.novels.assignAll(<NovelMetadata>[_book('local-b1')]);
      vm.remoteNovels.assignAll(<NovelMetadata>[_book(remoteNovelId)]);
      vm.remoteNovelNodeId[remoteNovelId] = 'node-a';
      vm.remoteNovelNodeName[remoteNovelId] = '节点A';
      vm.remoteNovelRawId[remoteNovelId] = 'book-1';
      vm.folders.assignAll(<NovelFolder>[_folder('f1', name: '目标夹')]);
      vm.selectedIds.addAll(<String>['local-b1', remoteNovelId]);

      await pumpAppPage(
        tester,
        Scaffold(body: LibrarySelectionBar(viewModel: vm)),
      );
      await tester.tap(find.byTooltip('移动到文件夹'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-move-folder-f1')));
      await tester.pumpAndSettle();

      final moveCalls = nodeService.calls
          .where((call) => call.$1 == 'move_novel_to_folder')
          .toList();
      expect(moveCalls, hasLength(1));
      expect(moveCalls.single.$2['novel_id'], 'book-1');
      expect(moveCalls.single.$2['folder_id'], 'f1');
      expect(vm.selectedIds, isEmpty);
    });

    test('根文件夹列表合并本机与远程根夹，不包含子夹', () {
      vm.folders.assignAll(<NovelFolder>[
        _folder('local-root', name: '本机根夹'),
        _folder('local-child', name: '本机子夹', parentId: 'local-root'),
      ]);
      vm.remoteFolderRows.assignAll(<String, Map<String, dynamic>>{
        'remote-folder:node-a:r1': <String, dynamic>{
          'name': '远程根夹',
          'parent_id': null,
        },
        'remote-folder:node-a:r2': <String, dynamic>{
          'name': '远程子夹',
          'parent_id': 'r1',
        },
      });
      vm.remoteFolderDisplayNames.assignAll(<String, String>{
        'remote-folder:node-a:r1': '远程根夹',
        'remote-folder:node-a:r2': '远程子夹',
      });

      final names = vm.getRootFolders().map((folder) => folder.name).toSet();
      expect(names, <String>{'本机根夹', '远程根夹'});
    });

    test('旧书库页移动入口复用共享选择框与移动契约，不再保留占位文案', () {
      final oldPageSrc = File(
        'lib/pages/novel_library/novel_library_page.dart',
      ).readAsStringSync();
      final bookCardSrc = File(
        'lib/pages/collection/library/components/library_book_card.dart',
      ).readAsStringSync();

      expect(oldPageSrc.contains('showLibraryMoveFolderDialog'), isTrue);
      expect(oldPageSrc.contains('moveNovelToFolder'), isTrue);
      expect(oldPageSrc.contains('文件夹功能开发中'), isFalse);
      expect(oldPageSrc.contains('TODO(#45)'), isFalse);
      expect(bookCardSrc.contains('showLibraryMoveFolderDialog'), isTrue);
    });
  });
}
