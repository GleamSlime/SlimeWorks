import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart' show FileImage;
import 'package:get/get.dart';

import 'package:slime_rust/rust/api/novel_reader.dart' show NovelFolder;
import 'package:slime_works/core/services/node/node_novel_folder_cover_url.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';

/// 书库文件夹合成封面缓存状态：优先读 Rust 生成的缓存文件/节点缓存 URL，
/// 缓存缺失时返回 null，由卡片退回原有六宫格按需拼图。
mixin NovelFolderCoverCacheMixin on GetxController {
  RxList<NovelFolder> get folders;
  RxMap<String, Map<String, dynamic>> get remoteFolderRows;
  NodeSettingsService get nodeSettingsService;
  RxInt get coverCheckEpoch;
  String? getRemoteFolderNodeId(String folderId);
  String? getRemoteFolderRawId(String folderId);

  /// 本地缓存路径 → 缓存文件版本（微秒 mtime；0/缺失表示不存在）
  final Map<String, int> _folderCoverCacheVersions = {};

  /// 在途检查句柄（防重入，完成回调清空）
  Future<void>? _folderCoverCheckInFlight;

  /// 待检查路径队列（数据变更时重置为全量）
  Set<String> _folderCoverCheckPending = {};

  /// 当前仍需要的缓存路径；在途旧批次返回时据此丢弃已删除文件夹的结果
  Set<String> _folderCoverWantedPaths = {};

  int? _parseCacheVersion(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}');
  }

  /// 文件夹卡应优先展示的合成封面路径/URL；缓存缺失或已失效时返回 null。
  ///
  /// 纯读内存状态：build 期间零 IO，后台检查完成后通过 `coverCheckEpoch` 通知重建。
  String? getFolderCoverCachePath(String folderId) {
    final nodeId = getRemoteFolderNodeId(folderId);
    if (nodeId != null) {
      final rawFolderId = getRemoteFolderRawId(folderId);
      if (rawFolderId == null) return null;
      final version = _parseCacheVersion(
        remoteFolderRows[folderId]?['cover_version'],
      );
      if (version == null || version <= 0) return null;
      return buildNodeNovelFolderCoverUrl(
        nodeSettingsService,
        nodeId: nodeId,
        folderId: rawFolderId,
        cacheBuster: version,
      );
    }
    final path = NovelFolderCoverCachePaths.folderCoverPath(folderId);
    if (path == null) return null;
    final version = _folderCoverCacheVersions[path];
    return (version != null && version > 0) ? path : null;
  }

  /// 数据变更后安排一轮本地文件夹缓存探测（幂等：在途则并入下一轮）。
  void scheduleFolderCoverCacheCheck() {
    if (isClosed) return;
    final nextPaths = <String>{};
    for (final folder in folders) {
      if (getRemoteFolderNodeId(folder.id) != null) continue;
      final path = NovelFolderCoverCachePaths.folderCoverPath(folder.id);
      if (path != null) nextPaths.add(path);
    }
    // 已删除/移动走的文件夹不再保留版本项，避免 map 只增不减
    _folderCoverWantedPaths = nextPaths;
    _folderCoverCacheVersions.removeWhere(
      (path, _) => !nextPaths.contains(path),
    );
    _folderCoverCheckPending = nextPaths;
    if (nextPaths.isEmpty || _folderCoverCheckInFlight != null) return;
    final completer = Completer<void>();
    _folderCoverCheckInFlight = completer.future;
    _runFolderCoverCacheCheck().whenComplete(() {
      _folderCoverCheckInFlight = null;
      completer.complete();
    });
  }

  Future<void> _runFolderCoverCacheCheck() async {
    await null;
    while (_folderCoverCheckPending.isNotEmpty) {
      if (isClosed) return;
      final batch = _folderCoverCheckPending;
      _folderCoverCheckPending = {};
      Map<String, int> results;
      try {
        results = await NovelFolderCoverCacheFiles.checker(batch);
      } catch (_) {
        return;
      }
      var changed = false;
      results.forEach((path, version) {
        // 数据已变更新一轮：丢弃已不属于当前文件夹集合的过期结果
        if (!_folderCoverWantedPaths.contains(path)) return;
        final old = _folderCoverCacheVersions[path];
        final normalized = version > 0 ? version : null;
        if (old == normalized) return;
        if (old != null) {
          // 缓存被重写后，旧解码结果仍挂在 Flutter 图片缓存里，按路径驱逐
          try {
            FileImage(File(path)).evict();
          } catch (_) {}
        }
        if (normalized == null) {
          _folderCoverCacheVersions.remove(path);
        } else {
          _folderCoverCacheVersions[path] = normalized;
        }
        changed = true;
      });
      if (changed && !isClosed) {
        coverCheckEpoch.value++;
      }
    }
  }

  /// 供测试等待后台文件夹缓存检查完成（生产代码不需要）。
  Future<void> debugWaitFolderCoverCacheCheck() async {
    while (_folderCoverCheckInFlight != null) {
      await _folderCoverCheckInFlight;
    }
  }
}
