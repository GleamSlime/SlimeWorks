import 'dart:convert';

import 'package:slime_rust/rust/api/widget.dart' as rust_widget;

import '../node/node_actions.dart';
import '../node/node_settings_service.dart';
import 'widget_snapshot.dart';
import 'widget_snapshot_fetcher.dart';

/// 复用节点服务的候选地址、鉴权摘要、超时和响应解包。
class NodeWidgetSnapshotFetcher implements WidgetSnapshotFetcher {
  NodeWidgetSnapshotFetcher({
    required NodeSettingsService nodes,
    this.prepareLocal,
  }) : _nodes = nodes;

  final NodeSettingsService _nodes;

  /// 复用现有服务的初始化兜底；只恢复配置和数据库，不主动开始抓取。
  final Future<void> Function(String kind)? prepareLocal;

  static const String action = NodeActions.widgetGetSnapshot;

  @override
  Future<Map<String, dynamic>> fetch({
    required String kind,
    required String nodeId,
    required bool local,
    String did = '',
  }) async {
    try {
      if (local) {
        // 本机直接调用同一 Rust 聚合，不依赖本地 HTTP 服务是否已启动。
        await prepareLocal?.call(kind);
        final raw = rust_widget.widgetGetSnapshot(kind: kind, did: did);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          throw const FormatException('Widget 快照不是 JSON 对象');
        }
        return normalizeWidgetSnapshotResponse(
          Map<String, dynamic>.from(decoded),
        );
      }
      final params = <String, dynamic>{'kind': kind, 'did': did};
      final response = await _nodes.callNodeAction(
        nodeId: nodeId,
        action: action,
        params: params,
        silent: true,
      );
      return normalizeWidgetSnapshotResponse(response);
    } on WidgetSnapshotFetchException {
      rethrow;
    } catch (error) {
      throw WidgetSnapshotFetchException(
        WidgetSnapshotFetchException.classify(error),
      );
    }
  }
}
