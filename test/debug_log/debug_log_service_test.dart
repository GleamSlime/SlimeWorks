import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/debug_log/debug_log_models.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // flutter_test 会伪造 HTTP 400；这里必须让请求真正到达本地测试节点。
    HttpOverrides.global = null;
  });

  test('节点返回 accepted 时上报成功且不重新入队', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final settings = DebugLogSettings(preferences: preferences);
    await settings.init();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final payload = jsonDecode(body) as Map<String, dynamic>;
      expect(request.uri.path, '/node/call');
      expect(payload['action'], 'report_debug_logs');
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(<String, dynamic>{
          'success': true,
          'data': <String, dynamic>{'accepted': 1},
        }),
      );
      await request.response.close();
    });

    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(
      NodeEndpoint(
        id: 'remote-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:${server.port}/',
      ),
    );
    nodes.activeNodeId.value = 'remote-a';
    final service = DebugLogService(nodeSettings: nodes, settings: settings);
    addTearDown(() async {
      await service.queue.dispose(flushRemaining: false);
      await service.dispose();
    });

    service.queue.add(
      DebugLogEvent(
        timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        level: DebugLogLevel.info,
        category: 'test',
        message: '立即发送回归测试',
      ),
    );
    await service.queue.flush(force: true);

    expect(service.queue.pendingCount, 0, reason: '节点已接受的事件不能被当成失败重新入队');
    expect(service.queue.sentEvents, 1);
    expect(service.queue.consecutiveFailures, 0);
  });

  test('旧节点不支持备忘录备份只记 INFO，其他节点失败仍记 ERROR', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final settings = DebugLogSettings(preferences: preferences);
    await settings.init();
    await settings.setEnabled(true);
    final service = DebugLogService(
      nodeSettings: NodeSettingsService(),
      settings: settings,
    );
    service.collector.start();
    addTearDown(() async {
      await service.queue.dispose(flushRemaining: false);
      await service.dispose();
    });

    service.recordNodeAction(
      action: 'markdown_backup_get_config',
      params: const {},
      durationMs: 1,
      success: false,
      error: Exception('markdown_unknown_action'),
    );
    service.recordNodeAction(
      action: 'ledger_list_accounts',
      params: const {},
      durationMs: 1,
      success: false,
      error: Exception('database unavailable'),
    );

    final events = service.queue.pendingEventsForTest
        .where((event) => event.category == 'node_action')
        .toList();
    expect(events, hasLength(2));
    expect(
      events[0].level,
      DebugLogLevel.info,
      reason: '旧节点没有该 action 是版本差异，不应按故障上报 ERROR',
    );
    expect(events[1].level, DebugLogLevel.error);
  });
}
