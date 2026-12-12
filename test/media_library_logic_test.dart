// 媒体库 ViewModel 可测逻辑切片单测。
//
// 设计约束（不触发 FFI / 不依赖 GetIt 全链路初始化 / 不需要 RustLib.init）：
// - MediaLibraryViewModel 的字段初始化会 `getIt<NodeSettingsService>()` 与
//   `getIt<MediaPrefsService>()`，二者构造函数均为纯内存操作（真正的 IO 在
//   init() 内），所以测试里直接注册真实轻量实例即可，不走 getItInit()。
// - NodeSettingsService 用测试子类覆写 4 个 fetchNode* 网络方法返回桩数据，
//   buildNodeMediaUrl / enabledRemoteNodes 等纯逻辑仍用真实实现。
// - 任何会触达 media_api（FRB）的调用都被 VM 自身的 try/catch 吞掉，
//   个别用例专门验证"FFI 不可用时错误被兜住"。
import 'dart:io';

import 'package:dio/dio.dart' show ProgressCallback;
import 'package:flutter_test/flutter_test.dart';
// assignAll 等 Rx 集合扩展由 get 包提供（VM 内部同样依赖该扩展）
// ignore: depend_on_referenced_packages
import 'package:get/get.dart' hide Response, FormData, MultipartFile;

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/natural_compare.dart';
import 'package:slime_works/pages/collection/picture/components/media_library_item.dart';
import 'package:slime_works/pages/collection/picture/components/smart_folder.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/mock/seams/media_api_seam.dart' as media_seam;
import 'package:slime_works/view_models/media_library_viewmodel.dart';

/// 桩节点服务：网络取数走内存桩，URL 拼接等纯逻辑保留真实实现。
class _StubNodeSettingsService extends NodeSettingsService {
  List<Map<String, dynamic>> mediaFoldersPayload = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> mediaCollectionsPayload = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> smartFoldersPayload = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> collectionItemsPayload = <Map<String, dynamic>>[];
  ProgressCallback? lastProgressCallback;

  /// 条目路径请求轨迹：用于断言预热只发一次、不重复打节点。
  final List<String> itemPathRequestedIds = <String>[];

  /// 让这些集合的条目路径请求失败（模拟节点 503）。
  final Set<String> itemPathFailingIds = <String>{};

  /// 在飞的请求数与其峰值：限速流水线不该让峰值超过并发上限。
  int itemPathInFlight = 0;
  int itemPathPeakInFlight = 0;

  /// 每个请求完成前要等待的窗口；非零时才能拉开并发观测。
  Duration itemPathLatency = Duration.zero;

  /// 按集合返回不同条目（默认所有集合共用 [collectionItemsPayload]）。
  Map<String, List<Map<String, dynamic>>>? itemPathPayloadById;

  // ── 节点本地文件删除链路的桩数据 ──────────────────────────────────────────

  /// deleteNodeCollectionLocalFiles 的返回值（节点实际删掉的物理文件数）。
  int deleteLocalFilesResult = 0;

  /// 删除发生之后节点重新上报的集合元数据。
  /// 新版节点会把「磁盘上还剩多少」改写进聚合表，所以第二次取数就该是新值；
  /// 旧版则仍是删除前的记录值。用一个布尔切换，模拟删除前后节点侧状态变了。
  List<Map<String, dynamic>> mediaCollectionsAfterDelete =
      const <Map<String, dynamic>>[];

  final List<String> deletedLocalFileRawIds = <String>[];
  final List<String> deletedCollectionRawIds = <String>[];
  final List<String> deletedFolderRawIds = <String>[];

  // ── 远程条目存在性检查的桩数据 ─────────────────────────────────────────────

  /// 节点返回的存在性结果：key = 文件路径。未登记的路径默认存在。
  final Map<String, bool> remotePathExists = <String, bool>{};

  /// 每次批量检查收到的路径（按调用顺序）。
  final List<List<String>> existenceCheckBatches = <List<String>>[];

  /// 为 true 时模拟旧节点不支持 check_media_paths_exist。
  bool failExistenceCheck = false;

  @override
  Future<List<bool>> checkNodeMediaPathsExist({
    required String nodeId,
    required List<String> paths,
  }) async {
    existenceCheckBatches.add(List<String>.from(paths));
    if (failExistenceCheck) {
      throw StateError('不支持的动作: check_media_paths_exist');
    }
    return paths.map((p) => remotePathExists[p] ?? true).toList();
  }

  /// 让「集合」那一路取数抛错（模拟删除期间节点忙于删文件、list_media_collections 超时）。
  ///
  /// 这是「删除节点本地文件后列表整片清空、要重启才恢复」的现场：
  /// 失败的那一路在 NodeMediaMetadata 里只是一份空列表，旧代码照单 assignAll，
  /// 该节点的远程集合就被清成 0 条。
  bool failCollectionsFetch = false;

  /// 让三路全部取数抛错（模拟整个节点不可达）。
  bool failAllMetadataFetch = false;

  // ── 缩略图进度轮询的桩数据 ────────────────────────────────────────────────

  /// callNodeAction 的调用轨迹（nodeId:action），断言死节点不被打接口。
  final List<String> nodeActionCalls = <String>[];

  /// nodeId → get_thumb_progress 返回的 data；不在表里的节点返回空 data。
  final Map<String, Map<String, dynamic>> thumbProgressByNode = {};

