part of 'ledger_service.dart';

const String _keyLegacyStubData = 'ledger_stub_data';
const String _keyLegacyStubEnabled = 'ledger_stub_enabled';

/// 旧 SharedPreferences 桩数据一次性迁移到当前账本（本机或远程节点）
Future<void> _migrateLegacyStubData(LedgerService service) async {
  final prefs = service._prefs;
  if (prefs == null) return;
  final raw = prefs.getString(_keyLegacyStubData);
  if (raw == null || raw.trim().isEmpty) return;
  try {
    await service._text(
      'ledger_import_legacy',
      <String, dynamic>{'legacy_json': raw},
      () => rust_api.ledgerImportLegacy(legacyJson: raw),
    );
    await prefs.remove(_keyLegacyStubData);
    await prefs.remove(_keyLegacyStubEnabled);
    _logger.info('旧账本桩数据已迁移到账本库');
  } catch (e) {
    _logger.error('旧账本桩数据迁移失败（保留原数据待下次重试）: $e');
  }
}

/// 本机模式：有启用的收信规则或定时记账时才拉起调度线程
Future<void> _maybeStartScheduler(LedgerService service, List<LedgerRule> rules) async {
  if (!service.autoOpenScheduler) return;
  if (rules.any((r) => r.enabled && r.protocolSupported)) {
    await service.startScheduler();
    return;
  }
  try {
    final schedules = await service.listSchedules();
    if (schedules.any((s) => s.enabled)) await service.startScheduler();
  } catch (e) {
    _logger.error('读取定时规则失败，调度器未启动: $e');
  }
}

/// 账本增强能力的服务方法：标签、模板、定时规则、附件、备份与旧数据迁移。
extension LedgerServiceExtras on LedgerService {
  // ── 标签与分组 ─────────────────────────────────────────────────────────────

  Future<List<LedgerTagGroup>> listTagGroups() async => _list(
    'ledger_list_tag_groups',
    <String, dynamic>{},
    () => rust_api.ledgerListTagGroups(),
    LedgerTagGroup.fromJson,
  );

  Future<List<LedgerTag>> listTags({int groupId = 0}) async => _list(
    'ledger_list_tags',
    <String, dynamic>{'group_id': groupId},
    () => rust_api.ledgerListTags(groupId: groupId),
    LedgerTag.fromJson,
  );

  Future<int> upsertTagGroup(LedgerTagGroup group) async {
    final raw = jsonEncode(group.toJson());
    return _id(
      'ledger_upsert_tag_group',
      <String, dynamic>{'group_json': raw},
      () => rust_api.ledgerUpsertTagGroup(groupJson: raw),
    );
  }

  Future<String> deleteTagGroup(int id) async => _text(
    'ledger_delete_tag_group',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteTagGroup(id: id),
  );

  Future<int> upsertTag(LedgerTag tag) async {
    final raw = jsonEncode(tag.toJson());
    return _id(
      'ledger_upsert_tag',
      <String, dynamic>{'tag_json': raw},
      () => rust_api.ledgerUpsertTag(tagJson: raw),
    );
  }

  Future<LedgerTag> upsertTagByName(String name, {int groupId = 0}) async {
    return LedgerTag.fromJson(
      await _map(
        'ledger_upsert_tag_by_name',
        <String, dynamic>{'name': name, 'group_id': groupId},
        () => rust_api.ledgerUpsertTagByName(name: name, groupId: groupId),
      ),
    );
  }

  Future<String> deleteTag(int id) async => _text(
    'ledger_delete_tag',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteTag(id: id),
  );

  Future<String> mergeTag(int fromId, int toId) async => _text(
    'ledger_merge_tag',
    <String, dynamic>{'from_id': fromId, 'to_id': toId},
    () => rust_api.ledgerMergeTag(fromId: fromId, toId: toId),
  );

  // ── 记账模板 ───────────────────────────────────────────────────────────────

  Future<List<LedgerTxTemplate>> listTxTemplates() async => _list(
    'ledger_list_tx_templates',
    <String, dynamic>{},
    () => rust_api.ledgerListTxTemplates(),
    LedgerTxTemplate.fromJson,
  );

  Future<int> upsertTxTemplate(LedgerTxTemplate template) async {
    final raw = jsonEncode(template.toJson());
    return _id(
      'ledger_upsert_tx_template',
      <String, dynamic>{'template_json': raw},
      () => rust_api.ledgerUpsertTxTemplate(templateJson: raw),
    );
  }

