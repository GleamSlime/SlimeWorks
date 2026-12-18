import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';

/// 书籍封面缩略图统一档位：列表/首页/历史/搜索用 240，详情用 480。
///
/// 客户端 URL、本地 Rust 缩略图文件名、远程磁盘缓存文件名和 Image cacheWidth
/// 必须共用这两个档位，避免同一本书在多个页面各生成一套尺寸。
const int kNovelCoverListWidth = 240;
const int kNovelCoverDetailWidth = 480;

/// 与 Rust `cover_cache::MAX_COVER_WIDTH` 保持一致。
const int kNovelCoverMaxWidth = 1024;

/// 本地 Rust 封面缩略图磁盘配额（与 Rust `COVER_CACHE_MAX_BYTES` 一致，约 768MB）。
const int kNovelCoverLocalCacheMaxBytes = 768 * 1024 * 1024;

/// 远程节点封面本地落盘配额（约 512MB，位于建议的 512MB~1GB 区间）。
const int kNovelCoverRemoteCacheMaxBytes = 512 * 1024 * 1024;

/// 封面磁盘缓存 TTL：30 天未访问清理（本地与远程同口径）。
const Duration kNovelCoverCacheTtl = Duration(days: 30);

/// 封面缓存路径约定。
///
/// 本地缩略图由 Rust 生成并受控派生：
/// `<app_data>/novel_covers/.SlimeWorks/<分片>/<novel_id>_<sourceVersion>_w<width>.jpg`
///
/// 远程客户端落盘在独立 `remote/<nodeIdHash>/` 子目录，按节点隔离：
/// `<app_data>/novel_covers/.SlimeWorks/remote/<nodeIdHash>/<rawId>_<coverVersion>_w<width>.jpg`
class NovelCoverCachePaths {
  const NovelCoverCachePaths._();

  static const String rootDirName = 'novel_covers';
  static const String remoteDirName = 'remote';

  /// 本地缩略图缓存根目录（与 Rust `cover_cache::cache_root` 一致）。
  static String localRootDir({String? appDataDir}) {
    final base = appDataDir ?? NovelFolderCoverCachePaths.appDataDir();
    final sep = Platform.pathSeparator;
    return [base, rootDirName, NovelFolderCoverCachePaths.cacheDirName].join(sep);
  }

  /// 远程客户端落盘根目录（`.SlimeWorks/remote`）。
  static String remoteRootDir({String? appDataDir}) {
    final sep = Platform.pathSeparator;
    return [localRootDir(appDataDir: appDataDir), remoteDirName].join(sep);
  }

  static String nodeIdHash(String nodeId) {
    final digest = sha256.convert(utf8.encode(nodeId)).toString();
    // 取 128bit 足够避免节点碰撞，同时控制目录名长度
    return digest.substring(0, 32);
  }

  /// 远程节点隔离目录。
  static String remoteNodeDir(String nodeId, {String? appDataDir}) {
    final sep = Platform.pathSeparator;
    return [remoteRootDir(appDataDir: appDataDir), nodeIdHash(nodeId)].join(sep);
  }

  /// 把任意 ID/版本号编码为安全文件名片段：
  /// 仅保留 `[A-Za-z0-9_-]`，其余字节按 `%XX` 转义，杜绝 `/`、`\`、`.`、`%` 注入。
  static String safeCacheToken(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'empty';
    final bytes = utf8.encode(trimmed);
    final out = StringBuffer();
    for (final byte in bytes) {
      final isSafe =
          (byte >= 0x30 && byte <= 0x39) || // 0-9
          (byte >= 0x41 && byte <= 0x5A) || // A-Z
          (byte >= 0x61 && byte <= 0x7A) || // a-z
          byte == 0x2D || // -
          byte == 0x5F; // _
      if (isSafe) {
        out.writeCharCode(byte);
      } else {
        out.write('%${byte.toRadixString(16).padLeft(2, '0').toUpperCase()}');
      }
    }
    final encoded = out.toString();
    if (encoded.length <= 120) return encoded;
    // 超长 ID 用稳定哈希，避免文件名超过文件系统限制
    return 'h_${sha256.convert(bytes).toString().substring(0, 32)}';
  }

  static int clampWidth(int width) {
    if (width <= 0) return 0;
    return width > kNovelCoverMaxWidth ? kNovelCoverMaxWidth : width;
  }

