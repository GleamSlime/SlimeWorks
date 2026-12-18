import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/markdown_library_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/markdown_backup_models.dart';
import '../models/markdown_models.dart';
import 'markdown_backup_dialog_sections.dart';
import '../../../core/widgets/page_container.dart';

Future<void> showMarkdownBackupDialog(
  BuildContext context, {
  required MarkdownBackupApi api,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _MarkdownBackupDialog(api: api),
  );
}

class _MarkdownBackupDialog extends StatefulWidget {
  const _MarkdownBackupDialog({required this.api});

  final MarkdownBackupApi api;

  @override
  State<_MarkdownBackupDialog> createState() => _MarkdownBackupDialogState();
}

class _MarkdownBackupDialogState extends State<_MarkdownBackupDialog> {
  final _formKey = GlobalKey<FormState>();
  final _time = TextEditingController(text: '20:00');
  final _host = TextEditingController();
  final _port = TextEditingController(text: '465');
  final _username = TextEditingController();
  final _from = TextEditingController();
  final _recipients = TextEditingController();
  final _volume = TextEditingController(text: '20');
  final _smtpSecret = TextEditingController();
  final _archivePassword = TextEditingController();
  final _archiveConfirm = TextEditingController();
  final _vaultPasswords = <String, TextEditingController>{};
  final _errors = <String, String>{};

  bool _enabled = false;
  String _sendMode = MarkdownBackupSendModes.changedOnly;
  bool _useSsl = true;
  bool _loading = true;
  bool _saving = false;
  bool _testing = false;
  bool _running = false;
  bool _busyVault = false;
  bool? _smtpObscure;
  bool _archiveObscure = true;
  bool _archiveConfirmObscure = true;
  String? _loadError;
  String? _formMessage;
  bool _formMessageError = false;
  MarkdownBackupConfig _config = const MarkdownBackupConfig();
  MarkdownBackupStatus _status = const MarkdownBackupStatus();

  bool get _unsupported => _loadError == 'markdown_backup_unsupported';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in [
      _time,
      _host,
      _port,
      _username,
      _from,
      _recipients,
      _volume,
      _smtpSecret,
      _archivePassword,
      _archiveConfirm,
      ..._vaultPasswords.values,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final config = await widget.api.getBackupConfig();
      if (!mounted) return;
      final status = await widget.api.getBackupStatus();
      if (!mounted) return;
      _applyConfig(config);
      setState(() {
        _status = status;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      final exception = MarkdownException.from(error);
      setState(() {
        _loading = false;
        _loadError = exception.code;
        _formMessage = exception.code == 'markdown_backup_unsupported'
            ? null
            : _safeError(error, fallback: '读取备份配置失败，请稍后重试');
        _formMessageError = true;
      });
    }
  }

  void _applyConfig(MarkdownBackupConfig config) {
    _config = config;
    _enabled = config.enabled;
    _sendMode = config.sendMode;
    _useSsl = config.useSsl;
    _time.text = config.dailyTime;
    _host.text = config.smtpHost;
    _port.text = config.smtpPort.toString();
    _username.text = config.smtpUsername;
    _from.text = config.fromAddress;
    _recipients.text = config.recipients.join(', ');
    _volume.text = (config.volumeBytes ~/ (1024 * 1024)).toString();
    for (final vault in config.vaults) {
      _vaultPasswords.putIfAbsent(vault.id, TextEditingController.new);
    }
  }

  String _safeError(Object error, {required String fallback}) {
    if (error is MarkdownException &&
        error.code == 'markdown_backup_unsupported') {
      return '当前节点不支持邮件备份，请升级节点后重试';
    }
    if (error is MarkdownException) {
      final code = error.code;
      if (code == 'markdown_backup_insecure_transport') return error.message;
      if (code == 'markdown_node_changed') return '节点已切换，请重新打开备份设置';
    }
    // 不直接展示异常原文：底层异常可能带请求参数、路径或邮件内容。
    return fallback;
  }

  bool _validate({bool requireArchivePassword = true}) {
    _errors.clear();
    if (!isValidBackupTime(_time.text)) {
      _errors['time'] = '请输入有效时间（HH:MM）';
    }
    final port = int.tryParse(_port.text.trim()) ?? 0;
    if (port < 1 || port > 65535) _errors['port'] = '端口需为 1–65535';
    if (_host.text.trim().isEmpty) _errors['host'] = '请填写 SMTP 主机';
    if (!_validEmail(_from.text)) _errors['from'] = '发件人邮箱格式不正确';
    final recipients = _recipientList();
    if (recipients.isEmpty || !recipients.every(_validEmail)) {
      _errors['recipients'] = '收件人邮箱格式不正确';
    }
    final volume = int.tryParse(_volume.text.trim()) ?? 0;
    if (volume < 3 || volume > 100) {
      _errors['volume'] = '每卷预算需为 3–100 MiB';
    }
    if (requireArchivePassword &&
        !_config.archivePasswordSet &&
        _archivePassword.text.isEmpty) {
      _errors['archivePassword'] = '首次使用请设置备份密码';
    }
    if (_archivePassword.text.isNotEmpty &&
        _archivePassword.text != _archiveConfirm.text) {
      _errors['archiveConfirm'] = '两次输入的备份密码不一致';
    }
    setState(() {});
    return _errors.isEmpty;
  }

  bool _validEmail(String value) {
    final email = value.trim();
    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email);
  }

