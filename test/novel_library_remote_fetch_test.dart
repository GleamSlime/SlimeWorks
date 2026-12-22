// 「远程节点获取不到书库」回归。
//
// ═══════════════════════════════════════════════════════════════════════════
// 这个测试锁的是什么
// ═══════════════════════════════════════════════════════════════════════════
// `NovelLibraryViewModel.onInitAsync()` 只由 `BasePage.onPageInit()` 调用。
// 而 `NovelLibraryPage` 原本是 **StatelessWidget**（不是 BasePage 子类），
// 于是 `onInitAsync()` **一次都没被触发过**：
//   · `refreshRemoteNovels()` 从不执行 → 远程模式书库**永远是空的**；
//   · 本机模式靠 `loadNovels()` 直接读 FFI，看起来正常，把问题盖住了。
// 用户视角：切到远程节点进书库 → 一本都没有，也不报错。
//
// 修法：页面改成 StatefulWidget，在 `initState` 里显式触发一次
// `onInitAsync()`（并 `unawaited(...).catchError` 把异常捞出来）。
//
// ★ 顺带记一个排查时踩的大坑：**`flutter_test` 会注入 HTTP mock，
//   把所有真实 HTTP 请求返回 400（body 为空）**。于是任何「用 flutter test
//   打真实节点」的验证都会以 400 失败，看起来像业务 bug。要测真实网络必须
//   `HttpOverrides.global = null`（本仓库的 ledger_service_test /
//   node_auth_code_test 也都这么做）。这个假象曾经让我误判了好几轮。
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/library/components/library_item.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 桩节点服务：只把「远程书列表」换成内存数据，其余逻辑保持真实。
class _StubNodeSettingsService extends NodeSettingsService {
  List<Map<String, dynamic>> novelsPayload = <Map<String, dynamic>>[];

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
  }) async =>
      novelsPayload;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeRecentNovels(
    NodeEndpoint node, {
    int limit = 50,
  }) async {
    final recent = novelsPayload
        .where((item) => item['last_read_at'] != null)
        .toList();
    recent.sort(
      (a, b) => (b['last_read_at'] as num? ?? 0).compareTo(
        a['last_read_at'] as num? ?? 0,
      ),
    );
    return recent.take(limit).toList();
  }
}

