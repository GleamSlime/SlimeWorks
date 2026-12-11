/// Rust/节点快照读取端口。FRB 生成后可注入本机直连实现，无需改动协调器。
abstract interface class WidgetSnapshotFetcher {
  Future<Map<String, dynamic>> fetch({
    required String kind,
    required String nodeId,
    required bool local,
    String did = '',
  });
}

/// 不保留底层异常原文：其中可能含 URL、授权头或节点返回的敏感信息。
class WidgetSnapshotFetchException implements Exception {
  const WidgetSnapshotFetchException(this.code);

  const WidgetSnapshotFetchException.offline([Object? _]) : code = 'offline';

  const WidgetSnapshotFetchException.unauthorized([Object? _])
    : code = 'unauthorized';

  const WidgetSnapshotFetchException.unsupported([Object? _])
    : code = 'unsupported';

  final String code;

  static String classify(Object error) {
    if (error is WidgetSnapshotFetchException) return error.code;
    // 避免为判断状态码而引入 Dio/NodeSettings 的完整依赖图。
    final status = _httpStatus(error);
    if (status == 401 || status == 403) return 'unauthorized';
    if (status == 404 || status == 501) return 'unsupported';
    final text = error.toString().toLowerCase();
    if (text.contains('unsupported') ||
        text.contains('unknown action') ||
        text.contains('not found') ||
        text.contains('不支持') ||
        text.contains('未注册')) {
      return 'unsupported';
    }
    if (text.contains('401') ||
        text.contains('403') ||
        text.contains('unauthorized')) {
      return 'unauthorized';
    }
    return 'offline';
  }

  static int _httpStatus(Object error) {
    try {
      final dynamic response = (error as dynamic).response;
      final dynamic statusCode = response?.statusCode;
      return statusCode is int ? statusCode : 0;
    } catch (_) {
      return 0;
    }
  }
}
