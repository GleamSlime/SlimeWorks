import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart' show FileImage;
import 'package:get/get.dart';

import 'package:slime_rust/rust/api/novel_reader.dart' show NovelFolder;
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_novel_folder_cover_url.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/novel_folder_cover_cache.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as rust_api;

/// 书库文件夹合成封面缓存状态：优先读 Rust 生成的缓存文件/节点缓存 URL，
/// 缓存缺失时返回 null，由卡片临时显示六宫格，并异步触发一次补生成。
mixin NovelFolderCoverCacheMixin on GetxController {
  RxList<NovelFolder> get folders;
  RxMap<String, Map<String, dynamic>> get remoteFolderRows;
  NodeSettingsService get nodeSettingsService;
  RxInt get coverCheckEpoch;
  String? getRemoteFolderNodeId(String folderId);
  String? getRemoteFolderRawId(String folderId);

  /// 测试可注入的本地补生成实现（默认走 Rust FRB）。
  @visibleForTesting
  static Future<void> Function(List<String> folderIds)? localCoverEnsurer;

  /// 测试可注入的远程补生成实现（默认走节点 action）。
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(
    NodeSettingsService service,
    String nodeId,
    List<String> folderIds,
  )?
  remoteCoverEnsurer;

  /// 测试可注入的重试冷却时间，避免补生成失败时反复请求。
  @visibleForTesting
  static Duration ensureRetryCooldown = const Duration(seconds: 5);

  /// 本地缓存路径 → 缓存文件版本（微秒 mtime；0 表示已探测但缺失）
  final Map<String, int> _folderCoverCacheVersions = {};

  /// 补生成尝试时间（本地按 folderId，远程按 nodeId+rawFolderId）
  final Map<String, DateTime> _ensureAttempts = {};
  final Set<String> _localEnsureInFlight = {};
  final Map<String, Set<String>> _remoteEnsureInFlight = {};
  final Map<String, Set<String>> _remoteEnsurePending = {};
  bool _remoteEnsureScheduled = false;

  int? _parseCacheVersion(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}');
  }

  bool _canAttemptEnsure(String key) {
    final now = DateTime.now();
    final last = _ensureAttempts[key];
    if (last != null && now.difference(last) < ensureRetryCooldown) {
      return false;
    }
    _ensureAttempts[key] = now;
    return true;
  }

  /// 文件夹卡应优先展示的合成封面路径/URL；缓存缺失或已失效时返回 null。
  ///
  /// 本地缓存同步 stat 一次并记忆结果，首帧就能确定是否存在合成图，不会先
  /// 挂载 6 张书封再切换；缺失时安排一次异步补生成（不阻塞 build）。
  String? getFolderCoverCachePath(String folderId) {
    final nodeId = getRemoteFolderNodeId(folderId);
    if (nodeId != null) {
      final rawFolderId = getRemoteFolderRawId(folderId);
      if (rawFolderId == null) return null;
      final version = _parseCacheVersion(
        remoteFolderRows[folderId]?['cover_version'],
      );
      if (version != null && version > 0) {
        return buildNodeNovelFolderCoverUrl(
          nodeSettingsService,
          nodeId: nodeId,
          folderId: rawFolderId,
          cacheBuster: version,
        );
      }
      _requestRemoteEnsure(nodeId, rawFolderId);
      return null;
    }
    final path = NovelFolderCoverCachePaths.folderCoverPath(folderId);
    if (path == null) return null;
    var version = _folderCoverCacheVersions[path];
    if (version == null) {
      version = probeNovelFolderCoverVersion(path);
      _folderCoverCacheVersions[path] = version;
    }
    if (version > 0) return path;
    _requestLocalEnsure(folderId);
    return null;
  }

  /// 数据源变更时调用：同步重探本地缓存版本并通知卡片重建。
  void onFolderCoverDataChanged() {
    if (isClosed) return;
    _ensureAttempts.clear();
    _probeLocalFolderCovers(notify: true);
  }

  /// 同步探测当前所有本地文件夹的合成封面缓存。
  void _probeLocalFolderCovers({required bool notify}) {
    final wanted = <String>{};
    var changed = false;
    for (final folder in folders) {
      if (getRemoteFolderNodeId(folder.id) != null) continue;
      final path = NovelFolderCoverCachePaths.folderCoverPath(folder.id);
      if (path == null) continue;
      wanted.add(path);
      final version = probeNovelFolderCoverVersion(path);
      final old = _folderCoverCacheVersions[path];
      if (old == version) continue;
      if (old != null && old > 0) {
        // 缓存被重写后旧解码结果仍在 Flutter 图片缓存里，按路径驱逐
        try {
          FileImage(File(path)).evict();
        } catch (_) {}
      }
      _folderCoverCacheVersions[path] = version;
      changed = true;
    }
    _folderCoverCacheVersions.removeWhere((path, _) => !wanted.contains(path));
    if (notify && changed && !isClosed) {
      coverCheckEpoch.value++;
    }
  }

  void _requestLocalEnsure(String folderId) {
    if (_localEnsureInFlight.contains(folderId)) return;
    if (!_canAttemptEnsure('local:$folderId')) return;
    _localEnsureInFlight.add(folderId);
    scheduleMicrotask(() async {
      try {
        final ensure = localCoverEnsurer ?? _defaultEnsureLocalCovers;
        await ensure(<String>[folderId]);
      } catch (_) {
        // 生成失败（如目录暂无有效封面）保持网格回退，冷却后再重试
        return;
      } finally {
        _localEnsureInFlight.remove(folderId);
      }
      if (isClosed) return;
      _probeLocalFolderCovers(notify: true);
    });
  }

  Future<void> _defaultEnsureLocalCovers(List<String> folderIds) async {
    await rust_api.ensureNovelFolderCovers(folderIds: folderIds);
  }

  void _requestRemoteEnsure(String nodeId, String rawFolderId) {
    final inFlight = _remoteEnsureInFlight.putIfAbsent(
      nodeId,
      () => <String>{},
    );
    if (inFlight.contains(rawFolderId)) return;
    if (!_canAttemptEnsure('remote:$nodeId:$rawFolderId')) return;
    inFlight.add(rawFolderId);
    _remoteEnsurePending.putIfAbsent(nodeId, () => <String>{}).add(rawFolderId);
    if (_remoteEnsureScheduled) return;
    _remoteEnsureScheduled = true;
    scheduleMicrotask(() async {
      _remoteEnsureScheduled = false;
      final batches = <String, List<String>>{
        for (final entry in _remoteEnsurePending.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value.toList(),
      };
      _remoteEnsurePending.clear();
      for (final entry in batches.entries) {
        Map<String, dynamic> versions;
        try {
          final ensure = remoteCoverEnsurer ?? _defaultEnsureRemoteCovers;
          versions = await ensure(nodeSettingsService, entry.key, entry.value);
        } catch (_) {
          versions = const <String, dynamic>{};
        }
        if (isClosed) return;
        _applyRemoteCoverVersions(entry.key, entry.value, versions);
        final active = _remoteEnsureInFlight[entry.key];
        if (active != null) {
          active.removeAll(entry.value);
          if (active.isEmpty) _remoteEnsureInFlight.remove(entry.key);
        }
      }
    });
  }

  Future<Map<String, dynamic>> _defaultEnsureRemoteCovers(
    NodeSettingsService service,
    String nodeId,
    List<String> folderIds,
  ) async {
    final response = await service.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.ensureNovelFolderCovers,
      params: <String, dynamic>{'folder_ids': folderIds},
    );
    final data = response['data'];
    if (data is Map && data['cover_versions'] is Map) {
      return Map<String, dynamic>.from(data['cover_versions'] as Map);
    }
    return <String, dynamic>{};
  }

  void _applyRemoteCoverVersions(
    String nodeId,
    List<String> rawFolderIds,
    Map<String, dynamic> versions,
  ) {
    var changed = false;
    for (final rawId in rawFolderIds) {
      final version = _parseCacheVersion(versions[rawId]);
      if (version == null || version <= 0) continue;
      final row = remoteFolderRows['remote-folder:$nodeId:$rawId'];
      if (row == null) continue;
      row['cover_version'] = version;
      changed = true;
    }
    if (changed && !isClosed) {
      remoteFolderRows.refresh();
      // 卡片里的封面读取发生在 LayoutBuilder（帧布局阶段），不在 Obx 订阅窗口内，
      // 必须像本地补生成一样 bump epoch 才能驱动卡片切回合成图
      coverCheckEpoch.value++;
    }
  }

  /// 供测试等待补生成/探测的微任务完成（生产代码不需要）。
  Future<void> debugWaitFolderCoverCacheCheck() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }
}