/// 可以在初始化成功后切到「整轮失败」的桩，用于验证缓存保留。
class _FlakyNodeSettingsService extends _StubNodeSettingsService {
  bool failFetches = false;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) async {
    if (failFetches) throw StateError('节点离线');
    return super.fetchNodeNovels(node, folderId: folderId);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async => const <Map<String, dynamic>>[];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('远程模式下 VM 初始化后必须把节点上的书装进 remoteNovels', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final stub = _StubNodeSettingsService()
      ..novelsPayload = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'n1',
          'title': '远程书一',
          'file_path': '/node/books/1.txt',
          'format': 'txt',
          'progress': 0.0,
        },
        <String, dynamic>{
          'id': 'n2',
          'title': '远程书二',
          'file_path': '/node/books/2.txt',
          'format': 'txt',
          'progress': 0.3,
        },
      ];
    // 与生产路径一致：通过 getIt 注入桩服务，再用 Get.put 让 onInit 生效
    getIt.registerSingleton<NodeSettingsService>(stub);
    final vm = Get.put(NovelLibraryViewModel());

    await vm.onInitAsync();
    await vm.debugWaitRemoteRefresh();

    expect(
      vm.isInitialized,
      isTrue,
      reason: 'onInitAsync 必须真正跑完（页面没触发它正是原 bug）',
    );
    expect(
      vm.remoteNovels.length,
      2,
      reason: '远程模式下列表只能来自节点，必须把节点的书装进来',
    );
    expect(
      vm.remoteNovels.map((n) => n.title).toSet(),
      <String>{'远程书一', '远程书二'},
    );
    // 合并后的列表（页面真正渲染的那一份）也要有
    expect(
      vm.filteredItems.whereType<LibraryBookItem>().length,
      2,
      reason: 'filteredItems 是页面渲染源，必须包含这 2 本',
    );

    Get.delete<NovelLibraryViewModel>(force: true);
  });

  test('节点整轮拉取失败时保留上一轮书籍列表', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final stub = _FlakyNodeSettingsService()
      ..novelsPayload = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'n1',
          'title': '远程书一',
          'file_path': '/node/books/1.txt',
          'format': 'txt',
          'progress': 0.0,
        },
        <String, dynamic>{
          'id': 'n2',
          'title': '远程书二',
          'file_path': '/node/books/2.txt',
          'format': 'txt',
          'progress': 0.3,
        },
      ];
    // 上个用例留下的桩要先撤掉，GetIt 不允许重复注册同一类型
    if (getIt.isRegistered<NodeSettingsService>()) {
      getIt.unregister<NodeSettingsService>();
    }
    getIt.registerSingleton<NodeSettingsService>(stub);
    final vm = Get.put(NovelLibraryViewModel());

    await vm.onInitAsync();
    await vm.debugWaitRemoteRefresh();
    expect(vm.remoteNovels.length, 2);
    expect(vm.remoteErrorMessage.value, isEmpty);

    stub.failFetches = true;
    await vm.refreshRemoteNovels();

    // 节点短暂失败不能把用户眼前的书架抹掉（只剩文件夹会像「书全丢了」）
    expect(
      vm.remoteNovels.map((novel) => novel.title).toSet(),
      <String>{'远程书一', '远程书二'},
    );
    expect(vm.remoteErrorMessage.value, isNotEmpty);

    Get.delete<NovelLibraryViewModel>(force: true);
  });

  test('书籍库页面必须自己触发 VM 初始化（原 bug 的直接断言）', () async {
    // 原 bug：NovelLibraryPage 是 StatelessWidget，而 onInitAsync 只由
    // BasePage.onPageInit 调用 → 初始化从不发生 → 远程书库恒空。
    //
    // 这里不做 widget pump：本页依赖 ScreenChrome 的 provider，裸 pump 会因为
    // LateInitializationError('_data') 失败，那是测试夹具缺失、不是被测行为。
    // 改为直接检查源码契约：页面必须是 StatefulWidget，并在依赖注册完成后
    // 调用 onInitAsync。改动一旦退回 StatelessWidget / 删掉调用，这条立刻红。
    final src = File('lib/pages/novel_library/novel_library_page.dart')
        .readAsStringSync();
    expect(
      src.contains('class NovelLibraryPage extends StatefulWidget'),
      isTrue,
      reason: '页面必须是 StatefulWidget，否则 initState 里的初始化永远不会执行',
    );
    expect(
      src.contains('void initState()'),
      isTrue,
      reason: '需要由 State 管理生命周期并触发 VM 初始化',
    );
    expect(
      src.contains('onInitAsync()'),
      isTrue,
      reason: '页面必须调用 onInitAsync()（原 bug 就是漏了这一步）',
    );
  });

  group('远程收藏', () {
    late _FavoriteNodeSettingsService stub;
    late NovelLibraryViewModel vm;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await getIt.reset();
      stub = _FavoriteNodeSettingsService();
      getIt.registerSingleton<NodeSettingsService>(stub);
      vm = Get.put(NovelLibraryViewModel());
      await vm.onInitAsync();
      await vm.debugWaitRemoteRefresh();
      expect(vm.remoteNovels, hasLength(1));
    });

    tearDown(() async {
      Get.delete<NovelLibraryViewModel>(force: true);
      await getIt.reset();
    });

    test('点击收藏立刻翻转图标，不等节点往返', () async {
      final id = vm.remoteNovels.single.id;
      expect(vm.remoteNovels.single.isFavorite, isFalse);

      // 不 await：模拟用户点下按钮的那一帧。节点往返 + 整轮刷新在 NAS 上
      // 往往是秒级，图标必须在这里就已经变了（否则就是用户看到的「没反应」）。
      final pending = vm.toggleFavorite(id);
      expect(
        vm.remoteNovels.single.isFavorite,
        isTrue,
        reason: '远程收藏必须先乐观更新，否则点击后长时间没有任何反馈',
      );

      await pending;
      expect(stub.favoriteWrites, 1);
      expect(vm.remoteNovels.single.isFavorite, isTrue);
    });

    test('节点回 success 但没真正保存收藏时必须回滚，不能假成功', () async {
      stub.ignoreWrites = true;
      final id = vm.remoteNovels.single.id;

      await vm.toggleFavorite(id);

      expect(stub.favoriteWrites, 1);
      expect(
        vm.remoteNovels.single.isFavorite,
        isFalse,
        reason: '节点没保存这次收藏，列表不能停在「已收藏」',
      );
    });
  });

  group('最近阅读独立加载', () {
    tearDown(() async {
      Get.delete<NovelLibraryViewModel>(force: true);
      await getIt.reset();
    });

    test('不等待全量列表，先拿到节点最近阅读就能展示', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await getIt.reset();
      final stub = _RecentFirstNodeService();
      getIt.registerSingleton<NodeSettingsService>(stub);
      final vm = Get.put(NovelLibraryViewModel());
      await vm.onInitAsync();
      for (var i = 0; i < 20 && vm.remoteRecentReading.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(stub.recentRequests, 1);
      expect(vm.remoteNovels, isEmpty, reason: '全量列表仍在挂起');
      expect(vm.readingHistory.single.title, '最近读的书');
      expect(vm.remoteNovelNodeId[vm.readingHistory.single.id], 'node-a');

      stub.completeFull();
      await vm.debugWaitRemoteRefresh();
      expect(vm.remoteNovels, hasLength(2));
    });

    test('冷启动优先展示本地缓存，无缓存时进入骨架加载态', () async {
      await getIt.reset();
      final cachedPayload = jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'remote:node-a:cached',
          'title': '缓存里的最近阅读',
          'file_path': '/node/cached.epub',
          'format': 'epub',
          'progress': 0.4,
          'last_read_at': 1700000000,
        },
      ]);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'library_recent_reading_cache_v1': cachedPayload,
      });
      getIt.registerSingleton<NodeSettingsService>(
        _RecentFirstNodeService(),
      );
      final vm = Get.put(NovelLibraryViewModel());
      await vm.restoreRecentReadingCache();
      await vm.prepareForPageShell();
      expect(vm.recentReadingLoading.value, isFalse);
      expect(vm.readingHistory.single.title, '缓存里的最近阅读');

      Get.delete<NovelLibraryViewModel>(force: true);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final emptyVm = Get.put(NovelLibraryViewModel());
      await emptyVm.prepareForPageShell();
      expect(emptyVm.recentReadingLoading.value, isTrue);
      expect(emptyVm.readingHistory, isEmpty);
    });
  });
}

