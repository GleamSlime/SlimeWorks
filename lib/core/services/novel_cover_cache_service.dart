import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' show NovelMetadata;
import 'package:slime_works/mock/seams/novel_cover_api_seam.dart';

/// 本地封面解析缓存条目（同一本书同一档位只探测一次）。
class _LocalCoverEntry {
  _LocalCoverEntry(this.sourcePath);

  final String sourcePath;
  String? thumbPath;
  bool ensureAttempted = false;
  DateTime? retryAfter;
}

class _RemoteCoverRef {
  const _RemoteCoverRef({
    required this.nodeId,
    required this.rawId,
    required this.coverVersion,
    required this.modifiedAt,
  });

  final String nodeId;
  final String rawId;
  final String? coverVersion;
  final int modifiedAt;

  bool sameAs(_RemoteCoverRef other) =>
      nodeId == other.nodeId &&
      rawId == other.rawId &&
      coverVersion == other.coverVersion &&
      modifiedAt == other.modifiedAt;
}

class _RemoteDownloadTask {
  const _RemoteDownloadTask({
    required this.novelId,
    required this.ref,
    required this.width,
    required this.path,
    required this.generation,
  });

  final String novelId;
  final _RemoteCoverRef ref;
  final int width;
  final String path;
  final int generation;
}

/// 书籍封面缓存统一协调服务：Flutter 内存 L1（ImageCache）+ 本地/节点磁盘 L2。
///
/// - 本地模式：Rust 按 `<app_data>/novel_covers/.SlimeWorks/<分片>/...jpg`
///   生成缩略图；本服务同步探测是否就绪，缺失时回退源封面并异步触发
///   `spawn_blocking` 生成；失败做负缓存避免反复 FFI。
/// - 远程模式：按节点隔离把 `/node/novel_cover?width=...` 字节落盘到
///   `<app_data>/novel_covers/.SlimeWorks/remote/<nodeIdHash>/...jpg`，
///   原子替换后 `Image.file` 展示；失败/缺失回退 `Image.network`。
/// - 换封面时只驱逐受影响的 `ImageProvider`（含 ResizeImage 的实际 key），
///   不再全量 `imageCache.clear()`。
class NovelCoverCacheService {
  NovelCoverCacheService._();

  static final NovelCoverCacheService instance = NovelCoverCacheService._();

  /// 测试注入节点服务与下载/URL 构造桩；生产环境为 null。
  @visibleForTesting
  NodeSettingsService? nodeSettingsServiceOverride;

  @visibleForTesting
  String? Function({
    required String nodeId,
    required String novelId,
    int? width,
    int? cacheBuster,
    String? coverVersion,
  })?
  buildCoverUrlOverride;

  @visibleForTesting
  Future<Uint8List> Function({
    required String nodeId,
    required String novelId,
    required int width,
    String? coverVersion,
    int? cacheBuster,
  })?
  fetchCoverBytesOverride;

  /// 任一封面路径从“回退源图”变为“就绪缩略图/已落盘”时递增，
  /// 共享封面组件监听它做局部重建。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const int _localBatchSize = 32;
  static const int _localMaxConcurrentBatches = 2;
  static const int _remoteMaxConcurrent = 4;
  static const Duration _failureCooldown = Duration(seconds: 60);
  static const List<int> _evictWidths = <int>[
    kNovelCoverListWidth,
    kNovelCoverDetailWidth,
  ];

  final Map<String, _RemoteCoverRef> _remoteRefs = <String, _RemoteCoverRef>{};
  final Map<String, _LocalCoverEntry> _localEntries =
      <String, _LocalCoverEntry>{};

  // 本地按需生成队列
  final Map<int, Set<String>> _pendingLocal = <int, Set<String>>{};
  final Map<int, Map<String, _LocalCoverEntry>> _queuedEntries =
      <int, Map<String, _LocalCoverEntry>>{};
  final Map<String, DateTime> _localFailUntil = <String, DateTime>{};
  int _localBatchesActive = 0;
  bool _localFlushScheduled = false;

  // 远程按需下载队列
  final List<_RemoteDownloadTask> _remoteQueue = <_RemoteDownloadTask>[];
  final Set<String> _remoteQueued = <String>{};
  final Set<String> _remoteInFlight = <String>{};
  final Map<String, DateTime> _remoteFailUntil = <String, DateTime>{};
  int _remoteActive = 0;
  bool _remoteFlushScheduled = false;

