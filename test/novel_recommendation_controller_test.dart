import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_recommendation_service.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_recommendation_controller.dart';

/// 可控推荐服务替身，按 handler 返回分页并记录调用。
class _FakeRecommendationService extends NovelRecommendationService {
  _FakeRecommendationService({this.localHandler, this.nodeHandler});

  Future<NovelRecommendationPage> Function(int offset, int limit)? localHandler;
  Future<NovelRecommendationPage> Function(
    String nodeId,
    int offset,
    int limit,
  )?
  nodeHandler;
  int localCalls = 0;
  final List<String> nodeCalls = <String>[];

  /// 记录本机调用次数并委托 localHandler，未设置时返回空页。
  @override
  Future<NovelRecommendationPage> fetchLocal({
    required int offset,
    required int limit,
  }) {
    localCalls++;
    final handler = localHandler;
    if (handler == null) {
      return Future<NovelRecommendationPage>.value(
        NovelRecommendationPage.empty(offset: offset, limit: limit),
      );
    }
    return handler(offset, limit);
  }

  /// 记录节点调用参数并委托 nodeHandler，未设置时返回空页。
  @override
  Future<NovelRecommendationPage> fetchFromNode({
    required String nodeId,
    required int offset,
    required int limit,
  }) {
    nodeCalls.add('$nodeId:$offset:$limit');
    final handler = nodeHandler;
    if (handler == null) {
      return Future<NovelRecommendationPage>.value(
        NovelRecommendationPage.empty(offset: offset, limit: limit),
      );
    }
    return handler(nodeId, offset, limit);
  }
}

/// 构造测试用书籍元数据。
NovelMetadata _book(String id, {String? title}) => NovelMetadata(
  id: id,
  title: title ?? '书籍 $id',
  author: null,
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  lastReadAt: null,
  isFavorite: false,
  tags: const <String>[],
  coverPath: null,
);

/// 构造推荐条目。
NovelRecommendationItem _item(String id, double score, [String reason = '相似标签']) {
  return NovelRecommendationItem(novelId: id, score: score, reason: reason);
}

/// 按 offset/limit 从全量推荐中切出一页。
NovelRecommendationPage _slicePage(
  List<NovelRecommendationItem> all,
  int offset,
  int limit,
) {
  if (offset >= all.length) {
    return NovelRecommendationPage(
      items: const <NovelRecommendationItem>[],
      offset: offset,
      limit: limit,
      total: all.length,
      hasMore: false,
    );
  }
  final end = (offset + limit).clamp(0, all.length);
  return NovelRecommendationPage(
    items: all.sublist(offset, end),
    offset: offset,
    limit: limit,
    total: all.length,
    hasMore: end < all.length,
  );
}

