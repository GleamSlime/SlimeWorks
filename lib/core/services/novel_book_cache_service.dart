import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/utils/novel_book_cache_paths.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';

/// 本地缓存不可用异常：文案直接面向用户，区分缺失、为空或损坏。
class BookCacheException implements Exception {
  const BookCacheException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 单本已缓存书籍的持久化索引信息。
class CachedBook {
  const CachedBook({
    required this.novel,
    required this.cachedFilePath,
    required this.cachedAt,
    required this.sizeBytes,
    this.coverFilePath,
  });

  /// 展示用元数据：fileSize 与 coverPath 已指向实际缓存内容。
  final NovelMetadata novel;

  /// 缓存目录内的书籍文件绝对路径。
  final String cachedFilePath;

  /// 已缓存的封面文件绝对路径（无封面时为 null）。
  final String? coverFilePath;

  final DateTime cachedAt;

  /// 缓存书籍文件大小（字节），用于列表单本/总大小展示。
  final int sizeBytes;

  String get novelId => novel.id;
}

/// 下载任务状态：仅存在下载中的任务，值为 null 表示总大小未知。
class BookCacheDownloadTask {
  const BookCacheDownloadTask({required this.progress});

  final double? progress;
}

/// 远程书籍文件下载回调，便于测试注入不依赖真实节点的实现。
typedef NovelRemoteFileDownloader =
    Future<void> Function({
      required String nodeId,
      required String novelId,
      required String savePath,
      void Function(int received, int total)? onProgress,
    });

/// 书库书籍缓存服务：把书籍文件（及必要封面/元数据）缓存到本地应用数据目录。
///
/// 只复制/下载，不删除原始文件；删除缓存只释放缓存目录，详情页与缓存列表通过
/// 同一组 Rx 状态保持同步。
class BookCacheService {
  BookCacheService({
    String? rootDirOverride,
    NodeSettingsService? nodeSettingsService,
    NovelRemoteFileDownloader? remoteFileDownloader,
  }) : _rootDirOverride = rootDirOverride,
       _nodeSettingsService = nodeSettingsService,
       _remoteFileDownloader = remoteFileDownloader;

  /// 未在 GetIt 注册时的兜底单例，保证旧测试与孤立页面也能工作。
  static final BookCacheService fallback = BookCacheService();

  final String? _rootDirOverride;
  NodeSettingsService? _nodeSettingsService;
  final NovelRemoteFileDownloader? _remoteFileDownloader;

  final RxMap<String, CachedBook> cachedBooks = <String, CachedBook>{}.obs;
  final RxMap<String, BookCacheDownloadTask> downloadTasks =
      <String, BookCacheDownloadTask>{}.obs;

  final Map<String, Future<void>> _inFlight = <String, Future<void>>{};
  final Map<String, double?> _lastNotifiedProgress = <String, double?>{};
  bool _loaded = false;

  String get rootDir =>
      _rootDirOverride ?? NovelBookCachePaths.downloadsRootDir();

  bool isCached(String novelId) => cachedBooks.containsKey(novelId);

  bool isDownloading(String novelId) => downloadTasks.containsKey(novelId);

  BookCacheDownloadTask? taskOf(String novelId) => downloadTasks[novelId];

  /// 所有缓存文件大小之和（字节）。
  int get totalBytes {
    var total = 0;
    for (final entry in cachedBooks.values) {
      total += entry.sizeBytes;
    }
    return total;
  }

  /// 按缓存时间倒序的列表，供「已缓存书籍」页面展示。
  List<CachedBook> get cachedList {
    final list = cachedBooks.values.toList(growable: false);
    list.sort((a, b) => b.cachedAt.compareTo(a.cachedAt));
    return list;
  }

  /// 首次访问时扫描磁盘索引；索引很小，同步扫描一次避免 UI 首次打开等 IO。
  Future<void> ensureLoaded() {
    if (!_loaded) {
      _loadFromDiskSync();
      _loaded = true;
    }
    return Future<void>.value();
  }

