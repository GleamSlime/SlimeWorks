import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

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
  Future<List<Map<String, dynamic>>> searchNodeNovelsByTitle(
    NodeEndpoint node,
    String keyword, {
    String? folderId,
  }) async {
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
    final data = response['data'];
    if (data is! List) return <Map<String, dynamic>>[];
    return data
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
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

Map<String, dynamic> _unwrapMap(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{};
}