  Future<String> deleteTxTemplate(int id) async => _text(
    'ledger_delete_tx_template',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteTxTemplate(id: id),
  );

  Future<void> markTemplateUsed(int id) async => _run(
    'ledger_mark_template_used',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerMarkTemplateUsed(id: id),
  );

  // ── 定时规则 ───────────────────────────────────────────────────────────────

  Future<List<LedgerSchedule>> listSchedules() async => _list(
    'ledger_list_schedules',
    <String, dynamic>{},
    () => rust_api.ledgerListSchedules(),
    LedgerSchedule.fromJson,
  );

  Future<int> upsertSchedule(LedgerSchedule schedule) async {
    final raw = jsonEncode(schedule.toJson());
    final id = await _id(
      'ledger_upsert_schedule',
      <String, dynamic>{'schedule_json': raw},
      () => rust_api.ledgerUpsertSchedule(scheduleJson: raw),
    );
    if (schedule.enabled && isLocal) {
      try {
        await startScheduler();
      } catch (e) {
        _logger.error('启动定时记账调度失败: $e');
      }
    }
    return id;
  }

  Future<void> setScheduleEnabled(int id, bool enabled) async {
    await _run(
      'ledger_set_schedule_enabled',
      <String, dynamic>{'id': id, 'enabled': enabled},
      () => rust_api.ledgerSetScheduleEnabled(id: id, enabled: enabled),
    );
    if (enabled && isLocal) {
      try {
        await startScheduler();
      } catch (e) {
        _logger.error('启动定时记账调度失败: $e');
      }
    }
  }

  Future<void> deleteSchedule(int id) async => _run(
    'ledger_delete_schedule',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteSchedule(id: id),
  );

  /// 立即检查到点定时规则（幂等，供测试或运维手动触发）
  Future<Map<String, dynamic>> runDueSchedules() async => _map(
    'ledger_run_due_schedules',
    <String, dynamic>{},
    () => rust_api.ledgerRunDueSchedules(),
  );

  // ── 附件 ───────────────────────────────────────────────────────────────────

  Future<List<LedgerAttachment>> listAttachmentsOf(List<int> txIds) async {
    final raw = jsonEncode(txIds);
    return _list(
      'ledger_list_attachments',
      <String, dynamic>{'tx_ids_json': raw},
      () => rust_api.ledgerListAttachments(txIdsJson: raw),
      LedgerAttachment.fromJson,
    );
  }

  Future<LedgerAttachment> addAttachment({
    required int txId,
    required String fileName,
    required String mimeType,
    required List<int> bytes,
  }) async {
    final b64 = base64Encode(bytes);
    return LedgerAttachment.fromJson(
      await _map(
        'ledger_add_attachment',
        <String, dynamic>{
          'tx_id': txId,
          'file_name': fileName,
          'mime_type': mimeType,
          'data_base64': b64,
        },
        () => rust_api.ledgerAddAttachment(
          txId: txId,
          fileName: fileName,
          mimeType: mimeType,
          dataBase64: b64,
        ),
      ),
    );
  }

  /// 把编辑器中暂存的新附件在流水落库后逐个上传
  Future<void> savePendingAttachments(int txId, List<LedgerAttachment> attachments) async {
    for (final att in attachments) {
      if (att.id > 0 || att.bytes == null) continue;
      await addAttachment(
        txId: txId,
        fileName: att.fileName,
        mimeType: att.mimeType,
        bytes: att.bytes!,
      );
    }
  }

  Future<Map<String, dynamic>> getAttachmentData(int id) async => _map(
    'ledger_get_attachment',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerGetAttachment(id: id),
  );

  Future<void> deleteAttachment(int id) async => _run(
    'ledger_delete_attachment',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteAttachment(id: id),
  );

  // ── 备份记录 ───────────────────────────────────────────────────────────────

  Future<List<LedgerBackup>> listBackups() async => _list(
    'ledger_list_backups',
    <String, dynamic>{},
    () => rust_api.ledgerListBackups(),
    LedgerBackup.fromJson,
  );

  Future<int> addBackup(LedgerBackup backup) async {
    final raw = jsonEncode(backup.toJson());
    return _id(
      'ledger_add_backup',
      <String, dynamic>{'backup_json': raw},
      () => rust_api.ledgerAddBackup(backupJson: raw),
    );
  }

  Future<void> deleteBackup(int id) async => _run(
    'ledger_delete_backup',
    <String, dynamic>{'id': id},
    () => rust_api.ledgerDeleteBackup(id: id),
  );
}
