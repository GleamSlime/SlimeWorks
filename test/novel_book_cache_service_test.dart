import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/utils/novel_book_cache_paths.dart';

const _pixelPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

NovelMetadata _book(
  String id,
  String filePath, {
  String title = '缓存测试书',
  String? author = '作者甲',
  double progress = 0.35,
  List<String> tags = const <String>['科幻', '冒险'],
  String? coverPath,
  NovelFormat format = NovelFormat.epub,
  BigInt? fileSize,
}) => NovelMetadata(
  id: id,
  title: title,
  author: author,
  filePath: filePath,
  format: format,
  fileSize: fileSize ?? BigInt.from(2048),
  modifiedAt: 1700000000,
  addedAt: 1690000000,
  progress: progress,
  lastReadAt: 1710000000,
  coverPath: coverPath,
  folderId: 'folder-1',
  customOrder: 2,
  isFavorite: true,
  tags: tags,
  notes: '备注',
);

void main() {
  late Directory tempDir;
  late Directory rootDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('slime_book_cache_test_');
    rootDir = Directory('${tempDir.path}/cache');
  });

  tearDown(() async {
    NovelCoverCacheService.instance.buildCoverUrlOverride = null;
    NovelCoverCacheService.instance.fetchCoverBytesOverride = null;
    NovelCoverCacheService.instance.nodeSettingsServiceOverride = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('缓存远程书籍会下载并保存封面文件', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pngBytes = base64Decode(_pixelPng.split(',').last);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(pngBytes);
      await request.response.close();
    });
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            File(savePath).writeAsStringSync('remote-cover-book');
          },
    );
    final novel = _book(
      'remote:node-a:raw-cover',
      '/remote/raw-cover.epub',
      coverPath: 'http://127.0.0.1:${server.port}/cover.png',
    );

    await service.cacheBook(novel);

    final entry = service.cachedBooks[novel.id]!;
    expect(entry.coverFilePath, isNotNull);
    final coverFile = File(entry.coverFilePath!);
    expect(await coverFile.exists(), isTrue);
    expect(await coverFile.readAsBytes(), pngBytes);
    expect(entry.novel.coverPath, entry.coverFilePath);
  });

  test('原始封面路径失效时会下载封面缓存服务解析出的远程封面', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pngBytes = base64Decode(_pixelPng.split(',').last);
    var coverRequests = 0;
    server.listen((request) async {
      coverRequests++;
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(pngBytes);
      await request.response.close();
    });
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            File(savePath).writeAsStringSync('remote-resolved-book');
          },
    );
    final novel = _book(
      'remote:node-a:raw-resolved-cover',
      '/remote/raw-resolved-cover.epub',
      // 模拟重新下载时旧缓存封面已被删除的失效本地路径
      coverPath: '${tempDir.path}/deleted-cover.jpg',
    );
    NovelCoverCacheService.instance.registerRemoteNovel(
      novelId: novel.id,
      nodeId: 'node-a',
      rawId: 'raw-resolved-cover',
      modifiedAt: novel.modifiedAt,
    );
    NovelCoverCacheService.instance.buildCoverUrlOverride =
        ({
          required nodeId,
          required novelId,
          width,
          cacheBuster,
          coverVersion,
        }) {
          return 'http://127.0.0.1:${server.port}/cover.png';
        };

    await service.cacheBook(novel);

    final entry = service.cachedBooks[novel.id]!;
    expect(coverRequests, greaterThan(0));
    expect(entry.coverFilePath, isNotNull);
    expect(await File(entry.coverFilePath!).readAsBytes(), pngBytes);
    expect(entry.novel.coverPath, entry.coverFilePath);
  });

  test('远程封面下载失败时按合成 ID 向节点拉取封面字节兜底', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pngBytes = base64Decode(_pixelPng.split(',').last);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(pngBytes);
      await request.response.close();
    });
    final nodeService = NodeSettingsService();
    nodeService.remoteNodes.add(
      NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:${server.port}',
      ),
    );
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      nodeSettingsService: nodeService,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            File(savePath).writeAsStringSync('remote-node-cover-book');
          },
    );
    final novel = _book(
      'remote:node-a:raw-node-cover',
      '/remote/raw-node-cover.epub',
      coverPath: '${tempDir.path}/missing-cover.jpg',
    );

    await service.cacheBook(novel);

    final entry = service.cachedBooks[novel.id]!;
    expect(entry.coverFilePath, isNotNull);
    expect(await File(entry.coverFilePath!).readAsBytes(), pngBytes);
    expect(entry.novel.coverPath, entry.coverFilePath);
  });

  test('缓存本地书籍会复制文件与封面元数据，并保留原始文件', () async {
    final source = File('${tempDir.path}/origin.epub');
    final bytes = List<int>.generate(2048, (i) => i % 251);
    await source.writeAsBytes(bytes);
    final novel = _book('local-1', source.path, coverPath: _pixelPng);
    final service = BookCacheService(rootDirOverride: rootDir.path);

    await service.cacheBook(novel);

    expect(service.isCached('local-1'), isTrue);
    expect(service.isDownloading('local-1'), isFalse);
    expect(service.totalBytes, 2048);
    final entry = service.cachedBooks['local-1']!;
    expect(entry.sizeBytes, 2048);
    expect(entry.cachedFilePath, contains(NovelBookCachePaths.cacheKeyFor('local-1')));
    expect(entry.cachedFilePath.endsWith('book.epub'), isTrue);
    expect(await File(entry.cachedFilePath).readAsBytes(), bytes);
    expect(entry.coverFilePath, isNotNull);
    expect(await File(entry.coverFilePath!).exists(), isTrue);
    expect(entry.novel.coverPath, entry.coverFilePath);
    expect(entry.novel.fileSize, BigInt.from(2048));
    expect(
      await File(
        '${rootDir.path}/${NovelBookCachePaths.cacheKeyFor('local-1')}/'
        '${NovelBookCachePaths.metadataFileName}',
      ).exists(),
      isTrue,
    );
    expect(await source.exists(), isTrue);
    expect(await source.readAsBytes(), bytes);
  });

  test('重新加载服务可从磁盘恢复索引与元数据', () async {
    final source = File('${tempDir.path}/persist.txt');
    await source.writeAsString('hello cache');
    final novel = _book(
      'persist-1',
      source.path,
      format: NovelFormat.txt,
      tags: const <String>['悬疑'],
      progress: 0.72,
    );
    await BookCacheService(rootDirOverride: rootDir.path).cacheBook(novel);

    final reloaded = BookCacheService(rootDirOverride: rootDir.path);
    await reloaded.ensureLoaded();

    expect(reloaded.isCached('persist-1'), isTrue);
    final entry = reloaded.cachedBooks['persist-1']!;
    expect(entry.novel.title, '缓存测试书');
    expect(entry.novel.author, '作者甲');
    expect(entry.novel.tags, <String>['悬疑']);
    expect(entry.novel.progress, 0.72);
    expect(entry.novel.isFavorite, isTrue);
    expect(entry.novel.folderId, 'folder-1');
    expect(entry.novel.customOrder, 2);
    expect(entry.novel.notes, '备注');
    expect(entry.sizeBytes, 'hello cache'.length);
  });

  test('释放缓存只删除缓存目录，不删除原始书籍', () async {
    final first = File('${tempDir.path}/first.epub');
    final second = File('${tempDir.path}/second.epub');
    await first.writeAsString('first-book');
    await second.writeAsString('second-book');
    final service = BookCacheService(rootDirOverride: rootDir.path);
    await service.cacheBook(_book('one', first.path));
    await service.cacheBook(_book('two', second.path));

    await service.removeMany(<String>['one', 'two', 'one']);

    expect(service.cachedBooks, isEmpty);
    expect(service.totalBytes, 0);
    expect(await first.exists(), isTrue);
    expect(await second.exists(), isTrue);
    expect(await rootDir.exists(), isTrue);
    expect(await rootDir.list().isEmpty, isTrue);
  });

  test('源文件缺失或远程下载失败时清理临时状态', () async {
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            throw StateError('模拟下载失败');
          },
    );
    await expectLater(
      service.cacheBook(_book('missing', '${tempDir.path}/nope.epub')),
      throwsA(isA<StateError>()),
    );
    expect(service.isDownloading('missing'), isFalse);
    expect(service.isCached('missing'), isFalse);

    await expectLater(
      service.cacheBook(
        _book('remote:node-a:raw-fail', '/remote/raw-fail.epub'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(service.isDownloading('remote:node-a:raw-fail'), isFalse);
    expect(service.isCached('remote:node-a:raw-fail'), isFalse);
    final leftovers = await rootDir
        .list()
        .where((entity) => entity is Directory)
        .toList();
    expect(leftovers, isEmpty);
  });

  test('远程书籍下载中暴露进度，完成后落盘并清理任务状态', () async {
    final started = Completer<void>();
    final finish = Completer<void>();
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            expect(nodeId, 'node-a');
            expect(novelId, 'raw-1');
            onProgress?.call(5, 10);
            started.complete();
            await finish.future;
            File(savePath).writeAsStringSync('remote-book');
            onProgress?.call(10, 10);
          },
    );
    final remoteNovel = _book(
      'remote:node-a:raw-1',
      '/remote/raw-1.epub',
      title: '远程书',
    );

    final future = service.cacheBook(remoteNovel);
    await started.future;

    expect(service.isDownloading(remoteNovel.id), isTrue);
    expect(service.taskOf(remoteNovel.id)?.progress, 0.5);
    expect(service.isCached(remoteNovel.id), isFalse);

    finish.complete();
    await future;

    expect(service.isDownloading(remoteNovel.id), isFalse);
    expect(service.isCached(remoteNovel.id), isTrue);
    expect(service.cachedBooks[remoteNovel.id]!.sizeBytes, 'remote-book'.length);
  });

  test('节点小说文件下载 URL 带 novel_id 与 sw_auth，未知节点返回 null', () {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = NodeSettingsService();
    service.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:17888',
        authCode: 'ABCD-1234',
      ),
    );

    final url = service.buildNodeNovelFileUrl(
      nodeId: 'node-a',
      novelId: 'raw-id:with:colon',
    );
    expect(url, isNotNull);
    final uri = Uri.parse(url!);
    expect(uri.path, '/node/novel_file');
    expect(uri.queryParameters['novel_id'], 'raw-id:with:colon');
    expect(
      uri.queryParameters['sw_auth'],
      sha256.convert(utf8.encode('ABCD-1234')).toString(),
    );
    expect(
      service.buildNodeNovelFileUrl(nodeId: 'ghost', novelId: 'x'),
      isNull,
    );
  });

  test('相同书籍并发下载复用同一任务', () async {
    final release = Completer<void>();
    var calls = 0;
    final service = BookCacheService(
      rootDirOverride: rootDir.path,
      remoteFileDownloader:
          ({
            required nodeId,
            required novelId,
            required savePath,
            onProgress,
          }) async {
            calls++;
            await release.future;
            File(savePath).writeAsStringSync('shared');
          },
    );
    final novel = _book('remote:node-a:raw-dup', '/remote/dup.epub');
    final first = service.cacheBook(novel);
    final second = service.cacheBook(novel);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(calls, 1);
    release.complete();
    await Future.wait(<Future<void>>[first, second]);
    expect(service.isCached(novel.id), isTrue);
  });
}
