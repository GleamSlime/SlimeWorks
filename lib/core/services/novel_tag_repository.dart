import 'dart:convert';

import 'package:slime_works/core/models/novel_tag_rule.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/mock/seams/novel_tag_api_seam.dart' as novel_seam;

/// 书库标签规则与扫描任务的数据入口（本机 FFI / 远程节点 action 统一抽象）。
abstract class NovelTagRepository {
  Future<List<NovelTagRule>> listRules();

  Future<NovelTagRule> saveRule(NovelTagRule rule);

  Future<int> deleteRule(String ruleId);

  Future<TagScanStatus> startScan(String ruleId);

  /// 查询扫描状态；[jobId] 为空时查询当前/最近一次任务，无任务返回 null。
  Future<TagScanStatus?> fetchScanStatus({String? jobId});
}

/// 按当前节点模式路由到本机 FFI 或远程节点 action 的实现。
///
/// 远程模式下节点执行扫描并只返回进度/结果，客户端不会拉取全库正文。
class NodeAwareNovelTagRepository implements NovelTagRepository {
  NodeAwareNovelTagRepository({required this.nodeService});

  final NodeSettingsService nodeService;

  String? _remoteNodeId() {
    if (!nodeService.isRemoteMode) return null;
    final nodeId = nodeService.activeNodeId.value.trim();
    return nodeId.isEmpty ? null : nodeId;
  }

  @override
  Future<List<NovelTagRule>> listRules() async {
    final nodeId = _remoteNodeId();
    if (nodeId == null) {
      final raw = await novel_seam.listNovelTagRules();
      return _decodeRuleList(jsonDecode(raw));
    }
    final response = await nodeService.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.listNovelTagRules,
    );
    return _decodeRuleList(response['data']);
  }

  @override
  Future<NovelTagRule> saveRule(NovelTagRule rule) async {
    final nodeId = _remoteNodeId();
    if (nodeId == null) {
      final raw = await novel_seam.saveNovelTagRule(
        ruleJson: jsonEncode(rule.toJson()),
      );
      return NovelTagRule.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    }
    final response = await nodeService.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.saveNovelTagRule,
      params: <String, dynamic>{'rule': rule.toJson()},
    );
    return NovelTagRule.fromJson(_unwrapRule(response['data']));
  }

  @override
  Future<int> deleteRule(String ruleId) async {
    final nodeId = _remoteNodeId();
    if (nodeId == null) {
      return novel_seam.deleteNovelTagRule(ruleId: ruleId);
    }
    final response = await nodeService.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.deleteNovelTagRule,
      params: <String, dynamic>{'rule_id': ruleId},
    );
    final data = response['data'];
    final removed = data is Map ? data['removed_books'] : null;
    if (removed is num) return removed.toInt();
    return int.tryParse(removed?.toString() ?? '') ?? 0;
  }

  @override
  Future<TagScanStatus> startScan(String ruleId) async {
    final nodeId = _remoteNodeId();
    if (nodeId == null) {
      final raw = await novel_seam.startNovelTagScan(ruleId: ruleId);
      return _decodeStatus(jsonDecode(raw));
    }
    final response = await nodeService.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.startNovelTagScan,
      params: <String, dynamic>{'rule_id': ruleId},
    );
    return _decodeStatus(response['data']);
  }

  @override
  Future<TagScanStatus?> fetchScanStatus({String? jobId}) async {
    final nodeId = _remoteNodeId();
    if (nodeId == null) {
      final raw = await novel_seam.getNovelTagScanStatus(jobId: jobId);
      final decoded = jsonDecode(raw);
      if (decoded == null) return null;
      return _decodeStatus(decoded);
    }
    final response = await nodeService.callNodeAction(
      nodeId: nodeId,
      action: NodeActions.getNovelTagScanStatus,
      params: <String, dynamic>{
        if (jobId != null && jobId.isNotEmpty) 'job_id': jobId,
      },
    );
    final data = response['data'];
    final payload = data is Map && data['status'] is Map
        ? data['status']
        : data;
    if (payload == null) return null;
    if (payload is Map && payload.isEmpty) return null;
    return _decodeStatus(payload);
  }

  List<NovelTagRule> _decodeRuleList(dynamic payload) {
    final list = payload is Map
        ? (payload['rules'] as List<dynamic>? ?? const <dynamic>[])
        : (payload as List<dynamic>? ?? const <dynamic>[]);
    return list
        .whereType<Map>()
        .map((item) => NovelTagRule.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false);
  }

  Map<String, dynamic> _unwrapRule(dynamic payload) {
    if (payload is Map && payload['rule'] is Map) {
      return Map<String, dynamic>.from(payload['rule'] as Map);
    }
    return Map<String, dynamic>.from(payload as Map);
  }

  TagScanStatus _decodeStatus(dynamic payload) {
    if (payload is Map && payload['status'] is Map) {
      return TagScanStatus.fromJson(
        Map<String, dynamic>.from(payload['status'] as Map),
      );
    }
    return TagScanStatus.fromJson(
      Map<String, dynamic>.from(payload as Map),
    );
  }
}
