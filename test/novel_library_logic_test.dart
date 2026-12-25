// 书库 ViewModel 可测逻辑切片单测。
//
// 设计约束（不触发 FFI / 不写真实用户文件 / 不需要 RustLib.init）：
// - NovelLibraryViewModel 构造仅依赖 getIt<NodeSettingsService>()，
//   其构造函数为纯内存操作，测试里注册桩子类覆写 fetchNodeNovels 返回
//   内存 payload，enabledRemoteNodes 等纯逻辑保留真实实现。
// - refreshRemoteNovels / _buildRemoteNovelModel / _parseChapterCount 等
//   私有环节全部经 refreshRemoteNovels 公开入口触达。
// - 关键词规则的"有效新增/删除"路径会写真实 $HOME/slimeworks 文件，
//   测试环境无法重定向 HOME，因此只覆盖"提前返回、不落盘"的守卫分支。
// - 任何触达 novel_reader FRB 的调用均被 VM 自身 try/catch 吞掉，
//   个别用例专门锁定"FFI 不可用时不误打标"的行为。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// assignAll 等 Rx 集合扩展由 get 包提供（VM 内部同样依赖该扩展）
// ignore: depend_on_referenced_packages
import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/library/components/library_item.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 桩节点服务：远程书架取数走内存桩，节点列表/启用过滤保留真实实现。
class _StubNodeSettingsService extends NodeSettingsService {
  List<Map<String, dynamic>> novelsPayload = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> foldersPayload = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> titleSearchPayloads = <Map<String, dynamic>>[];
  final List<String?> titleSearchFolderIds = <String?>[];
  bool throwOnFetch = false;
  bool throwTitleSearch = false;
  int fetchNodeNovelsCount = 0;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(
    NodeEndpoint node, {
    String? folderId,
  }) async {
    fetchNodeNovelsCount++;
    if (throwOnFetch) throw Exception('节点离线');
    return novelsPayload;
  }

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    if (action == NodeActions.searchNovelsByTitle) {
      if (throwTitleSearch) {
        throw const NodeBusinessException(
          500,
          '不支持的动作: search_novels_by_title',
        );
      }
      titleSearchFolderIds.add(params['folder_id']?.toString());
      return <String, dynamic>{
        'success': true,
        'data': titleSearchPayloads,
      };
    }
    return super.callNodeAction(
      nodeId: nodeId,
      action: action,
      params: params,
      silent: silent,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async => foldersPayload;

  @override
  Future<List<Map<String, dynamic>>> fetchNodeRecentNovels(
    NodeEndpoint node, {
    int limit = 50,
  }) async {
    if (throwOnFetch) throw Exception('节点离线');
    return novelsPayload
        .where((item) => item['last_read_at'] != null)
        .take(limit)
        .toList();
  }
}

// ── 数据构造辅助 ─────────────────────────────────────────────────────────────

NovelMetadata novel(
  String id, {
  String? title,
  String? folderId,
  int addedAt = 0,
  int fileSize = 0,
  bool isFavorite = false,
  List<String> tags = const [],
  int? customOrder,
  String? coverPath,
  double progress = 0,
  int? lastReadAt,
  NovelFormat format = NovelFormat.txt,
}) {
  return NovelMetadata(
    id: id,
    title: title ?? id,
    filePath: '/lib/$id.txt',
    format: format,
    fileSize: BigInt.from(fileSize),
    modifiedAt: 0,
    addedAt: addedAt,
    progress: progress,
    lastReadAt: lastReadAt,
    coverPath: coverPath,
    folderId: folderId,
    customOrder: customOrder,
    isFavorite: isFavorite,
    tags: tags,
  );
}

NovelFolder dir(
  String id, {
  String? name,
  String? parentId,
  int order = 0,
  int createdAt = 0,
}) {
  return NovelFolder(
    id: id,
    name: name ?? id,
    createdAt: createdAt,
    order: order,
    parentId: parentId,
  );
}

/// 节点侧文件夹行（list_novel_folders 的原始 payload 形状）
Map<String, dynamic> folderRow(
  String id, {
  String? name,
  String? parentId,
  int order = 0,
  int createdAt = 0,
}) {
  return <String, dynamic>{
    'id': id,
    'name': name ?? id,
    'parent_id': parentId,
    'order': order,
    'created_at': createdAt,
  };
}

Map<String, dynamic> payload(
  String id, {
  Object? folderId,
  Object? folderName,
  Object? folderTitle,
  Object? chapterCount,
  String chapterCountKey = 'chapter_count',
  String title = '远程书',
}) {
  return <String, dynamic>{
    'id': id,
    'title': title,
    'folder_id': ?folderId,
    'folder_name': ?folderName,
    'folder_title': ?folderTitle,
    chapterCountKey: ?chapterCount,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _StubNodeSettingsService nodeService;
  late NovelLibraryViewModel vm;
  late Directory tmpDir;

  setUp(() async {
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    // 走 Get.put 让 GetxController.onInit 生效，ever worker（派生缓存失效/
    // 后台存在性检查）才会挂上——与 BasePage 的 GetBuilder(init:) 生产路径一致
    vm = Get.put(NovelLibraryViewModel());
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  setUpAll(() {
    tmpDir = Directory.systemTemp.createTempSync('novel_library_logic_test');
    // flutter_test 测试区禁止 spawn isolate：把后台存在性检查注入为同步实现。
    // 被测语义（检查不在 build 期、结果经缓存 + coverCheckEpoch 通知）不变。
    NovelLibraryViewModel.coverExistenceChecker = (paths) async {
      return <String, bool>{for (final p in paths) p: File(p).existsSync()};
    };
  });

  tearDownAll(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 挂载一个测试节点并用桩 payload 刷新远程书架（不发真实 HTTP）。
  Future<void> mountNodeAndRefresh({
    List<Map<String, dynamic>> novels = const [],
    List<Map<String, dynamic>> folders = const [],
    bool throwOnFetch = false,
  }) async {
    nodeService
      ..novelsPayload = novels
      ..foldersPayload = folders
      ..throwOnFetch = throwOnFetch;
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    await vm.refreshRemoteNovels();
  }

  // ── 远程 ID 解析 ───────────────────────────────────────────────────────────

  group('远程 ID 解析', () {
    test(
      'isRemoteNovel / getNovelNodeName / getRemoteNodeId / getRemoteRawNovelId',
      () async {
        // rawId 自带冒号：合成 ID 再嵌套冒号时映射表仍取原始值
        await mountNodeAndRefresh(
          novels: [payload('abc:def'), payload('plain')],
        );
        const withColon = 'remote:node-a:abc:def';
        const plain = 'remote:node-a:plain';
        expect(vm.isRemoteNovel(withColon), isTrue);
        expect(vm.isRemoteNovel(plain), isTrue);
        expect(vm.isRemoteNovel('local-1'), isFalse);
        expect(vm.getRemoteNodeId(withColon), 'node-a');
        expect(vm.getNovelNodeName(withColon), '节点A');
        expect(vm.getRemoteRawNovelId(withColon), 'abc:def');
        expect(vm.getRemoteRawNovelId(plain), 'plain');
        expect(vm.getNovelNodeName('ghost'), isNull);
        expect(vm.getRemoteNodeId('ghost'), isNull);
        expect(vm.getRemoteRawNovelId('ghost'), isNull);
        // 映射表尚未恢复（如最近阅读缓存先命中）时仍按合成 ID 识别远程书，
        // 不能退回本地阅读器导致未缓存远程书报文件不存在。
        const unmapped = 'remote:node-a:from-cache';
        expect(vm.isRemoteNovel(unmapped), isTrue);
        expect(vm.getRemoteNodeId(unmapped), 'node-a');
        expect(vm.getRemoteRawNovelId(unmapped), 'from-cache');
        expect(vm.getNovelNodeName(unmapped), '节点A');
      },
    );

    test('isRemoteFolderId 前缀判定', () {
      expect(vm.isRemoteFolderId('remote-folder:node-a:f1'), isTrue);
      expect(vm.isRemoteFolderId('folder-1'), isFalse);
      expect(vm.isRemoteFolderId('remote-folder:'), isTrue); // 仅前缀也算远程形态
    });

    test('远程目录分组：常规合成 ID 按 节点段+目录段 正确命中', () async {
      // 修复后 _parseRemoteFolderSyntheticId 取 parts[1] 为 nodeId、
      // parts[2..] 重联为 folderId，与 _buildRemoteFolderSyntheticId 对称
      await mountNodeAndRefresh(
        novels: [
          payload('n1', folderId: 'sub:deep'),
          payload('n2', folderId: 'sub:deep'),
          payload('n3', folderId: 'other'),
        ],
      );
      expect(vm.getFolderNovelCount('remote-folder:node-a:sub:deep'), 2);
      expect(vm.getFolderNovelCount('remote-folder:node-a:other'), 1);
      // 节点段不匹配 → 不命中
      expect(vm.getFolderNovelCount('remote-folder:node-b:sub:deep'), 0);
    });

    test('目录段以节点名开头时仍按原始 folderId 精确匹配；远程解析短路本地分支', () async {
      await mountNodeAndRefresh(novels: [payload('n1', folderId: 'node-a:f1')]);
      expect(vm.getFolderNovelCount('remote-folder:node-a:node-a:f1'), 1);
      // 解析成功即短路本地分支：本地同名 folderId 的书不参与远程目录分组，
      // 命中数仍只来自远程 n1
      vm.novels.assignAll([novel('l1', folderId: 'node-a:f1')]);
      expect(vm.getFolderNovelCount('remote-folder:node-a:node-a:f1'), 1);
    });

    test('无法解析的远程目录 ID（缺目录段）落到本地分组分支返回 0', () async {
      await mountNodeAndRefresh(novels: [payload('n1', folderId: 'f1')]);
      // 'remote-folder:node-a' 只有 2 段（节点段后无目录段），解析判无效，
      // 于是按本地分支查 novels.folderId == 'remote-folder:node-a' → 0 本
      expect(vm.getFolderNovelCount('remote-folder:node-a'), 0);
    });

    test('currentFolderName：本地按 folders 查名，远程按显示名映射，未知为空串', () async {
      await mountNodeAndRefresh(
        novels: [payload('n1', folderId: 'f1', folderName: '有声书目录')],
      );
      vm.folders.assignAll([dir('f-local', name: '本地夹')]);

      vm.currentFolderId.value = 'f-local';
      expect(vm.currentFolderName, '本地夹');
      vm.currentFolderId.value = 'remote-folder:node-a:f1';
      expect(vm.currentFolderName, '有声书目录');
      // 前缀是远程但映射不存在 → 空串（不回退查本地表）
      vm.currentFolderId.value = 'remote-folder:node-a:ghost';
      expect(vm.currentFolderName, '');
      vm.currentFolderId.value = null;
      expect(vm.currentFolderName, '');
    });
  });

  // ── refreshRemoteNovels：payload → NovelMetadata 转换 ─────────────────────

  group('refreshRemoteNovels 数据转换', () {
    test(
      '字段映射：format 兜底 / 大数与坏数 / 封面 dataURI / tags 去空白 / 严格 isFavorite',
      () async {
        await mountNodeAndRefresh(
          novels: [
            {
              'id': 'r1',
              'title': '全字段书',
              'author': '某作者',
              'format': 'EPUB',
              'file_size': '18446744073709551616',
              'modified_at': '42',
              'added_at': '7',
              'last_read_at': '99',
              'progress': 0.35,
              'tags': [' 汉 ', '', '   ', '科幻'],
              'folder_id': 'f1',
              'cover_base64': 'AAAB',
              'cover_ext': 'webp',
              'custom_order': 5,
              'is_favorite': true,
              'notes': '备注',
              'file_path': '/node/r1.epub',
            },
            {
              'id': 'r2',
              'format': 'chm', // 节点回传了本地不认的格式 → 兜底 txt
              'file_size': 'abc', // BigInt 解析失败 → 0
              'progress': '50%', // 非 num → 0
              'custom_order': '5', // 非 int → null
              'is_favorite': 1, // 严格 ==true 判定 → false
              'folder_id': '', // 空串 → null 归根
              'cover_path': '/node/r2.png', // 无 base64 时回退 cover_path
              'cover_version': '1700000000000000000-12345',
            },
            {
              'id': 'r3',
              'format': 'DOCX', // 新增格式必须映射对，否则卡片徽标和阅读分支都会错
              'file_path': '/node/r3.docx',
            },
            {'id': ''}, // 空 id → 跳过
          ],
        );

        expect(vm.remoteNovels.length, 3);
        final full = vm.remoteNovels.firstWhere(
          (n) => n.id == 'remote:node-a:r1',
        );
        expect(full.format, NovelFormat.epub);
        expect(full.fileSize, BigInt.parse('18446744073709551616'));
        expect(full.modifiedAt, 42);
        expect(full.addedAt, 7);
        expect(full.lastReadAt, 99);
        expect(full.progress, 0.35);
        expect(full.tags, [' 汉 ', '科幻']); // 只按 trim 非空过滤，不裁剪首尾空格
        expect(full.folderId, 'f1');
        expect(full.coverPath, 'data:image/webp;base64,AAAB');
        expect(full.customOrder, 5);
        expect(full.isFavorite, isTrue);
        expect(full.author, '某作者');
        expect(full.notes, '备注');

        final minimal = vm.remoteNovels.firstWhere(
          (n) => n.id == 'remote:node-a:r2',
        );
        expect(minimal.format, NovelFormat.txt);
        expect(minimal.fileSize, BigInt.zero);
        expect(minimal.title, '未命名书籍'); // 缺 title 兜底
        expect(minimal.progress, 0);
        expect(minimal.customOrder, isNull);
        expect(minimal.isFavorite, isFalse);
        expect(minimal.folderId, isNull);
        // 审计 #3：新节点（无 base64）封面改按需 URL——不再是节点侧裸路径
        expect(
          minimal.coverPath,
          startsWith('http://127.0.0.1:17888/node/novel_cover?'),
        );
        expect(minimal.coverPath, contains('novel_id=r2'));
        expect(minimal.coverPath, contains('width=240'));
        expect(minimal.coverPath, contains('v=1700000000000000000-12345'));
        expect(minimal.lastReadAt, isNull);
        expect(minimal.tags, isEmpty);

        // docx/pdf 是本轮新增格式：大写也一样映射，别退回 txt
        expect(
          vm.remoteNovels.firstWhere((n) => n.id == 'remote:node-a:r3').format,
          NovelFormat.docx,
        );
      },
    );

    test('旧节点仍回 cover_base64 时保持 data URI（离线可显示，优先级高于按需 URL）', () async {
      await mountNodeAndRefresh(
        novels: [
          {
            'id': 'legacy',
            'cover_base64': 'AAAB',
            'cover_ext': 'png',
            'cover_path': '/node/legacy.png',
          },
        ],
      );
      final legacy = vm.remoteNovels.single;
      expect(legacy.coverPath, 'data:image/png;base64,AAAB');
    });

    test('无封面字段的远程书 coverPath 为 null（显示占位，不拼 URL）', () async {
      await mountNodeAndRefresh(novels: [payload('no-cover')]);
      expect(vm.remoteNovels.single.coverPath, isNull);
    });

    test('节点整轮失败时保留已有远程列表并暴露错误', () async {
      await mountNodeAndRefresh(
        novels: [payload('r1', folderId: 'f1', folderName: '甲目录')],
      );
      expect(vm.remoteNovels.length, 1);
      expect(vm.remoteErrorMessage.value, isEmpty);
      await mountNodeAndRefresh(throwOnFetch: true);
      // 后台刷新遇到节点短暂超时不该把用户眼前的书架抹掉（只剩文件夹会像「书全丢了」）
      expect(vm.remoteNovels.length, 1);
      expect(vm.remoteNovelNodeId, isNotEmpty);
      expect(vm.remoteFolderDisplayNames, isNotEmpty);
      expect(vm.remoteErrorMessage.value, isNotEmpty);
      expect(vm.visibleRemoteErrorMessage, isEmpty);
    });

    test('没有旧数据时整轮失败保持空列表并暴露错误', () async {
      await mountNodeAndRefresh(throwOnFetch: true);
      expect(vm.remoteNovels, isEmpty);
      expect(vm.remoteErrorMessage.value, isNotEmpty);
      expect(vm.visibleRemoteErrorMessage, isEmpty);
    });

    test('远程模式整轮失败时界面可见节点错误', () async {
      nodeService.activeNodeId.value = 'node-a';
      await mountNodeAndRefresh(throwOnFetch: true);
      expect(vm.remoteErrorMessage.value, isNotEmpty);
      expect(vm.visibleRemoteErrorMessage, isNotEmpty);
    });

    test('目录显示名：folder_name 优先，folder_title 次之，均缺回退"远程目录"', () async {
      await mountNodeAndRefresh(
        novels: [
          payload('a', folderId: 'f-a', folderName: '甲目录'),
          payload('b', folderId: 'f-b', folderTitle: '乙标题'),
          payload('c', folderId: 'f-c'),
        ],
      );
      expect(vm.remoteFolderDisplayNames['remote-folder:node-a:f-a'], '甲目录');
      expect(vm.remoteFolderDisplayNames['remote-folder:node-a:f-b'], '乙标题');
      expect(vm.remoteFolderDisplayNames['remote-folder:node-a:f-c'], '远程目录');
    });

    test(
      '_parseChapterCount 经 refresh 触达：多候选键 / int / num / 字符串 / 坏值',
      () async {
        await mountNodeAndRefresh(
          novels: [
            payload('c1', chapterCount: 12),
            payload(
              'c2',
              chapterCount: '34',
              chapterCountKey: 'chapters_count',
            ),
            payload('c3', chapterCount: 5.7, chapterCountKey: 'chapterCount'),
            payload(
              'c4',
              chapterCount: 'bad',
              chapterCountKey: 'chaptersCount',
            ),
            payload('c5', chapterCount: 3, chapterCountKey: 'chapter_total'),
          ],
        );
        expect(vm.getNovelChapterCount('remote:node-a:c1'), 12);
        expect(vm.getNovelChapterCount('remote:node-a:c2'), 34);
        expect(
          vm.getNovelChapterCount('remote:node-a:c3'),
          5,
        ); // num → toInt 截断
        expect(vm.getNovelChapterCount('remote:node-a:c4'), isNull); // 坏值不登记
        expect(vm.getNovelChapterCount('remote:node-a:c5'), 3);
        expect(vm.getNovelChapterCount('ghost'), isNull);
      },
    );

    test('重刷后旧远程条目章节数被清理，本地章节数保留', () async {
      vm.chapterCountMap.addAll({'local-novel': 7});
      await mountNodeAndRefresh(
        novels: [payload('a', chapterCount: 1), payload('b', chapterCount: 2)],
      );
      expect(vm.chapterCountMap['remote:node-a:b'], 2);
      // 第二次刷新只剩 a：b 的映射消失，其章节数应随之清理
      await mountNodeAndRefresh(novels: [payload('a', chapterCount: 9)]);
      expect(vm.chapterCountMap.containsKey('remote:node-a:b'), isFalse);
      expect(vm.chapterCountMap['remote:node-a:a'], 9);
      expect(vm.chapterCountMap['local-novel'], 7); // 非远程来源不清理
    });
  });

  // ── filteredItems：根目录结构与搜索分流 ───────────────────────────────────

  group('filteredItems 根目录', () {
    test('本地文件夹按 order 升序、同 order 按 createdAt 降序，书籍排最后', () {
      vm.folders.assignAll([
        dir('f1', order: 1, createdAt: 100),
        dir('f2', order: 0, createdAt: 50),
        dir('f3', order: 0, createdAt: 90),
      ]);
      vm.novels.assignAll([novel('b1', folderId: null)]);
      final items = vm.filteredItems;
      expect(items.map((i) => i.id).toList(), ['f3', 'f2', 'f1', 'b1']);
      expect(items[0], isA<LibraryFolderItem>());
      expect(items.last, isA<LibraryBookItem>());
    });

    test('远程目录卡片按名称小写排序，位于本地夹后、书籍前，同目录去重', () async {
      vm.folders.assignAll([dir('lf', name: '本地')]);
      await mountNodeAndRefresh(
        novels: [
          payload('n1', folderId: 'zz', folderName: 'zeta'),
          payload('n2', folderId: 'zz', folderName: 'zeta'), // 同目录只出一张卡
          payload('n3', folderId: 'aa', folderName: 'Alpha'),
          payload('n4'), // 无目录 → 根书籍
        ],
      );
      final items = vm.filteredItems;
      expect(items.map((i) => i.id).toList(), [
        'lf',
        'remote-folder:node-a:aa',
        'remote-folder:node-a:zz',
        'remote:node-a:n4',
      ]);
    });

    test('选中过滤标签时保留含匹配书籍的文件夹，只剔除不匹配书籍', () {
      const matchCover = 'data:image/png;base64,match';
      const otherCover = 'data:image/png;base64,other';
      vm.folders.assignAll([
        dir('hit'),
        dir('nested', parentId: 'hit'),
        dir('miss'),
      ]);
      vm.novels.assignAll([
        novel('root-hit', folderId: null, tags: ['汉']),
        novel('root-miss', folderId: null, tags: ['日']),
        novel('hit-match', folderId: 'hit', tags: ['汉'], coverPath: matchCover),
        novel('hit-other', folderId: 'hit', tags: ['日'], coverPath: otherCover),
        novel('nested-match', folderId: 'nested', tags: ['汉']),
        novel('miss-other', folderId: 'miss', tags: ['日']),
      ]);
      vm.selectedFilterTags.assignAll(['汉']);

      final items = vm.filteredItems;
      // 根层：只有子树里存在命中书籍的文件夹保留（含子孙夹命中）
      final folderIds = items
          .whereType<LibraryFolderItem>()
          .map((i) => i.id)
          .toList();
      expect(folderIds, containsAll(<String>['hit', 'nested']));
      expect(folderIds, isNot(contains('miss')));
      // 根书籍同样只保留命中标签的
      expect(items.whereType<LibraryBookItem>().map((i) => i.id).toList(), [
        'root-hit',
      ]);

      // 文件夹计数/封面按筛选后的结果计算（命中书含子孙夹）
      expect(vm.getFolderNovelCount('hit'), 2);
      expect(vm.getFolderNovelCount('nested'), 1);
      expect(vm.getFolderNovelCount('miss'), 0);
      expect(vm.getFolderCovers('hit'), [matchCover]);

      // 进入文件夹后：子夹只要子树有命中书籍仍展示，书籍只留命中的
      vm.enterFolder('hit');
      final inner = vm.filteredItems;
      expect(inner.whereType<LibraryBookItem>().map((i) => i.id).toList(), [
        'hit-match',
      ]);

      // 清空筛选后恢复完整计数
      vm.selectedFilterTags.clear();
      expect(vm.getFolderNovelCount('hit'), 3);
    });

    test('标题搜索忽略大小写并合并本地与远程；空关键词不触发搜索分支', () async {
      vm.novels.assignAll([
        novel('l1', title: 'Trigger Happy'),
        novel('l2', title: '无关'),
      ]);
      await mountNodeAndRefresh(
        novels: [
          payload('r1', title: 'MY trigger Book'),
          payload('r2', title: '别的'),
        ],
      );
      vm.searchQuery.value = 'TRIGGER';
      expect(vm.filteredItems.map((i) => i.id).toSet(), {
        'l1',
        'remote:node-a:r1',
      });
      vm.searchQuery.value = '';
      expect(vm.filteredItems.length, greaterThanOrEqualTo(4));
    });

    test('searchByContent 走内容结果列表，并叠加 tag/收藏过滤', () {
      vm.contentSearchResults.assignAll([
        novel('c1', title: '任意', tags: ['汉'], isFavorite: true),
        novel('c2', title: '任意', tags: ['日']),
      ]);
      vm.searchQuery.value = '不存在的词'; // 内容模式下标题词不参与
      vm.searchByContent.value = true;
      expect(vm.filteredItems.map((i) => i.id).toSet(), {'c1', 'c2'});
      vm.selectedFilterTags.assignAll(['汉']);
      expect(vm.filteredItems.map((i) => i.id).toList(), ['c1']);
      vm.selectedFilterTags.clear();
      vm.showFavoritesOnly.value = true;
      expect(vm.filteredItems.map((i) => i.id).toList(), ['c1']);
    });

    test('文件夹内只列直属书籍（不含子夹书籍），子文件夹不进列表', () async {
      vm.folders.assignAll([dir('f1'), dir('f2', parentId: 'f1')]);
      vm.novels.assignAll([
        novel('in-f1', folderId: 'f1'),
        novel('in-f2', folderId: 'f2'),
        novel('root', folderId: null),
      ]);
      vm.enterFolder('f1');
      expect(vm.filteredItems.map((i) => i.id).toList(), ['in-f1']);
      expect(vm.currentFolderId.value, 'f1');
    });

    test('顶栏书籍计数包含根目录与文件夹内本机/远程书籍并随筛选更新', () async {
      vm.folders.assignAll([dir('f1'), dir('f2', parentId: 'f1')]);
      vm.novels.assignAll([
        novel('root', folderId: null, tags: ['汉'], isFavorite: true),
        novel('in-f1', folderId: 'f1', tags: ['日']),
        novel('in-f2', folderId: 'f2', tags: ['汉']),
      ]);
      final remote = payload('r1', folderId: 'rf')..['tags'] = <String>['汉'];
      await mountNodeAndRefresh(novels: [remote]);
      // 根目录视图只列直属书籍，但顶栏计数应覆盖整库（本机 + 远程、含子文件夹）。
      expect(vm.filteredItems.whereType<LibraryBookItem>().length, 1);
      expect(vm.filteredBookCount, 4);

      vm.selectedFilterTags.assignAll(['汉']);
      expect(vm.filteredBookCount, 3);

      vm.selectedFilterTags.clear();
      vm.showFavoritesOnly.value = true;
      expect(vm.filteredBookCount, 1);

      vm.showFavoritesOnly.value = false;
      vm.searchQuery.value = 'in-f';
      expect(vm.filteredBookCount, 2);
      vm.searchQuery.value = '';

      // 进入文件夹后按子树范围统计。
      vm.enterFolder('f1');
      expect(vm.filteredBookCount, 2);

      // 内容搜索模式沿用搜索结果并叠加标签/收藏筛选。
      vm.contentSearchResults.assignAll([
        novel('c1', tags: ['汉'], isFavorite: true),
        novel('c2', tags: ['日']),
      ]);
      vm.searchQuery.value = '关键词';
      vm.searchByContent.value = true;
      expect(vm.filteredBookCount, 2);
      vm.selectedFilterTags.assignAll(['汉']);
      expect(vm.filteredBookCount, 1);
    });
  });

  // ── 排序（经 setSortOption 公开入口驱动 _sortBooks） ───────────────────────

  group('setSortOption 排序', () {
    setUp(() {
      vm.novels.assignAll([
        novel('early', addedAt: 10),
        novel('late', addedAt: 99),
        novel('mid', addedAt: 50, isFavorite: true),
      ]);
    });

    test('收藏书永远置顶，其余按 addedAt 升降序', () {
      vm.setSortOption('addedAt', true);
      expect(vm.filteredNovels.map((n) => n.id).toList(), [
        'mid',
        'early',
        'late',
      ]);
      vm.setSortOption('addedAt', false);
      expect(vm.filteredNovels.map((n) => n.id).toList(), [
        'mid',
        'late',
        'early',
      ]);
    });

    test('title 按小写比较；fileSize 按 BigInt 数值', () {
      vm.novels.assignAll([
        novel('a', title: 'Bee', fileSize: 10),
        novel('b', title: 'apple', fileSize: 2),
        novel('c', title: 'Cherry', fileSize: 100),
      ]);
      vm.setSortOption('title', true);
      expect(vm.filteredNovels.map((n) => n.id).toList(), ['b', 'a', 'c']);
      vm.setSortOption('fileSize', false);
      expect(vm.filteredNovels.map((n) => n.id).toList(), ['c', 'a', 'b']);
    });

    test('customOrder：null 视为 999999 垫底，同序按 addedAt 再整体翻转', () {
      vm.novels.assignAll([
        novel('o2', customOrder: 2, addedAt: 200),
        novel('oNone', addedAt: 1),
        novel('o1', customOrder: 1, addedAt: 300),
        novel('o2tie', customOrder: 2, addedAt: 100),
      ]);
      vm.setSortOption('customOrder', true);
      expect(vm.filteredNovels.map((n) => n.id).toList(), [
        'o1',
        'o2tie',
        'o2',
        'oNone',
      ]);
    });

    test('未知排序字段回退 addedAt', () {
      vm.setSortOption('不存在的字段', true);
      expect(vm.filteredNovels.map((n) => n.id).toList(), [
        'mid',
        'early',
        'late',
      ]);
    });
  });

  // ── 分页 ───────────────────────────────────────────────────────────────────

  group('分页状态', () {
    test('120 本书：首屏 100，loadMore 增 50 并被总数截断，reset 回 100', () {
      vm.novels.assignAll(List.generate(120, (i) => novel('n$i')));
      expect(vm.displayedItemCount.value, 100);
      expect(vm.displayedItems.length, 100);
      expect(vm.canLoadMore, isTrue);

      vm.loadMoreItems();
      expect(vm.displayedItemCount.value, 120); // (100+50) clamp 到实际总数
      expect(vm.displayedItems.length, 120);
      expect(vm.canLoadMore, isFalse);

      vm.loadMoreItems(); // 无可加载时为空操作
      expect(vm.displayedItemCount.value, 120);

      vm.resetPagination();
      expect(vm.displayedItemCount.value, 100);
      expect(vm.canLoadMore, isTrue);
    });

    test('不足一页时 canLoadMore 为 false 且 loadMore 不动计数', () {
      vm.novels.assignAll([novel('only')]);
      expect(vm.canLoadMore, isFalse);
      vm.loadMoreItems();
      expect(vm.displayedItemCount.value, 100);
    });

    test('enterFolder / exitFolder 都会重置分页并退出选择态', () {
      vm.folders.assignAll([dir('f1')]);
      vm.novels.assignAll(
        List.generate(
          200,
          (i) => novel('n$i', folderId: i < 150 ? 'f1' : null),
        ),
      );
      vm.loadMoreItems();
      vm.enterSelection('n1');

      vm.enterFolder('f1');
      expect(vm.currentFolderId.value, 'f1');
      expect(vm.displayedItemCount.value, 100);
      expect(vm.isSelecting.value, isFalse);

      vm.enterSelection('n1');
      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);
      expect(vm.displayedItemCount.value, 100);
      expect(vm.isSelecting.value, isFalse);
    });

    test('exitFolder 逐级返回父目录，顶级文件夹才返回根目录', () {
      vm.folders.assignAll([
        dir('root'),
        dir('child', parentId: 'root'),
        dir('grandchild', parentId: 'child'),
      ]);

      vm.enterFolder('grandchild');
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'child');

      vm.exitFolder();
      expect(vm.currentFolderId.value, 'root');

      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);
    });

    test('exitFolder 远程目录同样逐级返回父目录', () {
      vm.remoteFolderRows.assignAll(<String, Map<String, dynamic>>{
        'remote-folder:node-a:root': <String, dynamic>{
          'name': '根目录',
          'parent_id': null,
          'order': 0,
        },
        'remote-folder:node-a:child': <String, dynamic>{
          'name': '子目录',
          'parent_id': 'root',
          'order': 0,
        },
      });

      vm.enterFolder('remote-folder:node-a:child');
      vm.exitFolder();
      expect(vm.currentFolderId.value, 'remote-folder:node-a:root');

      vm.exitFolder();
      expect(vm.currentFolderId.value, isNull);
    });
  });

  // ── 标签过滤 ───────────────────────────────────────────────────────────────

  group('标签', () {
    setUp(() {
      vm.novels.assignAll([
        novel('a', tags: ['汉', '科幻']),
        novel('b', tags: ['汉']),
        novel('c', tags: ['日漫']),
      ]);
      vm.remoteNovels.assignAll([
        novel('r', tags: ['汉']),
      ]);
    });

    test('allTagCounts 合并本地与远程计数；allAvailableTags 按 codepoint 排序', () {
      expect(vm.allTagCounts['汉'], 3);
      expect(vm.allTagCounts['科幻'], 1);
      expect(vm.allAvailableTags, ['日漫', '汉', '科幻']);
    });

    test('filterBySingleTag：trim 后单选标签，清空搜索并重置分页', () {
      vm.searchQuery.value = 'abc';
      vm.searchByContent.value = true;
      vm.loadMoreItems(); // 不满一页也允许调用，观察 reset
      vm.filterBySingleTag('  汉  ');
      expect(vm.selectedFilterTags, ['汉']);
      expect(vm.searchQuery.value, '');
      expect(vm.searchByContent.value, isFalse);
      expect(vm.displayedItemCount.value, 100);
      expect(vm.filteredNovels.map((n) => n.id).toSet(), {'a', 'b', 'r'});
    });

    test('filterBySingleTag 空白关键词为无操作', () {
      vm.filterBySingleTag('   ');
      expect(vm.selectedFilterTags, isEmpty);
    });
  });

  // ── 选择状态机 ─────────────────────────────────────────────────────────────

  group('选择与全选', () {
    test('enterSelection / toggleSelection / exitSelection 演化', () {
      vm.enterSelection('a');
      expect(vm.isSelecting.value, isTrue);
      expect(vm.selectedIds, {'a'});
      vm.toggleSelection('b');
      expect(vm.selectedIds, {'a', 'b'});
      vm.toggleSelection('a');
      expect(vm.selectedIds, {'b'});
      vm.toggleSelection('b');
      expect(vm.selectedIds, isEmpty);
      expect(vm.isSelecting.value, isFalse); // 清空后自动退出
      vm.exitSelection();
      expect(vm.isSelecting.value, isFalse);
    });

    test('toggleSelectAll 以 filteredItems 为全集，二次调用清空', () {
      vm.folders.assignAll([dir('f1')]);
      vm.novels.assignAll([novel('b1'), novel('b2')]);
      vm.toggleSelectAll();
      expect(vm.selectedIds, {'f1', 'b1', 'b2'});
      vm.toggleSelectAll();
      expect(vm.selectedIds, isEmpty);
    });
  });

  // ── 文件夹封面（临时文件驱动 File.existsSync） ─────────────────────────────

  group('文件夹封面与直属书籍分组', () {
    late String okCover;
    late String okCover2;

    setUp(() {
      final f1 = File('${tmpDir.path}/cover1.png')..writeAsStringSync('x');
      final f2 = File('${tmpDir.path}/cover2.png')..writeAsStringSync('y');
      okCover = f1.path;
      okCover2 = f2.path;
    });

    test('getFolderCover 返回第一本封面文件真实存在的书；全缺返回 null', () async {
      vm.novels.assignAll([
        novel(
          'a',
          folderId: 'f1',
          coverPath: '${tmpDir.path}/ghost.png',
        ), // 文件不存在
        novel('b', folderId: 'f1', coverPath: okCover),
        novel('c', folderId: 'f1'), // 无封面字段
        novel('d', folderId: 'f2', coverPath: okCover2), // 别的目录不算
      ]);
      // 审计 #5：存在性检查移到后台，等本轮检查完成后丢失判定才生效
      await vm.debugWaitCoverCheck();
      expect(vm.getFolderCover('f1'), okCover);
      expect(vm.getFolderCover('empty-folder'), isNull);
    });

    test('getFolderCovers 保持书籍顺序、跳过缺失文件并按 maxCount 截断', () async {
      vm.novels.assignAll([
        novel('a', folderId: 'f1', coverPath: okCover),
        novel('b', folderId: 'f1', coverPath: '${tmpDir.path}/ghost.png'),
        novel('c', folderId: 'f1', coverPath: ''), // 空串视为无封面
        novel('d', folderId: 'f1', coverPath: okCover2),
      ]);
      await vm.debugWaitCoverCheck();
      expect(vm.getFolderCovers('f1'), [okCover, okCover2]);
      expect(vm.getFolderCovers('f1', maxCount: 1), [okCover]);
    });

    test('后台检查未回来前先展示候选（不闪丢失），到货后缺失封面被过滤并 bump epoch', () async {
      vm.novels.assignAll([
        novel('a', folderId: 'f1', coverPath: '${tmpDir.path}/ghost.png'),
      ]);
      // 未证实丢失前：候选先展示（占位语义），不算丢失
      expect(vm.getFolderCovers('f1'), ['${tmpDir.path}/ghost.png']);
      expect(vm.isFolderCoverLost('f1'), isFalse);
      final epochBefore = vm.coverCheckEpoch.value;
      await vm.debugWaitCoverCheck();
      // 证实不存在后：过滤掉候选、标记丢失、通知 Obx 重建
      expect(vm.getFolderCovers('f1'), isEmpty);
      expect(vm.isFolderCoverLost('f1'), isTrue);
      expect(vm.coverCheckEpoch.value, greaterThan(epochBefore));
    });

    test('数据变更后派生缓存失效重算：数量与封面跟着新列表走', () async {
      vm.novels.assignAll([
        novel('a', folderId: 'f1', coverPath: okCover),
        novel('b', folderId: 'f1'),
      ]);
      expect(vm.getFolderNovelCount('f1'), 2);
      // 换一批数据：旧索引必须失效
      vm.novels.assignAll([novel('c', folderId: 'f1', coverPath: okCover2)]);
      expect(vm.getFolderNovelCount('f1'), 1);
      await vm.debugWaitCoverCheck();
      expect(vm.getFolderCovers('f1'), [okCover2]);
    });

    test('父夹里全是子夹时按整棵子树计数并取封面，不再显示 0 本', () {
      vm.folders.assignAll([
        dir('root'),
        dir('mid', parentId: 'root'),
        dir('leaf', parentId: 'mid'),
        dir('other'),
      ]);
      vm.novels.assignAll([
        novel('in-leaf', folderId: 'leaf', coverPath: okCover),
        novel('in-mid', folderId: 'mid', coverPath: okCover2),
        novel('in-other', folderId: 'other'),
      ]);
      expect(vm.getFolderNovelCount('root'), 2);
      expect(vm.getFolderNovelCount('mid'), 2);
      expect(vm.getFolderNovelCount('leaf'), 1);
      expect(vm.getFolderNovelCount('other'), 1);
      // 封面同样向下取，父夹的六宫格不再空着
      expect(vm.getFolderCovers('root'), containsAll(<String>[okCover, okCover2]));

      // 目录树变了要重算：把 mid 从 root 下摘走，root 只剩 leaf 那条链
      vm.folders.assignAll([
        dir('root'),
        dir('mid'),
        dir('leaf', parentId: 'mid'),
        dir('other'),
      ]);
      expect(vm.getFolderNovelCount('root'), 0);
      expect(vm.getFolderNovelCount('mid'), 2);
    });

    test('远程嵌套目录的父夹也按子树计数', () async {
      await mountNodeAndRefresh(
        folders: [
          folderRow('top', name: '顶层'),
          folderRow('mid', name: '中层', parentId: 'top'),
          folderRow('leaf', name: '底层', parentId: 'mid'),
        ],
        novels: [
          payload('n1', folderId: 'leaf'),
          payload('n2', folderId: 'mid'),
          payload('n3', folderId: 'leaf'),
        ],
      );
      expect(vm.getFolderNovelCount('remote-folder:node-a:leaf'), 2);
      expect(vm.getFolderNovelCount('remote-folder:node-a:mid'), 3);
      expect(vm.getFolderNovelCount('remote-folder:node-a:top'), 3);
    });
  });

  group('书库名称模糊搜索', () {
    test('合并本机与远程书籍，忽略大小写并按精确、前缀、包含排序', () async {
      vm.novels.assignAll([
        novel('local-contain', title: '遥远 Star'),
        novel('local-exact', title: 'Star'),
        novel('local-prefix', title: 'STAR 航路'),
      ]);
      await mountNodeAndRefresh(
        novels: [
          payload('remote-contain', title: '银河中的 Star'),
          payload('remote-prefix', title: 'star 观测站'),
        ],
      );

      vm.openLibrarySearch();
      vm.setLibrarySearchQuery('  star  ');
      expect(vm.isLibrarySearchActive.value, isTrue);
      expect(vm.searchByContent.value, isFalse);
      expect(vm.librarySearchResults.map((book) => book.id), <String>[
        'local-exact',
        'local-prefix',
        'remote:node-a:remote-prefix',
        'local-contain',
        'remote:node-a:remote-contain',
      ]);
      expect(vm.selectedLibrarySearchIndex, -1);
    });

    test('悬浮导航自动展开分页，历史去重置顶且最多二十条', () {
      vm.novels.assignAll([
        for (var i = 0; i < 25; i++) novel('book-$i', title: '星书 $i'),
      ]);
      vm.setLibrarySearchQuery('星书');
      vm.displayedItemCount.value = 3;
      vm.selectLibrarySearchAt(12);
      expect(vm.displayedItemCount.value, 13);
      expect(vm.selectedLibrarySearchId.value, vm.librarySearchResults[12].id);
      expect(vm.selectedLibrarySearchIndex, 12);
      expect(vm.librarySearchHistory, <String>['星书']);

      for (var i = 0; i < 21; i++) {
        vm.setLibrarySearchQuery('关键词 $i');
        vm.selectLibrarySearchNovel('book-0');
      }
      expect(vm.librarySearchHistory.length, 20);
      expect(vm.librarySearchHistory.first, '关键词 20');
      vm.setLibrarySearchQuery('星书');
      vm.selectLibrarySearchNovel('book-1');
      expect(vm.librarySearchHistory.first, '星书');
      expect(vm.librarySearchHistory.where((item) => item == '星书').length, 1);
    });

    test('关闭搜索才清空结果，普通状态变化不会抹掉返回后的搜索现场', () {
      vm.novels.assignAll([novel('book-1', title: '星海')]);
      vm.openLibrarySearch();
      vm.setLibrarySearchQuery('星海');
      vm.selectLibrarySearchNovel('book-1');
      vm.currentFolderId.value = 'folder-elsewhere';
      vm.showFavoritesOnly.value = true;
      vm.showFavoritesOnly.value = false;
      vm.currentFolderId.value = null;

      expect(vm.searchQuery.value, '星海');
      expect(vm.isLibrarySearchActive.value, isTrue);
      expect(vm.selectedLibrarySearchId.value, 'book-1');
      expect(vm.librarySearchResults.single.id, 'book-1');
      vm.closeLibrarySearch();
      expect(vm.searchQuery.value, isEmpty);
      expect(vm.isLibrarySearchActive.value, isFalse);
      expect(vm.selectedLibrarySearchId.value, isNull);
    });

    test('文件夹内搜索只匹配当前夹及子夹，根目录仍覆盖全书库', () async {
      vm.folders.assignAll([
        dir('local-top', name: '本地夹'),
        dir('local-child', name: '本地子夹', parentId: 'local-top'),
      ]);
      vm.novels.assignAll([
        novel('local-top-book', title: '星 本地夹内', folderId: 'local-top'),
        novel('local-child-book', title: '星 本地子夹', folderId: 'local-child'),
        novel('local-other', title: '星 本地夹外', folderId: 'local-other'),
        novel('local-root', title: '星 本地根'),
      ]);
      await mountNodeAndRefresh(
        novels: [
          payload('rn-top', title: '星 远程夹内', folderId: 'rtop'),
          payload('rn-child', title: '星 远程子夹', folderId: 'rchild'),
          payload('rn-other', title: '星 远程夹外', folderId: 'rother'),
          payload('rn-root', title: '星 远程根'),
        ],
        folders: [
          folderRow('rtop', name: '远程夹'),
          folderRow('rchild', name: '远程子夹', parentId: 'rtop'),
          folderRow('rother', name: '远程夹外'),
        ],
      );

      vm.currentFolderId.value = 'local-top';
      expect(
        vm.searchNovelsByTitle('星').map((n) => n.id).toSet(),
        {'local-top-book', 'local-child-book'},
        reason: '本地文件夹搜索只含当前夹子树，不混入根目录/其他夹/远程书',
      );

      vm.currentFolderId.value = 'remote-folder:node-a:rtop';
      expect(
        vm.searchNovelsByTitle('星').map((n) => n.id).toSet(),
        {'remote:node-a:rn-top', 'remote:node-a:rn-child'},
        reason: '远程文件夹搜索按节点目录子树过滤',
      );

      vm.currentFolderId.value = null;
      expect(
        vm.searchNovelsByTitle('星').length,
        8,
        reason: '根目录搜索覆盖全书库（本机 + 远程）',
      );
    });
  });

  group('书库全文搜索模式', () {
    setUp(() {
      vm.novels.assignAll([
        novel('a', title: '星海'),
        novel('b', title: '银河'),
      ]);
    });

    test('切到全文后按内容结果展示，输入新关键词保留模式但清空旧结果', () {
      vm.openLibrarySearch();
      vm.setLibrarySearchQuery('银河');
      vm.setLibrarySearchContentMode(true);
      expect(vm.searchByContent.value, isTrue);
      expect(vm.librarySearchResults, isEmpty);

      vm.contentSearchResults.assignAll([novel('b', title: '银河')]);
      expect(vm.librarySearchResults.map((n) => n.id), ['b']);

      vm.setLibrarySearchQuery('星海');
      expect(vm.searchByContent.value, isTrue, reason: '输入不应踢回书名模式');
      expect(vm.contentSearchResults, isEmpty, reason: '旧扫描结果必须失效');
      expect(vm.librarySearchResults, isEmpty);
    });

    test('切回书名模式立即按标题过滤并清空全文结果', () {
      vm.openLibrarySearch();
      vm.setLibrarySearchQuery('星海');
      vm.setLibrarySearchContentMode(true);
      vm.contentSearchResults.assignAll([novel('b', title: '银河')]);
      expect(vm.librarySearchResults.map((n) => n.id), ['b']);

      vm.setLibrarySearchContentMode(false);
      expect(vm.searchByContent.value, isFalse);
      expect(vm.contentSearchResults, isEmpty);
      expect(vm.librarySearchResults.map((n) => n.id), ['a']);
    });

    test('关闭搜索会退出全文模式', () {
      vm.openLibrarySearch();
      vm.setLibrarySearchContentMode(true);
      vm.closeLibrarySearch();
      expect(vm.searchByContent.value, isFalse);
    });
  });

  // ── 阅读历史 ───────────────────────────────────────────────────────────────

  group('阅读历史', () {
    test('只收录有最后阅读时间的书，本机+远程合并并按时间降序', () async {
      await mountNodeAndRefresh(
        novels: [
          {
            'id': 'r1',
            'title': '远程旧书',
            'last_read_at': '100',
            'progress': 0.2,
          },
          {
            'id': 'r2',
            'title': '远程新书',
            'last_read_at': '900',
            'progress': 0.6,
          },
        ],
      );
      vm.novels.assignAll([
        novel('l1', title: '没读过', progress: 0.4),
        novel('l2', title: '本机中间', lastReadAt: 500, progress: 0.3),
      ]);

      final history = vm.readingHistory;
      expect(history.map((n) => n.title).toList(), [
        '远程新书',
        '本机中间',
        '远程旧书',
      ]);
      expect(history.every((n) => n.lastReadAt != null), isTrue);
    });

    test('阅读保存进度后立即按 last_read_at 置顶并同步实时元数据', () {
      vm.novels.assignAll([
        novel('a', title: '正在读', lastReadAt: 100, progress: 0.1),
        novel('b', title: '上次读', lastReadAt: 200, progress: 0.5),
      ]);
      vm.applyReadingProgress(novelId: 'a', progress: 0.8);

      expect(vm.readingHistory.first.id, 'a');
      expect(vm.novelById('a')?.progress, 0.8);
      expect(
        (vm.novelById('a')?.lastReadAt?.toInt() ?? 0),
        greaterThan(200),
      );
    });

    test('秒与毫秒时间戳混用仍按真实时间排序', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      vm.novels.assignAll([
        novel('oldMs', title: '昨天读', lastReadAt: now - 86400000),
        novel('newSec', title: '一分钟前读', lastReadAt: now ~/ 1000 - 60),
      ]);
      expect(vm.readingHistory.first.id, 'newSec');
    });

    test('数量上限裁剪到 readingHistoryLimit', () {
      vm.novels.assignAll([
        for (var i = 0; i < NovelLibraryViewModel.readingHistoryLimit + 5; i++)
          novel('h$i', lastReadAt: 1000 + i),
      ]);
      expect(
        vm.readingHistory.length,
        NovelLibraryViewModel.readingHistoryLimit,
      );
      // 最新的排最前
      expect(vm.readingHistory.first.id, 'h54');
    });

    test('兼容旧节点 RFC 文本时间戳（" UTC" 后缀）并归一为 epoch 秒', () async {
      await mountNodeAndRefresh(
        novels: [
          {'id': 'legacy-ts', 'last_read_at': '2026-11-20 10:30:00 UTC'},
        ],
      );
      final expected =
          DateTime.utc(2026, 11, 20, 10, 30).millisecondsSinceEpoch ~/ 1000;
      expect(vm.remoteNovels.single.lastReadAt, expected);
      expect(vm.readingHistory.single.id, vm.remoteNovels.single.id);
    });
  });

  // ── 搜索结果页格式/分类/标签筛选 ───────────────────────────────────────────

  group('搜索结果页筛选', () {
    setUp(() {
      vm.novels.assignAll([
        novel(
          'a',
          title: '星海一',
          folderId: 'f1',
          format: NovelFormat.txt,
          tags: ['科幻', '热血'],
        ),
        novel(
          'b',
          title: '星海二',
          folderId: 'f1',
          format: NovelFormat.epub,
          tags: ['玄幻'],
        ),
        novel('c', title: '星海三', format: NovelFormat.pdf, tags: ['科幻']),
      ]);
      vm.folders.assignAll([dir('f1', name: '分类甲')]);
    });

    test('格式、分类与标签筛选可与关键词组合，空条件不复制原列表', () {
      final base = vm.searchNovelsByTitle('星海');
      expect(base.length, 3);
      expect(
        identical(vm.applySearchResultFilters(base), base),
        isTrue,
        reason: '无筛选时不应复制大结果集',
      );

      vm.toggleSearchResultFormat(NovelFormat.epub.name);
      expect(vm.applySearchResultFilters(base).map((n) => n.id), ['b']);

      vm.clearSearchResultFilters();
      vm.toggleSearchResultTag('科幻');
      expect(vm.applySearchResultFilters(base).map((n) => n.id), ['a', 'c']);

      // 标签与格式同时生效（AND）
      vm.toggleSearchResultFormat(NovelFormat.txt.name);
      expect(vm.applySearchResultFilters(base).map((n) => n.id), ['a']);

      // 分类可选文件夹与类型分类，且同样与关键词结果组合
      vm.clearSearchResultFilters();
      vm.toggleSearchResultCategory('genre:玄幻');
      expect(vm.applySearchResultFilters(base).map((n) => n.id), ['b']);
      vm.toggleSearchResultCategory('folder:f1');
      expect(vm.applySearchResultFilters(base).map((n) => n.id), ['a', 'b']);

      final options = vm.searchResultCategoryOptions(base);
      expect(options.any((o) => o.label == '分类甲'), isTrue);
      expect(options.any((o) => o.label == '未分类'), isTrue);
      expect(options.any((o) => o.label == '玄幻'), isTrue);
      expect(vm.searchResultAvailableTags(base), containsAll(['科幻', '热血', '玄幻']));
    });

    test('全文结果与主搜索列表同样应用筛选条件', () {
      vm.openLibrarySearch();
      vm.setLibrarySearchQuery('星海');
      vm.setLibrarySearchContentMode(true);
      vm.contentSearchResults.assignAll([
        novel('a', title: '星海一', format: NovelFormat.txt, tags: ['科幻']),
        novel('b', title: '星海二', format: NovelFormat.epub, tags: ['玄幻']),
      ]);
      vm.toggleSearchResultFormat(NovelFormat.txt.name);
      expect(vm.librarySearchResults.map((n) => n.id), ['a']);
      expect(vm.applySearchResultFilters(vm.contentSearchResults).map((n) => n.id), ['a']);
    });
  });

  // ── 书名模糊搜索与节点侧完整书库检索 ──────────────────────────────────────

  group('书名模糊搜索', () {
    test('归一化忽略空白标点、按序子序列命中并按匹配度排序', () {
      vm.novels.assignAll([
        novel('fuzzy', title: '我在综漫世界混迹乐园1-837'),
        novel('exact', title: '斗罗大陆'),
        novel('prefix', title: '斗罗大陆外传'),
        novel('contains', title: '续·斗罗大陆'),
        novel('other', title: '无关之书'),
      ]);

      expect(
        vm.searchNovelsByTitle('斗罗大陆').map((n) => n.id).toList(),
        ['exact', 'prefix', 'contains'],
        reason: '完全相等 > 前缀 > 连续包含，无关书名不命中',
      );
      expect(
        vm.searchNovelsByTitle('综漫乐园').map((n) => n.id).toList(),
        ['fuzzy'],
        reason: '非连续关键词按字符顺序命中',
      );
      expect(
        vm.searchNovelsByTitle(' 续·斗罗大陆 ').map((n) => n.id).toList(),
        ['contains'],
      );
      expect(
        vm.searchNovelsByTitle('乐').map((n) => n.id).toList(),
        ['fuzzy'],
      );
      expect(vm.searchNovelsByTitle(' 。 '), isEmpty);
    });

    test('节点书名搜索补齐懒加载未缓存的远程书并注册远程映射', () async {
      await mountNodeAndRefresh(
        novels: [payload('root-book', title: '斗罗大陆')],
      );
      nodeService.titleSearchPayloads = [
        payload('deep-book', title: '我在综漫世界混迹乐园1-837', folderId: 'deep'),
        payload('root-book', title: '斗罗大陆'),
      ];

      final results = await vm.searchRemoteNovelsByTitle('综漫乐园');
      expect(results.map((n) => n.id).toList(), ['remote:node-a:deep-book']);
      expect(nodeService.titleSearchFolderIds.last, isNull);
      expect(vm.getRemoteNodeId('remote:node-a:deep-book'), 'node-a');
      expect(vm.getRemoteRawNovelId('remote:node-a:deep-book'), 'deep-book');
      expect(
        vm.searchNovelsByTitle('综漫乐园'),
        isEmpty,
        reason: '未加载进内存的远程书由节点侧结果补齐，不依赖目录懒加载',
      );
    });

    test('远程文件夹内书名搜索带 folder_id 且按子树兜底过滤', () async {
      await mountNodeAndRefresh(
        novels: [payload('root-book', title: '根目录书')],
        folders: [
          folderRow('rtop', name: '远程夹'),
          folderRow('rdeep', name: '远程子夹', parentId: 'rtop'),
          folderRow('rother', name: '无关夹'),
        ],
      );
      vm.currentFolderId.value = 'remote-folder:node-a:rtop';
      nodeService.titleSearchPayloads = [
        payload('in-top', title: '斗罗大陆一', folderId: 'rtop'),
        payload('in-deep', title: '斗罗大陆二', folderId: 'rdeep'),
        payload('outside', title: '斗罗大陆三', folderId: 'rother'),
      ];

      final results = await vm.searchRemoteNovelsByTitle('斗罗大陆');
      expect(nodeService.titleSearchFolderIds.last, 'rtop');
      expect(results.map((n) => n.id).toSet(), {
        'remote:node-a:in-top',
        'remote:node-a:in-deep',
      });
    });

    test('旧节点不支持书名搜索 action 时退回拉取整库列表本地过滤并缓存', () async {
      await mountNodeAndRefresh(
        novels: [payload('root-book', title: '斗罗大陆')],
      );
      nodeService.throwTitleSearch = true;
      nodeService.novelsPayload = [
        payload('deep-book', title: '我在综漫世界混迹乐园1-837', folderId: 'deep'),
        payload('other-book', title: '斗罗大陆'),
      ];
      final beforeFetch = nodeService.fetchNodeNovelsCount;

      final results = await vm.searchRemoteNovelsByTitle('综漫乐园');
      expect(results.map((n) => n.id).toList(), ['remote:node-a:deep-book']);
      expect(nodeService.fetchNodeNovelsCount, beforeFetch + 1);

      final again = await vm.searchRemoteNovelsByTitle('综漫');
      expect(again.map((n) => n.id).toList(), ['remote:node-a:deep-book']);
      expect(
        nodeService.fetchNodeNovelsCount,
        beforeFetch + 1,
        reason: '回退整库列表在 30 秒缓存内复用，不随每次输入重复拉取',
      );
    });

    test('远程模式下书名搜索排除本机书，残留本机文件夹 id 按根目录处理', () async {
      nodeService.activeNodeId.value = 'node-a';
      await mountNodeAndRefresh(
        novels: [payload('r1', title: '斗罗大陆远程')],
      );
      vm.novels.assignAll([novel('local', title: '斗罗大陆本机')]);
      vm.currentFolderId.value = 'local-stale-folder';

      expect(
        vm.searchNovelsByTitle('斗罗大陆').map((n) => n.id).toList(),
        ['remote:node-a:r1'],
        reason: '远程模式不混入本机书，失效的本机文件夹范围回退为全节点',
      );
    });
  });

  // ── 关键词规则（仅守卫分支；有效路径写真实 $HOME 文件，见文件头注释） ──────

  group('关键词规则守卫', () {
    test('addKeywordRule 空关键词与重复规则提前返回（不触发落盘）', () async {
      await vm.addKeywordRule('   ', '任意标签'); // 空关键词 → 早退
      expect(vm.keywordRules, isEmpty);

      vm.keywordRules.add({'keyword': '恋爱', 'tag': '日常'}); // 手工注入，绕开保存
      await vm.addKeywordRule('恋爱', '日常'); // 完全重复 → 早退
      expect(vm.keywordRules.length, 1);
    });

    test('removeKeywordRule 越界索引为无操作（不触发落盘）', () async {
      vm.keywordRules.add({'keyword': 'k', 'tag': 't'});
      await vm.removeKeywordRule(-1);
      await vm.removeKeywordRule(vm.keywordRules.length);
      expect(vm.keywordRules.length, 1);
    });

    test('applyKeywordRulesToNovel：书不存在或无规则时早退；FFI 不可用时不误打标', () async {
      // 无规则 → 早退
      await vm.applyKeywordRulesToNovel('n1', '/lib/n1.txt');
      // 书不存在 → 早退
      vm.keywordRules.add({'keyword': '触发词', 'tag': 'T'});
      await vm.applyKeywordRulesToNovel('ghost', '/lib/n1.txt');

      // 书存在：searchInNovel（FRB）在测试环境必抛，被逐条吞掉，
      // 匹配集合不增长 → 不会调用 updateNovelTags（其若被调用会未捕获地炸掉本用例）
      vm.novels.assignAll([
        novel('n1', tags: ['原标签']),
      ]);
      await vm.applyKeywordRulesToNovel('n1', '/lib/n1.txt');
      expect(vm.novels.single.tags, ['原标签']);
    });
  });
}
