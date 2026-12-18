// 账本增强服务层单测：标签/模板/定时/附件/备份的 FFI 参数与解析，
// 以及旧 SharedPreferences 桩数据的一次性迁移。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';
import 'package:slime_rust/rust/frb_generated.dart';

String _fn(String apiName) =>
    'crateApiLedger${apiName[0].toUpperCase()}${apiName.substring(1)}';

String _symbolName(Symbol symbol) {
  final text = symbol.toString();
  final match = RegExp(r'Symbol\("(.+?)"\)').firstMatch(text);
  return match?.group(1) ?? text;
}

class _Call {
  _Call(this.method, this.args);

  final String method;
  final Map<Symbol, Object?> args;

  Object? arg(String name) => args[Symbol(name)];
}

class _MockApi implements RustLibApi {
  final Map<String, Object?> responses = <String, Object?>{};
  final List<_Call> calls = <_Call>[];

  List<_Call> callsOf(String api) =>
      calls.where((c) => c.method == _fn(api)).toList(growable: false);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final method = _symbolName(invocation.memberName);
    calls.add(_Call(method, invocation.namedArguments));
    if (responses.containsKey(method)) return responses[method];
    throw StateError('持久化 mock 缺桩: $method');
  }
}

final _MockApi _api = _MockApi();