class _RecentFirstNodeService extends _StubNodeSettingsService {
  final Completer<List<Map<String, dynamic>>> _full =
      Completer<List<Map<String, dynamic>>>();
  int recentRequests = 0;

  void completeFull() {
    if (_full.isCompleted) return;
    _full.complete(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'n1',
        'title': '远程书一',
        'file_path': '/node/books/1.txt',
        'format': 'txt',
        'progress': 0.0,
      },
      <String, dynamic>{
        'id': 'n2',
        'title': '最近读的书',
        'file_path': '/node/books/2.txt',
        'format': 'txt',
        'progress': 0.5,
        'last_read_at': 1700000000,
      },
    ]);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) => _full.future;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeRecentNovels(
    NodeEndpoint node, {
    int limit = 50,
  }) async {
    recentRequests++;
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'n2',
        'title': '最近读的书',
        'file_path': '/node/books/2.txt',
        'format': 'txt',
        'progress': 0.5,
        'last_read_at': 1700000000,
      },
    ];
  }
}

/// 带收藏落库状态的节点桩：可以模拟「节点回 success 但没写库」。
class _FavoriteNodeSettingsService extends _StubNodeSettingsService {
  bool persistedFavorite = false;

  /// true 时 setNodeNovelFavorite 只回成功、不改状态（旧节点静默忽略的场景）。
  bool ignoreWrites = false;
  int favoriteWrites = 0;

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
        'is_favorite': persistedFavorite,
      },
    ];
  }

  @override
  Future<void> setNodeNovelFavorite({
    required String nodeId,
    required String novelId,
    required bool isFavorite,
  }) async {
    favoriteWrites++;
    if (!ignoreWrites) persistedFavorite = isFavorite;
  }
}
