import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
// assignAll 等 Rx 集合扩展由 get 包提供
// ignore: depend_on_referenced_packages
import 'package:get/get.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_novel_folder_cover_url.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/view_models/novel_library_folder_cover_mixin.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 1x1 透明 PNG，足够让 Image.file / Image.network 解码成功且不依赖外部资源。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _StubNodeSettingsService extends NodeSettingsService {
  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovels(NodeEndpoint node) async =>
      <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelFolders(
    NodeEndpoint node,
  ) async => <Map<String, dynamic>>[];
}

/// 记录网络图片请求并返回合法 PNG 的 HttpClient 桩。
class _RecordingHttpClient implements HttpClient {
  _RecordingHttpClient(this.requests);

  final List<Uri> requests;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    return _FakeHttpClientRequest();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _tinyPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_tinyPng).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

NovelMetadata _book(
  String id, {
  String? folderId,
  String? coverPath,
}) {
  return NovelMetadata(
    id: id,
    title: id,
    filePath: '/lib/$id.txt',
    format: NovelFormat.txt,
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

NovelFolder _folder(String id, {String? name}) => NovelFolder(
  id: id,
  name: name ?? id,
  createdAt: 0,
  order: 0,
);

String? _imageProviderPathOrUrl(ImageProvider provider) {
  var current = provider;
  if (current is ResizeImage) current = current.imageProvider;
  if (current is FileImage) return current.file.path;
  if (current is NetworkImage) return current.url;
  return null;
}

List<Image> _mountedImages(WidgetTester tester) =>
    tester.widgetList<Image>(find.byType(Image)).toList();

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _StubNodeSettingsService nodeService;
  late NovelLibraryViewModel vm;
  late Directory tmpDir;
  late List<Uri> requests;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    getIt.registerSingleton<NodeSettingsService>(nodeService);
    vm = Get.put(NovelLibraryViewModel());
    NovelLibraryViewModel.coverExistenceChecker = (paths) async => <String, bool>{
      for (final path in paths) path: File(path).existsSync(),
    };
    NovelFolderCoverCachePaths.appDataDirOverride = null;
    NovelFolderCoverCacheMixin.localCoverEnsurer = null;
    NovelFolderCoverCacheMixin.remoteCoverEnsurer = null;
    NovelFolderCoverCacheMixin.ensureRetryCooldown = const Duration(seconds: 5);
    requests = <Uri>[];
    debugNetworkImageHttpClientProvider = () =>
        _RecordingHttpClient(requests);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    tmpDir = Directory.systemTemp.createTempSync('novel_folder_cover_test_');
    NovelFolderCoverCachePaths.appDataDirOverride = tmpDir.path;
  });

  tearDown(() async {
    debugNetworkImageHttpClientProvider = null;
    NovelFolderCoverCachePaths.appDataDirOverride = null;
    NovelFolderCoverCacheMixin.localCoverEnsurer = null;
    NovelFolderCoverCacheMixin.remoteCoverEnsurer = null;
    NovelFolderCoverCacheMixin.ensureRetryCooldown = const Duration(seconds: 5);
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  test('缓存路径固定落在 .SlimeWorks/folder_cover.jpg 且与 Rust 平台推导一致', () {
    expect(
      NovelFolderCoverCachePaths.folderCoverPath(
        'folder-a',
        environment: const <String, String>{'HOME': '/home/example'},
        operatingSystem: 'macos',
      ),
      '/home/example/Library/Application Support/slimeworks/novel_folders/folder-a/'
      '.SlimeWorks/folder_cover.jpg',
    );
    expect(
      NovelFolderCoverCachePaths.folderCoverPath(
        'folder-a',
        environment: const <String, String>{
          'LOCALAPPDATA': r'C:\Users\example\AppData\Local',
        },
        operatingSystem: 'windows',
      ),
      r'C:\Users\example\AppData\Local\slimeworks\novel_folders\folder-a'
      r'\.SlimeWorks\folder_cover.jpg',
    );
    expect(
      NovelFolderCoverCachePaths.folderCoverPath(
        '../escape',
        environment: const <String, String>{'HOME': '/home/example'},
        operatingSystem: 'linux',
      ),
      isNull,
    );
  });

  testWidgets('本地缓存存在时只挂载 1 张合成图，不再铺 6 张书封', (tester) async {
    final folder = _folder('folder-cached', name: '已缓存夹');
    final cachePath = NovelFolderCoverCachePaths.folderCoverPath(folder.id)!;
    File(cachePath)
      ..createSync(recursive: true)
      ..writeAsBytesSync(_tinyPng);

    final bookCovers = <String>[];
    for (var i = 0; i < 6; i++) {
      final cover = '${tmpDir.path}/book_$i.png';
      File(cover).writeAsBytesSync(_tinyPng);
      bookCovers.add(cover);
    }
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      for (var i = 0; i < 6; i++)
        _book('book-$i', folderId: folder.id, coverPath: bookCovers[i]),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();

    expect(vm.getFolderCoverCachePath(folder.id), cachePath);
    final images = _mountedImages(tester);
    expect(images, hasLength(1), reason: '缓存命中时只应加载 1 张合成图');
    expect(_imageProviderPathOrUrl(images.single.image), cachePath);
    for (final cover in bookCovers) {
      expect(
        _imageProviderPathOrUrl(images.single.image),
        isNot(cover),
        reason: '不应加载子书封',
      );
    }
    debugNetworkImageHttpClientProvider = null;
  });

  testWidgets('本地缓存缺失时临时显示网格并触发一次补生成，生成后切回单张合成图', (tester) async {
    final folder = _folder('folder-missing', name: '缺缓存夹');
    final cachePath = NovelFolderCoverCachePaths.folderCoverPath(folder.id)!;
    final bookCovers = <String>[];
    for (var i = 0; i < 6; i++) {
      final cover = '${tmpDir.path}/missing_book_$i.png';
      File(cover).writeAsBytesSync(_tinyPng);
      bookCovers.add(cover);
    }
    vm.folders.assignAll([folder]);
    vm.novels.assignAll([
      for (var i = 0; i < 6; i++)
        _book('missing-book-$i', folderId: folder.id, coverPath: bookCovers[i]),
    ]);
    final ensureCalls = <List<String>>[];
    final gate = Completer<void>();
    NovelFolderCoverCacheMixin.localCoverEnsurer = (folderIds) async {
      ensureCalls.add(List<String>.of(folderIds));
      await gate.future;
      File(cachePath)
        ..createSync(recursive: true)
        ..writeAsBytesSync(_tinyPng);
    };

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();
    // 缺失且补生成尚未完成时临时回退六宫格
    expect(_mountedImages(tester).length, 6);
    gate.complete();
    // 微任务完成补生成并刷新 epoch
    await tester.pump();
    await tester.pump();

    expect(ensureCalls, hasLength(1));
    expect(ensureCalls.single, <String>[folder.id]);
    final images = _mountedImages(tester);
    expect(images, hasLength(1), reason: '补生成完成后应只加载 1 张合成图');
    expect(_imageProviderPathOrUrl(images.single.image), cachePath);
    debugNetworkImageHttpClientProvider = null;
  });

  testWidgets('远程 cover_version 命中时只请求 1 次 /node/novel_folder_cover，不请求 6 张书封', (
    tester,
  ) async {
    const nodeId = 'node-a';
    const rawFolderId = 'folder-remote';
    const syntheticFolderId = 'remote-folder:$nodeId:$rawFolderId';
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: nodeId,
        name: '测试节点',
        apiBaseUrl: 'http://node.example.com',
        authCode: 'secret',
      ),
    );
    final folder = _folder(syntheticFolderId, name: '远程夹');
    vm.remoteFolderRows.assignAll(<String, Map<String, dynamic>>{
      syntheticFolderId: <String, dynamic>{
        'id': rawFolderId,
        'name': '远程夹',
        'cover_version': 987654321,
      },
    });
    vm.remoteNovelNodeId.assignAll(<String, String>{
      for (var i = 0; i < 6; i++) 'remote:$nodeId:b$i': nodeId,
    });
    vm.remoteNovels.assignAll([
      for (var i = 0; i < 6; i++)
        _book(
          'remote:$nodeId:b$i',
          folderId: rawFolderId,
          coverPath:
              'http://node.example.com/node/novel_cover?novel_id=b$i',
        ),
    ]);

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final images = _mountedImages(tester);
    expect(images, hasLength(1));
    final url = _imageProviderPathOrUrl(images.single.image);
    expect(url, isNotNull);
    expect(url, contains('/node/novel_folder_cover'));
    expect(url, contains('folder_id=$rawFolderId'));
    expect(url, contains('v=987654321'));
    expect(url, isNot(contains('/node/novel_cover')));
    expect(
      requests.where((uri) => uri.path == '/node/novel_cover'),
      isEmpty,
      reason: '合成图命中时不得逐本请求书封',
    );
    expect(
      requests.where((uri) => uri.path == '/node/novel_folder_cover'),
      hasLength(1),
      reason: '一张文件夹卡只请求一次合成图',
    );
    debugNetworkImageHttpClientProvider = null;
  });

  testWidgets('远程缓存缺失时批量触发一次补生成，写入版本后切回合成图', (tester) async {
    const nodeId = 'node-a';
    const rawFolderId = 'folder-remote-missing';
    const syntheticFolderId = 'remote-folder:$nodeId:$rawFolderId';
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: nodeId,
        name: '测试节点',
        apiBaseUrl: 'http://node.example.com',
      ),
    );
    final folder = _folder(syntheticFolderId, name: '远程缺缓存夹');
    vm.remoteFolderRows.assignAll(<String, Map<String, dynamic>>{
      syntheticFolderId: <String, dynamic>{
        'id': rawFolderId,
        'name': '远程缺缓存夹',
        'cover_version': null,
      },
    });
    vm.remoteNovelNodeId.assignAll(<String, String>{
      for (var i = 0; i < 6; i++) 'remote:$nodeId:m$i': nodeId,
    });
    vm.remoteNovels.assignAll([
      for (var i = 0; i < 6; i++)
        _book(
          'remote:$nodeId:m$i',
          folderId: rawFolderId,
          coverPath:
              'http://node.example.com/node/novel_cover?novel_id=m$i',
        ),
    ]);
    final ensureCalls = <List<String>>[];
    final gate = Completer<void>();
    NovelFolderCoverCacheMixin.remoteCoverEnsurer = (
      service,
      targetNodeId,
      folderIds,
    ) async {
      ensureCalls.add(List<String>.of(folderIds));
      await gate.future;
      return <String, dynamic>{rawFolderId: 123456789};
    };

    await pumpAppPage(tester, _wrapFolderCard(vm, folder));
    await tester.pump();
    // 缺失且补生成尚未完成时临时回退网格
    expect(_mountedImages(tester).length, 6);
    // 清空回退网格产生的请求记录，后续断言切回合成图后不再逐本请求书封
    requests.clear();
    gate.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(ensureCalls, hasLength(1));
    expect(ensureCalls.single, <String>[rawFolderId]);
    final images = _mountedImages(tester);
    expect(images, hasLength(1));
    final url = _imageProviderPathOrUrl(images.single.image);
    expect(url, contains('/node/novel_folder_cover'));
    expect(url, contains('folder_id=$rawFolderId'));
    expect(url, contains('v=123456789'));
    expect(
      requests.where((uri) => uri.path == '/node/novel_cover'),
      isEmpty,
    );
    expect(
      requests.where((uri) => uri.path == '/node/novel_folder_cover'),
      hasLength(1),
    );
    debugNetworkImageHttpClientProvider = null;
  });

  test('远程合成封面 URL 带授权摘要且规范化节点地址', () {
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://node.example.com/',
        authCode: 'secret',
      ),
    );
    final url = buildNodeNovelFolderCoverUrl(
      nodeService,
      nodeId: 'node-a',
      folderId: 'folder-x',
      cacheBuster: 42,
    );
    expect(url, isNotNull);
    final uri = Uri.parse(url!);
    expect(uri.path, '/node/novel_folder_cover');
    expect(uri.queryParameters['folder_id'], 'folder-x');
    expect(uri.queryParameters['v'], '42');
    expect(uri.queryParameters['sw_auth'], isNotEmpty);
  });
}