  /// 远程模型构建时登记封面来源（节点、原始 ID、封面版本/旧节点 modified_at）。
  ///
  /// 仅在节点返回 cover_path 且未内嵌 base64 时登记；标题/路径变化不重复 bump。
  void registerRemoteNovel({
    required String novelId,
    required String nodeId,
    required String rawId,
    String? coverVersion,
    int? modifiedAt,
  }) {
    if (novelId.isEmpty || nodeId.isEmpty || rawId.isEmpty) return;
    final normalizedVersion = (coverVersion != null && coverVersion.trim().isNotEmpty)
        ? coverVersion.trim()
        : null;
    final next = _RemoteCoverRef(
      nodeId: nodeId,
      rawId: rawId,
      coverVersion: normalizedVersion,
      modifiedAt: modifiedAt ?? 0,
    );
    final previous = _remoteRefs[novelId];
    if (previous != null && previous.sameAs(next)) return;
    _remoteRefs[novelId] = next;
    if (previous != null) {
      // 版本/节点变化：旧版本远程缓存文件清掉，避免磁盘堆积
      final removed = NovelCoverDiskCache.instance.removeNovelCache(
        nodeId: previous.nodeId,
        rawId: previous.rawId,
      );
      if (removed.isNotEmpty) {
        unawaited(evictCoverProviders(filePaths: removed));
      }
    }
  }

  /// 视图模型构建远程书籍时统一入口：拼列表档位 URL 并登记远程封面来源。
  ///
  /// 封面版本优先取节点返回的 `cover_version`（封面文件 mtime_ns+size），
  /// 旧节点没有该字段时回退 `modifiedAt`；URL 构造失败返回 null，由调用方回退原路径。
  String? resolveRemoteCoverPathForPayload({
    required String novelId,
    required String nodeId,
    required String rawId,
    required Map<String, dynamic> payload,
    required int modifiedAt,
    required NodeSettingsService nodeSettingsService,
  }) {
    final coverVersion = payload['cover_version']?.toString().trim();
    String? url;
    try {
      url = nodeSettingsService.buildNodeNovelCoverUrl(
        nodeId: nodeId,
        novelId: rawId,
        width: kNovelCoverListWidth,
        coverVersion: coverVersion,
        cacheBuster: modifiedAt,
      );
    } catch (_) {
      url = null;
    }
    registerRemoteNovel(
      novelId: novelId,
      nodeId: nodeId,
      rawId: rawId,
      coverVersion: coverVersion,
      modifiedAt: modifiedAt,
    );
    return url;
  }

  /// 远程刷新结束后清理已经不在书库里的封面登记与磁盘缓存。
  void pruneRemoteRefs(Set<String> validNovelIds) {
    final staleNames = _remoteRefs.keys
        .where((id) => !validNovelIds.contains(id))
        .toList(growable: false);
    if (staleNames.isEmpty) return;
    final removedFiles = <String>[];
    for (final novelId in staleNames) {
      final ref = _remoteRefs.remove(novelId);
      if (ref == null) continue;
      removedFiles.addAll(
        NovelCoverDiskCache.instance.removeNovelCache(
          nodeId: ref.nodeId,
          rawId: ref.rawId,
        ),
      );
    }
    if (removedFiles.isNotEmpty) {
      unawaited(evictCoverProviders(filePaths: removedFiles));
    }
    _bump();
  }

  /// 清理全部封面缓存（清空书库时调用）。
  void clearAll() {
    _localEntries.clear();
    _pendingLocal.clear();
    _queuedEntries.clear();
    _localFailUntil.clear();
    _remoteRefs.clear();
    _remoteQueue.clear();
    _remoteQueued.clear();
    _remoteFailUntil.clear();
    NovelCoverDiskCache.instance.clearAll();
    _bump();
  }

  /// 解析某本书当前应展示的封面来源（本地路径或远程 URL）。
  ///
  /// 本地：缩略图就绪返回缩略图文件，否则回退源封面并异步触发生成；
  /// 远程：本地磁盘缓存命中返回文件，否则返回按档位拼好的 URL 并异步落盘；
  /// data URI 直接透传。返回 null 表示无封面（由组件展示占位）。
  String? resolveCoverSource(NovelMetadata novel, int width) {
    final coverPath = novel.coverPath;
    if (coverPath == null || coverPath.trim().isEmpty) return null;
    if (coverPath.startsWith('data:')) return coverPath;
    final clamped = NovelCoverCachePaths.clampWidth(width);
    if (clamped == 0) return coverPath;

    final remoteRef = _remoteRefs[novel.id];
    if (remoteRef != null) {
      // 已缓存书籍的本地封面文件优先，避免离线时再触发节点封面请求。
      final isLocalFile =
          !coverPath.startsWith('http://') &&
          !coverPath.startsWith('https://') &&
          File(coverPath).existsSync();
      if (!isLocalFile) return _resolveRemoteCover(novel, remoteRef, clamped);
    }
    if (coverPath.startsWith('http://') || coverPath.startsWith('https://')) {
      return coverPath;
    }
    return _resolveLocalCover(novel, coverPath, clamped);
  }

