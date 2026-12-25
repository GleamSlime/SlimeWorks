import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

/// 旧节点不支持书名搜索 action 后的回退列表缓存时长。
const Duration _titleFallbackCacheTtl = Duration(seconds: 30);

/// 旧节点能力标记的复测间隔：到期后再试一次新 action，兼容节点中途升级。
const Duration _titleActionUnsupportedTtl = Duration(seconds: 60);

/// 每个节点服务的回退状态，用 Expando 挂在服务实例上，避免全局串扰与内存常驻。
final Expando<_NodeTitleFallbackStore> _titleFallbackStore =
    Expando<_NodeTitleFallbackStore>('novelTitleFallbackStore');

/// 书库正文分页搜索与侧车索引的节点扩展（避免继续撑大 NodeSettingsService）。
extension NovelSearchNodeService on NodeSettingsService {
  /// 调用节点分页搜索：返回 `{mode, items, has_more, next_cursor, total, index, degraded, stale...}`。
  Future<Map<String, dynamic>> searchNodeNovelsPage(
    NodeEndpoint node,
    String keyword, {
    String? folderId,
    String? cursor,
    int limit = 100,
  }) async {
    final response = await callNodeAction(
      nodeId: node.id,
      action: NodeActions.searchAllNovelsPage,
      params: <String, dynamic>{
        'keyword': keyword,
        'with_cover': false,
        'limit': limit,
        if (folderId != null && folderId.isNotEmpty) 'folder_id': folderId,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return _unwrapMap(response['data']);
  }

  /// 按书名模糊搜索节点完整书库（可选文件夹范围），返回与 list_novels 同结构的书籍 JSON。
  ///
  /// 兼容尚未升级的旧节点：旧节点没有 `search_novels_by_title` action，会返回
  /// 「不支持的动作」。旧实现在这里直接吞掉异常导致书名搜索零结果；现在退回
  /// 拉取节点书库列表，由端侧按同一模糊口径过滤，并缓存列表与不支持标记，
  /// 避免每次输入都重复拉整库或反复打无效 action。
  Future<List<Map<String, dynamic>>> searchNodeNovelsByTitle(
    NodeEndpoint node,
    String keyword, {
    String? folderId,
  }) async {
    final store = _titleFallbackStore[this] ??= _NodeTitleFallbackStore();
    if (store.isTitleActionUnsupported(node.id)) {
      return _fallbackNodeNovelsByTitle(node, store);
    }
    try {
      final response = await callNodeAction(
        nodeId: node.id,
        action: NodeActions.searchNovelsByTitle,
        params: <String, dynamic>{
          'keyword': keyword,
          'with_cover': false,
          if (folderId != null && folderId.isNotEmpty) 'folder_id': folderId,
        },
        // 旧节点没有该 action 时会报未知动作，不能把整个节点判成离线
        silent: true,
      );
      store.markTitleActionSupported(node.id);
      final data = response['data'];
      if (data is! List) return <Map<String, dynamic>>[];
      return data
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    } catch (error) {
      if (!_isUnsupportedTitleSearchAction(error)) rethrow;
      store.markTitleActionUnsupported(node.id);
      return _fallbackNodeNovelsByTitle(node, store);
    }
  }

  /// 旧节点回退：拉整库列表交给端侧按书名模糊与文件夹子树过滤。
  Future<List<Map<String, dynamic>>> _fallbackNodeNovelsByTitle(
    NodeEndpoint node,
    _NodeTitleFallbackStore store,
  ) {
    final cached = store.payloadCache[node.id];
    if (cached != null &&
        DateTime.now().difference(cached.at) < _titleFallbackCacheTtl) {
      return Future<List<Map<String, dynamic>>>.value(cached.payloads);
    }
    return store.inFlight[node.id] ??=
        fetchNodeNovels(node).then((payloads) {
          store.payloadCache[node.id] = (
            at: DateTime.now(),
            payloads: payloads,
          );
          return payloads;
        }).whenComplete(() {
          store.inFlight.remove(node.id);
        });
  }

  /// 查询节点书库搜索索引状态。
  Future<Map<String, dynamic>> getNodeNovelSearchIndexStatus(
    NodeEndpoint node,
  ) async {
    final response = await callNodeAction(
      nodeId: node.id,
      action: NodeActions.getNovelSearchIndexStatus,
    );
    return _unwrapMap(response['data']);
  }

  /// 请求节点后台构建书库搜索索引（幂等；返回当前状态）。
  Future<Map<String, dynamic>> ensureNodeNovelSearchIndex(
    NodeEndpoint node, {
    bool force = false,
  }) async {
    final response = await callNodeAction(
      nodeId: node.id,
      action: NodeActions.ensureNovelSearchIndex,
      params: <String, dynamic>{'force': force},
      silent: true,
    );
    return _unwrapMap(response['data']);
  }
}

bool _isUnsupportedTitleSearchAction(Object error) {
  final message = error is NodeBusinessException
      ? error.message
      : error.toString();
  return message.contains('不支持的动作') ||
      message.contains('未知动作') ||
      message.contains('search_novels_by_title');
}

class _NodeTitleFallbackStore {
  /// 同一节点并发请求共用一次整库拉取。
  final Map<String, Future<List<Map<String, dynamic>>>> inFlight =
      <String, Future<List<Map<String, dynamic>>>>{};

  /// 节点整库列表短时缓存（按节点），供连续输入书名过滤复用。
  final Map<String, ({DateTime at, List<Map<String, dynamic>> payloads})>
  payloadCache =
      <String, ({DateTime at, List<Map<String, dynamic>> payloads})>{};

  /// 已确认不支持的节点与确认时间。
  final Map<String, DateTime> unsupportedAt = <String, DateTime>{};

  bool isTitleActionUnsupported(String nodeId) {
    final at = unsupportedAt[nodeId];
    if (at == null) return false;
    if (DateTime.now().difference(at) > _titleActionUnsupportedTtl) {
      unsupportedAt.remove(nodeId);
      return false;
    }
    return true;
  }

  void markTitleActionUnsupported(String nodeId) {
    unsupportedAt[nodeId] = DateTime.now();
  }

  void markTitleActionSupported(String nodeId) {
    unsupportedAt.remove(nodeId);
  }
}

Map<String, dynamic> _unwrapMap(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{};
}
