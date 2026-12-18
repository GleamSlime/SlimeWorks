part of 'node_settings_service.dart';

/// 小说详情与阅读时长统计的节点调用。
extension NodeNovelDetailsOps on NodeSettingsService {
  Future<Map<String, dynamic>> fetchNodeNovelDetails({
    required String nodeId,
    required String novelId,
  }) async {
    final node = getNodeById(nodeId);
    if (node == null) {
      throw StateError('节点不存在: $nodeId');
    }
    final response = await _callNode(
      node: node,
      action: NodeActions.getNovelDetails,
      params: <String, dynamic>{'novel_id': novelId},
    );
    final data = response['data'];
    if (data is! Map) {
      return <String, dynamic>{};
    }
    return Map<String, dynamic>.from(data);
  }

  Future<Map<String, int>> fetchNodeNovelReadingStats({
    required String nodeId,
  }) async {
    final node = getNodeById(nodeId);
    if (node == null) {
      throw StateError('节点不存在: $nodeId');
    }
    final response = await _callNode(
      node: node,
      action: NodeActions.getNovelReadingStats,
      params: const <String, dynamic>{},
    );
    final data = response['data'];
    if (data is! Map) {
      return <String, int>{};
    }
    final result = <String, int>{};
    for (final entry in data.entries) {
      final value = entry.value;
      final parsed = value is num
          ? value.toInt()
          : int.tryParse(value.toString());
      if (parsed != null && parsed > 0) {
        result[entry.key.toString()] = parsed;
      }
    }
    return result;
  }

  /// 获取节点推荐分页。
  ///
  /// 旧节点不认识 `recommend_novels` 时应把推荐置空而不是把节点标成故障，
  /// 因此走 `silent: true`，由调用方识别「不支持的动作」并降级为空状态。
  Future<Map<String, dynamic>> fetchNodeNovelRecommendations({
    required String nodeId,
    required int offset,
    required int limit,
  }) async {
    final node = getNodeById(nodeId);
    if (node == null) {
      throw StateError('节点不存在: $nodeId');
    }
    final response = await _callNode(
      node: node,
      action: NodeActions.recommendNovels,
      params: <String, dynamic>{'offset': offset, 'limit': limit},
      silent: true,
    );
    final data = response['data'];
    if (data is! Map) {
      return <String, dynamic>{};
    }
    return Map<String, dynamic>.from(data);
  }

  Future<int> addNodeNovelReadingSeconds({
    required String nodeId,
    required String novelId,
    required int seconds,
  }) async {
    if (seconds <= 0) return 0;
    final node = getNodeById(nodeId);
    if (node == null) {
      throw StateError('节点不存在: $nodeId');
    }
    final response = await _callNode(
      node: node,
      action: NodeActions.addNovelReadingSeconds,
      params: <String, dynamic>{'novel_id': novelId, 'seconds': seconds},
    );
    final data = response['data'];
    if (data is Map) {
      final value = data['reading_seconds'];
      final parsed = value is num
          ? value.toInt()
          : int.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return seconds;
  }
}
