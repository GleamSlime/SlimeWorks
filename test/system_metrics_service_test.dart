import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/utils/logger.dart';

Future<HttpServer> _startNode(
  int port, {
  Duration delay = Duration.zero,
  bool Function()? healthy,
  required Map<String, dynamic> Function() data,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((request) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    request.response.headers.contentType = ContentType.json;
    if (healthy?.call() == false) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      request.response.write(
        jsonEncode(<String, dynamic>{
          'success': false,
          'error': {'message': '节点暂不可用'},
        }),
      );
    } else {
      request.response.write(
        jsonEncode(<String, dynamic>{'success': true, 'data': data()}),
      );
    }
    await request.response.close();
  });
  return server;
}

NodeEndpoint _endpoint(String id, int port) =>
    NodeEndpoint(id: id, name: id, apiBaseUrl: 'http://127.0.0.1:$port');

Map<String, dynamic> _metrics({
  required double cpu,
  required int requests,
  bool withNodeStats = true,
}) {
  return <String, dynamic>{
    'cpu_usage_percent': cpu,
    'memory_used_mb': 4096,
    'memory_total_mb': 16384,
    'rx_kbps': 999,
    'tx_kbps': 888,
    if (withNodeStats) ...<String, dynamic>{
      'node_requests_total': requests,
      'node_uplink_bytes': requests * 100,
      'node_downlink_bytes': requests * 200,
    },
  };
}

