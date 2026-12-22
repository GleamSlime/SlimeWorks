import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/services/novel_recommendation_service.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/components/library_home_view.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 可控推荐服务替身，记录调用次数并按 handler 返回分页。
class _FakeRecommendationService extends NovelRecommendationService {
  _FakeRecommendationService(this.localHandler);

  Future<NovelRecommendationPage> Function(int offset, int limit) localHandler;
  Future<NovelRecommendationPage> Function(
    String nodeId,
    int offset,
    int limit,
  )?
  nodeHandler;
  int calls = 0;
  int nodeCalls = 0;

  /// 记录本机调用次数并委托 localHandler。
  @override
  Future<NovelRecommendationPage> fetchLocal({
    required int offset,
    required int limit,
  }) {
    calls++;
    return localHandler(offset, limit);
  }

  /// 记录节点调用并委托 nodeHandler，未设置时模拟旧节点不支持。
  @override
  Future<NovelRecommendationPage> fetchFromNode({
    required String nodeId,
    required int offset,
    required int limit,
  }) {
    nodeCalls++;
    final handler = nodeHandler;
    if (handler != null) return handler(nodeId, offset, limit);
    throw StateError('节点请求失败: 不支持的动作: recommend_novels');
  }
}

/// 构造测试用书籍元数据。
NovelMetadata _book(
  String id,
  String title, {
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
  isFavorite: false,
  tags: const <String>['科幻'],
  coverPath: null,
);

/// 构造单页推荐结果，自动计算 total。
NovelRecommendationPage _singlePage(
  List<NovelRecommendationItem> items, {
  required int offset,
  required int limit,
  required bool hasMore,
}) => NovelRecommendationPage(
  items: items,
  offset: offset,
  limit: limit,
  total: items.length + offset + (hasMore ? 1 : 0),
  hasMore: hasMore,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NovelLibraryViewModel vm;
  late NodeSettingsService nodeService;
  late _FakeRecommendationService fakeService;

  setUp(() async {
    await getIt.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    nodeService = NodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    fakeService = _FakeRecommendationService(
      (offset, limit) async => NovelRecommendationPage.empty(
        offset: offset,
        limit: limit,
      ),
    );
    getIt.registerSingleton<NovelRecommendationService>(fakeService);
    vm = Get.put(NovelLibraryViewModel());
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  testWidgets('推荐区块位于首页最底部，且首屏加载不阻塞最近阅读与阅读时间最长', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final recentBook = _book('recent', '最近读的书', lastReadAt: now, progress: 0.3);
    final longBook = _book('long', '读得最久的书', lastReadAt: now - 10000);
    final recBook = _book('rec', '推荐之书', progress: 0.4);
    vm.novels.assignAll([recentBook, longBook, recBook]);
    final stats = NovelReadingStatsService();
    await stats.recordSession(novel: recentBook, seconds: 600, localOnly: true);
    await stats.recordSession(novel: longBook, seconds: 7200, localOnly: true);
    getIt.registerSingleton<NovelReadingStatsService>(stats);

    final pending = Completer<NovelRecommendationPage>();
    fakeService.localHandler = (offset, limit) => pending.future;

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
      size: const Size(1200, 2400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('最近阅读'), findsOneWidget);
    expect(find.text('阅读时间最长'), findsOneWidget);
    expect(find.text('已缓存书籍'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-home-cached-books')),
      findsOneWidget,
    );
    expect(find.text('最近读的书'), findsWidgets);
    expect(find.text('读得最久的书'), findsWidgets);
    expect(find.text('为你推荐'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-home-recommend-loading')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('为你推荐')).dy,
      greaterThan(tester.getTopLeft(find.text('阅读时间最长')).dy),
      reason: '推荐区块必须在首页最底部',
    );

    pending.complete(
      _singlePage(
        <NovelRecommendationItem>[
          const NovelRecommendationItem(
            novelId: 'rec',
            score: 1,
            reason: '相似标签：科幻',
          ),
        ],
        offset: 0,
        limit: 12,
        hasMore: false,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byKey(const ValueKey('library-home-recommend-item-rec')),
      findsOneWidget,
    );
    expect(find.text('相似标签：科幻'), findsOneWidget);
    expect(find.byType(LibraryBookListTile), findsWidgets);
    expect(find.textContaining('作者甲'), findsWidgets);
    expect(find.text('科幻'), findsWidgets);
    expect(find.text('在读'), findsWidgets);
    expect(find.text('40%'), findsWidgets);
    expect(find.text('没有更多了'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-home-recommend-loading')),
      findsNothing,
    );
  });

  testWidgets('推荐空状态与加载失败降级重试', (tester) async {
    final book = _book('book-1', '书库里的书');
    vm.novels.assignAll([book]);

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
      size: const Size(1200, 2400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('为你推荐'), findsOneWidget);
    expect(find.text('读完几本或给书添加标签后，这里会出现为你推荐'), findsOneWidget);

    // 切换成失败响应并重新构建页面触发重新加载
    fakeService.localHandler = (offset, limit) async {
      throw StateError('推荐服务暂不可用');
    };
    await pumpAppPage(
      tester,
      LibraryHomeView(
        key: const ValueKey('home-error-case'),
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
      size: const Size(1200, 2400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('推荐暂时加载失败，其他内容不受影响'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    fakeService.localHandler = (offset, limit) async => _singlePage(
      <NovelRecommendationItem>[
        const NovelRecommendationItem(novelId: 'book-1', score: 1, reason: '同作者'),
      ],
      offset: offset,
      limit: limit,
      hasMore: false,
    );
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('推荐暂时加载失败，其他内容不受影响'), findsNothing);
    expect(
      find.byKey(const ValueKey('library-home-recommend-item-book-1')),
      findsOneWidget,
    );
    expect(find.text('同作者'), findsOneWidget);
  });

  testWidgets('远程旧节点不支持推荐时置空且不显示错误', (tester) async {
    nodeService.remoteNodes.assignAll([
      const NodeEndpoint(
        id: 'n1',
        name: '旧节点',
        apiBaseUrl: 'http://127.0.0.1:1',
      ),
    ]);
    nodeService.activeNodeId.value = 'n1';
    fakeService.localHandler = (offset, limit) async {
      throw StateError('远程模式不应调用本机');
    };

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
      size: const Size(1200, 2400),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('为你推荐'), findsOneWidget);
    expect(find.text('当前节点版本暂不支持为你推荐'), findsOneWidget);
    expect(find.text('推荐暂时加载失败，其他内容不受影响'), findsNothing);
    expect(fakeService.calls, 0);
    expect(fakeService.nodeCalls, greaterThanOrEqualTo(1));

    // 远程模式 VM 会调度 AI 任务重试定时器，测试结束前主动关闭避免遗留 timer。
    Get.delete<NovelLibraryViewModel>(force: true);
    await tester.pump();
  });

  testWidgets('滚动到底部自动加载下一页推荐', (tester) async {
    final books = List<NovelMetadata>.generate(
      15,
      (i) => _book('b$i', '推荐候选书 $i'),
    );
    vm.novels.assignAll(books);
    fakeService.localHandler = (offset, limit) async {
      if (offset == 0) {
        return NovelRecommendationPage(
          items: List<NovelRecommendationItem>.generate(
            12,
            (i) => NovelRecommendationItem(
              novelId: 'b$i',
              score: 100.0 - i,
              reason: '相似标签：科幻',
            ),
          ),
          offset: 0,
          limit: limit,
          total: 15,
          hasMore: true,
        );
      }
      return NovelRecommendationPage(
        items: <NovelRecommendationItem>[
          for (var i = 12; i < 15; i++)
            NovelRecommendationItem(
              novelId: 'b$i',
              score: 100.0 - i,
              reason: '标题相似',
            ),
        ],
        offset: offset,
        limit: limit,
        total: 15,
        hasMore: false,
      );
    };

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fakeService.calls, 1);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('library-home-recommend-item-b0')),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.byKey(const ValueKey('library-home-recommend-item-b0')), findsOneWidget);

    // 拖到首页列表底部触发上拉加载。
    await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(fakeService.calls, greaterThanOrEqualTo(2));
    expect(find.byKey(const ValueKey('library-home-recommend-item-b14')), findsOneWidget);
    expect(find.text('没有更多了'), findsOneWidget);
  });
}
