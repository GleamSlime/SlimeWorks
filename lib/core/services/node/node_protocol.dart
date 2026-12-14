import 'dart:io';

import 'package:dio/dio.dart';

/// 节点 HTTP 地址规则：所有候选地址和媒体 URL 共用同一规范化口径。
abstract final class NodeUrls {
  static const int defaultPort = 17888;
  static const String callPath = '/node/call';

  static String normalize(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '';

    var withScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
        ? trimmed
        : 'http://$trimmed';
    while (withScheme.endsWith('/')) {
      withScheme = withScheme.substring(0, withScheme.length - 1);
    }
    for (final suffix in const [callPath, '/health', '/node']) {
      if (withScheme.endsWith(suffix)) {
        withScheme = withScheme.substring(0, withScheme.length - suffix.length);
        break;
      }
    }
    if (withScheme.endsWith('/')) {
      withScheme = withScheme.substring(0, withScheme.length - 1);
    }
    return withScheme;
  }

  static String call(String baseUrl) => '${normalize(baseUrl)}$callPath';

  static List<String> callCandidates(String baseUrl) {
    final normalized = normalize(baseUrl);
    if (normalized.isEmpty) return const [];

    final uri = Uri.tryParse(normalized);
    if (uri == null) return [call(normalized)];

    final candidates = <String>{call(uri.toString())};
    if (!uri.hasPort) {
      candidates.add(call(uri.replace(port: defaultPort).toString()));
    }
    return candidates.toList(growable: false);
  }

  static String baseFromCall(String url) {
    return url.endsWith(callPath)
        ? url.substring(0, url.length - callPath.length)
        : url;
  }

  static String hostOf(String baseUrl) => Uri.tryParse(baseUrl)?.host ?? '';

  /// 密码只允许经 HTTPS 或本机回环 HTTP 发送；是否位于可信反向代理之后
  /// 由节点管理员在服务端显式声明，客户端请求头不能提升可信度。
  static bool isSecretTransportSafe(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    if (uri.scheme != 'http') return false;
    final host = uri.host.toLowerCase();
    return host == 'localhost' ||
        host == '::1' ||
        (InternetAddress.tryParse(host)?.isLoopback ?? false);
  }
}

/// 节点请求重试边界：只允许安全的传输失败换地址，不重放可能已受理的写请求。
abstract final class NodeRetryPolicy {
  static bool canFallback(Object error) {
    if (error is! DioException) return false;
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout;
  }

  static bool isBusy(DioException error) {
    final status = error.response?.statusCode;
    return status == 503 || status == 429;
  }
}
