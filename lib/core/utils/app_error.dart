import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

enum AppErrorKind {
  offline,
  timeout,
  unauthorized,
  busy,
  notFound,
  cancelled,
  unknown,
}

/// 稳定错误分类码：日志、重试决策和跨端约定都依赖它，不解析文案。
enum AppErrorCode {
  networkUnavailable,
  connectTimeout,
  readTimeout,
  tlsFailure,
  unauthorized,
  forbidden,
  notFound,
  rateLimited,
  serverUnavailable,
  insecureTransport,
  cancelled,
  outcomeUnknown,
  unknown,
}

/// 面向用户的统一异常；原始堆栈只进日志，不在页面暴露地址、令牌和路径。
class AppError {
  const AppError({
    required this.kind,
    required this.message,
    this.code = AppErrorCode.unknown,
    this.retryable = true,
    this.cause,
  });

  final AppErrorKind kind;
  final String message;
  final AppErrorCode code;
  final bool retryable;
  final Object? cause;

  factory AppError.from(Object? error, {String? fallback}) {
    if (error is AppError) return error;
    if (error is NodeInsecureTransportException) {
      return AppError(
        kind: AppErrorKind.unknown,
        code: AppErrorCode.insecureTransport,
        message: '当前连接不安全，已阻止发送敏感信息',
        retryable: false,
        cause: error,
      );
    }
    if (error is NodeBusinessException) {
      if (error.statusCode == 401) {
        return AppError(
          kind: AppErrorKind.unauthorized,
          code: AppErrorCode.unauthorized,
          message: '节点授权已失效，请检查授权码后重试',
          retryable: false,
          cause: error,
        );
      }
      if (error.statusCode == 403) {
        return AppError(
          kind: AppErrorKind.unauthorized,
          code: AppErrorCode.forbidden,
          message: '节点拒绝了本次操作，请检查权限配置',
          retryable: false,
          cause: error,
        );
      }
      if (error.statusCode == 404) {
        return AppError(
          kind: AppErrorKind.notFound,
          code: AppErrorCode.notFound,
          message: '请求的内容不存在或已被删除',
          retryable: false,
          cause: error,
        );
      }
      if (error.statusCode == 429 || error.statusCode == 503) {
        final reason = _safeReason(error.message);
        return AppError(
          kind: AppErrorKind.busy,
          code: error.statusCode == 429
              ? AppErrorCode.rateLimited
              : AppErrorCode.serverUnavailable,
          message: reason.isEmpty ? '服务暂时繁忙，请稍后重试' : reason,
          cause: error,
        );
      }
      final reason = _safeReason(error.message);
      return AppError(
        kind: AppErrorKind.unknown,
        code: switch (error.statusCode) {
          502 || 504 => AppErrorCode.serverUnavailable,
          _ => AppErrorCode.unknown,
        },
        message: reason.isEmpty ? (fallback ?? '加载失败，请稍后重试') : reason,
        cause: error,
      );
    }
    if (error is DioException) {
      return _fromDio(error, fallback);
    }
    if (error is SocketException) {
      return AppError(
        kind: AppErrorKind.offline,
        code: AppErrorCode.networkUnavailable,
        message: '网络连接异常，请检查网络后重试',
        cause: error,
      );
    }
    if (error is HandshakeException) {
      return AppError(
        kind: AppErrorKind.offline,
        code: AppErrorCode.tlsFailure,
        message: '安全证书校验失败，请检查节点地址与证书配置',
        retryable: false,
        cause: error,
      );
    }
    if (error is TimeoutException) {
      return AppError(
        kind: AppErrorKind.timeout,
        code: AppErrorCode.readTimeout,
        message: '网络响应较慢，请稍后重试',
        cause: error,
      );
    }
    final text = error?.toString() ?? '';
    if (_looksOffline(text)) {
      return AppError(
        kind: AppErrorKind.offline,
        code: AppErrorCode.networkUnavailable,
        message: '网络不可用，请检查 Wi-Fi 或移动网络后重试',
        cause: error,
      );
    }
    if (text.contains('超时') || text.toLowerCase().contains('timed out')) {
      return AppError(
        kind: AppErrorKind.timeout,
        code: AppErrorCode.readTimeout,
        message: '请求超时，请检查网络或节点状态后重试',
        cause: error,
      );
    }
    if (text.contains('授权') || text.contains(' Unauthorized')) {
      return AppError(
        kind: AppErrorKind.unauthorized,
        code: AppErrorCode.unauthorized,
        message: '访问授权已失效，请检查登录状态或节点授权码',
        retryable: false,
        cause: error,
      );
    }
    final reason = _safeReason(text);
    return AppError(
      kind: AppErrorKind.unknown,
      message: reason.isEmpty ? (fallback ?? '加载失败，请稍后重试') : reason,
      cause: error,
    );
  }