  String _resolveLocalCover(
    NovelMetadata novel,
    String coverPath,
    int width,
  ) {
    final key = '${novel.id}|$width';
    var entry = _localEntries[key];
    if (entry == null || entry.sourcePath != coverPath) {
      entry = _LocalCoverEntry(coverPath);
      _localEntries[key] = entry;
    }
    if (entry.thumbPath != null) return entry.thumbPath!;

    // 失败负缓存到期后允许重新探测/生成
    final retryAfter = entry.retryAfter;
    if (entry.ensureAttempted && retryAfter != null) {
      if (DateTime.now().isBefore(retryAfter)) return coverPath;
      entry.ensureAttempted = false;
      entry.retryAfter = null;
    }

    if (!entry.ensureAttempted) {
      final ready = readyNovelCoverThumbnailPath(
        novelId: novel.id,
        width: width,
      );
      if (ready != null && ready.isNotEmpty) {
        entry.thumbPath = ready;
        return ready;
      }
      final failUntil = _localFailUntil['${novel.id}|$width|$coverPath'];
      if (failUntil == null || !DateTime.now().isBefore(failUntil)) {
        _enqueueLocalEnsure(novel.id, width, entry);
      } else {
        entry.retryAfter = failUntil;
      }
      entry.ensureAttempted = true;
    }
    return coverPath;
  }

  void _enqueueLocalEnsure(
    String novelId,
    int width,
    _LocalCoverEntry entry,
  ) {
    final pending = _pendingLocal.putIfAbsent(width, () => <String>{});
    // 同一 id 可能因换封面/刷新产生新条目：始终让队列指向最新条目
    _queuedEntries.putIfAbsent(width, () => <String, _LocalCoverEntry>{})[
        novelId] = entry;
    if (!pending.add(novelId)) return;
    _scheduleLocalFlush();
  }

  void _scheduleLocalFlush() {
    if (_localFlushScheduled) return;
    _localFlushScheduled = true;
    scheduleMicrotask(_flushLocalQueue);
  }

  void _flushLocalQueue() {
    _localFlushScheduled = false;
    while (_localBatchesActive < _localMaxConcurrentBatches) {
      int? pickedWidth;
      for (final entry in _pendingLocal.entries) {
        if (entry.value.isNotEmpty) {
          pickedWidth = entry.key;
          break;
        }
      }
      if (pickedWidth == null) break;
      final pending = _pendingLocal[pickedWidth]!;
      final queuedEntries = _queuedEntries[pickedWidth] ?? {};
      final ids = <String>[];
      final captured = <String, _LocalCoverEntry>{};
      while (ids.length < _localBatchSize && pending.isNotEmpty) {
        final id = pending.first;
        pending.remove(id);
        final queued = queuedEntries.remove(id);
        if (queued == null) continue;
        ids.add(id);
        captured[id] = queued;
      }
      if (ids.isEmpty) continue;
      _localBatchesActive += 1;
      unawaited(_runLocalBatch(ids, pickedWidth, captured));
    }
  }

  Future<void> _runLocalBatch(
    List<String> ids,
    int width,
    Map<String, _LocalCoverEntry> captured,
  ) async {
    try {
      final results = await ensureNovelCoverThumbnails(
        novelIds: ids,
        width: width,
      );
      var changed = false;
      for (var i = 0; i < ids.length; i++) {
        final id = ids[i];
        final entry = captured[id];
        if (entry == null) continue;
        // 条目已被换封面/清空替换（对象身份不一致）→ 丢弃过期结果
        if (!identical(_localEntries['$id|$width'], entry)) continue;
        final path = i < results.length ? results[i] : null;
        if (path != null && path.isNotEmpty) {
          entry.thumbPath = path;
          entry.retryAfter = null;
          _localFailUntil.remove('$id|$width|${entry.sourcePath}');
          changed = true;
        } else {
          entry.retryAfter = DateTime.now().add(_failureCooldown);
          _localFailUntil['$id|$width|${entry.sourcePath}'] = entry.retryAfter!;
        }
      }
      if (changed) _bump();
    } catch (_) {
      final until = DateTime.now().add(_failureCooldown);
      for (final id in ids) {
        final entry = captured[id];
        if (entry == null) continue;
        if (!identical(_localEntries['$id|$width'], entry)) continue;
        entry.retryAfter = until;
        _localFailUntil['$id|$width|${entry.sourcePath}'] = until;
      }
    } finally {
      _localBatchesActive -= 1;
      _scheduleLocalFlush();
    }
  }