/// 反复让出事件循环，等待异步回调执行完。
Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NovelLibraryViewModel vm;
  late NodeSettingsService nodeService;

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    nodeService = NodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    vm = Get.put(NovelLibraryViewModel());
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  test('本机推荐分页稳定完整、不重复不遗漏', () async {
    final books = List<NovelMetadata>.generate(
      25,
      (i) => _book('b${i.toString().padLeft(2, '0')}'),
    );
    vm.novels.assignAll(books);
    final all = List<NovelRecommendationItem>.generate(
      25,
      (i) => _item('b${i.toString().padLeft(2, '0')}', 100.0 - i),
    );
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async => _slicePage(all, offset, limit),
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 7,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.isLoading.value, isFalse);
    expect(controller.items.length, 7);
    expect(controller.hasMore.value, isTrue);
    expect(controller.items.map((e) => e.novel.id).toList(), [
      'b00',
      'b01',
      'b02',
      'b03',
      'b04',
      'b05',
      'b06',
    ]);
    expect(controller.items.first.reason, '相似标签');

    await controller.loadMore();
    await controller.loadMore();
    await controller.loadMore();
    expect(controller.items.length, 25);
    expect(controller.hasMore.value, isFalse);
    final ids = controller.items.map((e) => e.novel.id).toList();
    expect(ids.toSet().length, 25);
    expect(ids.first, 'b00');
    expect(ids.last, 'b24');
  });

  test('重新加载后旧请求结果被丢弃，不覆盖新结果', () async {
    vm.novels.assignAll([_book('a'), _book('b')]);
    final first = Completer<NovelRecommendationPage>();
    final second = Completer<NovelRecommendationPage>();
    var call = 0;
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) {
        call++;
        return call == 1 ? first.future : second.future;
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 5,
    );
    addTearDown(controller.dispose);

    final pendingFirst = controller.reload();
    await _flush();
    final pendingSecond = controller.reload();
    await _flush();
    second.complete(
      NovelRecommendationPage(
        items: <NovelRecommendationItem>[_item('b', 1)],
        offset: 0,
        limit: 5,
        total: 1,
        hasMore: false,
      ),
    );
    await pendingSecond;
    first.complete(
      NovelRecommendationPage(
        items: <NovelRecommendationItem>[_item('a', 1)],
        offset: 0,
        limit: 5,
        total: 1,
        hasMore: false,
      ),
    );
    await pendingFirst;
    await _flush();
    expect(controller.items.map((e) => e.novel.id).toList(), ['b']);
  });

  test('重新加载期间保留旧推荐，结果返回后原子替换', () async {
    vm.novels.assignAll([_book('a'), _book('b')]);
    final pending = Completer<NovelRecommendationPage>();
    var call = 0;
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) {
        call++;
        if (call == 1) {
          return Future<NovelRecommendationPage>.value(
            NovelRecommendationPage(
              items: <NovelRecommendationItem>[_item('a', 1)],
              offset: 0,
              limit: limit,
              total: 1,
              hasMore: false,
            ),
          );
        }
        return pending.future;
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 5,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.items.map((e) => e.novel.id).toList(), ['a']);

    final pendingReload = controller.reload();
    await _flush();
    expect(
      controller.items.map((e) => e.novel.id).toList(),
      ['a'],
      reason: '重新加载期间不清空旧条目，避免首页列表变矮导致滚动位置回弹',
    );

    pending.complete(
      NovelRecommendationPage(
        items: <NovelRecommendationItem>[_item('b', 1)],
        offset: 0,
        limit: 5,
        total: 1,
        hasMore: false,
      ),
    );
    await pendingReload;
    expect(controller.items.map((e) => e.novel.id).toList(), ['b']);
  });

  test('远程模式旧节点不支持推荐时置空，不回退本机', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '旧节点',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    nodeService.activeNodeId.value = 'n1';
    vm.remoteNovels.assignAll([_book('remote:n1:r1')]);
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async {
        throw StateError('远程模式不应调用本机推荐');
      },
      nodeHandler: (nodeId, offset, limit) async {
        throw StateError('节点请求失败: 不支持的动作: recommend_novels');
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 5,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(fake.localCalls, 0, reason: '远程模式不得静默回退本机');
    expect(fake.nodeCalls.length, 1);
    expect(controller.items, isEmpty);
    expect(controller.error.value, isEmpty);
    expect(controller.unsupported.value, isTrue);
    expect(controller.hasMore.value, isFalse);
  });

  test('远程节点失败进入错误降级，重试成功后恢复', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    nodeService.activeNodeId.value = 'n1';
    vm.remoteNovels.assignAll([_book('remote:n1:r1')]);
    var fail = true;
    final fake = _FakeRecommendationService(
      nodeHandler: (nodeId, offset, limit) async {
        if (fail) throw StateError('节点不可达');
        return NovelRecommendationPage(
          items: <NovelRecommendationItem>[_item('r1', 0.8, '同作者')],
          offset: offset,
          limit: limit,
          total: 1,
          hasMore: false,
        );
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 5,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.items, isEmpty);
    expect(controller.error.value, contains('节点不可达'));
    expect(controller.unsupported.value, isFalse);

    fail = false;
    await controller.retryInitial();
    expect(controller.error.value, isEmpty);
    expect(controller.items.map((e) => e.novel.id).toList(), ['remote:n1:r1']);
    expect(controller.items.first.reason, '同作者');
  });

  test('加载更多失败保留已加载条目，重试只补失败页', () async {
    vm.novels.assignAll([_book('a'), _book('b'), _book('c')]);
    var failSecond = true;
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async {
        if (offset == 0) {
          return NovelRecommendationPage(
            items: <NovelRecommendationItem>[_item('a', 3), _item('b', 2)],
            offset: 0,
            limit: limit,
            total: 3,
            hasMore: true,
          );
        }
        if (failSecond) throw StateError('加载下一页失败');
        return NovelRecommendationPage(
          items: <NovelRecommendationItem>[_item('c', 1)],
          offset: 2,
          limit: limit,
          total: 3,
          hasMore: false,
        );
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 2,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.items.length, 2);
    await controller.loadMore();
    expect(controller.items.length, 2, reason: '失败时不得清空已有推荐');
    expect(controller.loadMoreError.value, contains('加载下一页失败'));
    expect(controller.hasMore.value, isTrue);

    failSecond = false;
    await controller.retryLoadMore();
    expect(controller.loadMoreError.value, isEmpty);
    expect(controller.items.map((e) => e.novel.id).toList(), ['a', 'b', 'c']);
    expect(controller.hasMore.value, isFalse);
  });

  test('本机模式下合并本机与已启用远程节点，按分数归并并去重', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    vm.novels.assignAll([_book('l1'), _book('l2')]);
    vm.remoteNovels.assignAll([
      _book('remote:n1:r1'),
      _book('remote:n1:r2'),
    ]);
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async => NovelRecommendationPage(
        items: <NovelRecommendationItem>[_item('l1', 0.9), _item('l2', 0.5)],
        offset: offset,
        limit: limit,
        total: 2,
        hasMore: false,
      ),
      nodeHandler: (nodeId, offset, limit) async => NovelRecommendationPage(
        // 故意重复 r1，验证去重后只出现一次。
        items: <NovelRecommendationItem>[
          _item('r1', 0.7),
          _item('r1', 0.7),
          _item('r2', 0.4),
        ],
        offset: offset,
        limit: limit,
        total: 2,
        hasMore: false,
      ),
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 2,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(
      controller.items.map((e) => e.novel.id).toList(),
      ['l1', 'remote:n1:r1'],
    );
    expect(controller.hasMore.value, isTrue);

    await controller.loadMore();
    expect(
      controller.items.map((e) => e.novel.id).toList(),
      ['l1', 'remote:n1:r1', 'l2', 'remote:n1:r2'],
    );
    expect(controller.hasMore.value, isFalse);
  });

  test('本机模式远程推荐来源失败不展示节点错误', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    vm.novels.assignAll([_book('l1')]);
    vm.remoteNovels.assignAll([_book('remote:n1:r1')]);
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async => NovelRecommendationPage(
        items: <NovelRecommendationItem>[_item('l1', 0.9)],
        offset: offset,
        limit: limit,
        total: 1,
        hasMore: false,
      ),
      nodeHandler: (nodeId, offset, limit) async {
        throw Exception('节点连接中断');
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 2,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.items.map((e) => e.novel.id).toList(), ['l1']);
    expect(controller.error.value, isEmpty);
    expect(controller.loadMoreError.value, isEmpty);
  });

  test('远程模式远程推荐来源失败仍展示节点错误', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    nodeService.activeNodeId.value = 'n1';
    vm.remoteNovels.assignAll([_book('remote:n1:r1')]);
    final fake = _FakeRecommendationService(
      nodeHandler: (nodeId, offset, limit) async {
        throw Exception('节点连接中断');
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 2,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    expect(controller.error.value, contains('节点连接中断'));
  });

  test('跨来源同一书籍按 ID 去重并保留分数排序稳定顺序', () async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    vm.novels.assignAll([
      _book('local-high'),
      _book('same'),
      _book('local-low'),
    ]);
    vm.remoteNovels.assignAll([_book('remote:n1:same'), _book('remote:n1:r2')]);
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async => NovelRecommendationPage(
        items: <NovelRecommendationItem>[
          _item('local-high', 0.9),
          _item('same', 0.4),
          _item('local-low', 0.3),
        ],
        offset: offset,
        limit: limit,
        total: 3,
        hasMore: false,
      ),
      nodeHandler: (nodeId, offset, limit) async => NovelRecommendationPage(
        items: <NovelRecommendationItem>[
          _item('same', 0.8),
          _item('r2', 0.5),
        ],
        offset: offset,
        limit: limit,
        total: 2,
        hasMore: false,
      ),
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 1,
    );
    addTearDown(controller.dispose);

    await controller.reload();
    while (controller.hasMore.value) {
      await controller.loadMore();
    }
    expect(
      controller.items.map((e) => e.novel.id).toList(),
      ['local-high', 'remote:n1:same', 'remote:n1:r2', 'local-low'],
      reason: '同一原始书籍 ID 只保留分数最高的一条，其余按分数与 ID 稳定排序',
    );
  });

  test('书架列表变化后自动刷新推荐', () async {
    vm.novels.assignAll([_book('a'), _book('b')]);
    var version = 0;
    final fake = _FakeRecommendationService(
      localHandler: (offset, limit) async {
        final id = version == 0 ? 'a' : 'b';
        return NovelRecommendationPage(
          items: <NovelRecommendationItem>[_item(id, 1)],
          offset: offset,
          limit: limit,
          total: 1,
          hasMore: false,
        );
      },
    );
    final controller = NovelRecommendationController(
      viewModel: vm,
      service: fake,
      pageSize: 5,
    );
    addTearDown(controller.dispose);
    controller.start();
    await _flush();
    expect(controller.items.first.novel.id, 'a');

    version = 1;
    vm.novels.assignAll([_book('b'), _book('a')]);
    await Future<void>.delayed(const Duration(milliseconds: 260));
    await _flush();
    expect(controller.items.first.novel.id, 'b');
  });

  test('推荐分页 JSON 解析容错与 has_more 回退', () {
    final page = NovelRecommendationPage.fromJsonString(
      '{"items":[{"novel_id":"a","score":0.5,"reason":"同作者"}],'
      '"offset":0,"limit":10,"total":2}',
      requestedOffset: 0,
      requestedLimit: 10,
    );
    expect(page.items.single.novelId, 'a');
    expect(page.items.single.score, 0.5);
    expect(page.items.single.reason, '同作者');
    expect(page.hasMore, isTrue);

    final empty = NovelRecommendationPage.fromJsonString(
      '{"items":[],"offset":5,"limit":10,"total":5,"has_more":false}',
      requestedOffset: 5,
      requestedLimit: 10,
    );
    expect(empty.items, isEmpty);
    expect(empty.hasMore, isFalse);
    expect(empty.offset, 5);
  });
}