  static AppError _fromDio(DioException error, String? fallback) {
    final status = error.response?.statusCode;
    if (status == 401) {
      return AppError(
        kind: AppErrorKind.unauthorized,
        code: AppErrorCode.unauthorized,
        message: '访问授权已失效，请检查登录状态或节点授权码',
        retryable: false,
        cause: error,
      );
    }
    if (status == 403) {
      return AppError(
        kind: AppErrorKind.unauthorized,
        code: AppErrorCode.forbidden,
        message: '访问授权已失效，请检查登录状态或节点授权码',
        retryable: false,
        cause: error,
      );
    }
    if (status == 404) {
      return AppError(
        kind: AppErrorKind.notFound,
        code: AppErrorCode.notFound,
        message: '请求的内容不存在或接口已更新',
        retryable: false,
        cause: error,
      );
    }
    if (status == 429) {
      return AppError(
        kind: AppErrorKind.busy,
        code: AppErrorCode.rateLimited,
        message: '服务暂时繁忙，正在等待恢复，请稍后重试',
        cause: error,
      );
    }
    if (status == 503) {
      return AppError(
        kind: AppErrorKind.busy,
        code: AppErrorCode.serverUnavailable,
        message: '服务暂时繁忙，正在等待恢复，请稍后重试',
        cause: error,
      );
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
        return AppError(
          kind: AppErrorKind.timeout,
          code: AppErrorCode.connectTimeout,
          message: '网络响应较慢，请检查信号或节点状态后重试',
          cause: error,
        );
      case DioExceptionType.receiveTimeout:
        return AppError(
          kind: AppErrorKind.timeout,
          code: AppErrorCode.readTimeout,
          message: '网络响应较慢，请检查信号或节点状态后重试',
          cause: error,
        );
      case DioExceptionType.sendTimeout:
      case DioExceptionType.transformTimeout:
        return AppError(
          kind: AppErrorKind.timeout,
          code: AppErrorCode.outcomeUnknown,
          message: '网络响应较慢，请先确认操作结果后再重试',
          cause: error,
        );
      case DioExceptionType.connectionError:
        return AppError(
          kind: AppErrorKind.offline,
          code: AppErrorCode.networkUnavailable,
          message: '无法连接服务，请检查网络或节点是否在线',
          cause: error,
        );
      case DioExceptionType.cancel:
        return AppError(
          kind: AppErrorKind.cancelled,
          code: AppErrorCode.cancelled,
          message: '请求已取消',
          retryable: false,
          cause: error,
        );
      case DioExceptionType.badCertificate:
        return AppError(
          kind: AppErrorKind.unknown,
          code: AppErrorCode.tlsFailure,
          message: '安全证书校验失败，请检查节点地址与证书配置',
          retryable: false,
          cause: error,
        );
      case DioExceptionType.badResponse:
        return AppError(
          kind: AppErrorKind.unknown,
          code: status != null && status >= 500
              ? AppErrorCode.serverUnavailable
              : AppErrorCode.unknown,
          message: status != null && status >= 500
              ? '服务暂时不可用（HTTP $status），请稍后重试'
              : (fallback ?? '请求未成功，请稍后重试'),
          cause: error,
        );
      case DioExceptionType.unknown:
        final inner = error.error;
        if (inner is SocketException || _looksOffline(error.toString())) {
          return AppError(
            kind: AppErrorKind.offline,
            code: AppErrorCode.networkUnavailable,
            message: '网络连接已中断，恢复后会自动重新加载',
            cause: error,
          );
        }
        return AppError(
          kind: AppErrorKind.unknown,
          message: fallback ?? '加载失败，请稍后重试',
          cause: error,
        );
    }
  }

  static bool _looksOffline(String text) {
    final lower = text.toLowerCase();
    return text.contains('网络不可用') ||
        text.contains('连接失败') ||
        text.contains('连接被拒绝') ||
        lower.contains('socketexception') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection reset') ||
        lower.contains('broken pipe') ||
        lower.contains('failed host lookup');
  }

  static String _safeReason(String raw) {
    var text = raw.trim();
    if (text.startsWith('Exception: ')) text = text.substring(11);
    if (text.startsWith('StateError: ')) text = text.substring(11);
    if (text.startsWith('Bad state: ')) text = text.substring(11);
    text = text.replaceAll(
      RegExp(
        r'(password|passwd|token|auth_code|authorization)\s*[=:]\s*\S+',
        caseSensitive: false,
      ),
      r'$1=***',
    );
    if (text.length > 180) text = '${text.substring(0, 180)}…';
    if (RegExp(
      r'(dioexception|socketexception|stacktrace|/users/|https?://)',
      caseSensitive: false,
    ).hasMatch(text)) {
      return '';
    }
    return text;
  }

  @override
  String toString() => message;
}