  String? _resolveRemoteCover(
    NovelMetadata novel,
    _RemoteCoverRef ref,
    int width,
  ) {
    final diskPath = NovelCoverDiskCache.instance.lookup(
      nodeId: ref.nodeId,
      rawId: ref.rawId,
      coverVersion: ref.coverVersion,
      modifiedAt: ref.modifiedAt,
      width: width,
    );
    if (diskPath != null) return diskPath;

    final url = _buildRemoteCoverUrl(ref, width);
    if (url == null) return novel.coverPath;
    _enqueueRemoteDownload(novel.id, ref, width);
    return url;
  }

  String? _buildRemoteCoverUrl(_RemoteCoverRef ref, int width) {
    final override = buildCoverUrlOverride;
    if (override != null) {
      try {
        return override(
          nodeId: ref.nodeId,
          novelId: ref.rawId,
          width: width,
          coverVersion: ref.coverVersion,
          cacheBuster: ref.modifiedAt,
        );
      } catch (_) {
        return null;
      }
    }
    final service = _nodeSettingsService();
    if (service == null) return null;
    try {
      return service.buildNodeNovelCoverUrl(
        nodeId: ref.nodeId,
        novelId: ref.rawId,
        width: width,
        coverVersion: ref.coverVersion,
        cacheBuster: ref.modifiedAt,
      );
    } catch (_) {
      return null;
    }
  }

  NodeSettingsService? _nodeSettingsService() {
    final override = nodeSettingsServiceOverride;
    if (override != null) return override;
    try {
      if (getIt.isRegistered<NodeSettingsService>()) {
        return getIt<NodeSettingsService>();
      }
    } catch (_) {}
    return null;
  }

  void _enqueueRemoteDownload(
    String novelId,
    _RemoteCoverRef ref,
    int width,
  ) {
    final path = NovelCoverCachePaths.remoteThumbPath(
      nodeId: ref.nodeId,
      rawId: ref.rawId,
      coverVersion: ref.coverVersion,
      modifiedAt: ref.modifiedAt,
      width: width,
    );
    if (path == null) return;
    if (_remoteInFlight.contains(path) || _remoteQueued.contains(path)) return;
    final failUntil = _remoteFailUntil[path];
    if (failUntil != null && DateTime.now().isBefore(failUntil)) return;
    _remoteQueued.add(path);
    _remoteQueue.add(
      _RemoteDownloadTask(
        novelId: novelId,
        ref: ref,
        width: width,
        path: path,
        generation: NovelCoverDiskCache.instance.generation,
      ),
    );
    _scheduleRemoteFlush();
  }

  void _scheduleRemoteFlush() {
    if (_remoteFlushScheduled) return;
    _remoteFlushScheduled = true;
    scheduleMicrotask(_flushRemoteQueue);
  }

  void _flushRemoteQueue() {
    _remoteFlushScheduled = false;
    while (_remoteActive < _remoteMaxConcurrent && _remoteQueue.isNotEmpty) {
      final task = _remoteQueue.removeAt(0);
      _remoteQueued.remove(task.path);
      if (_remoteInFlight.contains(task.path)) continue;
      _remoteInFlight.add(task.path);
      _remoteActive += 1;
      unawaited(_runRemoteDownload(task));
    }
  }

  Future<void> _runRemoteDownload(_RemoteDownloadTask task) async {
    try {
      final fetchOverride = fetchCoverBytesOverride;
      final Uint8List bytes;
      if (fetchOverride != null) {
        bytes = await fetchOverride(
          nodeId: task.ref.nodeId,
          novelId: task.ref.rawId,
          width: task.width,
          coverVersion: task.ref.coverVersion,
          cacheBuster: task.ref.modifiedAt,
        );
      } else {
        final service = _nodeSettingsService();
        if (service == null) {
          throw StateError('节点服务未初始化');
        }
        bytes = await service.fetchNodeNovelCoverBytes(
          nodeId: task.ref.nodeId,
          novelId: task.ref.rawId,
          width: task.width,
          coverVersion: task.ref.coverVersion,
          cacheBuster: task.ref.modifiedAt,
        );
      }
      // 节点切换/删除/换封面/清空后，丢弃旧请求结果，不写回缓存
      if (NovelCoverDiskCache.instance.generation != task.generation) return;
      if (!identical(_remoteRefs[task.novelId], task.ref)) return;
      final ok = await NovelCoverDiskCache.instance.write(
        nodeId: task.ref.nodeId,
        rawId: task.ref.rawId,
        coverVersion: task.ref.coverVersion,
        modifiedAt: task.ref.modifiedAt,
        width: task.width,
        bytes: bytes,
      );
      if (ok) {
        _remoteFailUntil.remove(task.path);
        _bump();
      } else {
        _remoteFailUntil[task.path] = DateTime.now().add(_failureCooldown);
      }
    } catch (_) {
      _remoteFailUntil[task.path] = DateTime.now().add(_failureCooldown);
    } finally {
      _remoteInFlight.remove(task.path);
      _remoteActive -= 1;
      _scheduleRemoteFlush();
    }
  }

