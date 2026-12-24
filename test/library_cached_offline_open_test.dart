import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/pages/novel_reader/novel_reader_page.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

import 'helpers/fake_node_server.dart';
import 'helpers/page_golden.dart';

class _StubNovelLibraryViewModel extends NovelLibraryViewModel {
  @override
  Future<void> onInitAsync() async {}
}

NovelMetadata _remoteBook({
  String id = 'remote:node-a:raw-1',
  String title = '离线之书',
  String? coverPath,
  double progress = 0,
}) => NovelMetadata(
  id: id,
  title: title,
  author: '离线作者',
  filePath: '/remote/raw-1.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(64),
  modifiedAt: 0,
  addedAt: 0,
  progress: progress,
  isFavorite: false,
  coverPath: coverPath,
  tags: const <String>['离线'],
);

/// 等待异步缓存/详情状态满足条件，推进真实 IO 与 widget 帧。
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: '等待缓存详情异步状态超时');
}

Future<NodeSettingsService> _createNodeService({
  String? apiBaseUrl,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'node_local_enabled': false,
  });
  final service = NodeSettingsService();
  await service.init();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  if (apiBaseUrl != null) {
    service.remoteNodes.add(
      NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: apiBaseUrl,
      ),
    );
  }
  return service;
}

Future<BookCacheService> _registerCache(Directory tempDir) async {
  final service = BookCacheService(
    rootDirOverride: '${tempDir.path}/cache',
    remoteFileDownloader:
        ({
          required nodeId,
          required novelId,
          required savePath,
          onProgress,
        }) async {
          final file = File(savePath);
          await file.parent.create(recursive: true);
          await file.writeAsBytes(List<int>.filled(64, 7));
          onProgress?.call(64, 64);
        },
  );
  getIt.registerSingleton<BookCacheService>(service);
  return service;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // 让节点集成用例走真实环回 socket，而不是 flutter_test 的 HTTP mock。
    HttpOverrides.global = null;
  });

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('slime_cached_open_');
    await getIt.reset();
    Get.reset();
  });

  tearDown(() async {
    await MockMode.setRuntimeEnabled(false);
    Get.reset();
    await getIt.reset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('已缓存远程书离线打开详情不依赖节点', (tester) async {
    await MockMode.setRuntimeEnabled(true);
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: cache.localMetadataFor(entry)),
    );
    await tester.pumpAndSettle();

    expect(find.text('离线之书'), findsWidgets);
    expect(find.textContaining('第 1 章'), findsWidgets);
    expect(find.byKey(const ValueKey('detail-retry')), findsNothing);
    expect(find.textContaining('节点不可用'), findsNothing);
    expect(find.textContaining('熔断'), findsNothing);
  });

  testWidgets('节点已熔断时已缓存远程书仍能进入本机阅读器', (tester) async {
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final node = await tester.runAsync(() async {
      final deadPort = await freeLoopbackPort();
      final service = await _createNodeService(
        apiBaseUrl: 'http://127.0.0.1:$deadPort',
      );
      await service.checkNodeConnectivity('node-a');
      return service;
    });
    expect(node!.isNodeCircuitBreaked('node-a'), isTrue);
    await MockMode.setRuntimeEnabled(true);
    getIt.registerSingleton<NodeSettingsService>(node);
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;

    await pumpAppPage(
      tester,
      Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            key: const ValueKey('open-cached-reader'),
            onPressed: () => openLibraryNovel(
              context,
              Get.find<NovelLibraryViewModel>(),
              cache.localMetadataFor(entry),
              useRootNavigator: true,
            ),
            child: const Text('打开缓存书籍'),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-cached-reader')));
    await tester.pumpAndSettle();

    expect(find.byType(NovelReaderPage), findsOneWidget);
    expect(find.byType(RemoteNovelReaderPage), findsNothing);
    expect(find.textContaining('熔断'), findsNothing);
    expect(find.textContaining('节点不可用'), findsNothing);
    expect(find.textContaining('第 1 章'), findsWidgets);
    // 离线缓存副本没有本机书库记录，批注相关入口必须隐藏，不能触发“书籍不存在”。
    expect(tester.widget<ReaderContent>(find.byType(ReaderContent)).annotationController, isNull);
    expect(find.text('笔记'), findsNothing);
    await tester.tap(find.byTooltip('更多').first);
    await tester.pumpAndSettle();
    expect(find.text('书签与批注'), findsNothing);
  });

  testWidgets('节点已熔断时已缓存远程书详情仍走本地缓存', (tester) async {
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final node = await tester.runAsync(() async {
      final deadPort = await freeLoopbackPort();
      final service = await _createNodeService(
        apiBaseUrl: 'http://127.0.0.1:$deadPort',
      );
      await service.checkNodeConnectivity('node-a');
      return service;
    });
    expect(node!.isNodeCircuitBreaked('node-a'), isTrue);
    await MockMode.setRuntimeEnabled(true);
    getIt.registerSingleton<NodeSettingsService>(node);
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: cache.localMetadataFor(entry)),
    );
    await tester.pumpAndSettle();

    expect(find.text('离线之书'), findsWidgets);
    expect(find.textContaining('第 1 章'), findsWidgets);
    expect(find.byKey(const ValueKey('detail-retry')), findsNothing);
    expect(find.textContaining('熔断'), findsNothing);
    expect(find.textContaining('节点不可用'), findsNothing);
  });

  testWidgets('离线详情封面异常时降级占位且不请求节点', (tester) async {
    await MockMode.setRuntimeEnabled(true);
    final server = (await tester.runAsync(() => FakeNodeServer.start()))!;
    addTearDown(() async {
      await tester.runAsync(() => server.dispose());
    });
    final node = (await tester.runAsync(
      () => _createNodeService(apiBaseUrl: server.baseUrl),
    ))!;
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NodeSettingsService>(node);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    // 非法 data URI 缓存为本地封面后解码失败，验证封面异常只降级占位。
    final book = _remoteBook(
      coverPath: 'data:image/png;base64,AAAA',
      progress: 0.4,
    );
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: cache.localMetadataFor(entry)),
    );
    await tester.pumpAndSettle();

    expect(find.text('离线之书'), findsWidgets);
    expect(find.text('离线'), findsWidgets);
    expect(find.textContaining('40%'), findsWidgets);
    expect(find.textContaining('第 1 章'), findsWidgets);
    expect(find.byKey(const ValueKey('detail-retry')), findsNothing);
    expect(server.requests, isEmpty);
  });

  testWidgets('缓存文件为空时提示原因并允许重新下载恢复详情', (tester) async {
    await MockMode.setRuntimeEnabled(true);
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;
    final metadata = cache.localMetadataFor(entry);
    await tester.runAsync(() => File(entry.cachedFilePath).writeAsBytes([]));

    await pumpAppPage(tester, LibraryBookDetailScreen(novel: metadata));
    await tester.pumpAndSettle();

    expect(find.textContaining('本地缓存文件为空或已损坏，请重新下载'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-redownload')), findsOneWidget);
    expect(find.textContaining('熔断'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('detail-redownload')));
    await _pumpUntil(
      tester,
      () => find.textContaining('第 1 章').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(find.text('离线之书'), findsWidgets);
    expect(find.textContaining('第 1 章'), findsWidgets);
    expect(find.byKey(const ValueKey('detail-retry')), findsNothing);
    expect(
      await tester.runAsync(
        () => File(cache.cachedBooks[book.id]!.cachedFilePath).length(),
      ),
      greaterThan(0),
    );
  });

  testWidgets('缓存文件缺失时提示本地缓存缺失而非节点错误', (tester) async {
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;
    final metadata = cache.localMetadataFor(entry);
    await tester.runAsync(() => File(entry.cachedFilePath).delete());

    await pumpAppPage(tester, LibraryBookDetailScreen(novel: metadata));
    await tester.pumpAndSettle();

    expect(find.textContaining('本地缓存文件缺失，请重新下载'), findsOneWidget);
    expect(find.textContaining('熔断'), findsNothing);
    expect(find.textContaining('节点不可用'), findsNothing);
  });

  testWidgets('缓存文件损坏时提示本地缓存损坏原因', (tester) async {
    final cache = await _registerCache(tempDir);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;
    final metadata = cache.localMetadataFor(entry);
    await tester.runAsync(
      () => File(entry.cachedFilePath).writeAsBytes(List<int>.filled(3, 9)),
    );

    await pumpAppPage(tester, LibraryBookDetailScreen(novel: metadata));
    await tester.pumpAndSettle();

    expect(find.textContaining('本地缓存文件已损坏'), findsOneWidget);
    expect(find.textContaining('熔断'), findsNothing);
  });

  test('在线且节点正常时未缓存远程书仍走节点详情', () async {
    final server = await FakeNodeServer.start();
    addTearDown(server.dispose);
    server.responder = (request) {
      if (request.action == 'get_novel_details') {
        return FakeNodeReply.successData(<String, dynamic>{
          'novel_id': 'raw-online',
          'reading_seconds': 60,
          'word_count': 321,
          'chapter_count': 1,
          'chapters': <Map<String, dynamic>>[
            <String, dynamic>{'index': 0, 'title': '在线第一章'},
          ],
        });
      }
      return FakeNodeReply.successData(<String, dynamic>{});
    };
    final node = await _createNodeService(apiBaseUrl: server.baseUrl);
    getIt.registerSingleton<NodeSettingsService>(node);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final cache = await _registerCache(tempDir);
    await cache.ensureLoaded();

    final book = _remoteBook(
      id: 'remote:node-a:raw-online',
      title: '在线之书',
    );
    final details = await NovelDetailsService().fetch(book);

    expect(details.novelId, 'raw-online');
    expect(details.chapters.single.title, '在线第一章');
    expect(details.wordCount, 321);
    expect(server.requestCount(action: 'get_novel_details'), 1);
  });

  testWidgets('已缓存书籍在线时也优先本地缓存，不请求节点详情', (tester) async {
    await MockMode.setRuntimeEnabled(true);
    final server = (await tester.runAsync(() => FakeNodeServer.start()))!;
    addTearDown(() async {
      await tester.runAsync(() => server.dispose());
    });
    final node = (await tester.runAsync(
      () => _createNodeService(apiBaseUrl: server.baseUrl),
    ))!;
    getIt.registerSingleton<NodeSettingsService>(node);
    getIt.registerSingleton<NovelDetailsService>(NovelDetailsService());
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final cache = await _registerCache(tempDir);
    Get.put<NovelLibraryViewModel>(_StubNovelLibraryViewModel());

    final book = _remoteBook();
    await tester.runAsync(() => cache.cacheBook(book));
    final entry = cache.cachedBooks[book.id]!;

    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: cache.localMetadataFor(entry)),
    );
    await tester.pumpAndSettle();

    expect(find.text('离线之书'), findsWidgets);
    expect(find.textContaining('第 1 章'), findsWidgets);
    expect(server.requestCount(action: 'get_novel_details'), 0);
    // 契约：已缓存书籍详情全链路不发起任何节点请求。
    expect(server.requests, isEmpty);
    expect(find.textContaining('熔断'), findsNothing);
  });
}
