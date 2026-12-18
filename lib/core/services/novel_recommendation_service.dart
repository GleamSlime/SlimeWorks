import 'dart:convert';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as novel_api;

/// 单条推荐结果：只携带 id / 分数 / 理由，完整元数据由客户端从已加载书库解析。
class NovelRecommendationItem {
  const NovelRecommendationItem({
    required this.novelId,
    required this.score,
    required this.reason,
  });

  final String novelId;
  final double score;
  final String reason;

  /// 从节点/FFI 返回的 JSON 解析单条推荐，缺失字段按空值与 0 分兜底。
  factory NovelRecommendationItem.fromJson(Map<String, dynamic> raw) {
    final scoreValue = raw['score'];
    return NovelRecommendationItem(
      novelId: raw['novel_id']?.toString() ?? '',
      score: scoreValue is num
          ? scoreValue.toDouble()
          : double.tryParse(scoreValue?.toString() ?? '') ?? 0,
      reason: raw['reason']?.toString() ?? '',
    );
  }
}

/// 推荐分页结果（与 Rust `RecommendationPage` JSON 字段一致）。
class NovelRecommendationPage {
  const NovelRecommendationPage({
    required this.items,
    required this.offset,
    required this.limit,
    required this.total,
    required this.hasMore,
  });

  final List<NovelRecommendationItem> items;
  final int offset;
  final int limit;
  final int total;
  final bool hasMore;

  /// 构造空推荐页，保留请求的 offset 与 limit。
  factory NovelRecommendationPage.empty({
    required int offset,
    required int limit,
  }) => NovelRecommendationPage(
    items: const <NovelRecommendationItem>[],
    offset: offset,
    limit: limit,
    total: 0,
    hasMore: false,
  );

  /// 解析推荐分页 JSON，过滤空 id 并兼容缺失字段与 has_more 回退。
  factory NovelRecommendationPage.fromJson(
    Map<String, dynamic> raw, {
    required int requestedOffset,
    required int requestedLimit,
  }) {
    final rawItems = raw['items'];
    final items = <NovelRecommendationItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map) {
          final item = NovelRecommendationItem.fromJson(
            Map<String, dynamic>.from(entry),
          );
          if (item.novelId.isNotEmpty) items.add(item);
        }
      }
    }
    final offset = _parseInt(raw['offset'], requestedOffset);
    final limit = _parseInt(raw['limit'], requestedLimit);
    final total = _parseInt(raw['total'], items.length);
    final hasMoreRaw = raw['has_more'];
    final hasMore = hasMoreRaw is bool
        ? hasMoreRaw
        : (offset + items.length) < total;
    return NovelRecommendationPage(
      items: items,
      offset: offset,
      limit: limit,
      total: total,
      hasMore: hasMore,
    );
  }

  /// 解析推荐分页 JSON 字符串，非对象时返回空页。
  factory NovelRecommendationPage.fromJsonString(
    String raw, {
    required int requestedOffset,
    required int requestedLimit,
  }) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return NovelRecommendationPage.empty(
        offset: requestedOffset,
        limit: requestedLimit,
      );
    }
    return NovelRecommendationPage.fromJson(
      Map<String, dynamic>.from(decoded),
      requestedOffset: requestedOffset,
      requestedLimit: requestedLimit,
    );
  }

  /// 将 JSON 数字或字符串解析为整数，失败时使用兜底值。
  static int _parseInt(Object? raw, int fallback) {
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? fallback;
  }
}

/// 推荐数据源：本机走异步 FFI，远程节点走 `recommend_novels` action。
class NovelRecommendationService {
  NovelRecommendationService({NodeSettingsService? nodeSettingsService})
    : _nodeSettingsService = nodeSettingsService;

  final NodeSettingsService? _nodeSettingsService;

  NodeSettingsService get _nodes {
    final injected = _nodeSettingsService;
    if (injected != null) return injected;
    return getIt<NodeSettingsService>();
  }

  /// 本机推荐分页。
  Future<NovelRecommendationPage> fetchLocal({
    required int offset,
    required int limit,
  }) async {
    final raw = await novel_api.getNovelRecommendations(
      offset: offset,
      limit: limit,
    );
    return NovelRecommendationPage.fromJsonString(
      raw,
      requestedOffset: offset,
      requestedLimit: limit,
    );
  }

  /// 节点推荐分页；旧节点不支持时由上层捕获错误并置空。
  Future<NovelRecommendationPage> fetchFromNode({
    required String nodeId,
    required int offset,
    required int limit,
  }) async {
    final raw = await _nodes.fetchNodeNovelRecommendations(
      nodeId: nodeId,
      offset: offset,
      limit: limit,
    );
    return NovelRecommendationPage.fromJson(
      raw,
      requestedOffset: offset,
      requestedLimit: limit,
    );
  }
}
