import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart'
    show NovelMetadata, NovelFormat;

NovelMetadata _novel({
  required String id,
  String? coverPath,
  int modifiedAt = 0,
}) {
  return NovelMetadata(
    id: id,
    title: id,
    filePath: '/lib/$id.txt',
    format: NovelFormat.txt,
    fileSize: BigInt.zero,
    modifiedAt: modifiedAt,
    addedAt: 0,
    progress: 0,
    coverPath: coverPath,
    isFavorite: false,
    tags: const <String>[],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final service = NovelCoverCacheService.instance;
  final disk = NovelCoverDiskCache.instance;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sw_novel_cover_cache_dart_');
    NovelFolderCoverCachePaths.appDataDirOverride = tempDir.path;
    service.nodeSettingsServiceOverride = null;
    service.buildCoverUrlOverride = null;
    service.fetchCoverBytesOverride = null;
    disk.maxBytes = kNovelCoverRemoteCacheMaxBytes;
    disk.ttl = kNovelCoverCacheTtl;
    disk.clearAll();
    service.clearAll();
  });

  tearDown(() async {
    await service.debugWaitForIdle();
    service.nodeSettingsServiceOverride = null;
    service.buildCoverUrlOverride = null;
    service.fetchCoverBytesOverride = null;
    disk.maxBytes = kNovelCoverRemoteCacheMaxBytes;
    disk.ttl = kNovelCoverCacheTtl;
    disk.clearAll();
    service.clearAll();
    NovelFolderCoverCachePaths.appDataDirOverride = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('远程/本地缓存路径 key：节点哈希隔离、作者/版本/宽度固定、拒绝路径穿越', () {
    final nodeDir = NovelCoverCachePaths.remoteNodeDir('node-a');
    final hash = NovelCoverCachePaths.nodeIdHash('node-a');
    expect(hash, hasLength(32));
    expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(hash), isTrue);
    expect(nodeDir, endsWith('novel_covers/.SlimeWorks/remote/$hash'));

    final path = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: 'raw-id:with:colon',
      coverVersion: '1700000000000000000-12345',
      width: kNovelCoverListWidth,
    )!;
    final token = NovelCoverCachePaths.safeCacheToken('raw-id:with:colon');
    expect(
      path,
      endsWith(
        '${Platform.pathSeparator}remote${Platform.pathSeparator}$hash'
        '${Platform.pathSeparator}${token}_1700000000000000000-12345_w240.jpg',
      ),
    );
    expect(path.startsWith('${NovelCoverCachePaths.remoteRootDir()}${Platform.pathSeparator}'), isTrue);

    // 版本缺失时回退 modified_at（旧节点）
    final fallback = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: 'r1',
      modifiedAt: 42,
      width: kNovelCoverDetailWidth,
    )!;
    expect(fallback, endsWith('r1_m42_w480.jpg'));

    // 路径穿越字符被转义，不能逃出节点目录
    final evil = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: '../../etc/passwd',
      coverVersion: '../x',
      width: 240,
    )!;
    expect(evil, isNot(contains('/etc/passwd')));
    expect(evil.split(Platform.pathSeparator).any((s) => s.contains('..')), isFalse);
    expect(
      evil.startsWith('${NovelCoverCachePaths.remoteNodeDir('node-a')}${Platform.pathSeparator}'),
      isTrue,
    );
    expect(
      NovelCoverCachePaths.remoteThumbPath(
        nodeId: 'node-a',
        rawId: '',
        width: 240,
      ),
      isNull,
    );
    expect(
      NovelCoverCachePaths.remoteThumbPath(
        nodeId: 'node-a',
        rawId: 'r1',
        width: 0,
      ),
      isNull,
    );

    // 本地缩略图路径与 Rust 约定一致：分片 + novel_id_sourceVersion_w<width>.jpg
    final local = NovelCoverCachePaths.localThumbPath(
      novelId: 'novel_a',
      sourceVersion: '123-456',
      width: 240,
      appDataDir: tempDir.path,
    );
    expect(local, isNotNull);
    final shard = NovelCoverCachePaths.fnv1aShard('novel_a');
    expect(shard, hasLength(2));
    expect(
      local,
      endsWith(['novel_covers', '.SlimeWorks', shard, 'novel_a_123-456_w240.jpg'].join(Platform.pathSeparator)),
    );
    expect(
      NovelCoverCachePaths.localThumbPath(
        novelId: '../evil',
        sourceVersion: '1-2',
        width: 240,
        appDataDir: tempDir.path,
      ),
      isNull,
    );
    // 宽度夹紧到统一上限 1024
    final clamped = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: 'r1',
      coverVersion: 'v1',
      width: 99999,
    )!;
    expect(clamped, endsWith('_w$kNovelCoverMaxWidth.jpg'));
  });

  test('远程磁盘缓存：原子替换、按书清理、节点隔离、容量 LRU/TTL 清理', () async {
    final first = Uint8List.fromList(List<int>.generate(64, (i) => i));
    expect(
      await disk.write(
        nodeId: 'node-a',
        rawId: 'book-1',
        coverVersion: 'v1',
        width: 240,
        bytes: first,
      ),
      isTrue,
    );
    final cached = disk.lookup(
      nodeId: 'node-a',
      rawId: 'book-1',
      coverVersion: 'v1',
      width: 240,
    );
    expect(cached, isNotNull);
    expect(File(cached!).readAsBytesSync(), first);

    // 原子替换：同 key 写新字节后读取到新内容，且不残留 .tmp
    final second = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
    expect(
      await disk.write(
        nodeId: 'node-a',
        rawId: 'book-1',
        coverVersion: 'v1',
        width: 240,
        bytes: second,
      ),
      isTrue,
    );
    expect(File(cached).readAsBytesSync(), second);
    final nodeDir = Directory(NovelCoverCachePaths.remoteNodeDir('node-a'));
    expect(
      nodeDir.listSync().where((e) => e.path.endsWith('.tmp')),
      isEmpty,
    );

    // 另一版本/宽度也写入，删除某本书只清它自己的所有版本
    await disk.write(
      nodeId: 'node-a',
      rawId: 'book-1',
      coverVersion: 'v2',
      width: 480,
      bytes: second,
    );
    await disk.write(
      nodeId: 'node-a',
      rawId: 'book-2',
      coverVersion: 'v1',
      width: 240,
      bytes: second,
    );
    final otherPath = disk.lookup(
      nodeId: 'node-a',
      rawId: 'book-2',
      coverVersion: 'v1',
      width: 240,
    )!;
    final removed = disk.removeNovelCache(nodeId: 'node-a', rawId: 'book-1');
    expect(removed, hasLength(2));
    expect(
      disk.lookup(nodeId: 'node-a', rawId: 'book-1', coverVersion: 'v1', width: 240),
      isNull,
    );
    expect(File(otherPath).existsSync(), isTrue);

    // 节点隔离：切到 node-b 后清理 node-a 目录
    disk.retainNodeCache('node-b');
    expect(Directory(NovelCoverCachePaths.remoteNodeDir('node-a')).existsSync(), isFalse);
    expect(Directory(NovelCoverCachePaths.remoteNodeDir('node-b')).existsSync(), isFalse);

    // 容量 + LRU：写 3 个 100 字节文件，touch 第 1 个后淘汰最久未访问的
    final bytes100 = Uint8List(100);
    for (final id in ['a', 'b', 'c']) {
      await disk.write(
        nodeId: 'node-b',
        rawId: id,
        coverVersion: 'v1',
        width: 240,
        bytes: bytes100,
      );
    }
    final aPath = disk.lookup(nodeId: 'node-b', rawId: 'a', coverVersion: 'v1', width: 240)!;
    final bPath = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-b',
      rawId: 'b',
      coverVersion: 'v1',
      width: 240,
    )!;
    final cPath = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-b',
      rawId: 'c',
      coverVersion: 'v1',
      width: 240,
    )!;
    final pruned = await disk.prune(maxBytesOverride: 150);
    expect(pruned, 2);
    expect(File(aPath).existsSync(), isTrue, reason: '最近访问过的条目应保留');
    expect(File(bPath).existsSync(), isFalse);
    expect(File(cPath).existsSync(), isFalse);

    // TTL：全部过期清理
    final removedByTtl = await disk.prune(
      maxBytesOverride: 10000,
      ttlOverride: Duration.zero,
    );
    expect(removedByTtl, 1);
    expect(File(aPath).existsSync(), isFalse);
  });

  test('远程磁盘缓存拒绝符号链接目标写入', () async {
    final dir = Directory(NovelCoverCachePaths.remoteNodeDir('node-a'))
      ..createSync(recursive: true);
    final target = File('${dir.path}/book-1_v1_w240.jpg');
    final outside = File('${tempDir.path}/outside.bin')..writeAsBytesSync([9, 9, 9]);
    Link(target.path).createSync(outside.path);
    final ok = await disk.write(
      nodeId: 'node-a',
      rawId: 'book-1',
      coverVersion: 'v1',
      width: 240,
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    expect(ok, isFalse);
    expect(outside.readAsBytesSync(), [9, 9, 9]);
  });

  test('远程封面解析：先回退网络 URL（宽度/版本），落盘后切本地文件，失败保持回退', () async {
    final urls = <String>[];
    final requests = <Map<String, Object?>>[];
    var shouldFail = false;
    final payload = Uint8List.fromList(List<int>.generate(20, (i) => i + 1));
    service.buildCoverUrlOverride = ({
      required String nodeId,
      required String novelId,
      int? width,
      int? cacheBuster,
      String? coverVersion,
    }) {
      final query = <String, String>{
        'novel_id': novelId,
        if (width != null) 'width': '$width',
        'v': (coverVersion != null && coverVersion.trim().isNotEmpty)
            ? coverVersion
            : '$cacheBuster',
      };
      final url = Uri.parse('http://node.example.com/node/novel_cover')
          .replace(queryParameters: query)
          .toString();
      urls.add(url);
      return url;
    };
    service.fetchCoverBytesOverride = ({
      required String nodeId,
      required String novelId,
      required int width,
      String? coverVersion,
      int? cacheBuster,
    }) async {
      requests.add(<String, Object?>{
        'nodeId': nodeId,
        'novelId': novelId,
        'width': width,
        'coverVersion': coverVersion,
        'cacheBuster': cacheBuster,
      });
      if (shouldFail) throw StateError('网络失败');
      return payload;
    };

    final novel = _novel(
      id: 'remote:node-a:raw-1',
      coverPath: 'http://node.example.com/node/novel_cover?novel_id=raw-1&width=240',
      modifiedAt: 42,
    );
    service.registerRemoteNovel(
      novelId: novel.id,
      nodeId: 'node-a',
      rawId: 'raw-1',
      coverVersion: '100-200',
      modifiedAt: 42,
    );
    final beforeRevision = service.revision.value;

    // 首次解析：磁盘未命中 → 返回按档位拼好的 URL 并触发异步落盘
    final first = service.resolveCoverSource(novel, kNovelCoverListWidth);
    expect(first, isNotNull);
    expect(first, startsWith('http://node.example.com/node/novel_cover?'));
    expect(first, contains('width=240'));
    expect(first, contains('v=100-200'));

    await service.debugWaitForIdle();
    expect(requests, hasLength(1));
    expect(requests.single['width'], kNovelCoverListWidth);
    expect(requests.single['coverVersion'], '100-200');
    expect(service.revision.value, greaterThan(beforeRevision));

    // 落盘后命中本地文件，展示不再请求网络
    final local = service.resolveCoverSource(novel, kNovelCoverListWidth);
    expect(local, isNotNull);
    expect(local!.startsWith('http'), isFalse);
    expect(File(local).existsSync(), isTrue);
    expect(File(local).readAsBytesSync(), payload);
    expect(requests, hasLength(1));

    // 详情 480 档位：独立缓存 key，URL width=480
    final detail = service.resolveCoverSource(novel, kNovelCoverDetailWidth);
    expect(detail, contains('width=480'));
    expect(detail, contains('v=100-200'));
    await service.debugWaitForIdle();
    expect(requests, hasLength(2));
    expect(requests.last['width'], kNovelCoverDetailWidth);

    // 旧节点无 cover_version：URL v 回退 modified_at，缓存 key 使用 m42
    final legacy = _novel(
      id: 'remote:node-a:legacy-1',
      coverPath: 'http://node.example.com/node/novel_cover?novel_id=legacy-1',
      modifiedAt: 42,
    );
    service.registerRemoteNovel(
      novelId: legacy.id,
      nodeId: 'node-a',
      rawId: 'legacy-1',
      coverVersion: null,
      modifiedAt: 42,
    );
    final legacyUrl = service.resolveCoverSource(legacy, kNovelCoverListWidth);
    expect(legacyUrl, contains('v=42'));
    await service.debugWaitForIdle();
    expect(requests.last['coverVersion'], isNull);
    expect(requests.last['cacheBuster'], 42);
    final legacyPath = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: 'legacy-1',
      modifiedAt: 42,
      width: 240,
    )!;
    expect(File(legacyPath).existsSync(), isTrue);

    // 下载失败：保持网络 URL 回退，不落盘
    shouldFail = true;
    final broken = _novel(
      id: 'remote:node-a:broken',
      coverPath: 'http://node.example.com/node/novel_cover?novel_id=broken',
      modifiedAt: 7,
    );
    service.registerRemoteNovel(
      novelId: broken.id,
      nodeId: 'node-a',
      rawId: 'broken',
      coverVersion: 'v9',
      modifiedAt: 7,
    );
    final fallbackUrl = service.resolveCoverSource(broken, kNovelCoverListWidth);
    expect(fallbackUrl, contains('novel_cover'));
    expect(fallbackUrl, contains('width=240'));
    await service.debugWaitForIdle();
    final brokenPath = NovelCoverCachePaths.remoteThumbPath(
      nodeId: 'node-a',
      rawId: 'broken',
      coverVersion: 'v9',
      width: 240,
    )!;
    expect(File(brokenPath).existsSync(), isFalse);
    // 失败冷却期内不重复下载，继续回退网络 URL
    final retryUrl = service.resolveCoverSource(broken, kNovelCoverListWidth);
    expect(retryUrl, anyOf(contains('http://'), contains('https://')));
    await service.debugWaitForIdle();
    expect(
      requests.where((r) => r['novelId'] == 'broken'),
      hasLength(1),
    );
    expect(urls, isNotEmpty);
  });

  test('本地封面缺失缩略图时回退源封面（不等 Rust，不抛异常）', () async {
    final cover = File('${tempDir.path}/local_cover.png')
      ..writeAsBytesSync([1, 2, 3, 4]);
    final novel = _novel(id: 'local-1', coverPath: cover.path);
    final source = service.resolveCoverSource(novel, kNovelCoverListWidth);
    expect(source, cover.path);
    await service.debugWaitForIdle();
    // 无封面返回 null
    expect(service.resolveCoverSource(_novel(id: 'no-cover'), 240), isNull);
  });

  test('换封面只驱逐受影响的 ImageProvider（含 ResizeImage 实际 key）', () async {
    final first = File('${tempDir.path}/first.jpg')..writeAsBytesSync([1, 2, 3]);
    final second = File('${tempDir.path}/second.jpg')..writeAsBytesSync([4, 5, 6]);
    final affected = ResizeImage.resizeIfNeeded(240, null, FileImage(first));
    final untouched = ResizeImage.resizeIfNeeded(240, null, FileImage(second));
    // Image.file(cacheWidth:) 实际写入 ImageCache 的是 obtainKey 生成的
    // ResizeImageKey（不是 ResizeImage 本身），测试按真实 key 放入缓存。
    final affectedKey = await affected.obtainKey(ImageConfiguration.empty);
    final untouchedKey = await untouched.obtainKey(ImageConfiguration.empty);
    final cache = PaintingBinding.instance.imageCache;
    final completer1 = Completer<ImageInfo>();
    final completer2 = Completer<ImageInfo>();
    cache.putIfAbsent(
      affectedKey,
      () => OneFrameImageStreamCompleter(completer1.future),
    );
    cache.putIfAbsent(
      untouchedKey,
      () => OneFrameImageStreamCompleter(completer2.future),
    );
    expect(cache.containsKey(affectedKey), isTrue);
    expect(cache.containsKey(untouchedKey), isTrue);

    await service.invalidateLocalNovel('local-1', oldCoverPath: first.path);

    expect(cache.containsKey(affectedKey), isFalse, reason: '受影响封面的 ResizeImage 实际 key 必须被驱逐');
    expect(cache.containsKey(untouchedKey), isTrue, reason: '不能全量清空 imageCache 误伤其它封面');
    // 清理测试残留 pending 条目
    cache.clear();
  });
}