  List<String> _recipientList() => _recipients.text
      .split(RegExp(r'[,;\n]'))
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList();

  MarkdownBackupConfig _formConfig() => MarkdownBackupConfig(
    enabled: _enabled,
    dailyTime: _time.text.trim(),
    sendMode: _sendMode,
    smtpHost: _host.text.trim(),
    smtpPort: int.parse(_port.text.trim()),
    smtpUsername: _username.text.trim(),
    fromAddress: _from.text.trim(),
    recipients: _recipientList(),
    useSsl: _useSsl,
    volumeBytes: int.parse(_volume.text.trim()) * 1024 * 1024,
    smtpPasswordSet: _config.smtpPasswordSet,
    archivePasswordSet: _config.archivePasswordSet,
    vaults: _config.vaults,
  );

  /// 保存当前表单和已输入秘密。返回 null 表示保存失败或页面已关闭。
  Future<MarkdownBackupConfig?> _persistForm() async {
    var saved = await widget.api.saveBackupConfig(_formConfig());
    if (!mounted) return null;
    var smtpPasswordSet = saved.smtpPasswordSet;
    var archivePasswordSet = saved.archivePasswordSet;
    if (_smtpSecret.text.isNotEmpty) {
      await widget.api.setBackupSecret(
        kind: MarkdownBackupSecretKinds.smtpPassword,
        value: _smtpSecret.text,
      );
      if (!mounted) return null;
      _smtpSecret.clear();
      smtpPasswordSet = true;
    }
    if (_archivePassword.text.isNotEmpty) {
      await widget.api.setBackupSecret(
        kind: MarkdownBackupSecretKinds.archivePassword,
        value: _archivePassword.text,
      );
      if (!mounted) return null;
      _archivePassword.clear();
      _archiveConfirm.clear();
      archivePasswordSet = true;
    }
    saved = saved.copyWith(
      smtpPasswordSet: smtpPasswordSet,
      archivePasswordSet: archivePasswordSet,
    );
    if (!mounted) return null;
    setState(() => _applyConfig(saved));
    return saved;
  }

