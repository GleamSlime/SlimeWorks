import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_protocol.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

import 'helpers/fake_node_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = null;
  });

  test('远程普通 HTTP 在发送秘密前拒绝', () {
    expect(
      NodeUrls.isSecretTransportSafe('http://node.example.com:17888'),
      isFalse,
    );
    expect(NodeUrls.isSecretTransportSafe('https://node.example.com'), isTrue);
    expect(NodeUrls.isSecretTransportSafe('http://127.0.0.1:17888'), isTrue);
  });

  test('邮箱与米家登录动作禁止跨地址重放', () {
    for (final action in const <String>[
      'ledger_upsert_rule',
      'ledger_set_rule_password',
      'ledger_check_rule',
      'ledger_backfill_rule',
      'ledger_fetch_emails',
      'ledger_test_connection',
      'ledger_list_folders',
      'mijia_login',
    ]) {
      expect(NodeActionTimeouts.preventsFallback(action), isTrue);
    }
    expect(NodeActionTimeouts.preventsFallback('ledger_list_accounts'), isFalse);
    expect(NodeActionTimeouts.preventsFallback('mijia_get_status'), isFalse);
  });

  test('账本与米家写操作不能因换地址而重复执行', () {
    for (final action in const <String>[
      'ledger_upsert_account',
      'ledger_delete_transaction',
      'ledger_update_transaction',
      'ledger_scheduler_start',
      'mijia_set_switch',
      'mijia_fetch_once',
      'mijia_update_config',
    ]) {
      expect(
        NodeActionTimeouts.preventsFallback(action),
        isTrue,
        reason: '$action 可能已经在第一个节点执行，不能跨地址重放',
      );
    }
    expect(NodeActionTimeouts.preventsFallback('ledger_stats_summary'), isFalse);
    expect(NodeActionTimeouts.preventsFallback('mijia_get_overviews'), isFalse);
  });

  test('秘密请求失败后不向第二个候选地址重放', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'node_local_enabled': false,
    });
    final service = NodeSettingsService();
    await service.init();
    final fallback = await FakeNodeServer.start();
    addTearDown(fallback.dispose);
    service.remoteNodes.add(
      NodeEndpoint(
        id: 'node-a',
        name: 'node-a',
        // effective 地址是安全的回环，但端口不可连接；旧实现会继续尝试 apiBaseUrl。
        lanApiBaseUrl: 'http://127.0.0.1:1',
        apiBaseUrl: fallback.baseUrl,
        enabled: true,
      ),
    );

    await expectLater(
      service.callNodeAction(
        nodeId: 'node-a',
        action: NodeActions.markdownBackupSetSecret,
        params: const {'kind': 'archive_password', 'value': 'secret'},
      ),
      throwsA(isA<Object>()),
    );

    expect(
      fallback.requests.where(
        (request) => request.action == NodeActions.markdownBackupSetSecret,
      ),
      isEmpty,
    );
  });
}
