import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';

void main() {
  test('配置缺字段使用安全默认值并容错字符串数字', () {
    final config = MarkdownBackupConfig.fromJson({
      'enabled': 'true',
      'daily_time': '7:05',
      'send_mode': 'fixed',
      'smtp_port': '2525',
      'recipients': 'a@example.com, b@example.com',
      'volume_bytes': '4194304',
      'smtp_password_set': 1,
      'archive_password_set': true,
      'vaults': [
        {'id': 'v1', 'name': '日记', 'password_set': true},
        {'vault_id': 'v2', 'folder_name': '资料'},
        null,
      ],
    });

    expect(config.enabled, isTrue);
    expect(config.dailyTime, '07:05');
    expect(config.sendMode, MarkdownBackupSendModes.fixed);
    expect(config.smtpPort, 2525);
    expect(config.recipients, ['a@example.com', 'b@example.com']);
    expect(config.volumeBytes, 4194304);
    expect(config.smtpPasswordSet, isTrue);
    expect(config.archivePasswordSet, isTrue);
    expect(config.vaults, hasLength(2));
    expect(config.vaults.first.id, 'v1');
    expect(config.vaults.first.name, '日记');
    expect(config.vaults.first.passwordSet, isTrue);
    expect(config.vaults.last.id, 'v2');
    expect(config.vaults.last.name, '资料');
    expect(config.vaults.last.passwordSet, isFalse);

    final empty = MarkdownBackupConfig.fromJson(const {});
    expect(empty.enabled, isFalse);
    expect(empty.dailyTime, '20:00');
    expect(empty.sendMode, MarkdownBackupSendModes.changedOnly);
    expect(empty.smtpPort, 465);
    expect(empty.useSsl, isTrue);
    expect(empty.volumeBytes, 20 * 1024 * 1024);
    expect(empty.recipients, isEmpty);
    expect(empty.smtpPasswordSet, isFalse);
    expect(empty.archivePasswordSet, isFalse);
    expect(empty.vaults, isEmpty);
  });

  test('配置读取支持 config 包装且保存 JSON 不含任何密码或秘密状态', () {
    final config = MarkdownBackupConfig.fromJson({
      'config': {
        'smtp_host': 'smtp.example.com',
        'smtp_username': 'user@example.com',
        'from_address': 'from@example.com',
      },
      'smtp_password': 'must-not-be-read',
      'archive_password': 'must-not-be-read',
      'vault_password': 'must-not-be-read',
      'smtp_password_set': true,
    });

    final saved = config.toSaveJson();
    final encoded = jsonEncode(saved);
    expect(saved['smtp_host'], 'smtp.example.com');
    expect(saved['smtp_username'], 'user@example.com');
    expect(saved['from_address'], 'from@example.com');
    expect(saved.containsKey('smtp_password'), isFalse);
    expect(saved.containsKey('archive_password'), isFalse);
    expect(saved.containsKey('vault_password'), isFalse);
    expect(saved.containsKey('smtp_password_set'), isFalse);
    expect(encoded, isNot(contains('must-not-be-read')));
  });

  test('状态容错解析 Unix 秒、批次分卷和错误码', () {
    final status = MarkdownBackupStatus.fromJson({
      'status': {
        'last_scheduled_date': '2026-12-14',
        'last_fingerprint': 'abc',
        'last_status': 'partial_failure',
        'last_error': 'markdown_backup_volume_failed',
        'last_batch': 'batch-1',
        'last_batch_detail': {'volumes_sent': '2', 'volumes_total': '5'},
        'volumes_sent': 2,
        'volumes_total': 5,
        'last_success_at': 1765710000,
        'last_run_at': '1765710060',
      },
    });

    expect(status.lastScheduledDate, '2026-12-14');
    expect(status.lastFingerprint, 'abc');
    expect(status.lastStatus, 'partial_failure');
    expect(status.lastError, 'markdown_backup_volume_failed');
    expect(status.lastBatch, 'batch-1');
    expect(status.volumesSent, 2);
    expect(status.volumesTotal, 5);
    expect(status.lastSuccessAt, 1765710000);
    expect(status.lastRunAt, 1765710060);

    final empty = MarkdownBackupStatus.fromJson(const {});
    expect(empty.lastScheduledDate, isEmpty);
    expect(empty.lastStatus, isEmpty);
    expect(empty.lastError, isEmpty);
    expect(empty.lastBatch, isEmpty);
    expect(empty.volumesSent, 0);
    expect(empty.volumesTotal, 0);
    expect(empty.lastSuccessAt, 0);
    expect(empty.lastRunAt, 0);
  });
}