  /// 校验缓存文件存在、非空且大小与索引一致。
  Future<void> validateUsable(CachedBook book) async {
    final file = File(book.cachedFilePath);
    if (!file.existsSync()) {
      throw const BookCacheException('本地缓存文件缺失，请重新下载');
    }
    final length = file.lengthSync();
    if (length <= 0) {
      throw const BookCacheException('本地缓存文件为空或已损坏，请重新下载');
    }
    if (book.sizeBytes > 0 && length != book.sizeBytes) {
      throw const BookCacheException('本地缓存文件已损坏（大小不一致），请重新下载');
    }
  }

  /// 生成指向本地缓存文件与封面的元数据副本，供离线打开详情与阅读器。
  NovelMetadata localMetadataFor(CachedBook book) => _copyNovel(
    book.novel,
    fileSize: BigInt.from(book.sizeBytes),
    coverPath: book.coverFilePath ?? book.novel.coverPath,
    filePath: book.cachedFilePath,
  );

  /// 阅读本地缓存后回写进度与最后阅读时间到内存索引和 metadata.json。
  Future<void> updateCachedProgress(
    String novelId,
    double progress, {
    DateTime? lastReadAt,
  }) async {
    final entry = cachedBooks[novelId];
    if (entry == null) return;
    final normalized = progress.clamp(0.0, 1.0).toDouble();
    final readAt = lastReadAt ?? DateTime.now();
    final readSeconds = readAt.millisecondsSinceEpoch ~/ 1000;
    final updatedNovel = _copyNovel(
      entry.novel,
      fileSize: BigInt.from(entry.sizeBytes),
      coverPath: entry.coverFilePath ?? entry.novel.coverPath,
      progress: normalized,
      lastReadAt: readSeconds,
    );
    cachedBooks[novelId] = CachedBook(
      novel: updatedNovel,
      cachedFilePath: entry.cachedFilePath,
      coverFilePath: entry.coverFilePath,
      cachedAt: entry.cachedAt,
      sizeBytes: entry.sizeBytes,
    );
    final dir = Directory(p.dirname(entry.cachedFilePath));
    final metaFile = File(
      p.join(dir.path, NovelBookCachePaths.metadataFileName),
    );
    try {
      if (!await metaFile.exists()) return;
      final decoded = jsonDecode(await metaFile.readAsString());
      if (decoded is! Map) return;
      final meta = Map<String, dynamic>.from(decoded);
      final novelRaw = meta['novel'];
      if (novelRaw is! Map) return;
      final novelJson = Map<String, dynamic>.from(novelRaw);
      novelJson['progress'] = normalized;
      novelJson['last_read_at'] = readSeconds;
      meta['novel'] = novelJson;
      await metaFile.writeAsString(jsonEncode(meta), flush: true);
    } catch (_) {
      // 写回失败不影响阅读，内存进度已更新。
    }
  }

  /// 强制重新扫描缓存目录（下拉刷新或外部清理后使用）。
  Future<void> reload() async {
    _loaded = false;
    cachedBooks.clear();
    await ensureLoaded();
  }

  void _loadFromDiskSync() {
    try {
      final root = Directory(rootDir);
      if (!root.existsSync()) return;
      for (final entity in root.listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        if (p.basename(entity.path).startsWith('.')) continue;
        final record = _readRecordSync(entity);
        if (record != null) {
          cachedBooks[record.novelId] = record;
        }
      }
    } catch (_) {
      // 目录不可读时保留已加载条目，避免影响书库其他功能。
    }
  }