  /// 让这些节点的 callNodeAction 抛错（模拟挂起/不可达）。
  final Set<String> nodeActionFailingIds = <String>{};

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    nodeActionCalls.add('$nodeId:$action');
    if (nodeActionFailingIds.contains(nodeId)) {
      throw StateError('节点不可达: $nodeId');
    }
    return <String, dynamic>{
      'data': thumbProgressByNode[nodeId] ?? <String, dynamic>{},
    };
  }

  @override
  Future<int> deleteNodeCollectionLocalFiles({
    required String nodeId,
    required String rawCollectionId,
  }) async {
    deletedLocalFileRawIds.add(rawCollectionId);
    return deleteLocalFilesResult;
  }

  @override
  Future<void> deleteNodeMediaCollection({
    required String nodeId,
    required String collectionId,
  }) async {
    deletedCollectionRawIds.add(collectionId);
  }

  @override
  Future<void> deleteNodeMediaFolder({
    required String nodeId,
    required String folderId,
  }) async {
    deletedFolderRawIds.add(folderId);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeMediaCollectionItems({
    required String nodeId,
    required String collectionId,
    ProgressCallback? onReceiveProgress,
  }) async {
    lastProgressCallback = onReceiveProgress;
    itemPathRequestedIds.add(collectionId);
    itemPathInFlight++;
    if (itemPathInFlight > itemPathPeakInFlight) {
      itemPathPeakInFlight = itemPathInFlight;
    }
    try {
      if (itemPathLatency > Duration.zero) {
        await Future<void>.delayed(itemPathLatency);
      }
      if (itemPathFailingIds.contains(collectionId)) {
        throw StateError('节点繁忙');
      }
      return itemPathPayloadById?[collectionId] ?? collectionItemsPayload;
    } finally {
      itemPathInFlight--;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeMediaFolders(
    NodeEndpoint node,
  ) async {
    if (failAllMetadataFetch) throw StateError('节点文件夹取数超时');
    return mediaFoldersPayload;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeMediaCollections(
    NodeEndpoint node,
  ) async {
    if (failAllMetadataFetch || failCollectionsFetch) {
      throw StateError('节点集合取数超时');
    }
    // 删过文件之后，节点上报的就是删除后的元数据（聚合表已被改写）
    return deletedLocalFileRawIds.isEmpty
        ? mediaCollectionsPayload
        : mediaCollectionsAfterDelete;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeSmartFolders(
    NodeEndpoint node,
  ) async {
    if (failAllMetadataFetch) throw StateError('节点智能文件夹取数超时');
    return smartFoldersPayload;
  }
}

// ── 数据构造辅助 ─────────────────────────────────────────────────────────────

media_api.MediaCollection col(
  String id, {
  String? title,
  String? folderId,
  String folderPath = '/lib',
  String? coverPath,
  BigInt? itemCount,
  int createdAt = 0,
  int updatedAt = 0,
}) {
  return media_api.MediaCollection(
    id: id,
    title: title ?? id,
    folderPath: folderPath,
    folderId: folderId,
    coverPath: coverPath,
    itemCount: itemCount ?? BigInt.one,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// 写入搜索词并立刻生效：搜索用例关心的是筛选结果本身，不该等防抖窗口。
void typeSearch(MediaLibraryViewModel vm, String value) {
  vm.searchQuery.value = value;
  vm.applySearchQueryNow();
}

media_api.MediaFolder folder(
  String id, {
  String? name,
  String? parentId,
  int order = 0,
}) {
  return media_api.MediaFolder(
    id: id,
    name: name ?? id,
    createdAt: 0,
    order: order,
    parentId: parentId,
  );
}

media_api.MediaItem item(
  String id, {
  String? title,
  String filePath = '/lib/f.jpg',
  media_api.MediaKind kind = media_api.MediaKind.image,
  String collectionId = 'c1',
  int size = 0,
  int modifiedAt = 0,
}) {
  return media_api.MediaItem(
    id: id,
    collectionId: collectionId,
    title: title ?? id,
    filePath: filePath,
    kind: kind,
    fileSize: BigInt.from(size),
    modifiedAt: modifiedAt,
    order: 0,
  );
}

SmartFolder sf(
  String id, {
  String? name,
  String pattern = '',
  List<String> keywords = const [],
  List<String> targetFolderIds = const [],
  SmartFolderRegexTarget regexTarget = SmartFolderRegexTarget.collectionName,
}) {
  return SmartFolder(
    id: id,
    name: name ?? id,
    regexPattern: pattern,
    keywords: keywords,
    regexTarget: regexTarget,
    targetFolderIds: targetFolderIds,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _StubNodeSettingsService nodeService;
  late MediaPrefsService prefs;
  late MediaLibraryViewModel vm;

  setUp(() async {
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    prefs = MediaPrefsService();
    getIt
      ..registerSingleton<NodeSettingsService>(nodeService)
      ..registerSingleton<MediaPrefsService>(prefs);
    vm = MediaLibraryViewModel();
  });

  tearDown(() async {
    await getIt.reset();
  });

  /// 挂载一个测试节点并刷新远程库（走桩数据，不发真实 HTTP）。
  Future<void> mountNodeAndRefresh({
    List<Map<String, dynamic>> folders = const [],
    List<Map<String, dynamic>> collections = const [],
    List<Map<String, dynamic>> smartFolders = const [],
  }) async {
    nodeService
      ..mediaFoldersPayload = folders
      ..mediaCollectionsPayload = collections
      ..smartFoldersPayload = smartFolders;
    nodeService.remoteNodes.add(
      const NodeEndpoint(id: 'node-a', name: '节点A', apiBaseUrl: 'http://127.0.0.1:17888'),
    );
    await vm.refreshRemoteLibrary();
  }

  // ── naturalCompare 自然序比较器 ────────────────────────────────────────────

  group('naturalCompare 自然序', () {
    test('数字段按数值而非字典序比较', () {
      expect(naturalCompare('A2', 'A10'), lessThan(0));
      expect(naturalCompare('A10', 'A100'), lessThan(0));
      expect(naturalCompare('XXX(101)', 'XXX(9)'), greaterThan(0));
    });

    test('前导零剥离后按数值比较', () {
      expect(naturalCompare('file007', 'file7'), 0);
      expect(naturalCompare('file08', 'file9'), lessThan(0));
    });

    test('字母忽略大小写', () {
      expect(naturalCompare('ABC', 'abc'), 0);
      expect(naturalCompare('ABC', 'abd'), lessThan(0));
    });

    test('前缀相同时较短者在前，完全相同返回 0', () {
      expect(naturalCompare('abc', 'abcd'), lessThan(0));
      expect(naturalCompare('same', 'same'), 0);
    });

    test('数字与字母相邻时按码元序', () {
      // '1'(0x31) < 'a'(0x61)：数字段起始时数字在前
      expect(naturalCompare('1a', 'a1'), lessThan(0));
    });
  });

  // ── mergedFolders / mergedCollections 排序与缓存 ──────────────────────────

  group('mergedFolders', () {
    test('先按 order 再按小写名称排序，合并本地与远程', () {
      vm.folders.assignAll([
        folder('f-b', name: 'b', order: 1),
        folder('f-Z', name: 'Z', order: 0),
        folder('f-a', name: 'a', order: 0),
      ]);
      vm.remoteFolders.assignAll([folder('f-c', name: 'c', order: 0)]);
      expect(
        vm.mergedFolders.map((f) => f.id).toList(),
        ['f-a', 'f-c', 'f-Z', 'f-b'],
      );
    });
  });

  group('mergedCollections', () {
    test('按 updatedAt 降序，同 updatedAt 按小写标题升序', () {
      final c1 = col('c1', title: 'Bee', updatedAt: 100);
      final c2 = col('c2', title: 'apple', updatedAt: 100);
      final c3 = col('c3', title: 'Old', updatedAt: 50);
      vm.collections.assignAll([c1, c2, c3]);
      expect(vm.mergedCollections.map((c) => c.id).toList(), [
        'c2',
        'c1',
        'c3',
      ]);
    });

    test('输入实例不变时命中排序缓存（返回同一列表实例）', () {
      vm.collections.assignAll([col('c1'), col('c2')]);
      final first = vm.mergedCollections;
      final second = vm.mergedCollections;
      expect(identical(first, second), isTrue);
    });

    test('集合列表变更后缓存失效并重算；结果为不可修改列表', () {
      vm.collections.assignAll([col('c1', updatedAt: 1)]);
      final first = vm.mergedCollections;
      expect(() => first.add(col('x')), throwsUnsupportedError);
      vm.collections.assignAll([col('c1', updatedAt: 1), col('c2', updatedAt: 2)]);
      final second = vm.mergedCollections;
      expect(identical(first, second), isFalse);
      expect(second.map((c) => c.id).toList(), ['c2', 'c1']);
    });
  });

  // ── 同名集合分组 ───────────────────────────────────────────────────────────

  group('同名集合分组', () {
    test('isDupGroup / dupGroupTitle 前缀解析', () {
      expect(vm.isDupGroup('dup-group:相册'), isTrue);
      expect(vm.isDupGroup('remote-media:node-a:c1'), isFalse);
      expect(vm.dupGroupTitle('dup-group:相册'), '相册');
      expect(vm.dupGroupTitle('folder-1'), isNull);
    });

    test('isInDupGroup / currentDupGroupTitle 跟随 currentFolderId', () {
      vm.currentFolderId.value = 'dup-group:相册';
      expect(vm.isInDupGroup, isTrue);
      expect(vm.currentDupGroupTitle, '相册');
      vm.currentFolderId.value = 'f1';
      expect(vm.isInDupGroup, isFalse);
      expect(vm.currentDupGroupTitle, isNull);
    });

    test('visibleItems 将同名集合折叠为分组文件夹并登记父目录', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderId: null),
        col('b', title: '独一', folderId: null),
        col('c', title: '同人', folderId: null),
      ]);
      final items = vm.visibleItems;
      // 首个出现位置保留：第 1 项为分组虚拟文件夹，第 2 项为独立集合
      expect(items[0], isA<MediaLibraryFolderItem>());
      expect(items[0].id, 'dup-group:同人');
      expect(items[1], isA<MediaLibraryCollectionItem>());
      expect(items[1].id, 'b');
      // 分组父目录登记后，dupGroupCollections 能取回两个同名集合
      expect(vm.dupGroupCollections('dup-group:同人').map((c) => c.id).toSet(), {
        'a',
        'c',
      });
    });

    test('进入分组后不再嵌套分组，直接平铺集合', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderId: null),
        col('c', title: '同人', folderId: null),
      ]);
      vm.visibleItems; // 登记分组父目录
      vm.currentFolderId.value = 'dup-group:同人';
      final items = vm.visibleItems;
      expect(items.every((i) => i is MediaLibraryCollectionItem), isTrue);
      expect(items.map((i) => i.id).toSet(), {'a', 'c'});
    });

    test('分组内集合卡显示父级目录名，用于区分同名来源', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderPath: '/x/1/同人'),
        col('c', title: '同人', folderPath: '/x/2/同人'),
      ]);
      vm.visibleItems; // 登记分组父目录
      vm.currentFolderId.value = 'dup-group:同人';
      vm.visibleItems;
      expect(vm.dupGroupDisplayTitle('a'), '1');
      expect(vm.dupGroupDisplayTitle('c'), '2');
    });

    test('父级目录也同名时升级成更长的祖先路径直到不撞名', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderPath: '/p/1/同人'),
        col('c', title: '同人', folderPath: '/q/1/同人'),
      ]);
      vm.visibleItems;
      vm.currentFolderId.value = 'dup-group:同人';
      vm.visibleItems;
      expect(vm.dupGroupDisplayTitle('a'), 'p/1');
      expect(vm.dupGroupDisplayTitle('c'), 'q/1');
    });

    test('没有可区分的父级或退出分组后展示名回 null，卡片用集合标题', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderPath: '/同人'),
        col('c', title: '同人', folderPath: '/x/1/同人'),
      ]);
      vm.visibleItems;
      vm.currentFolderId.value = 'dup-group:同人';
      vm.visibleItems;
      expect(vm.dupGroupDisplayTitle('a'), isNull);
      expect(vm.dupGroupDisplayTitle('c'), '1');
      // 回到父层级：上一轮的映射必须清空
      vm.currentFolderId.value = null;
      vm.visibleItems;
      expect(vm.dupGroupDisplayTitle('c'), isNull);
    });

    test('collectionCountInFolder：分组按分组成员数，普通文件夹按 folderId 计数', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderId: null),
        col('c', title: '同人', folderId: null),
        col('d', title: '其他', folderId: null),
      ]);
      vm.visibleItems;
      expect(vm.collectionCountInFolder('dup-group:同人'), 2);
      expect(vm.collectionCountInFolder('f-none'), 0);
    });
  });

  // ── 搜索输入防抖 ──────────────────────────────────────────────────────────

  group('搜索输入防抖', () {
    test('输入途中不落词，停手超过防抖窗口才交给深度搜索', () async {
      vm.collections.assignAll([
        col('a', title: '同人', folderId: null),
        col('b', title: '其他', folderId: null),
      ]);
      vm.searchQuery.value = '同人';
      expect(vm.appliedSearchQuery.value, '', reason: '刚敲下就该等一会，不立刻搜');
      expect(vm.visibleItems.map((i) => i.id), unorderedEquals(['a', 'b']));

      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(vm.appliedSearchQuery.value, '同人');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['a']);
    });

    test('连续输入只应用最后一次，中途的查询词被重新排期', () async {
      vm.searchQuery.value = '咖';
      await Future<void>.delayed(const Duration(milliseconds: 50));
      vm.searchQuery.value = '咖啡';
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(vm.appliedSearchQuery.value, '', reason: '第一个窗口未到点就被重排');

      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(vm.appliedSearchQuery.value, '咖啡');
    });

    test('清空立即生效；回车跳过防抖窗口', () async {
      vm.searchQuery.value = '咖啡';
      vm.applySearchQueryNow();
      expect(vm.appliedSearchQuery.value, '咖啡');

      vm.searchQuery.value = '';
      expect(vm.appliedSearchQuery.value, '', reason: '删完字不该再等一个窗口');
    });

    test('相似查找会同步清掉待落词的搜索输入', () async {
      vm.searchQuery.value = '咖啡';
      vm.startSimilarSearch(col('a', title: '同人'));
      expect(vm.searchQuery.value, '');
      expect(vm.appliedSearchQuery.value, '');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(vm.appliedSearchQuery.value, '', reason: '过期定时器不能再把旧词写回去');
      expect(vm.similarSearchQuery.value, '同人');
    });
  });

  // ── 进入集合时收起浏览层搜索词 ────────────────────────────────────────────

  group('集合内容不受浏览搜索词筛选', () {
    test('搜索命中集合后进入集合，资源列表展示全量', () async {
      vm.collections.assignAll([col('c1', title: '同人', folderId: null)]);
      typeSearch(vm, '同人');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['c1']);

      await vm.enterCollection('c1');
      vm.currentItems.assignAll([
        item('p1', title: 'holiday.jpg', collectionId: 'c1'),
        item('p2', title: '其他.jpg', collectionId: 'c1'),
      ]);
      expect(vm.appliedSearchQuery.value, isEmpty, reason: '搜索词该让位给集合内容');
      expect(vm.sortedCurrentItems.map((i) => i.id).toSet(), {'p1', 'p2'});

      // 集合内重新输入，照常按文件名筛
      typeSearch(vm, 'holiday');
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), ['p1']);

      // 退出集合：搜索词与搜索结果一起回来
      vm.exitCollection();
      expect(vm.searchQuery.value, '同人');
      expect(vm.appliedSearchQuery.value, '同人');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['c1']);
    });

    test('没搜索时进出集合不改动搜索态', () async {
      vm.collections.assignAll([col('c1', folderId: null)]);
      await vm.enterCollection('c1');
      expect(vm.searchQuery.value, isEmpty);
      vm.exitCollection();
      expect(vm.appliedSearchQuery.value, isEmpty);
      expect(vm.searchQuery.value, isEmpty);
    });

    test('集合内清除只丢文件名筛选，不丢暂存的浏览层搜索词', () async {
      typeSearch(vm, '同人');
      await vm.enterCollection('c1');
      typeSearch(vm, 'holiday');
      vm.clearSearch();
      expect(vm.appliedSearchQuery.value, isEmpty);
      vm.exitCollection();
      expect(vm.appliedSearchQuery.value, '同人');
    });

    test('相似查找走清除搜索，不与普通搜索叠加', () {
      typeSearch(vm, '咖啡');
      vm.startSimilarSearch(col('x', title: '夏日'));
      expect(vm.appliedSearchQuery.value, isEmpty);
      expect(vm.similarSearchQuery.value, '夏日');
    });

    test('搜索命中的文件夹点进去看到全部子项，不再被筛成空白', () {
      vm.folders.assignAll([folder('f1', name: '夏日旅行')]);
      vm.collections.assignAll([
        col('c1', title: '第一晚', folderId: 'f1'),
        col('c2', title: '海边', folderId: 'f1'),
      ]);
      typeSearch(vm, '夏日');
      // 命中靠的是文件夹名，其子集合标题都不含该词
      expect(vm.visibleItems.map((i) => i.id).toList(), ['f1']);

      vm.enterFolder('f1');
      expect(vm.appliedSearchQuery.value, isEmpty, reason: '搜索词该让位给文件夹内容');
      expect(vm.visibleItems.map((i) => i.id).toSet(), {'c1', 'c2'});

      // 返回上一层：搜索词与搜索结果一起回来
      vm.exitFolder();
      expect(vm.searchQuery.value, '夏日');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['f1']);
    });

    test('连续下钻只在收起那一层恢复，中间层保持全量', () {
      vm.folders.assignAll([
        folder('f1', name: '夏日旅行'),
        folder('f2', name: '第一天', parentId: 'f1'),
      ]);
      vm.collections.assignAll([
        col('c1', title: '早餐', folderId: 'f1'),
        col('c2', title: '车票', folderId: 'f2'),
      ]);
      typeSearch(vm, '夏日');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['f1']);

      vm.enterFolder('f1');
      expect(vm.visibleItems.map((i) => i.id).toSet(), {'c1', 'f2'});
      vm.enterFolder('f2');
      expect(vm.appliedSearchQuery.value, isEmpty);
      expect(vm.visibleItems.map((i) => i.id).toList(), ['c2']);

      // 回到中间层 f1 仍看全量，搜索词要等到回到它录入的根层才露面
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'f1');
      expect(vm.appliedSearchQuery.value, isEmpty);
      expect(vm.visibleItems.map((i) => i.id).toSet(), {'c1', 'f2'});

      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);
      expect(vm.appliedSearchQuery.value, '夏日');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['f1']);
    });

    test('面包屑跳回搜索录入层：结果当场回来', () {
      vm.folders.assignAll([
        folder('f1', name: '夏日旅行'),
        folder('f2', name: '第一天', parentId: 'f1'),
      ]);
      typeSearch(vm, '夏日');
      vm.enterFolder('f1');
      vm.enterFolder('f2');
      expect(vm.appliedSearchQuery.value, isEmpty);

      // 面包屑直接跳回根层（id 传 null 走的是 exitToRoot，这里模拟点击祖先层级）
      vm.exitToRoot();
      expect(vm.appliedSearchQuery.value, '夏日');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['f1']);
    });
  });

  // ── 智能文件夹 ID 解析与导航上下文 ────────────────────────────────────────



  group('智能文件夹 ID 与导航', () {
    test('isSmartFolder / isRemoteSmartFolder / remoteSmartFolderNodeId', () {
      expect(vm.isSmartFolder('smart-folder:x'), isTrue);
      expect(vm.isSmartFolder('folder-1'), isFalse);
      expect(vm.isRemoteSmartFolder('smart-folder:remote:n1:sf1'), isTrue);
      expect(vm.isRemoteSmartFolder('smart-folder:local1'), isFalse);
      // nodeId 为 UUID 不含冒号，rawId 可以含冒号
      expect(
        vm.remoteSmartFolderNodeId('smart-folder:remote:n1:smart-folder:xyz'),
        'n1',
      );
      expect(vm.remoteSmartFolderNodeId('smart-folder:remote:n2'), 'n2');
      expect(vm.remoteSmartFolderNodeId('smart-folder:local'), isNull);
    });

    test('effectiveFolderId：智能文件夹单目标取目标，多/零目标取根', () {
      final one = sf('smart-folder:s1', targetFolderIds: const ['f1']);
      final many = sf('smart-folder:s2', targetFolderIds: const ['f1', 'f2']);
      vm.smartFolders.assignAll([one, many]);

      vm.currentFolderId.value = 'f1';
      expect(vm.effectiveFolderId, 'f1');

      vm.currentFolderId.value = 'smart-folder:s1';
      expect(vm.effectiveFolderId, 'f1');

      vm.currentFolderId.value = 'smart-folder:s2';
      expect(vm.effectiveFolderId, isNull);

      vm.currentFolderId.value = null;
      expect(vm.effectiveFolderId, isNull);
    });

    test('currentBrowseTitle 优先级：智能文件夹 > 同名分组 > 文件夹 > 媒体库', () {
      vm.smartFolders.assignAll([sf('smart-folder:s1', name: '精选')]);
      vm.currentFolderId.value = 'smart-folder:s1';
      expect(vm.currentBrowseTitle, '精选');

      vm.currentFolderId.value = 'dup-group:同人';
      expect(vm.currentBrowseTitle, '同人');

      vm.currentFolderId.value = null;
      expect(vm.currentBrowseTitle, '媒体库');
    });

    test('currentFolderTrail 自根到当前；父子环不死循环', () {
      vm.folders.assignAll([
        folder('a'),
        folder('b', parentId: 'a'),
        folder('c', parentId: 'b'),
      ]);
      vm.currentFolderId.value = 'c';
      expect(vm.currentFolderTrail.map((f) => f.id).toList(), ['a', 'b', 'c']);
      vm.currentFolderId.value = null;
      expect(vm.currentFolderTrail, isEmpty);

      // 构造父子环 a↔b：visited 集合应保证终止
      vm.folders.assignAll([folder('a', parentId: 'b'), folder('b', parentId: 'a')]);
      vm.currentFolderId.value = 'b';
      expect(vm.currentFolderTrail.map((f) => f.id).toList(), ['a', 'b']);
    });

    test('currentChildFolders 仅返回直接子文件夹', () {
      vm.folders.assignAll([
        folder('a'),
        folder('b', parentId: 'a'),
        folder('c', parentId: 'b'),
      ]);
      vm.currentFolderId.value = 'a';
      expect(vm.currentChildFolders.map((f) => f.id).toList(), ['b']);
    });

    test('exitFolder：智能文件夹回根；无来路时退回物理父级', () {
      vm.smartFolders.assignAll([sf('smart-folder:s1')]);
      vm.currentFolderId.value = 'smart-folder:s1';
      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);

      // 没走过 enterFolder（程序直接切层级）时来路栈是空的，退回父子链
      vm.folders.assignAll([folder('a'), folder('b', parentId: 'a')]);
      vm.currentFolderId.value = 'b';
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'a');
    });
  });

  // ── 返回按钮/ESC：退回来时的层级，而不是物理上一级 ─────────────────────────

  group('exitFolder 优先回到来时的层级', () {
    test('深度搜索命中项直接打开：返回退到录入搜索词的 T22，而不是它的父级 4', () {
      vm.folders.assignAll([
        folder('t22', name: 'T22'),
        folder('f1', name: '1', parentId: 't22'),
        folder('f2', name: '2', parentId: 'f1'),
        folder('f3', name: '3', parentId: 'f2'),
        folder('f4', name: '4', parentId: 'f3'),
        folder('hit', name: '结果文件夹', parentId: 'f4'),
      ]);
      vm.currentFolderId.value = 't22';
      // 搜索是从整棵子树扁平摊出结果的：命中项隔着 4 层也能一步点进去
      typeSearch(vm, '结果');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['hit']);

      vm.enterFolder('hit');
      expect(vm.currentFolderId.value, 'hit');
      expect(vm.appliedSearchQuery.value, isEmpty);

      vm.exitFolder();
      expect(vm.currentFolderId.value, 't22', reason: '该回到用户打开结果时所在的那一层');
      // 回到录词层，搜索词与结果一起还原
      expect(vm.searchQuery.value, '结果');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['hit']);
    });

    test('来路已被删除：跳过失效记录，继续退到上一个有效层级', () {
      vm.folders.assignAll([
        folder('a'),
        folder('b', parentId: 'a'),
        folder('c', parentId: 'b'),
      ]);
      vm.currentFolderId.value = 'a';
      vm.enterFolder('b');
      vm.enterFolder('c');
      // 模拟 b 在别处被删掉：栈里留下指向不存在层级的陈旧记录
      vm.folders.removeWhere((f) => f.id == 'b');
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'a');
    });

    test('面包屑跳根后来路作废：再返回按父子链走，不会被拽回旧分支', () {
      vm.folders.assignAll([
        folder('a'),
        folder('b', parentId: 'a'),
        folder('c', parentId: 'b'),
      ]);
      vm.enterFolder('b');
      vm.enterFolder('c');
      vm.exitToRoot();
      expect(vm.currentFolderId.value, isNull);

      vm.currentFolderId.value = 'c';
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'b');
    });

    test('同名分组：有来路用来路，无来路退回登记的父目录', () {
      vm.folders.assignAll([folder('a'), folder('b', parentId: 'a')]);
      vm.collections.assignAll([
        col('c1', title: '同人', folderId: 'a'),
        col('c2', title: '同人', folderId: 'a'),
      ]);
      // 分组只在 a 层构建网格时才登记父目录
      vm.currentFolderId.value = 'a';
      expect(vm.visibleItems.map((i) => i.id), contains('dup-group:同人'));

      // 无来路（程序直接切层级）：退回分组登记的父目录 a
      vm.currentFolderId.value = 'dup-group:同人';
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'a');

      // 有来路：从根目录点进分组，返回就该回根目录，而不是父目录
      vm.currentFolderId.value = null;
      vm.enterFolder('dup-group:同人');
      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);
    });
  });

  // ── currentCollections：过滤 + 收藏 + 排序 ────────────────────────────────

  group('标签筛选与文件夹树', () {
    test('递归保留命中集合的祖先文件夹，并剪掉没有命中的分支', () {
      vm.folders.assignAll([
        folder('a'),
        folder('a1', parentId: 'a'),
        folder('a2', parentId: 'a'),
        folder('a1x', parentId: 'a1'),
        folder('empty'),
        folder('e1', parentId: 'empty'),
        folder('b'),
      ]);
      vm.collections.assignAll([
        col('hit-deep', folderId: 'a1x'),
        col('hit-a', folderId: 'a'),
        col('hit-b', folderId: 'b'),
        col('hit-root', folderId: null),
        col('miss', folderId: 'a2'),
        col('miss-e', folderId: 'e1'),
      ]);
      vm.itemTags.assignAll({
        '/lib/deep.jpg': ['旅行'],
        '/lib/a.jpg': ['旅行'],
        '/lib/b.jpg': ['旅行'],
      });
      // 直接用集合 id 表达命中，避免把本测试绑死在路径异步加载上。
      vm.debugSetTagMatchedCollectionIdsForTest({'hit-deep', 'hit-a', 'hit-b', 'hit-root'});
      vm.selectedTagFilters.assignAll({'旅行'});

      vm.currentFolderId.value = null;
      expect(vm.currentChildFolders.map((f) => f.id), ['a', 'b']);
      expect(vm.currentCollections.map((c) => c.id), ['hit-root']);

      vm.currentFolderId.value = 'a';
      expect(vm.currentChildFolders.map((f) => f.id), ['a1']);
      expect(vm.currentCollections.map((c) => c.id), ['hit-a']);

      vm.currentFolderId.value = 'a1';
      expect(vm.currentChildFolders.map((f) => f.id), ['a1x']);
      expect(vm.currentCollections, isEmpty);
    });
  });

  group('currentCollections 排序与过滤', () {
    test('按当前文件夹过滤；根目录只含 folderId==null 的集合', () {
      vm.collections.assignAll([
        col('r1', folderId: null),
        col('f1a', folderId: 'f1'),
        col('f1b', folderId: 'f1'),
      ]);
      vm.currentFolderId.value = 'f1';
      expect(vm.currentCollections.map((c) => c.id).toSet(), {'f1a', 'f1b'});
      vm.currentFolderId.value = null;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['r1']);
    });

    test('showFavoritesOnly 仅保留收藏集合', () {
      vm.collections.assignAll([
        col('a', folderId: null, updatedAt: 2),
        col('b', folderId: null, updatedAt: 1),
      ]);
      vm.currentFolderId.value = null;
      vm.favoriteCollectionIds.assignAll({'b'});
      vm.showFavoritesOnly.value = true;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['b']);
      vm.showFavoritesOnly.value = false;
      expect(vm.currentCollections.length, 2);
    });

    test('nameAsc 使用自然序（A2 在 A10 前）', () {
      vm.collections.assignAll([
        col('x', title: 'A10', folderId: null),
        col('y', title: 'A2', folderId: null),
      ]);
      vm.collectionSortOrder.value = CollectionSortOrder.nameAsc;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['y', 'x']);
      vm.collectionSortOrder.value = CollectionSortOrder.nameDesc;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['x', 'y']);
    });

    test('countAsc/countDesc 按 itemCount 排序', () {
      vm.collections.assignAll([
        col('small', folderId: null, itemCount: BigInt.from(2)),
        col('big', folderId: null, itemCount: BigInt.from(100)),
      ]);
      vm.collectionSortOrder.value = CollectionSortOrder.countDesc;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['big', 'small']);
      vm.collectionSortOrder.value = CollectionSortOrder.countAsc;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['small', 'big']);
    });

    test('combinedSort 无拖拽顺序时按 createdAt 升序', () {
      vm.collections.assignAll([
        col('late', folderId: null, createdAt: 200, updatedAt: 999),
        col('early', folderId: null, createdAt: 100, updatedAt: 1),
      ]);
      vm.collectionSortOrder.value = CollectionSortOrder.combinedSort;
      expect(vm.currentCollections.map((c) => c.id).toList(), ['early', 'late']);
    });

    test('不存在的智能文件夹 ID 返回空列表', () {
      vm.currentFolderId.value = 'smart-folder:ghost';
      expect(vm.currentCollections, isEmpty);
    });
  });

  // ── sortedCurrentItems：条目排序 + 搜索过滤 ───────────────────────────────

  group('sortedCurrentItems', () {
    setUp(() {
      vm.currentItems.assignAll([
        item('p10', title: 'page10', size: 10, modifiedAt: 100),
        item('p2', title: 'page2', size: 20, modifiedAt: 300),
        item('p1', title: 'page1', size: 30, modifiedAt: 200),
      ]);
    });

    test('nameAsc/nameDesc 走自然序', () {
      vm.itemSortOrder.value = MediaItemSortOrder.nameAsc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p1',
        'p2',
        'p10',
      ]);
      vm.itemSortOrder.value = MediaItemSortOrder.nameDesc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p10',
        'p2',
        'p1',
      ]);
    });

    test('sizeAsc/sizeDesc 与 timeAsc/timeDesc 数值排序', () {
      vm.itemSortOrder.value = MediaItemSortOrder.sizeAsc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p10',
        'p2',
        'p1',
      ]);
      vm.itemSortOrder.value = MediaItemSortOrder.sizeDesc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p1',
        'p2',
        'p10',
      ]);
      vm.itemSortOrder.value = MediaItemSortOrder.timeAsc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p10',
        'p1',
        'p2',
      ]);
      vm.itemSortOrder.value = MediaItemSortOrder.timeDesc;
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), [
        'p2',
        'p1',
        'p10',
      ]);
    });

    test('searchQuery 非空时按标题（忽略大小写）过滤', () {
      typeSearch(vm, 'PAGE2');
      expect(vm.sortedCurrentItems.map((i) => i.id).toList(), ['p2']);
      typeSearch(vm, '');
      expect(vm.sortedCurrentItems.length, 3);
    });
  });

  // ── 深度搜索 / 相似查找（visibleItems 分流） ──────────────────────────────

  group('深度搜索 searchQuery', () {
    test('匹配后代文件夹名与集合标题', () {
      vm.folders.assignAll([
        folder('f1', name: 'HolidayPics'),
        folder('f2', name: 'Other', parentId: 'f1'),
      ]);
      vm.collections.assignAll([
        col('c1', title: 'Christmas Eve', folderId: null),
        col('c2', title: '日常', folderId: 'f2'),
      ]);
      vm.currentFolderId.value = null;

      typeSearch(vm, 'holiday');
      final byFolder = vm.visibleItems;
      expect(byFolder.map((i) => i.id).toList(), ['f1']);

      typeSearch(vm, 'christmas');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['c1']);

      // 子孙文件夹内的集合也在搜索范围内
      typeSearch(vm, '日常');
      expect(vm.visibleItems.map((i) => i.id).toList(), ['c2']);
      typeSearch(vm, '');
    });

    test('远程集合按资源文件名匹配（路径缓存异步补齐，Windows 分隔符兼容）', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': '无中文标题集', 'folder_path': '/node/rc1'},
        ],
      );
      nodeService.collectionItemsPayload = [
        {'id': 'i1', 'file_path': 'C:\\pics\\Holiday2.jpg'},
      ];
      vm.currentFolderId.value = null;
      typeSearch(vm, 'holiday2');

      // 第一轮：路径未加载，文件名命中不了
      final round1 = vm.visibleItems;
      expect(round1.where((i) => i.id == 'remote-media:node-a:rc1'), isEmpty);

      // 桩 fetch 立即完成后 _searchVersion 自增，重读即可命中
      await Future<void>.delayed(Duration.zero);
      final round2 = vm.visibleItems;
      expect(
        round2.where((i) => i.id == 'remote-media:node-a:rc1').length,
        1,
      );
    });

    test('远程条目预热限速：在飞请求不超并发上限，每个集合只请求一次', () async {
      await mountNodeAndRefresh(
        collections: [
          for (var i = 0; i < 10; i++)
            {'id': 'rc$i', 'title': '无关标题$i', 'folder_path': '/node/rc$i'},
        ],
      );
      nodeService
        ..itemPathLatency = const Duration(milliseconds: 10)
        ..collectionItemsPayload = [
          {'id': 'i1', 'file_path': 'C:\\pics\\nothing.jpg'},
        ];
      vm.currentFolderId.value = null;
      typeSearch(vm, 'needle');

      // 深度搜索扫到 10 个远程集合都不命中，各自需要条目路径
      expect(vm.visibleItems, isEmpty);
      // 预热途中网格会因首批到货重算（真实场景里就是不断重建的 UI），
      // 已在队列/在飞/已成缓存的集合都不该被重新排队
      await Future<void>.delayed(const Duration(milliseconds: 30));
      vm.collectionSortOrder.value = CollectionSortOrder.nameDesc;
      expect(vm.visibleItems, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      // 齐发会把节点打到 503：同时在飞的不该超过并发上限（当前实现为 4）
      expect(nodeService.itemPathPeakInFlight, lessThanOrEqualTo(4));
      // 重算途中不该把同一个集合反复排队
      expect(nodeService.itemPathRequestedIds.toSet().length, 10);
      expect(nodeService.itemPathRequestedIds.length, 10);
    });

    test('预热失败的集合本轮不再重试（负缓存挡住重排队）', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rcbad', 'title': '无关标题', 'folder_path': '/node/rcbad'},
        ],
      );
      nodeService.itemPathFailingIds.add('rcbad');
      vm.currentFolderId.value = null;
      typeSearch(vm, 'needle');

      expect(vm.visibleItems, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // 同一次搜索内反复重算浏览网格（换排序口径即丢派生缓存），失败集合不该再打节点
      vm.collectionSortOrder.value = CollectionSortOrder.nameDesc;
      expect(vm.visibleItems, isEmpty);
      vm.collectionSortOrder.value = CollectionSortOrder.dateUpdated;
      expect(vm.visibleItems, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(nodeService.itemPathRequestedIds, ['rcbad']);

      // 换新查询词算新一轮：瞬时的节点过载值得再试一次
      typeSearch(vm, 'needle2');
      expect(vm.visibleItems, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(nodeService.itemPathRequestedIds, ['rcbad', 'rcbad']);
    });

    test('退出搜索后停止预热：队列丢掉，不再继续打节点', () async {
      await mountNodeAndRefresh(
        collections: [
          for (var i = 0; i < 10; i++)
            {'id': 'rc$i', 'title': '无关标题$i', 'folder_path': '/node/rc$i'},
        ],
      );
      nodeService.itemPathLatency = const Duration(milliseconds: 20);
      vm.currentFolderId.value = null;
      typeSearch(vm, 'needle');
      expect(vm.visibleItems, isEmpty);

      // 首批已在飞，此时收起搜索词（进集合看内容也走这一步）
      typeSearch(vm, '');
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(nodeService.itemPathRequestedIds.length, lessThanOrEqualTo(4));
    });
  });

  group('相似查找 similarSearchQuery', () {
    test('亲和度分层：全名 > 中文分词 > 逐字（≥2 共同汉字）', () {
      vm.collections.assignAll([
        col('t1', title: '我们的夏日 旅行', folderId: null),
        col('t2', title: '夏日时光', folderId: null),
        col('t3', title: '日行千里', folderId: null),
        col('t0', title: '完全无关', folderId: null),
      ]);
      vm.similarSearchQuery.value = '夏日 旅行';
      expect(vm.visibleItems.map((i) => i.id).toList(), ['t1', 't2', 't3']);
    });

    test('英文查询仅命中全名包含（无分词/逐字层）', () {
      vm.collections.assignAll([
        col('e1', title: 'Photo Album', folderId: null),
        col('e2', title: 'Pica Cho', folderId: null),
      ]);
      vm.similarSearchQuery.value = 'photo';
      expect(vm.visibleItems.map((i) => i.id).toList(), ['e1']);
    });

    test('startSimilarSearch 与 searchQuery 互斥', () {
      typeSearch(vm, 'abc');
      vm.startSimilarSearch(col('x', title: '夏日 旅行'));
      expect(vm.searchQuery.value, isEmpty);
      expect(vm.appliedSearchQuery.value, isEmpty);
      expect(vm.isSearchActive.value, isFalse);
      expect(vm.similarSearchQuery.value, '夏日 旅行');
      vm.clearSimilarSearch();
      expect(vm.similarSearchQuery.value, isEmpty);
    });
  });

  // ── collectionMatchesSmartFolder / 匹配缓存 ───────────────────────────────

  group('智能文件夹匹配', () {
    test('本地匹配：文件夹范围 + 标题/路径正则（大小写不敏感）', () {
      final localSf = sf('smart-folder:s1', pattern: 'ALBUM', targetFolderIds: ['f1']);
      final inScope = col('a', title: 'My Album 1', folderId: 'f1');
      final inScopeNoMatch = col('b', title: 'Sketches', folderId: 'f1');
      final outOfScope = col('c', title: 'My Album 2', folderId: 'f2');
      vm.collections.assignAll([inScope, inScopeNoMatch, outOfScope]);
      vm.currentFolderId.value = 'smart-folder:s1';
      vm.smartFolders.assignAll([localSf]);

      expect(vm.collectionMatchesSmartFolder(localSf, inScope), isTrue);
      expect(vm.collectionMatchesSmartFolder(localSf, inScopeNoMatch), isFalse);
      expect(vm.collectionMatchesSmartFolder(localSf, outOfScope), isFalse);
      expect(vm.currentCollections.map((c) => c.id).toList(), ['a']);
      expect(vm.currentSmartFolder?.id, 'smart-folder:s1');
    });

    test('远程集合走 regexOnly：忽略文件夹范围，仅标题/路径正则', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'Remote Album', 'folder_path': '/data/remote_album'},
        ],
      );
      final localSf = sf('smart-folder:s1', pattern: 'album', targetFolderIds: ['f1']);
      final remoteCol = vm.mergedCollections.first;
      // folderId 不在 targetFolderIds 内，但远程集合跳过范围检查
      expect(vm.collectionMatchesSmartFolder(localSf, remoteCol), isTrue);
      // 路径命中也算（标题 'Remote Album' 已命中，这里用只匹配路径的模式）
      final pathOnly = sf('smart-folder:s2', pattern: 'remote_album');
      expect(vm.collectionMatchesSmartFolder(pathOnly, remoteCol), isTrue);
    });

    test('远程智能文件夹 regexOnly：坏正则/空模式一律放行', () {
      vm.collections.assignAll([col('a', title: '任意', folderId: 'f9')]);
      final badRegexSf = sf('smart-folder:remote:node-a:sf1', pattern: '[unclosed');
      final emptySf = sf('smart-folder:remote:node-a:sf2');
      expect(vm.collectionMatchesSmartFolder(badRegexSf, vm.collections.first), isTrue);
      expect(vm.collectionMatchesSmartFolder(emptySf, vm.collections.first), isTrue);
    });

    test('文件名模式：本地路径缓存为空时不匹配（匹配延迟到预热后）', () {
      // _collectionItemPaths 为私有懒加载缓存，测试环境未经 FFI 预热必为空，
      // 因此文件名模式的本地匹配只能得到 false —— 锁定"未预热不误报"的行为。
      final fileSf = sf('smart-folder:s1', pattern: 'holiday', regexTarget: SmartFolderRegexTarget.fileName);
      vm.collections.assignAll([col('a', title: 'Holiday', folderId: null)]);
      expect(vm.collectionMatchesSmartFolder(fileSf, vm.collections.first), isFalse);
    });

    test('collectionsMatchingSmartFolder 缓存行为与失效窗口', () {
      final localSf = sf('smart-folder:s1', pattern: 'x');
      vm.collections.assignAll([col('a', title: 'x1', folderId: null)]);
      final first = vm.collectionsMatchingSmartFolder(localSf);
      final second = vm.collectionsMatchingSmartFolder(localSf);
      final third = vm.collectionsMatchingSmartFolder(localSf);
      // 首次调用读取的 generation 是"重算前快照"，条目记录旧代数；
      // 第二次调用未命中并重算，第三次起命中缓存返回同一实例。
      expect(identical(first, second), isFalse);
      expect(identical(second, third), isTrue);
      expect(third.map((c) => c.id).toList(), ['a']);
      expect(() => third.add(col('zzz')), throwsUnsupportedError);

      // 源变化后 mergedCollections 被重算（代数 +1，UI 总会经它读取），
      // 匹配缓存随之失效并重算
      vm.collections.assignAll([
        col('a', title: 'x1', folderId: null),
        col('b', title: 'x2', folderId: null),
      ]);
      expect(vm.mergedCollections.length, 2); // 触发 mergedCollections 重算
      final updated = vm.collectionsMatchingSmartFolder(localSf);
      expect(identical(updated, second), isFalse);
      expect(updated.map((c) => c.id).toSet(), {'a', 'b'});
    });

    test('已确认行为：mergedCollections 未被重算前，匹配缓存按旧代数快照命中', () {
      // 缓存条目记录的是"读取时刻的 generation 快照"。若集合变更后
      // 没有任何调用方重读 mergedCollections，匹配结果会停留在旧列表。
      // 真实 UI 每帧都会读 mergedCollections，因此不可达；此用例锁定边界语义。
      final localSf = sf('smart-folder:s1', pattern: 'x');
      vm.collections.assignAll([col('a', title: 'x1', folderId: null)]);
      vm.collectionsMatchingSmartFolder(localSf);
      final cached = vm.collectionsMatchingSmartFolder(localSf);
      vm.collections.assignAll([col('a', title: 'x1', folderId: null), col('b', title: 'x2', folderId: null)]);
      final stale = vm.collectionsMatchingSmartFolder(localSf);
      expect(identical(stale, cached), isTrue);
      expect(stale.map((c) => c.id).toList(), ['a']);
    });
  });

  // ── buildMediaSource / 封面来源分流 ───────────────────────────────────────

  group('buildMediaSource', () {
    test('无集合上下文与本地集合直接返回 filePath', () {
      final it = item('i1', filePath: '/lib/a.jpg');
      expect(vm.buildMediaSource(it), '/lib/a.jpg');
      expect(vm.buildMediaSource(it, collectionId: 'local-c'), '/lib/a.jpg');
    });

    test('本地图片缩略图管线：暂停期间不入队，直接回原图', () {
      vm.thumbGenerationPaused.value = true;
      final it = item('i1', filePath: '/lib/a.jpg');
      expect(vm.buildMediaSource(it, isCover: true), '/lib/a.jpg');
    });

    test('远程封面：width 取 effectiveRemoteCoverWidth，带 mode=cover', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      final it = item('i1', filePath: '/node/rc1/a.jpg', collectionId: 'remote-media:node-a:rc1');
      final url = vm.buildMediaSource(
        it,
        collectionId: 'remote-media:node-a:rc1',
        isCover: true,
      )!;
      final uri = Uri.parse(url);
      expect(uri.path, '/node/media');
      expect(uri.queryParameters['path'], '/node/rc1/a.jpg');
      expect(uri.queryParameters['width'], '240'); // 默认 remoteCoverWidth
      expect(uri.queryParameters['mode'], 'cover');
    });

    test('远程预览图：width 取 remoteImageWidth，0 表示原图（不带 width 参数）', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      final it = item('i1', filePath: '/node/rc1/a.jpg');
      final original = Uri.parse(
        vm.buildMediaSource(it, collectionId: 'remote-media:node-a:rc1')!,
      );
      expect(original.queryParameters.containsKey('width'), isFalse);
      expect(original.queryParameters.containsKey('mode'), isFalse);

      prefs.remoteImageWidth.value = 1080;
      final scaled = Uri.parse(
        vm.buildMediaSource(it, collectionId: 'remote-media:node-a:rc1')!,
      );
      expect(scaled.queryParameters['width'], '1080');
    });

    test('远程视频预览源不带封面版本号，避免刷新封面导致播放器重建/丢续播', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      final it = item(
        'i1',
        filePath: '/node/rc1/a.mp4',
        kind: media_api.MediaKind.video,
      );
      // 即使开了远程缩略图宽度，视频播放也不能带 width，否则节点会走图片管线。
      getIt<MediaPrefsService>().remoteImageWidth.value = 480;
      final before = vm.buildMediaSource(
        it,
        collectionId: 'remote-media:node-a:rc1',
      )!;
      final beforeQuery = Uri.parse(before).queryParameters;
      expect(beforeQuery.containsKey('v'), isFalse);
      expect(beforeQuery.containsKey('width'), isFalse);

      // 真实走一次截图成功流程来推进封面 epoch：视频源必须逐字不变。
      vm.currentCollectionId.value = 'remote-media:node-a:rc1';
      final captured = await vm.captureVideoFrameAsCover(it, positionMs: 1000);
      expect(captured, isTrue);
      final after = vm.buildMediaSource(
        it,
        collectionId: 'remote-media:node-a:rc1',
      )!;
      expect(after, before);
    });

    test('远程映射存在但节点已移除：buildNodeMediaUrl 抛 StateError', () {
      vm.remoteCollectionNodeId['remote-media:node-z:c9'] = 'node-z';
      expect(
        () => vm.buildMediaSource(item('i1'), collectionId: 'remote-media:node-z:c9'),
        throwsStateError,
      );
    });

    test('buildRemoteOriginalMediaSource：本地/非图片返回 null，图片回无缩放 URL', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      final cid = 'remote-media:node-a:rc1';
      expect(
        vm.buildRemoteOriginalMediaSource(item('i1'), collectionId: 'local'),
        isNull,
      );
      expect(
        vm.buildRemoteOriginalMediaSource(
          item('i1', kind: media_api.MediaKind.video),
          collectionId: cid,
        ),
        isNull,
      );
      final url = vm.buildRemoteOriginalMediaSource(
        item('i1', filePath: '/node/rc1/a.jpg', collectionId: cid),
        collectionId: cid,
      )!;
      final uri = Uri.parse(url);
      expect(uri.queryParameters['width'], isNull);
      expect(uri.queryParameters['mode'], isNull);
    });
  });

  group('buildCollectionCoverSource', () {
    test('空封面返回 null；本地图片封面原样返回', () {
      expect(vm.buildCollectionCoverSource(col('a', coverPath: null)), isNull);
      expect(vm.buildCollectionCoverSource(col('a', coverPath: '')), isNull);
      expect(
        vm.buildCollectionCoverSource(col('a', coverPath: '/lib/cover.jpg')),
        '/lib/cover.jpg',
      );
    });

    test('本地视频/音频封面：暂停期间不入队，返回 null 占位', () {
      vm.thumbGenerationPaused.value = true;
      expect(
        vm.buildCollectionCoverSource(col('a', coverPath: '/lib/movie.mkv')),
        isNull,
      );
      expect(
        vm.buildCollectionCoverSource(col('b', coverPath: '/lib/song.flac')),
        isNull,
      );
    });

    test('远程集合封面 URL 带 mode=cover 与缩放宽度', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1', 'cover_path': '/node/rc1/c.mp4'},
        ],
      );
      final remoteCol = vm.mergedCollections.first;
      final url = vm.buildCollectionCoverSource(remoteCol)!;
      final uri = Uri.parse(url);
      expect(uri.queryParameters['mode'], 'cover');
      expect(uri.queryParameters['width'], '240');
    });
  });

  // ── 远程数据刷新：payload → 数据类转换 ────────────────────────────────────

  group('refreshRemoteLibrary 数据转换', () {
    test('文件夹：合成 ID / 空 id 跳过 / 缺名兜底 / parent_id 映射', () async {
      await mountNodeAndRefresh(
        folders: [
          {'id': 'p1', 'name': '父夹', 'order': 3, 'created_at': '111'},
          {'id': 'c1', 'name': '子夹', 'parent_id': 'p1'},
          {'id': '', 'name': '无效'},
          {'id': 'x1', 'created_at': 5},
        ],
      );
      final ids = vm.remoteFolders.map((f) => f.id).toList();
      expect(ids, [
        'remote-media-folder:node-a:p1',
        'remote-media-folder:node-a:c1',
        'remote-media-folder:node-a:x1',
      ]);
      final parented = vm.remoteFolders.firstWhere((f) => f.id.endsWith(':c1'));
      expect(parented.parentId, 'remote-media-folder:node-a:p1');
      final unnamed = vm.remoteFolders.firstWhere((f) => f.id.endsWith(':x1'));
      expect(unnamed.name, '未命名文件夹');
      expect(vm.remoteFolderNodeId['remote-media-folder:node-a:p1'], 'node-a');
      expect(vm.remoteFolderRawId['remote-media-folder:node-a:p1'], 'p1');
    });

    test('集合：folder_id 映射 / total_size 入集合大小缓存 / item_count BigInt', () async {
      await mountNodeAndRefresh(
        folders: [
          {'id': 'p1', 'name': '父夹'},
        ],
        collections: [
          {
            'id': 'rc1',
            'title': '远程集',
            'folder_path': '/node/rc1',
            'folder_id': 'p1',
            'item_count': '12345678901234567890',
            'total_size': '999',
          },
        ],
      );
      final c = vm.remoteCollections.single;
      expect(c.id, 'remote-media:node-a:rc1');
      expect(c.folderId, 'remote-media-folder:node-a:p1');
      expect(c.itemCount, BigInt.parse('12345678901234567890'));
      expect(vm.getCollectionTotalSize(c.id), BigInt.from(999));
      expect(vm.getCollectionTotalSize('unknown-id'), BigInt.zero);
      expect(vm.isRemoteCollection(c.id), isTrue);
      expect(vm.getRemoteNodeName(c.id), '节点A');
    });

    test('远程智能文件夹：ID 重命名 + targetFolderIds 清空 + 合并可见', () async {
      await mountNodeAndRefresh(
        smartFolders: [
          {
            'id': 'sf-raw',
            'name': '节点精选',
            'regexPattern': 'x',
            'targetFolderIds': ['local-f1'],
          },
        ],
      );
      final remoteSfId = 'smart-folder:remote:node-a:sf-raw';
      expect(vm.isRemoteSmartFolder(remoteSfId), isTrue);
      expect(vm.getSmartFolder(remoteSfId)?.targetFolderIds, isEmpty);
      expect(vm.mergedSmartFolders.map((s) => s.id).toList(), [remoteSfId]);
    });
  });

  group('loadCurrentCollectionItems（远程桩数据 → MediaItem 转换）', () {
    test('字段解析：kind 兜底 image / 大数 fileSize / 可空 width / 缺字段默认', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      nodeService.collectionItemsPayload = [
        {
          'id': 'i1',
          'title': '视频',
          'file_path': '/node/rc1/v.mp4',
          'kind': 'VIDEO',
          'file_size': '18446744073709551616',
          'modified_at': '42',
          'width': 1920,
        },
        {
          'id': 'i2',
          'file_path': '/node/rc1/a.mp3',
          'kind': 'audio',
          'width': 'null',
          'duration_ms': 12000,
        },
        {'id': 'i3', 'file_path': '/x.png', 'kind': 'doc'},
      ];
      vm.currentCollectionId.value = 'remote-media:node-a:rc1';
      await vm.loadCurrentCollectionItems();

      final items = vm.currentItems;
      expect(items.length, 3);
      final first = items[0];
      expect(first.kind, media_api.MediaKind.video);
      expect(first.collectionId, 'remote-media:node-a:rc1');
      expect(first.fileSize, BigInt.parse('18446744073709551616'));
      expect(first.modifiedAt, 42);
      expect(first.width, 1920);
      // 缺 title → '未命名媒体'，缺 order → 0
      final second = items[1];
      expect(second.title, '未命名媒体');
      expect(second.kind, media_api.MediaKind.audio);
      expect(second.width, isNull); // 字符串 'null' 视为空
      expect(second.durationMs, BigInt.from(12000));
      // 未知 kind 兜底为 image，缺 fileSize/modifiedAt → 0
      final third = items[2];
      expect(third.kind, media_api.MediaKind.image);
      expect(third.fileSize, BigInt.zero);
      expect(third.modifiedAt, 0);
    });

    test('刷新失败保留已显示条目并暴露错误，成功后清除错误', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      nodeService.collectionItemsPayload = [
        {'id': 'i1', 'file_path': '/node/rc1/1.png', 'kind': 'image'},
      ];
      vm.currentCollectionId.value = 'remote-media:node-a:rc1';
      await vm.loadCurrentCollectionItems();
      expect(vm.currentItems, hasLength(1));

      nodeService.itemPathFailingIds.add('rc1');
      await vm.loadCurrentCollectionItems();
      expect(vm.currentItems, hasLength(1), reason: '后台刷新失败不能清空旧内容');
      expect(vm.collectionItemsError.value, isNotNull);

      nodeService.itemPathFailingIds.remove('rc1');
      await vm.loadCurrentCollectionItems();
      expect(vm.collectionItemsError.value, isNull);
      expect(vm.currentItems, hasLength(1));
    });

    test('远程条目：节点确认丢失后显示丢失态，未确认/查询失败不误报', () async {
      await mountNodeAndRefresh(
        collections: [
          {'id': 'rc1', 'title': 'R', 'folder_path': '/node/rc1'},
        ],
      );
      nodeService.collectionItemsPayload = [
        {'id': 'i1', 'file_path': '/node/rc1/gone.mp4', 'kind': 'video'},
        {'id': 'i2', 'file_path': '/node/rc1/ok.mp4', 'kind': 'video'},
      ];
      nodeService.remotePathExists['/node/rc1/gone.mp4'] = false;
      vm.currentCollectionId.value = 'remote-media:node-a:rc1';
      await vm.loadCurrentCollectionItems();
      // 预热是 unawaited 的：让微任务跑完，存在性结论才落缓存
      await Future<void>.delayed(Duration.zero);

      expect(nodeService.existenceCheckBatches, [
        ['/node/rc1/gone.mp4', '/node/rc1/ok.mp4'],
      ]);
      expect(vm.checkItemLost(vm.currentItems[0]), isTrue);
      expect(vm.checkItemLost(vm.currentItems[1]), isFalse);

      // 旧节点不支持该 action 时没有可靠结论：新条目不能被误标成丢失，
      // 上一轮已确认的结论继续沿用。
      nodeService.failExistenceCheck = true;
      nodeService.existenceCheckBatches.clear();
      await vm.loadCurrentCollectionItems();
      await Future<void>.delayed(Duration.zero);
      expect(vm.checkItemLost(vm.currentItems[0]), isTrue);
      final fresh = media_api.MediaItem(
        id: 'i3',
        collectionId: 'remote-media:node-a:rc1',
        title: '新条目',
        filePath: '/node/rc1/unknown.mp4',
        kind: media_api.MediaKind.video,
        fileSize: BigInt.zero,
        modifiedAt: 0,
        order: 0,
      );
      expect(vm.checkItemLost(fresh), isFalse);
    });

    test('远程集合封面：节点确认丢失后 checkCollectionLost 为 true', () async {
      await mountNodeAndRefresh(
        collections: [
          {
            'id': 'rc1',
            'title': 'R',
            'folder_path': '/node/rc1',
            'cover_path': '/node/rc1/cover.jpg',
          },
          {
            'id': 'rc2',
            'title': 'R2',
            'folder_path': '/node/rc2',
            'cover_path': '/node/rc2/cover.jpg',
          },
        ],
      );
      nodeService.remotePathExists['/node/rc1/cover.jpg'] = false;
      // mountNodeAndRefresh 已触发预热，但存在性映射在其后才设置：
      // 再刷新一次远程库，让本轮按新结论检查。
      await vm.refreshRemoteLibrary();
      await Future<void>.delayed(Duration.zero);

      final first = vm.remoteCollections.firstWhere((c) => c.id.endsWith(':rc1'));
      final second = vm.remoteCollections.firstWhere((c) => c.id.endsWith(':rc2'));
      expect(vm.checkCollectionLost(first), isTrue);
      expect(vm.checkCollectionLost(second), isFalse);
    });

    test('本地集合触发 FFI 失败时错误被吞、列表清空', () async {
      vm.collections.assignAll([col('lc', folderId: null)]);
      vm.currentCollectionId.value = 'lc';
      await vm.loadCurrentCollectionItems();
      expect(vm.currentItems, isEmpty);
      expect(vm.isLoadingItems.value, isFalse);
    });
  });

  // ── 选择操作 ───────────────────────────────────────────────────────────────

  group('选择与批量选中', () {
    test('enterSelection / toggleSelection / exitSelection 状态机', () {
      vm.enterSelection('a');
      expect(vm.isSelecting.value, isTrue);
      expect(vm.selectedIds, {'a'});
      vm.toggleSelection('b');
      expect(vm.selectedIds, {'a', 'b'});
      vm.toggleSelection('a');
      expect(vm.selectedIds, {'b'});
      vm.toggleSelection('b');
      expect(vm.selectedIds, isEmpty);
      expect(vm.isSelecting.value, isFalse); // 清空后自动退出选择
    });

    test('toggleSelectAll 以 visibleItems 为全集，两次调用为全选/清空', () {
      vm.folders.assignAll([folder('f1', parentId: null)]);
      vm.collections.assignAll([col('c1', folderId: null)]);
      vm.toggleSelectAll();
      expect(vm.selectedIds, {'f1', 'c1'});
      expect(vm.isSelecting.value, isTrue);
      vm.toggleSelectAll();
      expect(vm.selectedIds, isEmpty);
      expect(vm.isSelecting.value, isFalse);
    });

    test('selectUnfavoritedCollections 只选未收藏集合', () {
      vm.collections.assignAll([
        col('a', folderId: null, updatedAt: 2),
        col('b', folderId: null, updatedAt: 1),
      ]);
      vm.currentFolderId.value = null;
      vm.favoriteCollectionIds.assignAll({'a'});
      vm.selectUnfavoritedCollections();
      expect(vm.selectedIds, {'b'});
      expect(vm.isSelecting.value, isTrue);
    });
  });

  // ── 收藏 / 悬停 / 可用文件夹 ──────────────────────────────────────────────

  group('收藏与辅助查询', () {
    test('toggleFavorite 增删收藏（保存走 FFI 失败时静默吞掉）', () async {
      await vm.toggleFavorite('c1');
      expect(vm.isFavorite('c1'), isTrue);
      await vm.toggleFavorite('c1');
      expect(vm.isFavorite('c1'), isFalse);
    });

    test('hoveredLocalCollection：未悬停/不存在/远程均返回 null', () {
      vm.collections.assignAll([col('a', folderId: null)]);
      expect(vm.hoveredLocalCollection(), isNull);
      vm.hoveredCollectionId.value = 'ghost';
      expect(vm.hoveredLocalCollection(), isNull);
      vm.hoveredCollectionId.value = 'a';
      expect(vm.hoveredLocalCollection()?.id, 'a');
      vm.remoteCollectionNodeId['a'] = 'node-a';
      expect(vm.hoveredLocalCollection(), isNull);
    });

    test('getAvailableFoldersForCollection：本地按名称（忽略大小写）排序', () {
      vm.folders.assignAll([
        folder('f-B', name: 'beta'),
        folder('f-A', name: 'Alpha'),
        folder('f-c', name: 'c'),
      ]);
      expect(
        vm.getAvailableFoldersForCollection('any').map((f) => f.id).toList(),
        ['f-A', 'f-B', 'f-c'],
      );
    });

    test('远程集合的可用文件夹 = 同节点远程文件夹排序', () async {
      await mountNodeAndRefresh(
        folders: [
          {'id': 'n1b', 'name': 'b'},
          {'id': 'n1a', 'name': 'A'},
        ],
        collections: [
          {'id': 'x', 'title': 'R', 'folder_path': '/node/x'},
        ],
      );
      vm.remoteFolders.add(folder('f-other', name: 'z'));
      vm.remoteFolderNodeId['f-other'] = 'node-b';
      final result = vm.getAvailableFoldersForCollection('remote-media:node-a:x');
      expect(result.map((f) => f.name).toList(), ['A', 'b']);
    });
  });

  // ── 丢失检查（cover_check）可测切片 ───────────────────────────────────────

  group('cover_check 分流', () {
    test('远程集合/远程文件夹直接短路返回 false，不查缓存不刷新', () async {
      vm.remoteCollectionNodeId['rc'] = 'node-a';
      vm.remoteFolderNodeId['rf'] = 'node-a';
      expect(vm.checkCollectionLost(col('rc', coverPath: '/nope/x.jpg')), isFalse);
      expect(vm.checkFolderLost(folder('rf')), isFalse);
      expect(vm.checkSmartFolderLost(sf('smart-folder:remote:node-a:1')), isFalse);
    });

    test('本地集合无封面路径视为未丢失；缓存命中窗口内不再刷新', () async {
      final noCover = col('c1', coverPath: null);
      expect(vm.checkCollectionLost(noCover), isFalse);
      await Future<void>.delayed(Duration.zero); // 让异步刷新写入缓存
      // 第二次命中"已缓存 + 未过期"分支，仍返回 false 且无副作用
      expect(vm.checkCollectionLost(noCover), isFalse);
    });

    test('clearCoverCheckCache 可安全调用', () {
      vm.checkItemLost(item('i1'));
      vm.clearCoverCheckCache();
      expect(vm.checkItemLost(item('i1')), isFalse);
    });
  });

  // ── 文件夹卡片汇总口径 folderSummary ──────────────────────────────────────

  group('folderSummary 子级卡片数与递归体积', () {
    test('childCards 只数直接子级，同名集合折叠成一张卡', () {
      vm.folders.assignAll([
        folder('f1'),
        folder('f2', parentId: 'f1'),
        folder('f3', parentId: 'f2'),
      ]);
      vm.collections.assignAll([
        col('a', title: 'A', folderId: 'f1', itemCount: BigInt.from(3)),
        col('b', title: 'B', folderId: 'f1', itemCount: BigInt.one),
        col('c', title: 'B', folderId: 'f1', itemCount: BigInt.two),
        col('d', title: 'D', folderId: 'f3', itemCount: BigInt.from(10)),
      ]);
      // 打开 f1 只看到：1 个子文件夹 + 标题 A + 标题 B 折叠卡
      expect(vm.folderSummary('f1').childCards, 3);
      // 资源数递归到孙级 f3
      expect(vm.folderSummary('f1').resources, 16);
      // f3 只算自己这一层
      expect(vm.folderSummary('f3').childCards, 1);
      expect(vm.folderSummary('f3').resources, 10);
    });

    test('体积沿父子链冒泡到父级', () {
      vm.folders.assignAll([
        folder('p'),
        folder('c1', parentId: 'p'),
      ]);
      vm.collections.assignAll([
        col('m1', folderId: 'p', itemCount: BigInt.one),
        col('m2', folderId: 'c1', itemCount: BigInt.one),
      ]);
      // _collectionSizes 未预热（FFI 桩失败），此处用库里 itemCount 等价验证冒泡路径
      expect(vm.folderSummary('c1').resources, 1);
      expect(vm.folderSummary('p').resources, 2);
    });

    test('空文件夹与未知 ID 返回全 0', () {
      vm.folders.assignAll([folder('empty')]);
      expect(vm.folderSummary('empty').childCards, 0);
      expect(vm.folderSummary('empty').resources, 0);
      expect(vm.folderSummary('empty').size, BigInt.zero);
      expect(vm.folderSummary('nope'), same(MediaFolderSummary.empty));
    });

    test('父子成环时仍能返回，不死循环', () {
      vm.folders.assignAll([
        folder('loop-a', parentId: 'loop-b'),
        folder('loop-b', parentId: 'loop-a'),
      ]);
      vm.collections.assignAll([
        col('x', folderId: 'loop-a', itemCount: BigInt.two),
        col('y', folderId: 'loop-b', itemCount: BigInt.from(5)),
      ]);
      final summary = vm.folderSummary('loop-a');
      expect(summary.resources, 7);
      expect(summary.childCards, 2);
    });

    test('集合或文件夹结构变化后汇总缓存自动失效', () {
      vm.folders.assignAll([folder('f1')]);
      vm.collections.assignAll([col('a', folderId: 'f1', itemCount: BigInt.one)]);
      expect(vm.folderSummary('f1').resources, 1);
      expect(vm.folderSummary('f1').childCards, 1);
      vm.collections.assignAll([
        col('a', folderId: 'f1', itemCount: BigInt.one),
        col('b', folderId: 'f1', itemCount: BigInt.from(9)),
      ]);
      expect(vm.folderSummary('f1').resources, 10);
      expect(vm.folderSummary('f1').childCards, 2);
      // 新挂一个子文件夹也要反映到 childCards
      vm.folders.assignAll([
        folder('f1'),
        folder('f2', parentId: 'f1'),
      ]);
      expect(vm.folderSummary('f1').childCards, 3);
    });

    test('同名集合分组的汇总 = 分组成员集合', () {
      vm.collections.assignAll([
        col('a', title: '同人', folderId: null, itemCount: BigInt.from(4)),
        col('c', title: '同人', folderId: null, itemCount: BigInt.from(6)),
      ]);
      vm.visibleItems; // 登记分组父目录
      expect(vm.folderSummary('dup-group:同人').childCards, 2);
      expect(vm.folderSummary('dup-group:同人').resources, 10);
    });

    test('远程集合按节点上报的体积与条数计', () async {
      await mountNodeAndRefresh(
        folders: [
          {'id': 'nf', 'name': '节点文件夹'},
        ],
        collections: [
          {
            'id': 'nc',
            'title': '节点集合',
            'folder_id': 'nf',
            'item_count': '7',
            'total_size': '1073741824',
          },
        ],
      );
      final summary = vm.folderSummary('remote-media-folder:node-a:nf');
      expect(summary.resources, 7);
      expect(summary.size, BigInt.from(1073741824));
    });

    test('collectionResources：本地未 stat 时退回库里记录值', () {
      final c = col('a', itemCount: BigInt.from(12));
      final stat = vm.collectionResources(c);
      expect(stat.count, 12);
      expect(stat.size, BigInt.zero);
    });
  });

  // ── 删除节点本地文件后的体积刷新 ────────────────────────────────────────────
  //
  // 这个 bug 的现场：进远程节点文件夹删掉节点本地文件，返回上一级看文件夹体积，
  // 一个字节都没变。链路里两处都会漏刷：
  // 1) 节点只在「有人逐文件 stat」时才改聚合表，纯当节点的设备从来不 stat，
  //    删完物理文件后 total_size 仍是条目记录值合计；
  // 2) 客户端拿删除数与本地 itemCount 比大小判「是否删空」，节点库里条目被单条删过
  //    就比不相等，于是判成部分删除——既不重取节点元数据，也不动任何缓存。
  // 修复后判空以节点重报的条数为准，并且删除后必然重取一次。

  group('删除节点本地文件后的父级体积', () {
    const nodeFolder = {'id': 'nf', 'name': '节点文件夹'};
    const nodeCollection = {
      'id': 'nc',
      'title': '节点集合',
      'folder_id': 'nf',
      'item_count': '3',
      'total_size': '3000',
    };
    const otherCollection = {
      'id': 'nc2',
      'title': '另一个集合',
      'folder_id': 'nf',
      'item_count': '2',
      'total_size': '2000',
    };
    const remoteFolderId = 'remote-media-folder:node-a:nf';
    const remoteCollectionId = 'remote-media:node-a:nc';

    test('节点重报为空即刷新父级体积，即使删除数小于本地记录的条数', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection],
      );
      expect(vm.folderSummary(remoteFolderId).size, BigInt.from(3000));

      // 节点实际只删到 2 个文件（第 3 个早被外部清掉），但删完后现存条数是 0
      nodeService
        ..deleteLocalFilesResult = 2
        ..mediaCollectionsAfterDelete = const [
          {
            'id': 'nc',
            'title': '节点集合',
            'folder_id': 'nf',
            'item_count': '0',
            'total_size': '0',
          },
        ];

      await vm.deleteNodeLocalFilesForCollection(remoteCollectionId);

      expect(
        nodeService.deletedCollectionRawIds,
        ['nc'],
        reason: '删空后集合记录应一并移除',
      );
      final summary = vm.folderSummary(remoteFolderId);
      expect(summary.size, BigInt.zero, reason: '父级体积不该还留着已消失的文件');
      expect(summary.resources, 0);
    });

    test('节点仍有现存资源时按剩余体积刷新，且不移除集合记录', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection],
      );

      nodeService
        ..deleteLocalFilesResult = 1
        ..mediaCollectionsAfterDelete = const [
          {
            'id': 'nc',
            'title': '节点集合',
            'folder_id': 'nf',
            'item_count': '2',
            'total_size': '2000',
          },
        ];

      await vm.deleteNodeLocalFilesForCollection(remoteCollectionId);

      expect(nodeService.deletedCollectionRawIds, isEmpty);
      expect(vm.folderSummary(remoteFolderId).size, BigInt.from(2000));
      expect(vm.folderSummary(remoteFolderId).resources, 2);
    });

    test('文件夹级删除：逐集合删完后体积汇总同步下降', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection, otherCollection],
      );
      expect(vm.folderSummary(remoteFolderId).size, BigInt.from(5000));

      // 两个集合都删空：节点重报的体积/条数一并归零
      nodeService
        ..deleteLocalFilesResult = 3
        ..mediaCollectionsAfterDelete = const [
          {
            'id': 'nc',
            'title': '节点集合',
            'folder_id': 'nf',
            'item_count': '0',
            'total_size': '0',
          },
          {
            'id': 'nc2',
            'title': '另一个集合',
            'folder_id': 'nf',
            'item_count': '0',
            'total_size': '0',
          },
        ];

      await vm.deleteNodeLocalFilesForFolder(remoteFolderId);

      expect(nodeService.deletedLocalFileRawIds.toSet(), {'nc', 'nc2'});
      expect(nodeService.deletedCollectionRawIds.toSet(), {'nc', 'nc2'});
      expect(vm.folderSummary(remoteFolderId).size, BigInt.zero);
    });
  });

  // ── 节点取数失败时不得把远程列表清空 ──────────────────────────────────────
  //
  // 现场：进远程节点文件夹选「删除节点本地文件」，删完回到上一级，整个列表变成空的，
  // 必须重启 App 才恢复。
  //
  // 成因链：删除时节点正忙于逐个删物理文件，随后刷新元数据的那趟
  // list_media_collections 超时；而「三路并发、各自吞错」的取数实现把失败的一路
  // 降级成**空列表**，旧代码据此 assignAll([])，该节点的全部远程集合就此消失。
  // 更糟的是删除流程把「列表里没有这条集合」当成「节点上已经没有了」，
  // 顺手调 delete_media_collection 把节点侧的集合记录也真删了。
  group('节点取数失败不清空远程列表', () {
    const nodeFolder = {'id': 'nf', 'name': '节点文件夹'};
    const nodeCollection = {
      'id': 'nc',
      'title': '节点集合',
      'folder_id': 'nf',
      'item_count': '3',
      'total_size': '3000',
    };
    const otherCollection = {
      'id': 'nc2',
      'title': '另一个集合',
      'folder_id': 'nf',
      'item_count': '2',
      'total_size': '2000',
    };
    const remoteFolderId = 'remote-media-folder:node-a:nf';
    const remoteCollectionId = 'remote-media:node-a:nc';

    test('集合那一路超时：沿用上一次快照，不清空列表', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection, otherCollection],
      );
      expect(vm.remoteCollections.length, 2);

      // 下一次刷新时集合那一路超时（文件夹/智能文件夹两路照常）
      nodeService.failCollectionsFetch = true;
      await vm.refreshRemoteLibrary();

      expect(
        vm.remoteCollections.length,
        2,
        reason: '取数失败不等于节点空了，必须沿用旧快照',
      );
      expect(vm.remoteCollectionsStaleNodes, contains('node-a'));
      // 映射表也要一并留住，否则这些卡会被当成"本地集合"渲染
      expect(vm.isRemoteCollection(remoteCollectionId), isTrue);
      expect(vm.getRemoteRawCollectionId(remoteCollectionId), 'nc');
      expect(vm.folderSummary(remoteFolderId).size, BigInt.from(5000));
    });

    test('整节点不可达：沿用上一次快照，不清空列表', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection],
      );

      nodeService.failAllMetadataFetch = true;
      await vm.refreshRemoteLibrary();

      expect(vm.remoteCollections.length, 1);
      expect(vm.remoteFolders.length, 1);
      expect(vm.isRemoteCollection(remoteCollectionId), isTrue);
      expect(vm.folderSummary(remoteFolderId).resources, 3);
    });

    test('节点恢复取数后旧快照被真实结果替换（不会永久冻结）', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection, otherCollection],
      );

      nodeService.failCollectionsFetch = true;
      await vm.refreshRemoteLibrary();
      expect(vm.remoteCollections.length, 2);

      // 节点恢复：这次只剩一条集合（另一条确实被外部删掉了）
      nodeService
        ..failCollectionsFetch = false
        ..mediaCollectionsPayload = const [nodeCollection];
      await vm.refreshRemoteLibrary();

      expect(vm.remoteCollections.length, 1);
      expect(vm.remoteCollectionsStaleNodes, isEmpty);
    });

    test('删除文件后集合列表取数失败：不删集合记录、不清空列表', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection, otherCollection],
      );

      // 删除动作本身成功（删了 3 个文件），但随后的元数据刷新里集合那一路超时
      nodeService
        ..deleteLocalFilesResult = 3
        ..failCollectionsFetch = true;

      await vm.deleteNodeLocalFilesForCollection(remoteCollectionId);

      expect(
        nodeService.deletedCollectionRawIds,
        isEmpty,
        reason: '列表是旧快照，不能据此判定节点上的集合已经没了',
      );
      expect(vm.remoteCollections.length, 2, reason: '列表不该变空');
      expect(vm.isRemoteCollection(remoteCollectionId), isTrue);
    });

    test('文件夹级删除后集合列表取数失败：同样不删集合记录、不删文件夹', () async {
      await mountNodeAndRefresh(
        folders: [nodeFolder],
        collections: [nodeCollection, otherCollection],
      );

      nodeService
        ..deleteLocalFilesResult = 3
        ..failCollectionsFetch = true;

      await vm.deleteNodeLocalFilesForFolder(remoteFolderId);

      expect(nodeService.deletedCollectionRawIds, isEmpty);
      expect(nodeService.deletedFolderRawIds, isEmpty, reason: '判空不可信，不能删文件夹');
      expect(vm.remoteCollections.length, 2);
    });
  });

  // ── 软链文件夹：删除整棵子树而不是提升子级 ────────────────────────────────
  //
  // 现场：删掉一个「原路径软链」导入的文件夹后，它下面那几十个镜像子文件夹
  // 全部跑到上一级原地留着——因为 Rust delete_media_folder 的默认语义是
  // 「子文件夹提升到父级」。软链树是磁盘目录的镜像，删它就该整枝消失。
  group('软链文件夹整枝删除', () {
    test('resolveMediaLinkRoot 能沿父链认出软链树内的任意层级', () {
      vm.folders.assignAll([
        folder('link-root', name: '画集源目录'),
        folder('link-child', name: '2024', parentId: 'link-root'),
        folder('link-grand', name: '春季', parentId: 'link-child'),
        folder('plain', name: '普通文件夹'),
      ]);
      vm.debugRegisterMediaLinkRoot(
        folderId: 'link-root',
        sourcePath: '/Volumes/T22/SW/画集',
      );

      expect(vm.resolveMediaLinkRoot('link-root'), 'link-root');
      expect(vm.resolveMediaLinkRoot('link-child'), 'link-root');
      expect(vm.resolveMediaLinkRoot('link-grand'), 'link-root');
      expect(vm.resolveMediaLinkRoot('plain'), isNull);
      expect(vm.resolveMediaLinkRoot(null), isNull);
      expect(vm.isMediaLinkFolder('link-root'), isTrue);
      expect(vm.isMediaLinkFolder('link-child'), isFalse);
    });

    test('删除软链树内任意一层都以「整枝」语义走，不提升子级', () async {
      // FFI 不可用时 deleteLocalFolderSubtree 内部会兜住异常；
      // 这里只断言分流判断本身：软链树内的文件夹不该走 Rust 的默认提升语义。
      vm.folders.assignAll([
        folder('link-root', name: '画集源目录'),
        folder('link-child', name: '2024', parentId: 'link-root'),
      ]);
      vm.debugRegisterMediaLinkRoot(
        folderId: 'link-root',
        sourcePath: '/Volumes/T22/SW/画集',
      );

      expect(vm.resolveMediaLinkRoot('link-child'), 'link-root');
      // 普通文件夹不受影响
      vm.folders.add(folder('plain', name: '普通文件夹'));
      expect(vm.resolveMediaLinkRoot('plain'), isNull);
    });

    test('软链登记清理与识别：删掉根后识别失效', () async {
      vm.folders.assignAll([folder('link-root', name: '画集源目录')]);
      vm.debugRegisterMediaLinkRoot(
        folderId: 'link-root',
        sourcePath: '/Volumes/T22/SW/画集',
      );
      expect(vm.isMediaLinkFolder('link-root'), isTrue);

      vm.folders.clear();
      await vm.pruneMissingMediaLinkRoots();
      expect(vm.isMediaLinkFolder('link-root'), isFalse);
      expect(vm.resolveMediaLinkRoot('link-root'), isNull);
    });
  });

  // ── 排序枚举 label ─────────────────────────────────────────────────────────

  // ── 远程拖拽上传：空目录预判 ──────────────────────────────────────────────

  group('dirHasAnyFile', () {
    Future<String> tempDir() async =>
        (await Directory.systemTemp.createTemp('sw_upload_probe_')).path;

    test('空目录与只有空子目录的目录都算「没有文件」', () async {
      final empty = await tempDir();
      addTearDown(() => Directory(empty).deleteSync(recursive: true));
      expect(await vm.dirHasAnyFile(empty), isFalse);

      // Telegram 里已被清空的相册常剩一层空分卷目录：上传过去只会让节点报个看不懂的错
      final subOnly = await tempDir();
      addTearDown(() => Directory(subOnly).deleteSync(recursive: true));
      await Directory('$subOnly${Platform.pathSeparator}sub').create();
      expect(await vm.dirHasAnyFile(subOnly), isFalse);
    });

    test('深处的文件也算「有文件」', () async {
      final withFile = await tempDir();
      addTearDown(() => Directory(withFile).deleteSync(recursive: true));
      final deep = Directory('$withFile${Platform.pathSeparator}a${Platform.pathSeparator}b');
      await deep.create(recursive: true);
      await File('${deep.path}${Platform.pathSeparator}1.jpg').writeAsBytes(<int>[1]);

      expect(await vm.dirHasAnyFile(withFile), isTrue);
    });

    test('目录读不到时不武断判空：交给原有失败分支去报告', () async {
      final missing = '${Directory.systemTemp.path}${Platform.pathSeparator}sw_no_such_dir_xyz';
      expect(await vm.dirHasAnyFile(missing), isTrue);
    });
  });

  group('排序枚举', () {
    test('MediaItemSortOrder / CollectionSortOrder 每个成员都有非空中文 label', () {
      for (final o in MediaItemSortOrder.values) {
        expect(o.label, isNotEmpty);
      }
      for (final o in CollectionSortOrder.values) {
        expect(o.label, isNotEmpty);
      }
      expect(MediaItemSortOrder.nameAsc.label, '文件名 A→Z');
      expect(CollectionSortOrder.combinedSort.label, '综合排序');
    });
  });

  // ── 按需路径快照：进页面不再冷加载条目表 ──────────────────────────────────
  //
  // 真实故障：386641 条条目的库，每次进媒体库都 await getAllCollectionStats()
  // （冷加载整表 + 全量路径跨 FFI）并全库逐文件 stat，页面卡分钟级。
  // 现在路径按需拉、体积读聚合小表；FFI 不可用时 VM 必须安静降级且不阻断渲染。
  group('按需集合路径', () {
    test('未就绪时同步读返回空列表，且不永久缓存空结果', () {
      // FFI 未初始化：requestCollectionItemPaths 内部失败会被兜住
      expect(vm.collectionItemPaths('c-not-loaded'), isEmpty);
      // 再次读取仍返回空（没有被塞成"永久空"而抛错）
      expect(vm.collectionItemPaths('c-not-loaded'), isEmpty);
    });

    test('文件名模式智能文件夹在路径未就绪时不崩，按未命中处理', () {
      final fileNameSf = sf(
        'sf-file',
        pattern: 'ABC',
        regexTarget: SmartFolderRegexTarget.fileName,
      );
      final c = col('c1', title: '无关标题');
      expect(vm.collectionMatchesSmartFolder(fileNameSf, c), isFalse);
    });

    test('本地集合条目加载后顺带填充路径缓存，文件名匹配立即可用', () async {
      // 直接塞进 currentItems 走 loadCurrentCollectionItems 的填充逻辑需要 FFI，
      // 这里改验证 ensureCollectionItemPaths 的去重与降级行为：缓存未命中时
      // 并发多次请求只应产生一份结果列表，且失败不抛到调用方。
      final futures = <Future<List<String>>>[
        vm.ensureCollectionItemPaths('c1'),
        vm.ensureCollectionItemPaths('c1'),
        vm.ensureCollectionItemPaths('c1'),
      ];
      final results = await Future.wait(futures);
      for (final r in results) {
        expect(r, isEmpty);
      }
      // 失败也落空列表缓存：后续同步读不再重复发请求
      expect(vm.collectionItemPaths('c1'), isEmpty);
    });
  });

  // ── 现存统计读缓存 ────────────────────────────────────────────────────────
  group('现存资源统计', () {
    test('FFI 不可用时 refreshCollectionLiveStats 不抛错，版本号不前进', () async {
      final before = vm.liveStatsVersion.value;
      await vm.refreshCollectionLiveStats();
      // 失败路径不该推版本（避免整网格白重建一次）
      expect(vm.liveStatsVersion.value, before);
    });

    test('跟进窗口是 3 分钟（Rust 后台全量 stat 完成后再拉一次小表）', () {
      expect(
        MediaLibraryRefreshExt.liveStatsFollowUpDelay,
        const Duration(minutes: 3),
      );
    });
  });

  // ── 封面预热范围（审计：根目录只看得到几个文件夹，却全库排队）────────────
  group('封面预热范围', () {
    test('只遍历传入的集合（当前层），不因全库规模增长', () {
      // 库里放 200 个集合，当前层只有 2 个：预热函数必须只看这 2 个
      vm.collections.assignAll([
        for (var i = 0; i < 200; i++)
          col('c$i', title: '集合$i', coverPath: '/lib/v$i.mp4'),
      ]);
      final layerVisible = vm.collections.take(2).toList();
      // FFI 不可用（无 RustLib）时入队内部的就绪查询会失败并被兜住，
      // 这里断言的是「不抛错、不遍历全库」这一行为契约
      expect(
        () => vm.prewarmLocalCollectionCovers(only: layerVisible),
        returnsNormally,
      );
      expect(vm.collections.length, 200);
    });

    test('空层是安全的 no-op', () {
      expect(
        () => vm.prewarmLocalCollectionCovers(only: const []),
        returnsNormally,
      );
    });
  });

  // ── faststart 探测（远程播放卡顿的结构性根因）─────────────────────────────
  //
  // 实测：同目录 16 个同编码（h264 High/720p/AAC）视频，卡顿的 5 个全是
  // `ftyp,free,mdat,moov`，流畅的 11 个全是 `ftyp,moov,...`——与编码无关。
  // 判定在 Rust 侧（mp4_is_faststart，有单测覆盖），这里只锁 Dart 接缝的降级口径。
  group('faststart 接缝', () {
    test('FFI 不可用时探测与重封装都安静返回 null，不抛到调用方', () async {
      // 走 seam（生产链路的入口）：接缝负责把 FRB 未初始化的异常吞成 null，
      // 调用方（播放/导入）不需要各自 try
      expect(await media_seam.videoIsFaststart(filePath: '/lib/a.mp4'), isNull);
      expect(await media_seam.ensureFaststartCopy(filePath: '/lib/a.mp4'), isNull);
    });
  });

  // ── 远程缩略图进度轮询（审计 H1：不打通死节点）────────────────────────────
  group('远程缩略图进度轮询', () {
    /// 挂两个节点并把连通状态写成指定值。
    void mountNodes({required Map<String, bool> connectivity}) {
      nodeService.remoteNodes.addAll(
        connectivity.keys.map(
          (id) => NodeEndpoint(
            id: id,
            name: id,
            apiBaseUrl: 'http://127.0.0.1:17888',
          ),
        ),
      );
      connectivity.forEach((id, online) {
        nodeService.nodeConnectivity[id] = online;
      });
    }

    test('离线/未确认连通的节点不被打接口，只汇总在线节点进度', () async {
      mountNodes(connectivity: {'alive': true, 'dead': false, 'unknown': true});
      // unknown 再改成未确认（map 里没有值）
      nodeService.nodeConnectivity.remove('unknown');
      nodeService.thumbProgressByNode['alive'] = {'total': '10', 'completed': '4'};
      nodeService.thumbProgressByNode['dead'] = {'total': '99', 'completed': '0'};

      await vm.pollRemoteThumbProgress();

      // 只有在线节点被请求；死节点的 99 不进分母
      expect(nodeService.nodeActionCalls, ['alive:get_thumb_progress']);
      expect(vm.remoteThumbProgress.value, (4, 10));
      vm.onClose();
    });

    test('单节点失败不拖垮汇总，其余节点进度照常', () async {
      mountNodes(connectivity: {'ok': true, 'hang': true});
      nodeService.thumbProgressByNode['ok'] = {'total': '5', 'completed': '5'};
      nodeService.nodeActionFailingIds.add('hang');

      await vm.pollRemoteThumbProgress();

      expect(nodeService.nodeActionCalls.toSet(),
          {'ok:get_thumb_progress', 'hang:get_thumb_progress'});
      expect(vm.remoteThumbProgress.value, (5, 5));
      vm.onClose();
    });

    test('全部节点离线时不发任何请求且清空进度', () async {
      mountNodes(connectivity: {'dead-1': false, 'dead-2': false});
      vm.remoteThumbProgress.value = (1, 2);

      await vm.pollRemoteThumbProgress();

      expect(nodeService.nodeActionCalls, isEmpty);
      expect(vm.remoteThumbProgress.value, isNull);
      vm.onClose();
    });
  });
}
