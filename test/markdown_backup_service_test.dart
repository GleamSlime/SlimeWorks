import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';

void main() {
  test('备份配置、状态、保存、秘密和运行均走统一节点 action', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a', 'https://node.example.com'));
    nodes.activeNodeId.value = 'node-a';
    final calls = <(String, Map<String, dynamic>)>[];
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        calls.add((action, Map<String, dynamic>.from(params)));
        return _success(switch (action) {
          MarkdownBackupActions.getConfig => {
            'config': {'smtp_host': 'smtp.example.com'},
            'smtp_password_set': true,
          },
          MarkdownBackupActions.getStatus => {
            'last_status': 'success',
            'volumes_sent': 2,
            'volumes_total': 2,
          },
          MarkdownBackupActions.saveConfig => {'saved': true},
          _ => <String, dynamic>{},
        });
      },
    );

    final config = await service.getBackupConfig();
    expect(config.smtpHost, 'smtp.example.com');
    expect(config.smtpPasswordSet, isTrue);
    final status = await service.getBackupStatus();
    expect(status.lastStatus, 'success');
    expect(status.volumesSent, 2);

    final toSave = const MarkdownBackupConfig(
      enabled: true,
      dailyTime: '08:30',
      sendMode: 'fixed',
      smtpHost: 'smtp.example.com',
      smtpPort: 587,
      recipients: ['a@example.com'],
      volumeBytes: 3 * 1024 * 1024,
    );
    await service.saveBackupConfig(toSave);
    await service.setBackupSecret(
      kind: MarkdownBackupSecretKinds.smtpPassword,
      value: 'sensitive-auth-code',
    );
    await service.setBackupSecret(
      kind: MarkdownBackupSecretKinds.vaultPassword,
      value: 'sensitive-vault-code',
      vaultId: 'v1',
    );
    await service.clearBackupSecret(
      kind: MarkdownBackupSecretKinds.archivePassword,
    );
    await service.testBackupSmtp();
    await service.runBackup(force: true, scheduledDate: '2026-12-14');

    expect(calls.map((call) => call.$1), [
      MarkdownBackupActions.getConfig,
      MarkdownBackupActions.getStatus,
      MarkdownBackupActions.saveConfig,
      MarkdownBackupActions.setSecret,
      MarkdownBackupActions.setSecret,
      MarkdownBackupActions.clearSecret,
      MarkdownBackupActions.testSmtp,
      MarkdownBackupActions.run,
    ]);
    expect(calls[2].$2['daily_time'], '08:30');
    expect(calls[3].$2, {
      'kind': 'smtp_password',
      'value': 'sensitive-auth-code',
    });
    expect(calls[4].$2['vault_id'], 'v1');
    expect(calls[5].$2['kind'], 'archive_password');
    expect(calls[7].$2, {'force': true, 'scheduled_date': '2026-12-14'});
  });

  test('普通远程 HTTP 在发送秘密前拒绝，异常和调用记录不含秘密', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('node-a', 'http://node.example.com:8080'));
    nodes.activeNodeId.value = 'node-a';
    var calls = 0;
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        calls++;
        return _success({});
      },
    );

    await expectLater(
      service.setBackupSecret(
        kind: MarkdownBackupSecretKinds.archivePassword,
        value: 'never-leak-this-secret',
      ),
      throwsA(
        isA<MarkdownException>()
            .having(
              (error) => error.code,
              'code',
              'markdown_backup_insecure_transport',
            )
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains('never-leak-this-secret')),
            ),
      ),
    );
    expect(calls, 0);
  });

  test('loopback HTTP 允许秘密写入，旧节点未知 action 映射为升级错误', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.add(_endpoint('local', 'http://127.0.0.1:18080'));
    nodes.activeNodeId.value = 'local';
    final service = MarkdownLibraryService(
      nodeSettings: nodes,
      nodeCall: ({required nodeId, required action, params = const {}}) async {
        if (action == MarkdownBackupActions.getStatus) {
          throw const MarkdownException(
            'markdown_unknown_action: markdown_backup_status',
            code: 'markdown_unknown_action',
          );
        }
        return _success({});
      },
    );

    await service.setBackupSecret(
      kind: 'smtp_password',
      value: 'loopback-secret',
    );
    await expectLater(
      service.getBackupStatus(),
      throwsA(
        isA<MarkdownException>().having(
          (error) => error.code,
          'code',
          'markdown_backup_unsupported',
        ),
      ),
    );
  });
}

Map<String, dynamic> _success(Map<String, dynamic> data) => {
  'success': true,
  'data': data,
};

NodeEndpoint _endpoint(String id, String url) => NodeEndpoint(
  id: id,
  name: id,
  apiBaseUrl: url,
  enabled: true,
  supportsMove: true,
  supportsCoverUpdate: true,
);