  CachedBook? _readRecordSync(Directory dir) {
    try {
      final metaFile = File(
        p.join(dir.path, NovelBookCachePaths.metadataFileName),
      );
      if (!metaFile.existsSync()) return null;
      final decoded = jsonDecode(metaFile.readAsStringSync());
      if (decoded is! Map) return null;
      final meta = Map<String, dynamic>.from(decoded);
      final novelRaw = meta['novel'];
      if (novelRaw is! Map) return null;
      final novel = _novelFromJson(Map<String, dynamic>.from(novelRaw));
      if (novel == null) return null;
      final cachedFileName = (meta['cached_file'] ?? '').toString();
      if (cachedFileName.isEmpty || cachedFileName.contains('/') ||
          cachedFileName.contains('\\')) {
        return null;
      }
      final cachedFile = File(p.join(dir.path, cachedFileName));
      if (!cachedFile.existsSync()) return null;
      final size = cachedFile.lengthSync();
      final coverFileName = (meta['cover_file'] ?? '').toString();
      String? coverFilePath;
      if (coverFileName.isNotEmpty &&
          !coverFileName.contains('/') &&
          !coverFileName.contains('\\')) {
        final coverFile = File(p.join(dir.path, coverFileName));
        if (coverFile.existsSync()) {
          coverFilePath = coverFile.path;
        }
      }
      final cachedAtMillis =
          int.tryParse((meta['cached_at'] ?? '0').toString()) ?? 0;
      final displayNovel = _copyNovel(
        novel,
        fileSize: BigInt.from(size),
        coverPath: coverFilePath ?? novel.coverPath,
      );
      return CachedBook(
        novel: displayNovel,
        cachedFilePath: cachedFile.path,
        coverFilePath: coverFilePath,
        cachedAt: DateTime.fromMillisecondsSinceEpoch(cachedAtMillis),
        sizeBytes: size,
      );
    } catch (_) {
      return null;
    }
  }

  /// 缓存一本书：本地书复制原文件，远程书经节点下载，完成后原子落盘索引。
  Future<void> cacheBook(NovelMetadata novel) async {
    await ensureLoaded();
    if (cachedBooks.containsKey(novel.id)) return;
    final existing = _inFlight[novel.id];
    if (existing != null) return existing;
    final future = _performCache(novel);
    _inFlight[novel.id] = future;
    try {
      await future;
    } finally {
      _inFlight.remove(novel.id);
    }
  }

