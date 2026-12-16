import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/pages/collection/picture/components/media_novel_opener.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_rust/rust/api/novel_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    if (!getIt.isRegistered<NodeSettingsService>()) {
      getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    }
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(MediaPrefsService());
    }
    Get.put<NovelLibraryViewModel>(NovelLibraryViewModel());
  });

  tearDown(() async {
    Get.reset();
    await getIt.reset();
    await MockMode.setRuntimeEnabled(false);
  });

  test('节点 book 类型不会被降级成图片', () {
    expect(parseRemoteMediaKind('book'), media_api.MediaKind.book);
    expect(parseRemoteMediaKind('video'), media_api.MediaKind.video);
    expect(parseRemoteMediaKind('audio'), media_api.MediaKind.audio);
    expect(parseRemoteMediaKind('image'), media_api.MediaKind.image);
  });

  media_api.MediaItem book(String path) => media_api.MediaItem(
    id: 'media-$path',
    collectionId: 'collection-1',
    title: '媒体里的书',
    filePath: path,
    kind: media_api.MediaKind.book,
    fileSize: BigInt.from(100),
    modifiedAt: 0,
    order: 0,
  );

  test('本机媒体书籍已在书库时直接复用原阅读元数据，不重复导入', () async {
    final library = Get.find<NovelLibraryViewModel>();
    final existing = NovelMetadata(
      id: 'stable-book-id',
      title: '已有进度的书',
      filePath: '/mock/media/existing.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(100),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0.42,
      isFavorite: true,
      tags: const ['奇幻'],
    );
    library.novels.add(existing);
    var openCalls = 0;

    final opened = await resolveMediaNovelForTest(
      book(existing.filePath),
      library: library,
      importer: (_) async => fail('已登记书籍不应再次导入'),
      opener: (_, {required bool remote}) async {
        openCalls++;
        expect(remote, isFalse);
      },
    );

    expect(opened.id, existing.id);
    expect(opened.progress, 0.42);
    expect(openCalls, 1);
  });

  test('本机媒体书籍未登记时先幂等导入，再打开阅读器', () async {
    final library = Get.find<NovelLibraryViewModel>();
    final path = '/mock/media/from-media.txt';
    var importCalls = 0;
    var openCalls = 0;

    final opened = await resolveMediaNovelForTest(
      book(path),
      library: library,
      importer: (paths) async {
        importCalls++;
        expect(paths, [path]);
        final added = MockNovelData.instance.addFromPath(path);
        library.novels.add(added);
        return [added];
      },
      opener: (_, {required bool remote}) async {
        openCalls++;
        expect(remote, isFalse);
      },
    );

    expect(opened.filePath, path);
    expect(importCalls, 1);
    expect(openCalls, 1);
    expect(library.novels.where((n) => n.filePath == path), hasLength(1));
  });

  test('远程书籍只匹配集合所属节点，绝不复用其他节点的同路径书籍', () async {
    final library = Get.find<NovelLibraryViewModel>();
    const path = '/node/shared/book.epub';
    NovelMetadata remote(String id, String title) => NovelMetadata(
      id: id,
      title: title,
      filePath: path,
      format: NovelFormat.epub,
      fileSize: BigInt.from(100),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0.7,
      isFavorite: false,
      tags: const [],
    );
    final otherNode = remote('remote-other', '另一节点的书');
    library.remoteNovels.add(otherNode);
    library.remoteNovelNodeId[otherNode.id] = 'node-other';
    var importCalls = 0;

    await expectLater(
      resolveMediaNovelForTest(
        book(path),
        library: library,
        nodeId: 'node-current',
        importer: (_) async {
          importCalls++;
          return const [];
        },
        opener: (_, {required bool remote}) async {
          fail('导入后未找到当前节点书籍，不应打开其他节点');
        },
      ),
      throwsStateError,
    );
    expect(importCalls, 1);
  });

  test('远程成功导入后使用合成书籍 id，并打开所属节点阅读器', () async {
    final library = Get.find<NovelLibraryViewModel>();
    const path = '/node/shared/new-book.txt';
    final imported = NovelMetadata(
      id: 'remote-node-current-raw-id',
      title: '节点新书',
      filePath: path,
      format: NovelFormat.txt,
      fileSize: BigInt.from(100),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0.12,
      isFavorite: false,
      tags: const [],
    );
    library.remoteNovels.add(imported);
    library.remoteNovelNodeId[imported.id] = 'node-current';
    library.remoteNovelNodeName[imported.id] = '客厅 NAS';
    var openCalls = 0;

    final opened = await resolveMediaNovelForTest(
      book(path),
      library: library,
      nodeId: 'node-current',
      importer: (_) async => [imported],
      opener: (metadata, {required bool remote}) async {
        expect(metadata.id, imported.id);
        expect(library.getNovelNodeName(metadata.id), '客厅 NAS');
        expect(remote, isTrue);
        openCalls++;
      },
    );

    expect(opened.progress, 0.12);
    expect(openCalls, 1);
  });
}
