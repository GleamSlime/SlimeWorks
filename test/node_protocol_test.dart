import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_protocol.dart';

void main() {
  group('NodeUrls', () {
    test('规范化协议、尾部斜杠和常见节点路径', () {
      expect(NodeUrls.normalize('  192.168.1.8:17888/node/call/  '), 'http://192.168.1.8:17888');
      expect(NodeUrls.normalize('https://example.com/health'), 'https://example.com');
      expect(NodeUrls.call('192.168.1.8'), 'http://192.168.1.8/node/call');
      expect(NodeUrls.callCandidates('192.168.1.8').last, 'http://192.168.1.8:17888/node/call');
    });

    test('未显式填写端口时提供默认端口候选并去重', () {
      expect(
        NodeUrls.callCandidates('http://192.168.1.8'),
        {
          'http://192.168.1.8/node/call',
          'http://192.168.1.8:17888/node/call',
        },
      );
      expect(NodeUrls.callCandidates('http://192.168.1.8:18000'), ['http://192.168.1.8:18000/node/call']);
      expect(NodeUrls.baseFromCall('http://host:17888/node/call'), 'http://host:17888');
    });
  });

  group('NodeRetryPolicy', () {
    test('只有建连失败允许切换地址，避免重放已受理的写请求', () {
      expect(NodeRetryPolicy.canFallback(_error(DioExceptionType.connectionError)), isTrue);
      expect(NodeRetryPolicy.canFallback(_error(DioExceptionType.connectionTimeout)), isTrue);
      expect(NodeRetryPolicy.canFallback(_error(DioExceptionType.receiveTimeout)), isFalse);
      expect(NodeRetryPolicy.canFallback(_error(DioExceptionType.sendTimeout)), isFalse);
    });

    test('503 和 429 属于节点繁忙，其余 HTTP 错误不是', () {
      expect(NodeRetryPolicy.isBusy(_error(DioExceptionType.badResponse, 503)), isTrue);
      expect(NodeRetryPolicy.isBusy(_error(DioExceptionType.badResponse, 429)), isTrue);
      expect(NodeRetryPolicy.isBusy(_error(DioExceptionType.badResponse, 500)), isFalse);
    });
  });
}

DioException _error(DioExceptionType type, [int? status]) {
  return DioException(
    requestOptions: RequestOptions(path: '/node/call'),
    type: type,
    response: status == null
        ? null
        : Response<dynamic>(
            requestOptions: RequestOptions(path: '/node/call'),
            statusCode: status,
          ),
  );
}
