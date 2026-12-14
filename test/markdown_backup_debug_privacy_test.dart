import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('备份秘密的节点 action 日志不记录 value，但保留 kind 与 vault_id', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final settings = DebugLogSettings(preferences: preferences);
    await settings.init();
    await settings.setEnabled(true);
    final nodes = NodeSettingsService();
    final service = DebugLogService(nodeSettings: nodes, settings: settings);
    service.collector.start();
    addTearDown(() async {
      await service.queue.dispose(flushRemaining: false);
      await service.dispose();
    });

    const secret = 'backup-secret-that-must-not-be-logged';
    service.recordNodeAction(
      action: NodeActions.markdownBackupSetSecret,
      params: const {
        'kind': 'vault_password',
        'vault_id': 'vault-1',
        'value': secret,
      },
      durationMs: 12,
      success: true,
    );

    final events = service.queue.pendingEventsForTest
        .where((event) => event.category == 'node_action')
        .toList();
    expect(events, hasLength(1));
    final event = events.single;
    final json = jsonEncode(event.toJson());
    expect(json, isNot(contains(secret)));
    expect(event.extra['action'], NodeActions.markdownBackupSetSecret);
    final params = event.extra['params'] as Map;
    expect(params['value'], '***');
    expect(params['kind'], 'vault_password');
    expect(params['vault_id'], 'vault-1');
  });

  test('失败事件的错误文本也不能带走秘密参数', () async {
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

    const secret = 'secret-in-failed-request-value';
    service.recordNodeAction(
      action: NodeActions.markdownBackupSetSecret,
      params: const {'kind': 'smtp_password', 'value': secret},
      durationMs: 3,
      success: false,
      error: Exception('节点拒绝: $secret'),
    );

    final event = service.queue.pendingEventsForTest.firstWhere(
      (event) => event.category == 'node_action',
    );
    expect(jsonEncode(event.toJson()), isNot(contains(secret)));
    expect((event.extra['params'] as Map)['value'], '***');
  });

  test('其他 action 的 value 不被备份秘密规则误删', () async {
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
      action: 'save_layout',
      params: const {'value': 'layout-value'},
      durationMs: 1,
      success: true,
    );

    final event = service.queue.pendingEventsForTest.firstWhere(
      (event) => event.category == 'node_action',
    );
    final params = event.extra['params'] as Map;
    expect(params['value'], 'layout-value');
  });
}