  /// 本地缩略图路径（与 Rust 侧约定一致；客户端只读探测/测试对照，不直接写入）。
  static String? localThumbPath({
    required String novelId,
    required String sourceVersion,
    required int width,
    String? appDataDir,
  }) {
    final clamped = clampWidth(width);
    if (!_isSafeNovelId(novelId) ||
        sourceVersion.isEmpty ||
        sourceVersion.length > 128 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(sourceVersion) ||
        clamped == 0) {
      return null;
    }
    final sep = Platform.pathSeparator;
    return [
      localRootDir(appDataDir: appDataDir),
      fnv1aShard(novelId),
      '${novelId}_${sourceVersion}_w$clamped.jpg',
    ].join(sep);
  }

  /// 远程封面磁盘缓存路径；参数非法/越界时返回 null。
  static String? remoteThumbPath({
    required String nodeId,
    required String rawId,
    String? coverVersion,
    int? modifiedAt,
    required int width,
    String? appDataDir,
  }) {
    if (nodeId.isEmpty || rawId.isEmpty) return null;
    final clamped = clampWidth(width);
    if (clamped == 0) return null;
    final versionRaw = (coverVersion != null && coverVersion.trim().isNotEmpty)
        ? coverVersion.trim()
        : 'm${modifiedAt ?? 0}';
    final safeId = safeCacheToken(rawId);
    final safeVersion = safeCacheToken(versionRaw);
    final sep = Platform.pathSeparator;
    final path = [
      remoteNodeDir(nodeId, appDataDir: appDataDir),
      '${safeId}_${safeVersion}_w$clamped.jpg',
    ].join(sep);
    final root = remoteRootDir(appDataDir: appDataDir);
    if (!path.startsWith('$root$sep')) return null;
    return path;
  }

  static bool _isSafeNovelId(String id) =>
      id.isNotEmpty &&
      id.length <= 128 &&
      RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id);

  /// 与 Rust `cover_cache::shard_name` 完全一致的 FNV-1a 低 8 位。
  static String fnv1aShard(String novelId) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(novelId)) {
      hash ^= byte;
      // Dart int 为 64 位有符号，按 64 位无符号回绕
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return (hash & 0xff).toRadixString(16).padLeft(2, '0');
  }
}

/// 远程节点封面 L2 磁盘缓存（Flutter 侧管理，按节点隔离、原子写、LRU+TTL）。
class NovelCoverDiskCache {
  NovelCoverDiskCache._();

  static final NovelCoverDiskCache instance = NovelCoverDiskCache._();

  /// 最近访问序号，作为内存侧 LRU 依据（文件 mtime 作为进程重启后的兜底）。
  final Map<String, int> _accessOrder = <String, int>{};
  int _clock = 0;

  /// 已探测存在的路径缓存，避免每帧 stat。
  final Map<String, bool> _existsCache = <String, bool>{};
  int _writesSincePrune = 0;

  /// 写入失败/清理时用于测试等待。
  final Set<Future<void>> _pending = <Future<void>>{};

  /// 节点切换/删除/清空时代际号递增，用于丢弃切换前发起的在途下载回写。
  int generation = 0;

  /// 测试可调容量（默认 512MB）。
  int maxBytes = kNovelCoverRemoteCacheMaxBytes;
  Duration ttl = kNovelCoverCacheTtl;

  void _touch(String path) {
    _accessOrder[path] = ++_clock;
  }

  bool _isLinkSync(String path) {
    try {
      return FileSystemEntity.isLinkSync(path);
    } catch (_) {
      return false;
    }
  }

  /// 返回已落盘的缓存文件路径；不存在返回 null（不跟随符号链接）。
  String? lookup({
    required String nodeId,
    required String rawId,
    String? coverVersion,
    int? modifiedAt,
    required int width,
  }) {
    final path = NovelCoverCachePaths.remoteThumbPath(
      nodeId: nodeId,
      rawId: rawId,
      coverVersion: coverVersion,
      modifiedAt: modifiedAt,
      width: width,
    );
    if (path == null) return null;
    final cached = _existsCache[path];
    if (cached == true) {
      _touch(path);
      return path;
    }
    if (cached == false) return null;
    if (_isLinkSync(path)) return null;
    try {
      final stat = File(path).statSync();
      if (stat.type == FileSystemEntityType.file && stat.size > 0) {
        _existsCache[path] = true;
        _touch(path);
        return path;
      }
    } catch (_) {}
    _existsCache[path] = false;
    return null;
  }