  /// 本地换封面后失效：清掉条目记忆，只驱逐受影响的 ImageProvider。
  Future<void> invalidateLocalNovel(
    String novelId, {
    String? oldCoverPath,
    String? newCoverPath,
  }) async {
    final oldPaths = <String>{};
    if (oldCoverPath != null && oldCoverPath.isNotEmpty) {
      oldPaths.add(oldCoverPath);
    }
    if (newCoverPath != null && newCoverPath.isNotEmpty) {
      oldPaths.add(newCoverPath);
    }
    final keys = _localEntries.keys
        .where((key) => key.startsWith('$novelId|'))
        .toList(growable: false);
    for (final key in keys) {
      final entry = _localEntries.remove(key);
      if (entry?.thumbPath != null && entry!.thumbPath!.isNotEmpty) {
        oldPaths.add(entry.thumbPath!);
      }
    }
    for (final pending in _pendingLocal.values) {
      pending.remove(novelId);
    }
    for (final queued in _queuedEntries.values) {
      queued.remove(novelId);
    }
    _localFailUntil.removeWhere((key, _) => key.startsWith('$novelId|'));
    await evictCoverProviders(filePaths: oldPaths);
    _bump();
  }

  /// 远程换封面/删书后失效：清理该书的远程缓存文件与 ImageProvider。
  Future<void> invalidateRemoteNovel({
    required String novelId,
    required String nodeId,
    required String rawId,
  }) async {
    final previous = _remoteRefs.remove(novelId);
    final oldUrls = <String>{};
    if (previous != null) {
      for (final width in _evictWidths) {
        final url = _buildRemoteCoverUrl(previous, width);
        if (url != null) oldUrls.add(url);
      }
    }
    final removedFiles = NovelCoverDiskCache.instance.removeNovelCache(
      nodeId: nodeId,
      rawId: rawId,
    );
    await evictCoverProviders(filePaths: removedFiles, urls: oldUrls);
    _bump();
  }

  /// 只驱逐受影响文件/URL 的 ImageProvider（含 `Image.file(cacheWidth:)` 实际
  /// 使用的 `ResizeImage` key），避免换封面时全量清空 imageCache。
  Future<void> evictCoverProviders({
    Iterable<String> filePaths = const <String>[],
    Iterable<String> urls = const <String>[],
    Iterable<int> widths = _evictWidths,
  }) async {
    final widthList = widths.where((w) => w > 0).toSet().toList();
    if (!widthList.contains(kNovelCoverListWidth)) {
      widthList.add(kNovelCoverListWidth);
    }
    if (!widthList.contains(kNovelCoverDetailWidth)) {
      widthList.add(kNovelCoverDetailWidth);
    }
    for (final path in filePaths) {
      if (path.isEmpty) continue;
      final provider = FileImage(File(path));
      for (final width in <int?>[null, ...widthList]) {
        try {
          final target = ResizeImage.resizeIfNeeded(width, null, provider);
          await target.evict();
        } catch (_) {}
      }
    }
    for (final url in urls) {
      if (url.isEmpty) continue;
      final provider = NetworkImage(url);
      for (final width in <int?>[null, ...widthList]) {
        try {
          final target = ResizeImage.resizeIfNeeded(width, null, provider);
          await target.evict();
        } catch (_) {}
      }
    }
  }

  /// 监听封面组件使用的版本号；测试可等待队列清空。
  @visibleForTesting
  Future<void> debugWaitForIdle() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      final localPending = _pendingLocal.values.any((s) => s.isNotEmpty);
      final remotePending =
          _remoteQueue.isNotEmpty || _remoteInFlight.isNotEmpty;
      if (!localPending &&
          _localBatchesActive == 0 &&
          !remotePending &&
          _remoteActive == 0) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  void _bump() {
    revision.value = revision.value + 1;
  }
}
