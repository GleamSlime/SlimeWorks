/// 秘密 action 在离开客户端前被传输策略拒绝，不包含任何请求参数。
class NodeInsecureTransportException implements Exception {
  const NodeInsecureTransportException();

  @override
  String toString() => 'markdown_backup_insecure_transport';
}

/// 节点业务失败异常：HTTP 状态是 5xx/4xx，但响应体里带着节点写给用户的错误文案。
///
/// 之所以不复用 DioException：Dio 的默认 validateStatus 会在读到业务文案之前先抛出
/// 一大段「status code of 500 …」的样板文本，调用方想按文案判断（例如远程导入时认
/// 「该文件夹已导入」做去重）根本无从下手。这个类型只带节点原文与状态码。
class NodeBusinessException implements Exception {
  const NodeBusinessException(this.statusCode, this.message);

  /// 节点回应的 HTTP 状态码。
  final int statusCode;

  /// 节点响应体里的 error 字段原文。
  final String message;

  @override
  String toString() => '节点返回失败(HTTP $statusCode): $message';
}
