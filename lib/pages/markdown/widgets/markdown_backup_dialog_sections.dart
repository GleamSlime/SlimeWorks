import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_text_field.dart';
import '../models/markdown_backup_models.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';

Widget buildBackupProtectionSection(
  BuildContext context, {
  required MarkdownBackupConfig config,
  required Map<String, TextEditingController> vaultPasswords,
  required Map<String, String> errors,
  required TextEditingController archivePassword,
  required TextEditingController archiveConfirm,
  required bool unsupported,
  required bool busyVault,
  required bool archiveObscure,
  required bool archiveConfirmObscure,
  required VoidCallback onToggleArchiveObscure,
  required VoidCallback onToggleArchiveConfirmObscure,
  required ValueChanged<MarkdownBackupVault> onSaveVault,
  required ValueChanged<MarkdownBackupVault> onClearVault,
}) {
  return buildBackupSection(context, '保护', [
    Text(
      config.archivePasswordSet
          ? '备份密码用于加密归档。留空表示不修改节点上已保存的密码。'
          : '首次使用必须设置备份密码；请妥善保管，应用无法找回。之后留空表示不修改已保存密码。',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    SizedBox(height: AppTheme.metrics.kSpace12),
    buildBackupResponsiveFields([
      buildBackupSecretField(
        key: 'archive-password',
        label: '备份密码',
        controller: archivePassword,
        obscure: archiveObscure,
        configured: config.archivePasswordSet,
        enabled: !unsupported,
        error: errors['archivePassword'],
        onToggle: onToggleArchiveObscure,
      ),
      buildBackupSecretField(
        key: 'archive-confirm',
        label: '确认备份密码',
        controller: archiveConfirm,
        obscure: archiveConfirmObscure,
        enabled: !unsupported,
        error: errors['archiveConfirm'],
        onToggle: onToggleArchiveConfirmObscure,
      ),
    ]),
    if (config.vaults.isNotEmpty) ...[
      SizedBox(height: AppTheme.metrics.kSpace16),
      Text('加密文件夹密码', style: Theme.of(context).textTheme.labelLarge),
      SizedBox(height: AppTheme.metrics.kSpace4),
      Text(
        '节点不能读取已保存的密码。此处可为每个加密文件夹单独写入或清除密码；空白不会修改。',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      for (final vault in config.vaults)
        Padding(
          padding: EdgeInsets.only(top: AppTheme.metrics.kSpace12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      vault.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    vault.passwordSet ? '节点已保存' : '未保存',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              SizedBox(height: AppTheme.metrics.kSpace6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: buildBackupSecretField(
                      key: 'vault-password-${vault.id}',
                      label: '「${vault.name}」密码',
                      controller: vaultPasswords[vault.id]!,
                      obscure: true,
                      enabled: !unsupported && !busyVault,
                      error: errors['vault_${vault.id}'],
                      onToggle: () {},
                      // 每个 vault 使用独立的可显示状态由下方 StatefulBuilder 管理。
                      vaultId: vault.id,
                    ),
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace8),
                  IconButton(
                    key: ValueKey('markdown-backup-vault-save-${vault.id}'),
                    tooltip: '保存文件夹密码',
                    onPressed: unsupported || busyVault
                        ? null
                        : () => onSaveVault(vault),
                    icon: const Icon(Icons.save_outlined),
                  ),
                  IconButton(
                    key: ValueKey('markdown-backup-vault-clear-${vault.id}'),
                    tooltip: '清除文件夹密码',
                    onPressed: unsupported || busyVault
                        ? null
                        : () => onClearVault(vault),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  ]);
}

Widget buildBackupStatusSection(
  BuildContext context, {
  required MarkdownBackupStatus status,
  required VoidCallback onRefresh,
}) {
  final m = AppTheme.metrics;
  final labels = backupStatusLabels(status);
  return buildBackupSection(context, '状态', [
    Row(
      children: [
        Expanded(
          child: Text(
            labels.title,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        IconButton(
          tooltip: '刷新备份状态',
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    if (status.volumesTotal > 0)
      Padding(
        padding: EdgeInsets.only(bottom: m.kSpace8),
        child: Text('已发送 ${status.volumesSent} / ${status.volumesTotal} 卷'),
      ),
    Text(labels.description, style: Theme.of(context).textTheme.bodySmall),
    if (status.lastBatch.isNotEmpty) ...[
      SizedBox(height: m.kSpace8),
      Text(
        '批次：${status.lastBatch}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
    if (status.lastRunAt > 0) ...[
      SizedBox(height: m.kSpace4),
      Text(
        '最近运行：${backupFormatUnixSeconds(status.lastRunAt)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
    if (status.lastSuccessAt > 0) ...[
      SizedBox(height: m.kSpace4),
      Text(
        '最近成功：${backupFormatUnixSeconds(status.lastSuccessAt)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  ]);
}

Widget buildBackupSection(
  BuildContext context,
  String title,
  List<Widget> children,
) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleMedium),
      SizedBox(height: AppTheme.metrics.kSpace12),
      ...children,
    ],
  );
}

Widget buildBackupResponsiveFields(List<Widget> fields) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final twoColumns = constraints.maxWidth >= 560;
      final width = twoColumns
          ? (constraints.maxWidth - AppTheme.metrics.kSpace12) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: AppTheme.metrics.kSpace12,
        runSpacing: AppTheme.metrics.kSpace12,
        children: [
          for (final field in fields) SizedBox(width: width, child: field),
        ],
      );
    },
  );
}

Widget buildBackupTextField({
  required String key,
  required String label,
  required TextEditingController controller,
  String? hint,
  String? error,
  bool enabled = true,
  TextInputType? keyboardType,
  List<TextInputFormatter>? inputFormatters,
  int maxLines = 1,
}) {
  return TextFormField(
    key: ValueKey('markdown-backup-$key'),
    controller: controller,
    enabled: enabled,
    keyboardType: keyboardType,
    inputFormatters: inputFormatters,
    maxLines: maxLines,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: error,
    ),
  );
}

Widget buildBackupSecretField({
  required String key,
  required String label,
  required TextEditingController controller,
  required bool obscure,
  required VoidCallback onToggle,
  bool enabled = true,
  bool configured = false,
  String? error,
  String? vaultId,
}) {
  return MarkdownBackupSecretField(
    fieldKey: ValueKey('markdown-backup-$key'),
    label: label,
    controller: controller,
    initiallyObscure: obscure,
    enabled: enabled,
    configured: configured,
    error: error,
    onToggle: onToggle,
    vaultId: vaultId,
  );
}

Widget buildBackupDropdown({
  required String label,
  required String value,
  required Map<String, String> items,
  required ValueChanged<String?> onChanged,
  bool enabled = true,
}) {
  return AppDropdownFormField<String>(
    initialValue: value,
    onChanged: enabled ? onChanged : null,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final entry in items.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ],
  );
}

class MarkdownBackupSecretField extends StatefulWidget {
  const MarkdownBackupSecretField({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.initiallyObscure,
    required this.enabled,
    required this.configured,
    required this.error,
    required this.onToggle,
    this.vaultId,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final bool initiallyObscure;
  final bool enabled;
  final bool configured;
  final String? error;
  final VoidCallback onToggle;
  final String? vaultId;

  @override
  State<MarkdownBackupSecretField> createState() =>
      _MarkdownBackupSecretFieldState();
}

class _MarkdownBackupSecretFieldState extends State<MarkdownBackupSecretField> {
  late bool _obscure = widget.initiallyObscure;

  @override
  Widget build(BuildContext context) {
    return AppTextField(
      key: widget.fieldKey,
      controller: widget.controller,
      enabled: widget.enabled,
      obscureText: _obscure,
      enableSuggestions: false,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.configured ? '已保存；留空不修改' : '留空不修改',
        errorText: widget.error,
        suffixIcon: IconButton(
          tooltip: _obscure ? '显示密码' : '隐藏密码',
          onPressed: () {
            setState(() => _obscure = !_obscure);
            widget.onToggle();
          },
          icon: Icon(
            _obscure
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
        ),
      ),
    );
  }
}

class MarkdownBackupNotice extends StatelessWidget {
  const MarkdownBackupNotice({
    super.key,
    required this.message,
    required this.error,
  });

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = error ? scheme.error : scheme.primary;
    return Container(
      margin: EdgeInsets.only(bottom: AppTheme.metrics.kSpace16),
      padding: EdgeInsets.all(AppTheme.metrics.kSpace12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: AppTheme.metrics.radiusControl,
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            error ? Icons.error_outline : Icons.check_circle_outline,
            color: color,
            size: AppTheme.metrics.kSpace18,
          ),
          SizedBox(width: AppTheme.metrics.kSpace8),
          Expanded(
            child: Text(message, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}

({String title, String description}) backupStatusLabels(
  MarkdownBackupStatus status,
) {
  final error = status.lastError;
  if (error == 'markdown_backup_unsupported') {
    return (title: '当前节点需要升级', description: '请将节点升级到支持邮件备份的版本后再使用。');
  }
  if (error.contains('space') || error.contains('disk_full')) {
    return (title: '节点空间不足', description: '可用空间不足，备份在复制前已中止；请清理空间后手动重试。');
  }
  if (status.isPartial || status.lastStatus.contains('partial')) {
    return (
      title: '部分分卷发送失败',
      description: '某一卷或多卷邮件未成功发送。请检查 SMTP、收件人容量和节点网络后，使用立即备份强制重试。',
    );
  }
  if (status.lastStatus == 'success' || status.lastStatus == 'sent') {
    return (
      title: '最近一次备份成功',
      description: status.lastStatus == 'skipped'
          ? '内容未变化，本次未发送邮件。'
          : '备份归档已交由邮件发送流程处理。',
    );
  }
  if (status.lastStatus == 'skipped' || error.contains('unchanged')) {
    return (title: '本次无需发送', description: '内容指纹未变化，changed-only 模式已跳过本次邮件。');
  }
  if (status.lastStatus == 'running') {
    return (title: '备份正在运行', description: '正在打包、加密或发送分卷；请勿重复发起，可稍后刷新状态。');
  }
  if (status.lastStatus == 'failed' || error.isNotEmpty) {
    return (title: '最近一次备份失败', description: _backupErrorDescription(error));
  }
  return (title: '尚无运行记录', description: '可先测试 SMTP，再使用“立即备份”验证完整流程。');
}

String _backupErrorDescription(String code) {
  if (code.contains('smtp') || code.contains('mail')) {
    return '邮件发送失败，请检查 SMTP 配置、授权码、发件人和收件人后手动重试。';
  }
  if (code.contains('password') || code.contains('decrypt')) {
    return '归档或加密文件夹密码不正确，请更新对应密码后重试。';
  }
  if (code.contains('fingerprint') || code.contains('manifest')) {
    return '备份清单或内容指纹异常，请手动强制备份；若仍失败请查看节点日志。';
  }
  return '节点报告备份未完成。请根据节点日志排查后使用立即备份重试。';
}

String backupFormatUnixSeconds(int seconds) {
  final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}';
}
