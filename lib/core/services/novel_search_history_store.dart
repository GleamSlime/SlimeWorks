import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'node/node_actions.dart';
import 'node/node_settings_service.dart';

/// 书库搜索历史存储：本机模式落 SharedPreferences，远程节点保存到节点并跨设备同步。
class NovelSearchHistoryStore {
  NovelSearchHistoryStore({required NodeSettingsService nodeService})
    : _nodeService = nodeService;

  static const String prefsKey = 'library_search_history';
  static const int limit = 20;

  final NodeSettingsService _nodeService;

  Future<List<String>> load({String? remoteNodeId}) async {
    if (_hasRemoteNode(remoteNodeId)) {
      final response = await _nodeService.callNodeAction(
        nodeId: remoteNodeId!,
        action: NodeActions.getNovelSearchHistory,
        silent: true,
      );
      return _decodeItems(response['data']);
    }
    final prefs = await SharedPreferences.getInstance();
    return _decodeLocal(prefs.getString(prefsKey));
  }

  Future<List<String>> add(String keyword, {String? remoteNodeId}) async {
    final normalized = keyword.trim();
    if (_hasRemoteNode(remoteNodeId)) {
      final response = await _nodeService.callNodeAction(
        nodeId: remoteNodeId!,
        action: NodeActions.addNovelSearchHistory,
        params: <String, dynamic>{'keyword': normalized},
        silent: true,
      );
      return _decodeItems(response['data']);
    }
    final prefs = await SharedPreferences.getInstance();
    final next = _normalize([
      normalized,
      ..._decodeLocal(prefs.getString(prefsKey)),
    ]);
    await prefs.setString(prefsKey, jsonEncode(next));
    return next;
  }

  Future<void> clear({String? remoteNodeId}) async {
    if (_hasRemoteNode(remoteNodeId)) {
      await _nodeService.callNodeAction(
        nodeId: remoteNodeId!,
        action: NodeActions.clearNovelSearchHistory,
        silent: true,
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  static bool _hasRemoteNode(String? nodeId) =>
      nodeId != null && nodeId.trim().isNotEmpty;

  static List<String> _decodeItems(Object? raw) {
    if (raw is! Map) return const <String>[];
    final list = raw['items'];
    if (list is! List) return const <String>[];
    return _normalize(list.whereType<String>());
  }

  static List<String> _decodeLocal(String? raw) {
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return _normalize(decoded.whereType<String>());
    } on FormatException {
      return const <String>[];
    }
  }

  static List<String> _normalize(Iterable<String> values) {
    final items = <String>[];
    for (final value in values) {
      final keyword = value.trim();
      if (keyword.isEmpty || items.contains(keyword)) continue;
      items.add(keyword);
      if (items.length >= limit) break;
    }
    return items;
  }
}