Future<LedgerService> _readyService() async {
  final service = LedgerService();
  await service.ensureInitialized();
  return service;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    RustLib.initMock(api: _api);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _api.responses
      ..clear()
      ..addAll(<String, Object?>{
        _fn('ledgerIsReady'): true,
        _fn('ledgerListRules'): '[]',
        _fn('ledgerListSchedules'): '[]',
        _fn('ledgerListTags'): '[]',
        _fn('ledgerListTagGroups'): '[]',
        _fn('ledgerListTxTemplates'): '[]',
        _fn('ledgerListAttachments'): '[]',
        _fn('ledgerListBackups'): '[]',
      });
    _api.calls.clear();
  });

  test('标签接口：分组/标签 JSON 往返与 upsert 参数', () async {
    final service = await _readyService();
    _api.responses[_fn('ledgerListTagGroups')] = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1,
        'name': '工作',
        'color': '#5B8FF9',
        'sort_order': 0,
        'tags': <Map<String, dynamic>>[
          <String, dynamic>{'id': 2, 'name': '出差', 'group_id': 1, 'use_count': 3},
        ],
      },
    ]);
    _api.responses[_fn('ledgerUpsertTag')] = 7;
    _api.responses[_fn('ledgerUpsertTagByName')] = jsonEncode(<String, dynamic>{
      'id': 8,
      'name': '报销',
      'group_id': 1,
      'use_count': 0,
    });
    _api.responses[_fn('ledgerDeleteTag')] = '标签「出差」已删除（3 笔流水已解除关联）';

    final groups = await service.listTagGroups();
    expect(groups.single.name, '工作');
    expect(groups.single.tags.single.useCount, 3);

    final id = await service.upsertTag(
      const LedgerTag(id: 0, name: '报销', groupId: 1, color: '#fff', sortOrder: 2),
    );
    expect(id, 7);
    final decoded = jsonDecode(_api.callsOf('ledgerUpsertTag').single.arg('tagJson') as String)
        as Map<String, dynamic>;
    expect(decoded['name'], '报销');
    expect(decoded['group_id'], 1);

    final byName = await service.upsertTagByName('报销', groupId: 1);
    expect(byName.id, 8);
    expect(_api.callsOf('ledgerUpsertTagByName').single.arg('groupId'), 1);

    final msg = await service.deleteTag(2);
    expect(msg, contains('标签「出差」已删除'));
  });

  test('模板接口：列表解析与删除回执', () async {
    final service = await _readyService();
    _api.responses[_fn('ledgerListTxTemplates')] = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 3,
        'title': '午餐',
        'amount': 32,
        'direction': 'expense',
        'tag_ids': <int>[2],
        'tag_names': <String>['出差'],
        'use_count': 6,
      },
    ]);
    _api.responses[_fn('ledgerDeleteTxTemplate')] = '模板「午餐」已删除';
    final list = await service.listTxTemplates();
    expect(list.single.title, '午餐');
    expect(list.single.tagIds, <int>[2]);
    expect(await service.deleteTxTemplate(3), '模板「午餐」已删除');
  });

  test('定时规则：保存后本机启动调度，开关参数原样传给 FFI', () async {
    final service = await _readyService();
    _api.responses[_fn('ledgerUpsertSchedule')] = 11;
    _api.responses[_fn('ledgerSetScheduleEnabled')] = null;
    _api.responses[_fn('ledgerSchedulerStart')] = null;

    final id = await service.upsertSchedule(
      const LedgerSchedule(
        name: '每月房租',
        templateId: 3,
        repeat: kLedgerRepeatMonthly,
        dayOfMonth: 1,
        timeOfDay: '09:00',
      ),
    );
    expect(id, 11);
    final raw = jsonDecode(_api.callsOf('ledgerUpsertSchedule').single.arg('scheduleJson') as String)
        as Map<String, dynamic>;
    expect(raw['template_id'], 3);
    expect(_api.callsOf('ledgerSchedulerStart'), isNotEmpty);

    await service.setScheduleEnabled(11, false);
    final call = _api.callsOf('ledgerSetScheduleEnabled').single;
    expect(call.arg('id'), 11);
    expect(call.arg('enabled'), false);
  });

  test('附件：Base64 上传、待上传批量补传与删除', () async {
    final service = await _readyService();
    _api.responses[_fn('ledgerAddAttachment')] = jsonEncode(<String, dynamic>{
      'id': 5,
      'tx_id': 9,
      'file_name': '小票.jpg',
      'mime_type': 'image/jpeg',
      'size_bytes': 3,
      'path': 'attachments/5_小票.jpg',
    });
    _api.responses[_fn('ledgerDeleteAttachment')] = null;

    final saved = await service.addAttachment(
      txId: 9,
      fileName: '小票.jpg',
      mimeType: 'image/jpeg',
      bytes: <int>[1, 2, 3],
    );
    expect(saved.id, 5);
    final call = _api.callsOf('ledgerAddAttachment').single;
    expect(call.arg('dataBase64'), base64Encode(<int>[1, 2, 3]));
    expect(call.arg('txId'), 9);

    _api.calls.clear();
    await service.savePendingAttachments(9, <LedgerAttachment>[
      const LedgerAttachment(id: 5, txId: 9, fileName: '已上传.jpg', mimeType: 'image/jpeg'),
      const LedgerAttachment(
        fileName: '待上传.png',
        mimeType: 'image/png',
        sizeBytes: 2,
        bytes: <int>[7, 8],
      ),
    ]);
    expect(_api.callsOf('ledgerAddAttachment'), hasLength(1));
    expect(_api.callsOf('ledgerAddAttachment').single.arg('fileName'), '待上传.png');

    await service.deleteAttachment(5);
    expect(_api.callsOf('ledgerDeleteAttachment').single.arg('id'), 5);
  });

  test('备份记录：列表与新增参数', () async {
    final service = await _readyService();
    _api.responses[_fn('ledgerListBackups')] = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1,
        'file_name': 'ledger-20260928.json',
        'size_bytes': 184320,
        'created_at': '2026-09-28 23:10',
      },
    ]);
    _api.responses[_fn('ledgerAddBackup')] = 2;
    final list = await service.listBackups();
    expect(list.single.fileName, 'ledger-20260928.json');
    final id = await service.addBackup(
      const LedgerBackup(fileName: 'ledger-20261219.json', sizeBytes: 100),
    );
    expect(id, 2);
    final raw = jsonDecode(_api.callsOf('ledgerAddBackup').single.arg('backupJson') as String)
        as Map<String, dynamic>;
    expect(raw['file_name'], 'ledger-20261219.json');
  });

  test('旧 SharedPreferences 桩数据只迁移一次，成功后清掉本地键', () async {
    final legacy = jsonEncode(<String, dynamic>{
      'groups': <Map<String, dynamic>>[
        <String, dynamic>{'id': 1001, 'name': '工作'},
      ],
      'tags': <Map<String, dynamic>>[
        <String, dynamic>{'id': 1002, 'name': '出差', 'group_id': 1001},
      ],
      'templates': <Map<String, dynamic>>[
        <String, dynamic>{'id': 2001, 'title': '午餐', 'amount': 32, 'tag_ids': <int>[1002]},
      ],
    });
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ledger_stub_data': legacy,
      'ledger_stub_enabled': true,
    });
    _api.responses[_fn('ledgerImportLegacy')] =
        '{"groups":1,"tags":1,"templates":1,"schedules":0}';
    final service = await _readyService();
    final call = _api.callsOf('ledgerImportLegacy').single;
    expect(call.arg('legacyJson'), legacy);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ledger_stub_data'), isNull);
    expect(prefs.getBool('ledger_stub_enabled'), isNull);
    // 已迁移过：重新初始化不再调用导入
    _api.calls.clear();
    await service.ensureInitialized();
    expect(_api.callsOf('ledgerImportLegacy'), isEmpty);
  });
}
