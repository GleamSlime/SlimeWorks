import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/network_monitor.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/app_error.dart';

void main() {
  group('AppError', () {
    test('无网与连接拒绝提示检查网络，不展示原始异常', () {
      final error = AppError.from(
        const SocketException('Connection refused'),
      );
      expect(error.kind, AppErrorKind.offline);
      expect(error.retryable, isTrue);
      expect(error.message, contains('网络'));
      expect(error.message, isNot(contains('SocketException')));
    });

    test('连接超时与接收超时可重试', () {
      final connect = AppError.from(
        DioException(
          requestOptions: RequestOptions(path: '/node/call'),
          type: DioExceptionType.connectionTimeout,
        ),
      );
      final receive = AppError.from(
        TimeoutException('receive'),
      );
      expect(connect.kind, AppErrorKind.timeout);
      expect(receive.kind, AppErrorKind.timeout);
      expect(connect.retryable, isTrue);
      expect(receive.retryable, isTrue);
    });

    test('授权失败不自动重试，繁忙与节点错误保留可读原因', () {
      final unauthorized = AppError.from(
        const NodeBusinessException(401, '授权码错误'),
      );
      final busy = AppError.from(
        const NodeBusinessException(503, '节点繁忙'),
      );
      expect(unauthorized.kind, AppErrorKind.unauthorized);
      expect(unauthorized.retryable, isFalse);
      expect(busy.kind, AppErrorKind.busy);
      expect(busy.message, '节点繁忙');
    });

    test('稳定错误码覆盖限流、服务不可用、结果未知与不安全传输', () {
      expect(
        AppError.from(const NodeBusinessException(429, 'too many')).code,
        AppErrorCode.rateLimited,
      );
      expect(
        AppError.from(const NodeBusinessException(503, '维护中')).code,
        AppErrorCode.serverUnavailable,
      );
      expect(
        AppError.from(const NodeBusinessException(403, '无权限')).code,
        AppErrorCode.forbidden,
      );
      final connect = AppError.from(
        DioException(
          requestOptions: RequestOptions(path: '/node/call'),
          type: DioExceptionType.connectionTimeout,
        ),
      );
      final receive = AppError.from(
        DioException(
          requestOptions: RequestOptions(path: '/node/call'),
          type: DioExceptionType.receiveTimeout,
        ),
      );
      final send = AppError.from(
        DioException(
          requestOptions: RequestOptions(path: '/node/call'),
          type: DioExceptionType.sendTimeout,
        ),
      );
      expect(connect.code, AppErrorCode.connectTimeout);
      expect(receive.code, AppErrorCode.readTimeout);
      expect(send.code, AppErrorCode.outcomeUnknown);
      final insecure = AppError.from(const NodeInsecureTransportException());
      expect(insecure.code, AppErrorCode.insecureTransport);
      expect(insecure.retryable, isFalse);
    });

    test('未知异常使用通用文案并脱敏', () {
      final error = AppError.from(
        Exception('password=super-secret-token'),
      );
      expect(error.kind, AppErrorKind.unknown);
      expect(error.message, isNot(contains('super-secret')));
    });
  });

  group('NetworkTransitionTracker', () {
    test('只在真实的断网恢复时发出恢复信号', () {
      final tracker = NetworkTransitionTracker();
      expect(tracker.update([ConnectivityResult.none]), isFalse);
      expect(tracker.update([ConnectivityResult.wifi]), isTrue);
      expect(tracker.update([ConnectivityResult.mobile]), isFalse);
      expect(tracker.update([ConnectivityResult.none]), isFalse);
      expect(tracker.update([ConnectivityResult.ethernet]), isTrue);
    });

    test('首次有网不算恢复，避免页面初始化重复请求', () {
      final tracker = NetworkTransitionTracker();
      expect(tracker.update([ConnectivityResult.wifi]), isFalse);
    });
  });
}
