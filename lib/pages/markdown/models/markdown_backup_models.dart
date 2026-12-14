import '../../../core/services/node/node_actions.dart';
import 'markdown_models.dart';

/// 备份页面使用的短名称；协议常量唯一维护在 [NodeActions]。
abstract final class MarkdownBackupActions {
  static const getConfig = NodeActions.markdownBackupGetConfig;
  static const getStatus = NodeActions.markdownBackupGetStatus;
  static const saveConfig = NodeActions.markdownBackupSaveConfig;
  static const setSecret = NodeActions.markdownBackupSetSecret;
  static const clearSecret = NodeActions.markdownBackupClearSecret;
  static const testSmtp = NodeActions.markdownBackupTestSmtp;
  static const run = NodeActions.markdownBackupRun;
}

abstract final class MarkdownBackupSendModes {
  static const changedOnly = 'changed_only';
  static const fixed = 'fixed';

  static const labels = <String, String>{
    changedOnly: '仅内容变化时发送',
    fixed: '每次计划都发送',
  };

  static String normalize(Object? value) =>
      value?.toString() == fixed ? fixed : changedOnly;
}

abstract final class MarkdownBackupSecretKinds {
  static const smtpPassword = 'smtp_password';
  static const archivePassword = 'archive_password';
  static const vaultPassword = 'vault_password';
}

class MarkdownBackupVault {
  const MarkdownBackupVault({
    required this.id,
    required this.name,
    this.passwordSet = false,
  });

  final String id;
  final String name;
  final bool passwordSet;

  factory MarkdownBackupVault.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['vault_id'] ?? '').toString().trim();
    final rawName = (json['name'] ?? json['folder_name'] ?? '')
        .toString()
        .trim();
    return MarkdownBackupVault(
      id: id,
      // 名称只用于让用户辨认文件夹；节点漏字段时仍保留可操作的 ID。
      name: rawName.isEmpty ? id : rawName,
      passwordSet: markdownBool(
        json['password_set'] ?? json['vault_password_set'],
      ),
    );
  }
}

class MarkdownBackupConfig {
  const MarkdownBackupConfig({
    this.enabled = false,
    this.dailyTime = '20:00',
    this.sendMode = MarkdownBackupSendModes.changedOnly,
    this.smtpHost = '',
    this.smtpPort = 465,
    this.smtpUsername = '',
    this.fromAddress = '',
    this.recipients = const [],
    this.useSsl = true,
    this.volumeBytes = 20 * 1024 * 1024,
    this.smtpPasswordSet = false,
    this.archivePasswordSet = false,
    this.vaults = const [],
  });

  final bool enabled;
  final String dailyTime;
  final String sendMode;
  final String smtpHost;
  final int smtpPort;
  final String smtpUsername;
  final String fromAddress;
  final List<String> recipients;
  final bool useSsl;
  final int volumeBytes;
  final bool smtpPasswordSet;
  final bool archivePasswordSet;
  final List<MarkdownBackupVault> vaults;

  bool get fixedSend => sendMode == MarkdownBackupSendModes.fixed;

  MarkdownBackupConfig copyWith({
    bool? enabled,
    String? dailyTime,
    String? sendMode,
    String? smtpHost,
    int? smtpPort,
    String? smtpUsername,
    String? fromAddress,
    List<String>? recipients,
    bool? useSsl,
    int? volumeBytes,
    bool? smtpPasswordSet,
    bool? archivePasswordSet,
    List<MarkdownBackupVault>? vaults,
  }) {
    return MarkdownBackupConfig(
      enabled: enabled ?? this.enabled,
      dailyTime: dailyTime ?? this.dailyTime,
      sendMode: sendMode ?? this.sendMode,
      smtpHost: smtpHost ?? this.smtpHost,
      smtpPort: smtpPort ?? this.smtpPort,
      smtpUsername: smtpUsername ?? this.smtpUsername,
      fromAddress: fromAddress ?? this.fromAddress,
      recipients: recipients ?? this.recipients,
      useSsl: useSsl ?? this.useSsl,
      volumeBytes: volumeBytes ?? this.volumeBytes,
      smtpPasswordSet: smtpPasswordSet ?? this.smtpPasswordSet,
      archivePasswordSet: archivePasswordSet ?? this.archivePasswordSet,
      vaults: vaults ?? this.vaults,
    );
  }