  Future<void> _save() async {
    if (_saving || _testing || _unsupported || !_validate()) return;
    setState(() {
      _saving = true;
      _formMessage = null;
      _formMessageError = false;
    });
    try {
      await _persistForm();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formMessage = '配置已保存';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formMessageError = true;
        _formMessage = _safeError(error, fallback: '保存失败，请检查节点连接后重试');
      });
    }
  }

  Future<void> _testSmtp() async {
    if (_testing || _saving || _unsupported) return;
    if (!_validate(requireArchivePassword: false)) return;
    setState(() {
      _testing = true;
      _formMessage = null;
      _formMessageError = false;
    });
    try {
      await _persistForm();
      if (!mounted) return;
      await widget.api.testBackupSmtp();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _formMessage = 'SMTP 测试邮件已发送，请查收';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _formMessageError = true;
        _formMessage = _safeError(
          error,
          fallback: 'SMTP 连接测试失败，请检查主机、端口、账号和授权码',
        );
      });
    }
  }

  Future<void> _confirmRun() async {
    if (_running) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('立即备份全部备忘录？'),
        content: const Text('将跳过内容变化判断，强制重新打包并发送全部可备份内容；发送期间请保持节点在线。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('markdown-backup-confirm-run'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确认立即备份'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _running = true;
      _formMessage = null;
      _formMessageError = false;
    });
    try {
      final status = await widget.api.runBackup(force: true);
      if (!mounted) return;
      setState(() {
        _status = status;
        _running = false;
        _formMessage = '备份请求已完成，请以最新运行状态为准';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _formMessageError = true;
        _formMessage = _safeError(error, fallback: '立即备份请求失败，请稍后重试');
      });
    }
  }

  Future<void> _saveVaultSecret(MarkdownBackupVault vault) async {
    final controller = _vaultPasswords[vault.id];
    final value = controller?.text ?? '';
    if (value.isEmpty) {
      setState(() => _errors['vault_${vault.id}'] = '请输入文件夹密码');
      return;
    }
    if (_busyVault) return;
    setState(() {
      _busyVault = true;
      _errors.remove('vault_${vault.id}');
    });
    try {
      await widget.api.setBackupSecret(
        kind: MarkdownBackupSecretKinds.vaultPassword,
        value: value,
        vaultId: vault.id,
      );
      if (!mounted) return;
      controller?.clear();
      _updateVaultPasswordState(vault.id, passwordSet: true);
      setState(() {
        _busyVault = false;
        _formMessage = '「${vault.name}」密码已保存';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyVault = false;
        _formMessageError = true;
        _formMessage = _safeError(error, fallback: '文件夹密码保存失败');
      });
    }
  }

  Future<void> _clearVaultSecret(MarkdownBackupVault vault) async {
    if (_busyVault) return;
    setState(() => _busyVault = true);
    try {
      await widget.api.clearBackupSecret(
        kind: MarkdownBackupSecretKinds.vaultPassword,
        vaultId: vault.id,
      );
      if (!mounted) return;
      _vaultPasswords[vault.id]?.clear();
      _updateVaultPasswordState(vault.id, passwordSet: false);
      setState(() {
        _busyVault = false;
        _formMessage = '已清除「${vault.name}」在节点上保存的密码';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyVault = false;
        _formMessageError = true;
        _formMessage = _safeError(error, fallback: '清除文件夹密码失败');
      });
    }
  }

  void _updateVaultPasswordState(String id, {required bool passwordSet}) {
    _config = _config.copyWith(
      vaults: [
        for (final vault in _config.vaults)
          if (vault.id == id)
            MarkdownBackupVault(
              id: vault.id,
              name: vault.name,
              passwordSet: passwordSet,
            )
          else
            vault,
      ],
    );
  }

  Future<void> _refreshStatus() async {
    try {
      final status = await widget.api.getBackupStatus();
      if (!mounted) return;
      setState(() => _status = status);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _formMessageError = true;
        _formMessage = _safeError(error, fallback: '刷新备份状态失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Dialog(
      insetPadding: EdgeInsets.all(m.kSpace16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: ContentWidth.medium.rawMaxWidth, maxHeight: 900),
        child: SizedBox(
          key: const ValueKey('markdown-backup-dialog'),
          width: ContentWidth.medium.rawMaxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  m.kSpace20,
                  m.kSpace16,
                  m.kSpace8,
                  m.kSpace8,
                ),
                child: Row(
                  children: [
                    Icon(Icons.mark_email_read_outlined, size: m.kSpace24),
                    SizedBox(width: m.kSpace12),
                    Expanded(
                      child: Text(
                        '邮件备份',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('markdown-backup-close'),
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (_loading)
                Padding(
                  padding: EdgeInsets.all(m.kSpace56),
                  child: const CircularProgressIndicator(),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    key: const ValueKey('markdown-backup-scroll'),
                    padding: EdgeInsets.all(m.kSpace20),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_loadError != null && !_unsupported)
                            MarkdownBackupNotice(
                              message: _formMessage ?? '读取失败',
                              error: true,
                            ),
                          if (_unsupported)
                            const MarkdownBackupNotice(
                              message: '当前节点不支持邮件备份，请升级节点后重试',
                              error: true,
                            ),
                          _buildSchedule(context),
                          SizedBox(height: m.kSpace24),
                          _buildSmtp(context),
                          SizedBox(height: m.kSpace24),
                          _buildProtection(context),
                          SizedBox(height: m.kSpace24),
                          _buildStatus(context),
                          if (_formMessage != null) ...[
                            SizedBox(height: m.kSpace16),
                            MarkdownBackupNotice(
                              message: _formMessage!,
                              error: _formMessageError,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              const Divider(height: 1),
              Padding(
                padding: EdgeInsets.all(m.kSpace16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('markdown-backup-run'),
                        onPressed: _running || _saving || _unsupported
                            ? null
                            : _confirmRun,
                        icon: _running
                            ? SizedBox(
                                width: m.kSpace16,
                                height: m.kSpace16,
                                child: const CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.backup_outlined),
                        label: Text(_running ? '正在提交…' : '立即备份'),
                      ),
                    ),
                    SizedBox(width: m.kSpace12),
                    TextButton(
                      onPressed: _saving || _running
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                    SizedBox(width: m.kSpace8),
                    FilledButton(
                      key: const ValueKey('markdown-backup-save'),
                      onPressed: _saving || _testing || _running || _unsupported
                          ? null
                          : _save,
                      child: _saving
                          ? SizedBox(
                              width: m.kSpace18,
                              height: m.kSpace18,
                              child: const CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Text('保存设置'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSchedule(BuildContext context) {
    final m = AppTheme.metrics;
    return buildBackupSection(context, '计划', [
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        value: _enabled,
        onChanged: _unsupported
            ? null
            : (value) => setState(() => _enabled = value),
        title: const Text('启用每日自动备份'),
        subtitle: const Text('仅在计划时间前后保持应用在线时触发，不补发已错过的日期'),
      ),
      buildBackupResponsiveFields([
        buildBackupTextField(
          key: 'time',
          label: '每日时间',
          controller: _time,
          hint: 'HH:MM，例如 20:00',
          error: _errors['time'],
          enabled: !_unsupported,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[\d:]')),
          ],
        ),
        buildBackupDropdown(
          label: '发送模式',
          value: _sendMode,
          enabled: !_unsupported,
          items: MarkdownBackupSendModes.labels,
          onChanged: (value) => setState(() => _sendMode = value!),
        ),
        buildBackupTextField(
          key: 'volume',
          label: '每卷预算（MiB）',
          controller: _volume,
          error: _errors['volume'],
          enabled: !_unsupported,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
      ]),
      SizedBox(height: m.kSpace8),
      Text(
        '每卷可设为 3–100 MiB；卷大小是邮件附件预算，不是压缩包固定大小。',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }

  Widget _buildSmtp(BuildContext context) {
    return buildBackupSection(context, '邮箱', [
      buildBackupResponsiveFields([
        buildBackupTextField(
          key: 'host',
          label: 'SMTP 主机',
          controller: _host,
          error: _errors['host'],
          enabled: !_unsupported,
        ),
        buildBackupTextField(
          key: 'port',
          label: 'SMTP 端口',
          controller: _port,
          error: _errors['port'],
          enabled: !_unsupported,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        buildBackupTextField(
          key: 'username',
          label: 'SMTP 账号',
          controller: _username,
          enabled: !_unsupported,
        ),
        buildBackupTextField(
          key: 'from',
          label: '发件人地址',
          controller: _from,
          error: _errors['from'],
          enabled: !_unsupported,
          keyboardType: TextInputType.emailAddress,
        ),
      ]),
      SizedBox(height: AppTheme.metrics.kSpace12),
      buildBackupTextField(
        key: 'recipients',
        label: '收件人',
        controller: _recipients,
        error: _errors['recipients'],
        enabled: !_unsupported,
        hint: '多个地址用逗号、分号或换行分隔',
        maxLines: 2,
      ),
      SizedBox(height: AppTheme.metrics.kSpace12),
      buildBackupSecretField(
        key: 'smtp-secret',
        label: 'SMTP 授权码 / 密码',
        controller: _smtpSecret,
        obscure: _smtpObscure ?? true,
        configured: _config.smtpPasswordSet,
        enabled: !_unsupported,
        onToggle: () => setState(() => _smtpObscure = !(_smtpObscure ?? true)),
      ),
      SizedBox(height: AppTheme.metrics.kSpace8),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        value: _useSsl,
        onChanged: _unsupported
            ? null
            : (value) => setState(() => _useSsl = value),
        title: const Text('使用 SSL/TLS'),
        subtitle: const Text('通常 465 使用隐式 TLS，587 使用 STARTTLS；按邮箱服务商说明选择'),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const ValueKey('markdown-backup-test-smtp'),
          onPressed: _testing || _saving || _unsupported ? null : _testSmtp,
          icon: _testing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send_outlined),
          label: Text(_testing ? '正在测试…' : '测试 SMTP'),
        ),
      ),
    ]);
  }

  Widget _buildProtection(BuildContext context) {
    return buildBackupProtectionSection(
      context,
      config: _config,
      vaultPasswords: _vaultPasswords,
      errors: _errors,
      archivePassword: _archivePassword,
      archiveConfirm: _archiveConfirm,
      unsupported: _unsupported,
      busyVault: _busyVault,
      archiveObscure: _archiveObscure,
      archiveConfirmObscure: _archiveConfirmObscure,
      onToggleArchiveObscure: () =>
          setState(() => _archiveObscure = !_archiveObscure),
      onToggleArchiveConfirmObscure: () =>
          setState(() => _archiveConfirmObscure = !_archiveConfirmObscure),
      onSaveVault: _saveVaultSecret,
      onClearVault: _clearVaultSecret,
    );
  }

  Widget _buildStatus(BuildContext context) {
    return buildBackupStatusSection(
      context,
      status: _status,
      onRefresh: _refreshStatus,
    );
  }
}