  Future<void> _performCache(NovelMetadata novel) async {
    final id = novel.id;
    final root = Directory(rootDir);
    await root.create(recursive: true);
    final key = NovelBookCachePaths.cacheKeyFor(id);
    final finalDir = Directory(p.join(root.path, key));
    final tempDir = Directory(
      p.join(
        root.path,
        '.tmp-$key-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await tempDir.create(recursive: true);
    downloadTasks[id] = const BookCacheDownloadTask(progress: 0);
    _lastNotifiedProgress[id] = 0;
    try {
      final ext = NovelBookCachePaths.safeExtension(
        novel.filePath,
        novel.format.name,
      );
      final cachedFileName = 'book.$ext';
      final target = File(p.join(tempDir.path, cachedFileName));
      final remote = parseRemoteNovelId(id);
      if (remote != null) {
        await _downloadRemoteFile(
          novelId: id,
          nodeId: remote.nodeId,
          rawId: remote.rawId,
          savePath: target.path,
        );
      } else {
        await _copyLocalFile(
          novelId: id,
          sourcePath: novel.filePath,
          targetPath: target.path,
        );
      }
      if (!await target.exists()) {
        throw StateError('缓存书籍文件失败');
      }
      final size = await target.length();
      final coverFileName = await _cacheCover(novel, tempDir);
      final cachedNovel = _copyNovel(
        novel,
        fileSize: BigInt.from(size),
        coverPath: null,
      );
      final meta = <String, dynamic>{
        'version': 1,
        'cached_at': DateTime.now().millisecondsSinceEpoch,
        'cached_file': cachedFileName,
        'cover_file': ?coverFileName,
        'novel': _novelToJson(novel),
      };
      await File(
        p.join(tempDir.path, NovelBookCachePaths.metadataFileName),
      ).writeAsString(jsonEncode(meta), flush: true);
      if (await finalDir.exists()) {
        await finalDir.delete(recursive: true);
      }
      await tempDir.rename(finalDir.path);
      String? coverFilePath;
      if (coverFileName != null) {
        coverFilePath = p.join(finalDir.path, coverFileName);
      }
      final displayNovel = _copyNovel(
        cachedNovel,
        fileSize: BigInt.from(size),
        coverPath: coverFilePath ?? novel.coverPath,
      );
      cachedBooks[id] = CachedBook(
        novel: displayNovel,
        cachedFilePath: p.join(finalDir.path, cachedFileName),
        coverFilePath: coverFilePath,
        cachedAt: DateTime.now(),
        sizeBytes: size,
      );
    } finally {
      downloadTasks.remove(id);
      _lastNotifiedProgress.remove(id);
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<void> _copyLocalFile({
    required String novelId,
    required String sourcePath,
    required String targetPath,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw StateError('原始书籍文件不存在');
    }
    final total = await source.length();
    final target = File(targetPath);
    final sink = await target.open(mode: FileMode.write);
    var received = 0;
    try {
      await for (final chunk in source.openRead()) {
        await sink.writeFrom(chunk);
        received += chunk.length;
        _setProgress(
          novelId,
          total > 0 ? (received / total).clamp(0.0, 1.0) : null,
        );
      }
    } finally {
      await sink.close();
    }
    _setProgress(novelId, 1);
  }

  Future<void> _downloadRemoteFile({
    required String novelId,
    required String nodeId,
    required String rawId,
    required String savePath,
  }) async {
    final downloader = _remoteFileDownloader;
    if (downloader != null) {
      await downloader(
        nodeId: nodeId,
        novelId: rawId,
        savePath: savePath,
        onProgress: (received, total) {
          _setProgress(
            novelId,
            total > 0 ? (received / total).clamp(0.0, 1.0) : null,
          );
        },
      );
      _setProgress(novelId, 1);
      return;
    }
    final nodeService = _resolveNodeService();
    if (nodeService == null) {
      throw StateError('节点服务未初始化');
    }
    await nodeService.downloadNodeNovelFileTo(
      nodeId: nodeId,
      novelId: rawId,
      savePath: savePath,
      onProgress: (received, total) {
        _setProgress(
          novelId,
          total > 0 ? (received / total).clamp(0.0, 1.0) : null,
        );
      },
    );
    _setProgress(novelId, 1);
  }

  NodeSettingsService? _resolveNodeService() {
    final injected = _nodeSettingsService;
    if (injected != null) return injected;
    if (GetIt.instance.isRegistered<NodeSettingsService>()) {
      _nodeSettingsService = GetIt.instance<NodeSettingsService>();
      return _nodeSettingsService;
    }
    return null;
  }

  void _setProgress(String novelId, double? progress) {
    if (!downloadTasks.containsKey(novelId)) return;
    final normalized = progress?.clamp(0.0, 1.0).toDouble();
    final last = _lastNotifiedProgress[novelId];
    if (last != null && normalized != null) {
      if ((normalized - last).abs() < 0.01 && normalized < 1.0) return;
    }
    if (last == normalized && _lastNotifiedProgress.containsKey(novelId)) {
      return;
    }
    _lastNotifiedProgress[novelId] = normalized;
    downloadTasks[novelId] = BookCacheDownloadTask(progress: normalized);
  }

  /// 缓存封面：本地复制、data URI 或远程 URL 下载。
  ///
  /// 原始来源失败时按三级兜底：
  /// 1. 封面缓存服务解析出的来源（本地落盘文件 / data URI / 节点按需 URL）；
  /// 2. 远程书直接向节点按需拉取封面字节（修复重新下载后旧封面路径已失效）；
  /// 3. 均失败返回 null，由调用方回退原封面路径或占位。
  Future<String?> _cacheCover(NovelMetadata novel, Directory tempDir) async {
    final raw = (novel.coverPath ?? '').trim();
    // 元数据明确无封面时不额外请求节点，保持已缓存详情零节点请求契约。
    if (raw.isEmpty) return null;
    final primary = await _cacheCoverFromRaw(raw, tempDir);
    if (primary != null) return primary;
    try {
      final resolved = NovelCoverCacheService.instance.resolveCoverSource(
        novel,
        kNovelCoverDetailWidth,
      );
      if (resolved != null && resolved != raw) {
        if (resolved.startsWith('data:image') ||
            resolved.startsWith('http://') ||
            resolved.startsWith('https://')) {
          final downloaded = await _cacheCoverFromRaw(resolved, tempDir);
          if (downloaded != null) return downloaded;
        } else {
          final source = File(resolved);
          if (await source.exists()) {
            final stat = await source.stat();
            if (stat.size > 0 && stat.size <= 20 * 1024 * 1024) {
              final ext = _safeImageExt(
                p.extension(resolved).replaceFirst('.', ''),
              );
              final name = 'cover.$ext';
              await source.copy(p.join(tempDir.path, name));
              return name;
            }
          }
        }
      }
    } catch (_) {
      // 继续尝试远程节点兜底
    }
    return _cacheCoverFromNode(novel, tempDir);
  }

  /// 远程书籍封面兜底：按合成 ID 直接请求节点按需封面接口并写入缓存目录。
  Future<String?> _cacheCoverFromNode(
    NovelMetadata novel,
    Directory tempDir,
  ) async {
    final remote = parseRemoteNovelId(novel.id);
    if (remote == null) return null;
    final nodeService = _resolveNodeService();
    if (nodeService == null) return null;
    try {
      final bytes = await nodeService.fetchNodeNovelCoverBytes(
        nodeId: remote.nodeId,
        novelId: remote.rawId,
        width: kNovelCoverDetailWidth,
        cacheBuster: novel.modifiedAt > 0 ? novel.modifiedAt.toInt() : null,
      );
      if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) return null;
      final name = 'cover.${_sniffImageExt(bytes)}';
      await File(p.join(tempDir.path, name)).writeAsBytes(bytes, flush: true);
      return name;
    } catch (_) {
      return null;
    }
  }

  /// 按文件头魔数识别图片扩展名，节点未返回 content-type 时也能正确落盘。
  String _sniffImageExt(List<int> bytes) {
    if (bytes.length >= 4) {
      if (bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        return 'png';
      }
      if (bytes[0] == 0xFF && bytes[1] == 0xD8) return 'jpg';
      if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
        return 'gif';
      }
      if (bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46) {
        return 'webp';
      }
      if (bytes[0] == 0x42 && bytes[1] == 0x4D) return 'bmp';
    }
    return 'jpg';
  }

  Future<String?> _cacheCoverFromRaw(String raw, Directory tempDir) async {
    try {
      if (raw.startsWith('data:image')) {
        final comma = raw.indexOf(',');
        if (comma <= 0) return null;
        final header = raw.substring(5, comma);
        final ext = _safeImageExt(header.split(';').first.split('/').last);
        final bytes = base64Decode(raw.substring(comma + 1));
        final name = 'cover.$ext';
        await File(p.join(tempDir.path, name)).writeAsBytes(bytes, flush: true);
        return name;
      }
      if (raw.startsWith('http://') || raw.startsWith('https://')) {
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
        final response = await dio.get<List<int>>(
          raw,
          options: Options(responseType: ResponseType.bytes),
        );
        final bytes = response.data;
        if (bytes == null || bytes.isEmpty) return null;
        final mime = (response.headers.value('content-type') ?? '')
            .split(';')
            .first
            .split('/')
            .last;
        final ext = _safeImageExt(mime);
        final name = 'cover.$ext';
        await File(p.join(tempDir.path, name)).writeAsBytes(bytes, flush: true);
        return name;
      }
      final source = File(raw);
      if (!await source.exists()) return null;
      final stat = await source.stat();
      if (stat.size <= 0 || stat.size > 20 * 1024 * 1024) return null;
      final ext = _safeImageExt(p.extension(raw).replaceFirst('.', ''));
      final name = 'cover.$ext';
      await source.copy(p.join(tempDir.path, name));
      return name;
    } catch (_) {
      return null;
    }
  }

  String _safeImageExt(String raw) {
    final ext = raw.trim().toLowerCase();
    if (const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'avif'}
        .contains(ext)) {
      return ext;
    }
    return 'jpg';
  }

  /// 删除单本书的缓存目录并同步状态，只释放缓存，不触碰原始文件。
  Future<void> remove(String novelId) async {
    await ensureLoaded();
    final dir = Directory(
      p.join(rootDir, NovelBookCachePaths.cacheKeyFor(novelId)),
    );
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    cachedBooks.remove(novelId);
  }

  /// 批量删除缓存，重复 ID 只处理一次。
  Future<void> removeMany(Iterable<String> novelIds) async {
    for (final id in novelIds.toSet()) {
      await remove(id);
    }
  }

  static NovelMetadata _copyNovel(
    NovelMetadata novel, {
    required BigInt fileSize,
    required String? coverPath,
    String? filePath,
    double? progress,
    int? lastReadAt,
  }) => NovelMetadata(
    id: novel.id,
    title: novel.title,
    author: novel.author,
    filePath: filePath ?? novel.filePath,
    format: novel.format,
    fileSize: fileSize,
    modifiedAt: novel.modifiedAt,
    addedAt: novel.addedAt,
    progress: progress ?? novel.progress,
    lastReadAt: lastReadAt ?? novel.lastReadAt,
    coverPath: coverPath,
    folderId: novel.folderId,
    customOrder: novel.customOrder,
    isFavorite: novel.isFavorite,
    tags: novel.tags,
    notes: novel.notes,
  );

  static Map<String, dynamic> _novelToJson(NovelMetadata novel) => {
    'id': novel.id,
    'title': novel.title,
    'author': novel.author,
    'file_path': novel.filePath,
    'format': novel.format.name,
    'file_size': novel.fileSize.toString(),
    'modified_at': novel.modifiedAt.toString(),
    'added_at': novel.addedAt.toString(),
    'progress': novel.progress,
    'last_read_at': novel.lastReadAt?.toString(),
    'cover_path': novel.coverPath,
    'folder_id': novel.folderId,
    'custom_order': novel.customOrder,
    'is_favorite': novel.isFavorite,
    'tags': novel.tags,
    'notes': novel.notes,
  };

  static NovelMetadata? _novelFromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    if (id.isEmpty) return null;
    final formatName = (json['format'] ?? '').toString().toLowerCase();
    final format = NovelFormat.values.firstWhere(
      (value) => value.name == formatName,
      orElse: () => NovelFormat.txt,
    );
    final rawSize = json['file_size'];
    final fileSize = rawSize is BigInt
        ? rawSize
        : BigInt.tryParse((rawSize ?? '0').toString()) ?? BigInt.zero;
    int parseInt64(Object? raw, [int fallback = 0]) =>
        raw is num ? raw.toInt() : int.tryParse((raw ?? '').toString()) ?? fallback;
    final tags = (json['tags'] as List<dynamic>? ?? const <dynamic>[])
        .map((item) => item.toString())
        .where((item) => item.trim().isNotEmpty)
        .toList(growable: false);
    return NovelMetadata(
      id: id,
      title: (json['title'] ?? '未命名书籍').toString(),
      author: json['author']?.toString(),
      filePath: (json['file_path'] ?? '').toString(),
      format: format,
      fileSize: fileSize,
      modifiedAt: parseInt64(json['modified_at']),
      addedAt: parseInt64(json['added_at']),
      progress: json['progress'] is num
          ? (json['progress'] as num).toDouble()
          : 0,
      lastReadAt: json['last_read_at'] == null
          ? null
          : parseInt64(json['last_read_at']),
      coverPath: json['cover_path']?.toString(),
      folderId: json['folder_id']?.toString(),
      customOrder: json['custom_order'] is num
          ? (json['custom_order'] as num).toInt()
          : null,
      isFavorite: json['is_favorite'] == true,
      tags: tags,
      notes: json['notes']?.toString(),
    );
  }
}

/// 页面与服务共享的缓存服务入口：优先取 GetIt 注册单例，未注册时用兜底单例。
BookCacheService get bookCacheService {
  if (GetIt.instance.isRegistered<BookCacheService>()) {
    return GetIt.instance<BookCacheService>();
  }
  return BookCacheService.fallback;
}
