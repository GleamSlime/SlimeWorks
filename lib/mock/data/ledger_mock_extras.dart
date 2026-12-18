import 'dart:convert';

import 'package:slime_works/mock/data/ledger_mock_data.dart';

/// 账本增强能力的演示后端分支：标签、模板、定时、附件与备份。
Object? ledgerMockExtra(MockLedgerData data, String action, Map<String, dynamic> params) {
  switch (action) {
      case 'ledger_list_tag_groups':
        return [
          for (final g in data.tagGroups)
            {
              ...g,
              'tags': data.tags.where((t) => t['group_id'] == g['id']).toList(),
            },
        ];
      case 'ledger_list_tags':
        final groupId = (params['group_id'] as num?)?.toInt() ?? 0;
        return groupId == 0
            ? data.tags
            : data.tags.where((t) => t['group_id'] == groupId).toList();
      case 'ledger_upsert_tag_group':
        return _upsertExtra(data, data.tagGroups, params, 'group_json', () => {'sort_order': 0, 'color': ''});
      case 'ledger_upsert_tag':
        return _upsertExtra(data, data.tags, params, 'tag_json', () => {'sort_order': 0, 'color': '', 'group_id': 0});
      case 'ledger_upsert_tag_by_name':
        final name = (params['name'] as String? ?? '').trim();
        final groupId = (params['group_id'] as num?)?.toInt() ?? 0;
        var hit = data.tags.where((t) => t['name'] == name && t['group_id'] == groupId);
        if (hit.isNotEmpty) return hit.first;
        final created = <String, dynamic>{
          'id': ++data.extraId,
          'name': name,
          'group_id': groupId,
          'color': '',
          'sort_order': 0,
          'use_count': 0,
          'created_at': DateTime.now().toString(),
        };
        data.tags.add(created);
        return created;
      case 'ledger_delete_tag_group':
        data.tagGroups.removeWhere((g) => g['id'] == params['id']);
        data.tags.removeWhere((t) => t['group_id'] == params['id']);
        return '已删除';
      case 'ledger_delete_tag':
        data.tags.removeWhere((t) => t['id'] == params['id']);
        return '已删除';
      case 'ledger_merge_tag':
        return '已合并';
      case 'ledger_list_tx_templates':
        return data.txTemplates;
      case 'ledger_upsert_tx_template':
        return _upsertExtra(data, data.txTemplates, params, 'template_json', () => {
          'use_count': 0,
          'created_at': DateTime.now().toString(),
          'updated_at': DateTime.now().toString(),
          'tag_ids': <int>[],
          'tag_names': <String>[],
        });
      case 'ledger_delete_tx_template':
        data.txTemplates.removeWhere((t) => t['id'] == params['id']);
        data.schedules.removeWhere((s) => s['template_id'] == params['id']);
        return '已删除';
      case 'ledger_mark_template_used':
        for (final t in data.txTemplates) {
          if (t['id'] == params['id']) {
            t['use_count'] = ((t['use_count'] as num?)?.toInt() ?? 0) + 1;
          }
        }
        return null;
      case 'ledger_list_schedules':
        return data.schedules;
      case 'ledger_upsert_schedule':
        return _upsertExtra(data, data.schedules, params, 'schedule_json', () => {
          'enabled': true,
          'last_run_at': '',
          'next_run_at': '2026-04-01 09:00',
          'repeat': 'monthly',
          'day_of_month': 1,
          'weekday': 1,
          'time_of_day': '09:00',
          'start_date': '',
          'end_date': '',
        });
      case 'ledger_set_schedule_enabled':
        for (final s in data.schedules) {
          if (s['id'] == params['id']) s['enabled'] = params['enabled'];
        }
        return null;
      case 'ledger_delete_schedule':
        data.schedules.removeWhere((s) => s['id'] == params['id']);
        return null;
      case 'ledger_run_due_schedules':
        return {'ran': 0, 'skipped': 0, 'failed': 0, 'details': <String>[]};
      case 'ledger_list_attachments':
        return data.attachments;
      case 'ledger_add_attachment':
        final att = <String, dynamic>{
          'id': ++data.extraId,
          'tx_id': params['tx_id'],
          'file_name': params['file_name'],
          'mime_type': params['mime_type'],
          'size_bytes': 0,
          'path': 'attachments/mock',
        };
        data.attachments.add(att);
        return att;
      case 'ledger_get_attachment':
        return {'id': params['id'], 'file_name': '', 'mime_type': '', 'data_base64': ''};
      case 'ledger_delete_attachment':
        data.attachments.removeWhere((a) => a['id'] == params['id']);
        return null;
      case 'ledger_list_backups':
        return data.backups;
      case 'ledger_add_backup':
        return _upsertExtra(data, data.backups, params, 'backup_json', () => {'created_at': DateTime.now().toString()});
      case 'ledger_delete_backup':
        data.backups.removeWhere((b) => b['id'] == params['id']);
        return null;
      case 'ledger_import_legacy':
        return {'groups': 0, 'tags': 0, 'templates': 0, 'schedules': 0, 'skipped': 0};
    default:
      return null;
  }
}

int _upsertExtra(
  MockLedgerData data,
  List<Map<String, dynamic>> list,
  Map<String, dynamic> params,
  String jsonKey,
  Map<String, dynamic> Function() defaults,
) {
  final map = jsonDecode(params[jsonKey] as String? ?? '{}') as Map<String, dynamic>;
  final id = (map['id'] as num?)?.toInt() ?? 0;
  if (id <= 0) {
    final newId = ++data.extraId;
    list.add({...defaults(), ...map, 'id': newId});
    return newId;
  }
  final i = list.indexWhere((e) => e['id'] == id);
  if (i >= 0) list[i] = {...list[i], ...map};
  return id;
}
