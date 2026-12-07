// 媒体库标签多选筛选：纯逻辑与工具栏交互测试。
// 复用 media_library_logic_test 的轻量服务注册方式，不触发真实 FFI / HTTP。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
// assignAll 等 Rx 集合扩展由 get 提供。
// ignore: depend_on_referenced_packages
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/picture/components/picture_library_toolbar.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/view_models/media_library_viewmodel.dart';

import 'helpers/page_golden.dart';

class _StubNodeSettingsService extends NodeSettingsService {
  final List<String> tagActions = <String>[];

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    if (action == 'get_media_item_tags') {
      tagActions.add(action);
      return <String, dynamic>{
        'data': <String, dynamic>{
          'entries': <List<dynamic>>[
            ['/lib/1.jpg', ['远程标签']],
            ['/lib/3.jpg', ['远程标签', '另一个标签']],
          ],
        },
      };
    }
    return <String, dynamic>{'data': <String, dynamic>{}};
  }
}

media_api.MediaItem _item(String id, String path) => media_api.MediaItem(
  id: id,
  collectionId: 'c1',
  title: '$id.jpg',
  filePath: path,
  kind: media_api.MediaKind.image,
  fileSize: BigInt.one,
  modifiedAt: 0,
  order: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MediaLibraryViewModel vm;
  late _StubNodeSettingsService nodeService;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    getIt
      ..registerSingleton<NodeSettingsService>(nodeService)
      ..registerSingleton<MediaPrefsService>(MediaPrefsService());
    vm = MediaLibraryViewModel();
    vm.currentCollectionId.value = 'c1';
    vm.currentItems.assignAll([
      _item('p1', '/lib/1.jpg'),
      _item('p2', '/lib/2.jpg'),
      _item('p3', '/lib/3.jpg'),
      _item('p4', '/lib/4.jpg'),
    ]);
    vm.itemTags.assignAll({
      '/lib/1.jpg': ['旅行', '海边'],
      '/lib/2.jpg': ['旅行', '美食'],
      '/lib/3.jpg': ['美食'],
      '/lib/4.jpg': ['旅行', '海边', '美食'],
      '/lib/outside.jpg': ['旅行', '隐藏标签'],
    });
  });

  tearDown(() async {
    await getIt.reset();
  });

  group('标签筛选逻辑', () {
    test('详情与浏览层候选均来自全资源库标签，不随搜索结果收窄', () {
      expect(vm.availableItemTags, ['旅行', '海边', '美食', '隐藏标签']);

      vm.searchQuery.value = 'p2';
      vm.applySearchQueryNow();
      expect(vm.availableItemTags, ['旅行', '海边', '美食', '隐藏标签']);
      vm.searchQuery.value = '';
      vm.applySearchQueryNow();

      vm.exitCollection();
      expect(vm.availableItemTags, ['旅行', '海边', '美食', '隐藏标签']);
      // 仅验证浏览层候选为全库；再进入详情验证原有条目筛选。
      vm.currentCollectionId.value = 'c1';
      vm.currentItems.assignAll([
        _item('p1', '/lib/1.jpg'),
        _item('p2', '/lib/2.jpg'),
        _item('p3', '/lib/3.jpg'),
        _item('p4', '/lib/4.jpg'),
      ]);
      vm.selectedTagFilters.clear();

      vm.toggleTagFilter('旅行');
      vm.toggleTagFilter('海边');
      expect(vm.tagFilterMode.value, MediaTagFilterMode.any);
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p2', 'p4']);

      vm.searchQuery.value = 'p2';
      vm.applySearchQueryNow();
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p2']);

      vm.clearTagFilters();
      expect(vm.selectedTagFilters, isEmpty);
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p2']);
    });

    test('和模式要求包含全部所选标签，切换后立即重算', () {
      vm.selectedTagFilters.addAll(['旅行', '美食']);
      // 默认是「或」：p1 只有旅行、p3 只有美食，也都应该保留。
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p2', 'p3', 'p4']);

      vm.tagFilterMode.value = MediaTagFilterMode.all;
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p2', 'p4']);

      vm.toggleTagFilter('海边');
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p4']);

      vm.toggleTagFilter('海边');
      vm.toggleTagFilter('美食');
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p2', 'p4']);
    });

    test('从浏览层进入命中集合后，标签继续筛选集合内媒体', () {
      vm.exitCollection();
      vm.toggleTagFilter('旅行');

      // enterCollection 的异步条目加载在测试环境不可用；模拟加载完成后的
      // 当前集合条目，重点验证进入详情时没有清空标签且过滤立即生效。
      vm.currentCollectionId.value = 'c1';
      vm.currentItems.assignAll([
        _item('p1', '/lib/1.jpg'),
        _item('p2', '/lib/2.jpg'),
        _item('p3', '/lib/3.jpg'),
        _item('p4', '/lib/4.jpg'),
      ]);

      expect(vm.isInDetail, isTrue);
      expect(vm.selectedTagFilters, ['旅行']);
      expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p2', 'p4']);
    });

    test('真实 enterCollection 保留浏览层标签并在加载后筛选媒体', () {
      vm.exitCollection();
      vm.toggleTagFilter('旅行');
      expect(vm.tagFilterCollectionId, isNull);
      vm.collections.add(
        media_api.MediaCollection(
          id: 'c1',
          title: 'c1',
          folderPath: '/lib',
          itemCount: BigInt.from(4),
          createdAt: 0,
          updatedAt: 0,
        ),
      );

      // 本地条目读取在未初始化 FFI 的测试环境会失败；这里只验证进入集合时
      // 没有清空标签。条目加载完成后的过滤由上一条测试覆盖。
      unawaited(vm.enterCollection('c1'));
      expect(vm.selectedTagFilters, ['旅行']);
    });

    test('已选标签从当前条目消失后仍可取消，不会藏住清空入口', () {
      vm.toggleTagFilter('海边');
      expect(vm.sortedCurrentItems, hasLength(2));

      // 模拟编辑标签后最后一个「海边」被移除：条件可以暂时命中 0 条，
      // 但已选 chip 必须保留，否则用户无法撤销这个筛选。
      vm.itemTags['/lib/1.jpg'] = ['旅行'];
      vm.itemTags['/lib/4.jpg'] = ['旅行', '美食'];
      vm.itemTags.refresh();

      expect(vm.availableItemTags, contains('海边'));
      expect(vm.selectedTagFilters, contains('海边'));
      expect(vm.sortedCurrentItems, isEmpty);
      vm.toggleTagFilter('海边');
      expect(vm.sortedCurrentItems, hasLength(4));
    });

    test('远程集合复用节点标签 action，不调用本机 FFI', () async {
      vm.remoteCollectionNodeId['remote-media:node-a:raw-c1'] = 'node-a';
      vm.remoteCollectionRawId['remote-media:node-a:raw-c1'] = 'raw-c1';
      vm.currentCollectionId.value = 'remote-media:node-a:raw-c1';

      await vm.ensureItemTagsLoaded();

      expect(nodeService.tagActions, ['get_media_item_tags']);
      expect(vm.itemTagsOf(_item('x', '/lib/1.jpg')), ['远程标签']);
      expect(vm.itemTagsOf(_item('x', '/lib/2.jpg')), isEmpty);
    });
  });

  testWidgets('工具栏标签面板支持多选、或/和切换、清空并显示结果', (tester) async {
    await pumpAppPage(
      tester,
      Scaffold(
        body: PictureLibraryToolbar(
          viewModel: vm,
          onCreateFolder: () {},
          onScanFolder: () {},
          onImportFolder: () {},
          onRescanCollection: () {},
          onRescanCovers: ({bool force = false}) {},
          onRefresh: () {},
          onClearLibrary: () {},
          onCreateSmartFolder: () {},
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('media-tag-filter-button')));
    await tester.pumpAndSettle();
    expect(find.text('按标签筛选'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '旅行'), findsOneWidget);
    // 测试环境的全库 FFI 不可用，候选来自已加载的全库 itemTags；
    // 真实环境会通过 getAllMediaItemTags 补齐当前页尚未加载的标签。
    expect(find.widgetWithText(FilterChip, '美食'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '旅行'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilterChip, '海边'));
    await tester.pump();
    expect(vm.selectedTagFilters, ['旅行', '海边']);
    expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p2', 'p4']);

    await tester.tap(find.text('和'));
    await tester.pump();
    expect(vm.tagFilterMode.value, MediaTagFilterMode.all);
    expect(vm.sortedCurrentItems.map((i) => i.id), ['p1', 'p4']);

    await tester.tap(find.byKey(const ValueKey('media-tag-filter-clear')));
    await tester.pump();
    expect(vm.selectedTagFilters, isEmpty);
    expect(find.text('按标签筛选'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('media-tag-filter-close')));
    await tester.pumpAndSettle();
    expect(find.text('按标签筛选'), findsNothing);
  });
}