  /// 仅提取非敏感配置。即使节点错误地回传密码字段，也不会进入模型或保存参数。
  factory MarkdownBackupConfig.fromJson(Map<String, dynamic> json) {
    final nested = markdownMap(json['config']);
    final source = nested.isEmpty
        ? json
        : <String, dynamic>{...nested, ...json};
    final parsedTime = normalizeBackupTime(source['daily_time']);
    final rawRecipients = source['recipients'];
    return MarkdownBackupConfig(
      enabled: markdownBool(source['enabled']),
      dailyTime: parsedTime,
      sendMode: MarkdownBackupSendModes.normalize(source['send_mode']),
      smtpHost: (source['smtp_host'] ?? '').toString().trim(),
      smtpPort: _port(source['smtp_port']),
      smtpUsername: (source['smtp_username'] ?? '').toString().trim(),
      fromAddress: (source['from_address'] ?? '').toString().trim(),
      recipients: _recipients(rawRecipients),
      useSsl: markdownBool(source['use_ssl'] ?? true),
      volumeBytes: markdownInt(source['volume_bytes']) > 0
          ? markdownInt(source['volume_bytes'])
          : 20 * 1024 * 1024,
      smtpPasswordSet: markdownBool(source['smtp_password_set']),
      archivePasswordSet: markdownBool(source['archive_password_set']),
      vaults: [
        for (final item in markdownList(source['vaults']))
          if (markdownMap(item)['id'] != null ||
              markdownMap(item)['vault_id'] != null)
            MarkdownBackupVault.fromJson(markdownMap(item)),
      ],
    );
  }

  Map<String, dynamic> toSaveJson() => {
    'enabled': enabled,
    'daily_time': dailyTime,
    'send_mode': sendMode,
    'smtp_host': smtpHost.trim(),
    'smtp_port': smtpPort,
    'smtp_username': smtpUsername.trim(),
    'from_address': fromAddress.trim(),
    'recipients': recipients,
    'use_ssl': useSsl,
    'volume_bytes': volumeBytes,
  };
}

class MarkdownBackupStatus {
  const MarkdownBackupStatus({
    this.lastScheduledDate = '',
    this.lastFingerprint = '',
    this.lastStatus = '',
    this.lastError = '',
    this.lastBatch = '',
    this.volumesSent = 0,
    this.volumesTotal = 0,
    this.lastSuccessAt = 0,
    this.lastRunAt = 0,
    this.lastMessage = '',
  });

  final String lastScheduledDate;
  final String lastFingerprint;
  final String lastStatus;
  final String lastError;
  final String lastBatch;
  final int volumesSent;
  final int volumesTotal;

  /// Unix 秒；0 表示从未运行。展示层再转换为本地时间。
  final int lastSuccessAt;
  final int lastRunAt;
  final String lastMessage;

  bool get isPartial =>
      lastStatus.contains('partial') ||
      (volumesTotal > 0 && volumesSent < volumesTotal);

  bool get isUnsupported => lastError == 'markdown_backup_unsupported';

  factory MarkdownBackupStatus.fromJson(Map<String, dynamic> json) {
    final nested = markdownMap(json['status']);
    final source = nested.isEmpty ? json : nested;
    final rawBatch = source['last_batch'];
    final batch = markdownMap(
      rawBatch is Map ? rawBatch : source['last_batch_detail'],
    );
    final batchId = source['last_batch_id']?.toString().isNotEmpty == true
        ? source['last_batch_id'].toString()
        : rawBatch is String
        ? rawBatch
        : (batch['batch_id'] ?? '').toString();
    final sent = markdownInt(
      source['volumes_sent'] ?? source['sent_volumes'] ?? batch['volumes_sent'],
    );
    final total = markdownInt(
      source['volumes_total'] ??
          source['total_volumes'] ??
          batch['volumes_total'],
    );
    return MarkdownBackupStatus(
      lastScheduledDate:
          (source['last_scheduled_date'] ?? source['scheduled_date'] ?? '')
              .toString(),
      lastFingerprint: (source['last_fingerprint'] ?? '').toString(),
      lastStatus: (source['last_status'] ?? source['status'] ?? '').toString(),
      lastError: (source['last_error'] ?? source['error_code'] ?? '')
          .toString(),
      lastBatch: batchId,
      volumesSent: sent,
      volumesTotal: total,
      lastSuccessAt: markdownInt(
        source['last_success_at'] ?? source['succeeded_at'],
      ),
      lastRunAt: markdownInt(source['last_run_at'] ?? source['run_at']),
      lastMessage: (source['last_message'] ?? source['message'] ?? '')
          .toString(),
    );
  }
}

String normalizeBackupTime(Object? value) {
  final text = value?.toString().trim() ?? '';
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text);
  if (match == null) return '20:00';
  final hour = int.tryParse(match.group(1)!) ?? -1;
  final minute = int.tryParse(match.group(2)!) ?? -1;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return '20:00';
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

bool isValidBackupTime(String value) {
  final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(value.trim());
  if (match == null) return false;
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  return hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59;
}

int _port(Object? value) {
  final port = markdownInt(value);
  return port > 0 && port <= 65535 ? port : 465;
}

List<String> _recipients(Object? value) {
  final values = value is List
      ? value.map((item) => item.toString())
      : value is String
      ? value.split(RegExp(r'[,;\n]'))
      : const <String>[];
  final result = <String>[];
  for (final item in values) {
    final address = item.trim();
    if (address.isNotEmpty && !result.contains(address)) result.add(address);
  }
  return result;
}