  /// 原子写入远程封面字节：同目录唯一临时文件 + rename。
  ///
  /// 路径完全由参数派生（不接受任意路径）；父目录/目标若为符号链接直接拒绝。
  Future<bool> write({
    required String nodeId,
    required String rawId,
    String? coverVersion,
    int? modifiedAt,
    required int width,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) return false;
    final path = NovelCoverCachePaths.remoteThumbPath(
      nodeId: nodeId,
      rawId: rawId,
      coverVersion: coverVersion,
      modifiedAt: modifiedAt,
      width: width,
    );
    if (path == null) return false;
    final root = NovelCoverCachePaths.remoteRootDir();
    final nodeDir = NovelCoverCachePaths.remoteNodeDir(nodeId);
    // 逐层创建并检查软链，避免预先放置的软链把缓存写到应用数据目录之外
    if (!_ensureSafeDir(root)) return false;
    if (!_ensureSafeDir(nodeDir)) return false;
    if (_isLinkSync(path)) return false;
    final file = File(path);
    final tmp = File(
      '$path.$pid.${DateTime.now().microsecondsSinceEpoch}.${_clock++}.tmp',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(path);
      } on FileSystemException {
        // Windows 上目标存在时 rename 可能失败：确认不是软链后删除旧文件再换
        if (_isLinkSync(path)) {
          try {
            await tmp.delete();
          } catch (_) {}
          return false;
        }
        if (await file.exists()) {
          await file.delete();
        }
        await tmp.rename(path);
      }
      _existsCache[path] = true;
      _touch(path);
      _writesSincePrune += 1;
      if (_writesSincePrune >= 32) {
        _writesSincePrune = 0;
        late final Future<void> job;
        job = prune()
            .then<void>((_) {})
            .catchError((_) {})
            .whenComplete(() => _pending.remove(job));
        _pending.add(job);
        unawaited(job);
      }
      return true;
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }

  bool _ensureSafeDir(String dirPath) {
    try {
      if (_isLinkSync(dirPath)) return false;
      final dir = Directory(dirPath);
      if (dir.existsSync()) return true;
      dir.createSync(recursive: true);
      // 创建后复查，防止并发/预置软链
      return !_isLinkSync(dirPath);
    } catch (_) {
      return false;
    }
  }

  /// 删除某个节点目录下的全部远程封面（节点删除/切换时调用）。
  void removeNodeCache(String nodeId) {
    if (nodeId.isEmpty) return;
    generation += 1;
    final nodeDir = NovelCoverCachePaths.remoteNodeDir(nodeId);
    _deleteDirNoFollow(nodeDir);
    final prefix = '$nodeDir${Platform.pathSeparator}';
    _existsCache.removeWhere((key, _) => key.startsWith(prefix));
    _accessOrder.removeWhere((key, _) => key.startsWith(prefix));
  }