void main() {
  test('切换节点后旧节点迟到响应不能覆盖新节点指标', () async {
    final serverA = await _startNode(
      0,
      delay: const Duration(milliseconds: 250),
      data: () => _metrics(cpu: 91, requests: 999),
    );
    final serverB = await _startNode(
      0,
      data: () => _metrics(cpu: 22, requests: 20),
    );
    addTearDown(() async {
      await serverA.close(force: true);
      await serverB.close(force: true);
    });

    final settings = NodeSettingsService();
    settings.remoteNodes.addAll([
      _endpoint('a', serverA.port),
      _endpoint('b', serverB.port),
    ]);
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    settings.activeNodeId.value = 'a';
    final slowA = metrics.refreshForTest();
    await Future<void>.delayed(const Duration(milliseconds: 40));

    settings.activeNodeId.value = 'b';
    await metrics.refreshForTest();
    expect(metrics.lastSnapshot?.cpuUsagePercent, 22);
    expect(metrics.nodeRequestCount, 20);
    expect(metrics.hasError, isFalse);

    await slowA;
    expect(metrics.lastSnapshot?.cpuUsagePercent, 22);
    expect(metrics.nodeRequestCount, 20);
    expect(metrics.cpuHistory, [22]);
    expect(metrics.hasError, isFalse);
  });

  test('A→B→A 回切时即使旧 A 仍在途，也立即清除 B 的快照和历史', () async {
    final serverA = await _startNode(
      0,
      delay: const Duration(milliseconds: 300),
      data: () => _metrics(cpu: 91, requests: 999),
    );
    final serverB = await _startNode(
      0,
      data: () => _metrics(cpu: 22, requests: 20),
    );
    addTearDown(() async {
      await serverA.close(force: true);
      await serverB.close(force: true);
    });

    final settings = NodeSettingsService();
    settings.remoteNodes.addAll([
      _endpoint('a', serverA.port),
      _endpoint('b', serverB.port),
    ]);
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    settings.activeNodeId.value = 'a';
    final slowA = metrics.refreshForTest();
    await Future<void>.delayed(const Duration(milliseconds: 40));

    settings.activeNodeId.value = 'b';
    await metrics.refreshForTest();
    expect(metrics.lastSnapshot?.cpuUsagePercent, 22);
    expect(metrics.cpuHistory, [22]);

    settings.activeNodeId.value = 'a';
    // 旧 A 仍在途，本轮不能发起第二个 A 请求，但来源切换必须先清空 B 数据。
    await metrics.refreshForTest();
    expect(metrics.lastSnapshot, isNull);
    expect(metrics.nodeRequestCount, 0);
    expect(metrics.cpuHistory, isEmpty);
    expect(metrics.memHistory, isEmpty);
    expect(metrics.rxHistory, isEmpty);
    expect(metrics.txHistory, isEmpty);
    expect(metrics.reqHistory, isEmpty);
    expect(metrics.hasError, isFalse);

    await slowA;
    expect(metrics.lastSnapshot, isNull);
    expect(metrics.cpuHistory, isEmpty);
  });

  test('节点断连标记错误且不伪造采样，恢复后清除错误并更新快照', () async {
    var healthy = true;
    final server = await _startNode(
      0,
      healthy: () => healthy,
      data: () => _metrics(cpu: 42, requests: 3),
    );
    addTearDown(() => server.close(force: true));

    final settings = NodeSettingsService();
    settings.remoteNodes.add(_endpoint('flaky', server.port));
    settings.activeNodeId.value = 'flaky';
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    await metrics.refreshForTest();
    expect(metrics.lastSnapshot?.cpuUsagePercent, 42);
    expect(metrics.hasError, isFalse);
    final cpuSamples = List<double>.from(metrics.cpuHistory);

    healthy = false;
    await metrics.refreshForTest();
    expect(metrics.hasError, isTrue);
    // 保留最后一次快照仅用于历史/恢复前状态，不把它当成新的成功采样。
    expect(metrics.lastSnapshot?.cpuUsagePercent, 42);
    expect(metrics.cpuHistory, cpuSamples);

    healthy = true;
    await metrics.refreshForTest();
    expect(metrics.hasError, isFalse);
    expect(metrics.lastSnapshot?.cpuUsagePercent, 42);
    expect(metrics.cpuHistory, [...cpuSamples, 42]);
  });

  test('单次监控采集失败保留错误态，但不按 ERROR 上报', () async {
    final server = await _startNode(
      0,
      healthy: () => false,
      data: () => _metrics(cpu: 42, requests: 3),
    );
    addTearDown(() => server.close(force: true));
    final levels = <String>[];
    Loggers.debugSink = (level, message, error, stackTrace) {
      if (message.contains('系统资源快照采集失败')) levels.add(level);
    };
    addTearDown(() => Loggers.debugSink = null);

    final settings = NodeSettingsService();
    settings.remoteNodes.add(_endpoint('flaky', server.port));
    settings.activeNodeId.value = 'flaky';
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    await metrics.refreshForTest();

    expect(metrics.hasError, isTrue);
    expect(levels, hasLength(1));
    expect(levels.single, isNot('error'));
  });

  test('旧节点缺累计字段时基础指标成功且统计标记不可用', () async {
    final server = await _startNode(
      0,
      data: () => _metrics(cpu: 31, requests: 1, withNodeStats: false),
    );
    addTearDown(() => server.close(force: true));

    final settings = NodeSettingsService();
    settings.remoteNodes.add(_endpoint('old', server.port));
    settings.activeNodeId.value = 'old';
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    await metrics.refreshForTest();

    expect(metrics.lastSnapshot?.cpuUsagePercent, 31);
    expect(metrics.hasError, isFalse);
    expect(metrics.nodeStatsSupported, isFalse);
    expect(metrics.rxHistory, isEmpty);
    expect(metrics.txHistory, isEmpty);
    expect(metrics.reqHistory, isEmpty);
  });

  test('没有概览指标需求时不请求，需求出现才轮询，后台与卸载需求后停止', () async {
    var requests = 0;
    final server = await _startNode(
      0,
      data: () {
        requests++;
        return _metrics(cpu: 33, requests: requests);
      },
    );
    addTearDown(() => server.close(force: true));

    final settings = NodeSettingsService();
    settings.remoteNodes.add(_endpoint('live', server.port));
    settings.activeNodeId.value = 'live';
    final metrics = SystemMetricsService(nodeSettingsService: settings);
    addTearDown(metrics.dispose);

    // 没有指标卡片挂载时，即使有节点也不发请求。
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(requests, 0);

    metrics.setDashboardDemand(true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(requests, greaterThanOrEqualTo(1));

    // 应用进入后台后轮询销毁。
    metrics.setBackground(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final pausedCount = requests;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(requests, pausedCount);

    // 回到前台恢复轮询。
    metrics.setBackground(false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(requests, greaterThan(pausedCount));

    // 指标组件卸载后轮询销毁。
    metrics.setDashboardDemand(false);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final stoppedCount = requests;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(requests, stoppedCount);
  });
}