  /// 只保留当前节点目录，清理其它节点的远程缓存（节点切换隔离清理）。
  void retainNodeCache(String? activeNodeId) {
    generation += 1;
    final root = Directory(NovelCoverCachePaths.remoteRootDir());
    if (!root.existsSync()) {
      _clearMemoryIndex();
      return;
    }
    final keep = (activeNodeId == null || activeNodeId.isEmpty)
        ? null
        : NovelCoverCachePaths.nodeIdHash(activeNodeId);
    try {
      if (_isLinkSync(root.path)) {
        _deleteLink(root.path);
        _clearMemoryIndex();
        return;
      }
      for (final entity in root.listSync(followLinks: false)) {
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        // 只处理 32 位十六进制节点目录，不误删同目录其它文件
        if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(name)) continue;
        if (keep != null && name == keep) continue;
        _deleteDirNoFollow(entity.path);
      }
    } catch (_) {}
    if (keep == null) {
      _clearMemoryIndex();
    } else {
      final keepPrefix =
          '${NovelCoverCachePaths.remoteNodeDir(activeNodeId!)}${Platform.pathSeparator}';
      _existsCache.removeWhere((key, _) => !key.startsWith(keepPrefix));
      _accessOrder.removeWhere((key, _) => !key.startsWith(keepPrefix));
    }
  }

  /// 清理某个远程节点中某本书（含旧版本/各宽度）的缓存文件。
  List<String> removeNovelCache({
    required String nodeId,
    required String rawId,
  }) {
    if (nodeId.isEmpty || rawId.isEmpty) return const <String>[];
    generation += 1;
    final removedPaths = <String>[];
    final nodeDir = NovelCoverCachePaths.remoteNodeDir(nodeId);
    final dir = Directory(nodeDir);
    if (!dir.existsSync() || _isLinkSync(nodeDir)) return removedPaths;
    final prefix = '${NovelCoverCachePaths.safeCacheToken(rawId)}_';
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (!name.startsWith(prefix)) continue;
        if (entity is File) {
          try {
            entity.deleteSync();
            removedPaths.add(entity.path);
          } catch (_) {}
        }
        _existsCache.remove(entity.path);
        _accessOrder.remove(entity.path);
      }
    } catch (_) {}
    return removedPaths;
  }

  void clearAll() {
    generation += 1;
    final root = NovelCoverCachePaths.remoteRootDir();
    _deleteDirNoFollow(root);
    _clearMemoryIndex();
  }

  void _clearMemoryIndex() {
    _existsCache.clear();
    _accessOrder.clear();
  }

  void _deleteDirNoFollow(String path) {
    try {
      if (_isLinkSync(path)) {
        _deleteLink(path);
        return;
      }
      final dir = Directory(path);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  void _deleteLink(String path) {
    try {
      Link(path).deleteSync();
    } catch (_) {}
  }

  /// 按容量 + LRU + TTL 清理远程缓存（按节点目录聚合统计，返回删除文件数）。
  Future<int> prune({int? maxBytesOverride, Duration? ttlOverride}) async {
    final root = Directory(NovelCoverCachePaths.remoteRootDir());
    if (!root.existsSync() || _isLinkSync(root.path)) return 0;
    final maxBytes = maxBytesOverride ?? this.maxBytes;
    final maxAge = ttlOverride ?? ttl;
    final now = DateTime.now();
    final entries = <_RemoteCacheEntry>[];
    var removed = 0;
    try {
      for (final nodeEntity in root.listSync(followLinks: false)) {
        if (nodeEntity is! Directory) continue;
        final name = nodeEntity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(name)) continue;
        for (final fileEntity in nodeEntity.listSync(followLinks: false)) {
          if (fileEntity is! File) continue;
          final path = fileEntity.path;
          final stat = fileEntity.statSync();
          final modified = stat.modified;
          final access = _accessOrder[path];
          final age = now.difference(modified);
          if (age >= maxAge) {
            try {
              fileEntity.deleteSync();
              removed += 1;
              _existsCache.remove(path);
              _accessOrder.remove(path);
            } catch (_) {}
            continue;
          }
          entries.add(
            _RemoteCacheEntry(
              file: fileEntity,
              path: path,
              size: stat.size,
              accessOrder: access,
              modifiedMicros: modified.microsecondsSinceEpoch,
            ),
          );
        }
      }
    } catch (_) {
      return removed;
    }
    var total = entries.fold<int>(0, (sum, entry) => sum + entry.size);
    if (total > maxBytes) {
      entries.sort((a, b) {
        // 进程内访问过的优先于未访问过的，按访问序号增序淘汰；
        // 都没访问记录时退回 mtime 近似 LRU。
        if (a.accessOrder != null && b.accessOrder != null) {
          return a.accessOrder!.compareTo(b.accessOrder!);
        }
        if (a.accessOrder != null) return 1;
        if (b.accessOrder != null) return -1;
        return a.modifiedMicros.compareTo(b.modifiedMicros);
      });
      for (final entry in entries) {
        if (total <= maxBytes) break;
        try {
          entry.file.deleteSync();
          total -= entry.size;
          removed += 1;
          _existsCache.remove(entry.path);
          _accessOrder.remove(entry.path);
        } catch (_) {}
      }
    }
    return removed;
  }

  /// 等待异步维护完成（测试用）。
  Future<void> waitForPending() async {
    while (_pending.isNotEmpty) {
      final snapshot = List<Future<void>>.of(_pending);
      await Future.wait(snapshot);
    }
  }
}

class _RemoteCacheEntry {
  const _RemoteCacheEntry({
    required this.file,
    required this.path,
    required this.size,
    required this.accessOrder,
    required this.modifiedMicros,
  });

  final File file;
  final String path;
  final int size;
  final int? accessOrder;
  final int modifiedMicros;
}
