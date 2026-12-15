// 米家服务层（MijiaService）单测：本机 FFI 用 RustLib.initMock 桩掉，
// 远程分支用环回端口上的假节点服务器（test/helpers/fake_node_server.dart）。
//
// 覆盖口径：
// - 口令安全底线是行为断言而非放弃项：login 只写 flutter_secure_storage，
//   SharedPreferences 全量键里不得出现口令；远程登录则把口令发给节点、本机不落任何存储；
// - _buildConfigJson/_computeDbPath 的产物经 mijiaInit/mijiaUpdateConfig 的入参可观测；
// - 失败路径按现状锁定：refreshStatus/refreshOverviews 吞错，fetchOnce/refreshDevices 上抛。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_rust/rust/frb_generated.dart';

import 'helpers/fake_node_server.dart';

// ── FRB mock 后端 ────────────────────────────────────────────────────────────

/// `mijiaXxx()` 顶层函数名 → 生成的 `crateApiMijiaMijiaXxx` 方法名。
String fn(String apiName) =>
    'crateApiMijia${apiName[0].toUpperCase()}${apiName.substring(1)}';

String _symbolName(Symbol symbol) {
  final String text = symbol.toString();
  final RegExpMatch? match = RegExp(r'Symbol\("(.+?)"\)').firstMatch(text);
  return match?.group(1) ?? text;
}

class _MockCall {
  _MockCall(this.method, this.args);

  final String method;
  final Map<Symbol, Object?> args;

  Object? arg(String name) => args[Symbol(name)];
}

/// 让某个 FFI 方法抛错。同步抛出（而非返回失败 Future）：
/// 返回 `Future<Object?>.error` 会在生成代码处转型失败，原始错误反而漏成未处理异步错误。
class _MockFailure {
  _MockFailure(this.error);

  final Object error;
}

/// 按方法名注入返回值；未配置的方法直接抛错，避免桩名写错时"静默通过"。
class _MockMijiaApi implements RustLibApi {
  final Map<String, Object?> responses = <String, Object?>{};
  final List<_MockCall> calls = <_MockCall>[];

  List<_MockCall> callsOf(String apiName) {
    final String method = fn(apiName);
    return calls.where((_MockCall c) => c.method == method).toList(growable: false);
  }

  int callCount(String apiName) => callsOf(apiName).length;

  _MockCall lastCall(String apiName) {
    final List<_MockCall> list = callsOf(apiName);
    expect(list, isNotEmpty, reason: '没有记录到 ${fn(apiName)} 调用');
    return list.last;
  }

  /// 同步返回 String 的 FFI（status/overviews/summary/trend/energy_stats…）
  void stubString(String apiName, String value) => responses[fn(apiName)] = value;

  /// 同步返回 void 的 FFI（init/update_config/set_enabled/clear_logs/logout）
  void stubVoid(String apiName) => responses[fn(apiName)] = null;

  /// async FFI（login/refresh_devices/fetch_once 返回 `Future<String>`）
  void stubAsyncString(String apiName, String value) =>
      responses[fn(apiName)] = Future<String>.value(value);

  /// async FFI（start/stop_polling、set_switch 返回 `Future<void>`）
  void stubAsyncVoid(String apiName) =>
      responses[fn(apiName)] = Future<void>.value();

  void failSync(String apiName, Object error) =>
      responses[fn(apiName)] = _MockFailure(error);

  void failAsync(String apiName, Object error) =>
      responses[fn(apiName)] = _MockFailure(error);

  Object? decodedArg(String apiName, String argName) {
    final Object? raw = lastCall(apiName).arg(argName);
    return raw is String ? jsonDecode(raw) : raw;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final String method = _symbolName(invocation.memberName);
    calls.add(_MockCall(method, invocation.namedArguments));
    final Object? value = responses[method];
    if (value is _MockFailure) throw value.error;
    if (responses.containsKey(method)) return value;
    throw StateError('mock 后端未配置该 FFI 方法: $method');
  }
}

// ── 常用 JSON 夹具 ───────────────────────────────────────────────────────────

FakeNodeRequest requestFor(FakeNodeServer server, String action) =>
    server.requests.lastWhere((FakeNodeRequest r) => r.action == action);

const String _statusJson = '''
{
  "enabled": true, "logged_in": true, "username": "tester@example.com",
  "device_count": 2, "supported_count": 1,
  "last_fetch": "2026-12-03 10:00:00", "last_result": "ok",
  "polling": false, "session_saved": true
}
''';

const String _devicesJson = '''
[
  {"device": {"did": "1", "name": "插座A", "model": "cuco.plug.v3", "supported": true, "position": 0},
   "latest": {"timestamp": 100, "power_w": 61.5, "cumulative_kwh": 12.3}},
  {"device": {"did": "2", "name": "灯串", "model": "unknown.model", "supported": false, "position": 1},
   "latest": null}
]
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('米家会话失效文案识别', () {
    test('覆盖状态接口与旧节点常见的明确过期提示', () {
      expect(isMijiaSessionExpiredMessage('SERVICETOKEN_EXPIRED'), isTrue);
      expect(isMijiaSessionExpiredMessage('小米登录状态已过期，请重新登录'), isTrue);
      expect(isMijiaSessionExpiredMessage('会话过期，请重新登录小米账号'), isTrue);
      expect(isMijiaSessionExpiredMessage('未登录小米云'), isTrue);
      expect(isMijiaSessionExpiredMessage('请求超时'), isFalse);
      expect(isMijiaSessionExpiredMessage('节点授权码无效'), isFalse);
      expect(isMijiaSessionExpiredMessage('HTTP 401', httpStatus: false), isFalse);
    });
  });

  late _MockMijiaApi api;

  setUpAll(() {
    // 假节点走真实环回 socket，解除 flutter_test 默认的全局 400 mock
    HttpOverrides.global = null;
    // FRB 的 mock 后端是进程级单例，只能 initMock 一次；用例间靠清空记录隔离
    api = _MockMijiaApi();
    RustLib.initMock(api: api);
  });

  setUp(() {
    api.responses.clear();
    api.calls.clear();
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    GetIt.instance.reset();
  });

  Future<MijiaService> newInitializedService() async {
    // 初始化链上会调 mijiaInit；默认给个 void 桩，个别用例可覆盖
    api.stubString('mijiaInit', '');
    final MijiaService svc = MijiaService();
    await svc.ensureInitialized();
    return svc;
  }

  // ── prefs 持久化 ──────────────────────────────────────────────────────────

  group('MijiaService 偏好持久化', () {
    test('ensureInitialized 读取种子值，缺省回落到 默认串/false/300/""', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mijia_username': 'tester@example.com',
        'mijia_enabled': true,
        'mijia_interval_secs': 900,
        'mijia_selected_node_id': 'node-9',
      });
      final MijiaService svc = await newInitializedService();
      expect(svc.isInitialized, isTrue);
      expect(svc.username.value, 'tester@example.com');
      expect(svc.enabled.value, isTrue);
      expect(svc.intervalSecs.value, 900);
      expect(svc.selectedNodeId.value, 'node-9');
      expect(svc.isLocal, isFalse);
      svc.onClose();

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final MijiaService fresh = await newInitializedService();
      expect(fresh.username.value, '');
      expect(fresh.enabled.value, isFalse);
      expect(fresh.intervalSecs.value, 300);
      expect(fresh.isLocal, isTrue);
      fresh.onClose();
    });

    test('set* 写入后重建实例可无损读回（原始 prefs 键校验）', () async {
      final MijiaService svc = await newInitializedService();
      api.stubVoid('mijiaUpdateConfig');
      api.stubVoid('mijiaSetEnabled');
      api.stubAsyncVoid('mijiaStopPolling');
      api.stubAsyncString('mijiaLogin', 'ok');
      api.stubAsyncString('mijiaRefreshDevices', '[]');
      api.stubString('mijiaGetStatus', _statusJson);
      api.stubString('mijiaGetOverviews', '[]');

      // username 没有独立公开写入口，login 是唯一路径（顺带锁定 trim 语义）
      await svc.login(' a@b.com ', 'pw-x');
      await svc.setIntervalSecs(600);
      await svc.setEnabled(false);
      await svc.setSelectedNodeId('node-3');

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mijia_username'), 'a@b.com');
      expect(prefs.getInt('mijia_interval_secs'), 600);
      expect(prefs.getBool('mijia_enabled'), isFalse);
      expect(prefs.getString('mijia_selected_node_id'), 'node-3');

      final MijiaService reloaded = await newInitializedService();
      expect(reloaded.username.value, 'a@b.com');
      expect(reloaded.intervalSecs.value, 600);
      expect(reloaded.enabled.value, isFalse);
      expect(reloaded.selectedNodeId.value, 'node-3');
      svc.onClose();
      reloaded.onClose();
    });
    test('ensureInitialized 幂等：并发双调用只初始化一次', () async {
      api.stubString('mijiaInit', '');
      final MijiaService svc = MijiaService();
      await Future.wait(<Future<void>>[svc.ensureInitialized(), svc.ensureInitialized()]);
      expect(svc.isInitialized, isTrue);
      expect(api.callCount('mijiaInit'), 1);
      svc.onClose();
    });

    test('本机 init 配置带 persist=true 与 HOME 下 db_path', () async {
      final MijiaService svc = await newInitializedService();
      final Map<String, dynamic> cfg =
          api.decodedArg('mijiaInit', 'configJson') as Map<String, dynamic>;
      expect(cfg['persist'], isTrue);
      expect(cfg['interval_secs'], 300);
      if (Platform.isMacOS || Platform.isLinux) {
        expect(cfg['db_path'], '${Platform.environment['HOME']}/.slime_works/mijia.db');
      }
      svc.onClose();
    });
  });

  // ── 本机 FFI 分支 ─────────────────────────────────────────────────────────

  group('MijiaService 本机模式', () {
    late MijiaService svc;

    setUp(() async {
      svc = await newInitializedService();
      api.stubString('mijiaGetStatus', _statusJson);
      api.stubString('mijiaGetOverviews', _devicesJson);
      api.stubVoid('mijiaUpdateConfig');
      api.stubVoid('mijiaSetEnabled');
      api.stubVoid('mijiaLogout');
      api.stubVoid('mijiaClearLogs');
      api.stubAsyncVoid('mijiaStartPolling');
      api.stubAsyncVoid('mijiaStopPolling');
      api.stubAsyncVoid('mijiaSetSwitch');
    });

    tearDown(() {
      svc.onClose();
    });

    test('warmUpAfterLaunch：开关已开时，状态/概览失败也不阻断轮询恢复', () async {
      svc.enabled.value = true;
      api.failSync('mijiaGetStatus', StateError('节点暂时不可用'));
      api.failSync('mijiaGetOverviews', StateError('设备快照尚未恢复'));

      await svc.warmUpAfterLaunch();

      expect(api.callCount('mijiaStartPolling'), 1);
    });

    test('warmUpAfterLaunch：开关关闭时不启动轮询', () async {
      svc.enabled.value = false;

      await svc.warmUpAfterLaunch();

      expect(api.callCount('mijiaStartPolling'), 0);
    });

    test('login：口令只进安全存储，prefs 全量键里不得出现口令', () async {
      api.stubAsyncString('mijiaLogin', 'ok');
      api.stubAsyncString('mijiaRefreshDevices', _devicesJson);
      await svc.login(' tester@example.com ', 'sesame-密码-9X');

      expect(svc.username.value, 'tester@example.com');
      expect(svc.loggedIn.value, isTrue);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((String k) => k.startsWith('mijia_')).map(
              (String k) => prefs.get(k),
            ),
        isNot(contains('sesame-密码-9X')),
      );
      expect(
        prefs.getKeys().any((String k) => k.contains('password')),
        isFalse,
        reason: '口令相关键绝不能落 SharedPreferences',
      );
      final Map<String, String> secure =
          await const FlutterSecureStorage().readAll();
      expect(secure['mijia_password'], 'sesame-密码-9X');
      // 登录成功后状态与设备列表都各刷新了一次
      expect(api.callCount('mijiaGetStatus'), greaterThanOrEqualTo(1));
      expect(svc.deviceCount.value, 2);
      expect(svc.supportedCount.value, 1);
    });

    test('reloginWithSavedPassword：无存口令返回 false；有则重登并刷新状态', () async {
      expect(await svc.reloginWithSavedPassword(), isFalse);

      await const FlutterSecureStorage().write(
        key: 'mijia_password',
        value: 'stored-pw',
      );
      svc.username.value = 'tester@example.com';
      api.stubAsyncString('mijiaLogin', 'ok');
      expect(await svc.reloginWithSavedPassword(), isTrue);
      expect(svc.loggedIn.value, isTrue);
      expect(api.lastCall('mijiaLogin').arg('password'), 'stored-pw');

      api.failAsync('mijiaLogin', StateError('会话失效'));
      expect(await svc.reloginWithSavedPassword(), isFalse);
    });

    test('logout：清安全存储、退登录态并清空概览', () async {
      await const FlutterSecureStorage().write(key: 'mijia_password', value: 'pw');
      await svc.refreshOverviews();
      expect(svc.overviews, isNotEmpty);

      // logout 末尾会 refreshStatus：桩成"未登录"，否则会被概览桩里的 true 写回
      api.stubString('mijiaGetStatus', '{"logged_in": false}');
      await svc.logout();
      expect(svc.loggedIn.value, isFalse);
      expect(svc.overviews, isEmpty);
      final Map<String, String> secure =
          await const FlutterSecureStorage().readAll();
      expect(secure.containsKey('mijia_password'), isFalse);
    });

    test('refreshDevices：deviceCount/supportedCount 按 supported 字段统计', () async {
      api.stubAsyncString('mijiaRefreshDevices', _devicesJson);
      await svc.refreshDevices();
      expect(svc.deviceCount.value, 2);
      expect(svc.supportedCount.value, 1);
    });

    test('refreshOverviews：解析 device/latest 并回写计数', () async {
      await svc.refreshOverviews();
      expect(svc.overviews.length, 2);
      expect(svc.overviews.first['device']['name'], '插座A');
      expect(svc.overviews.first['latest']['power_w'], 61.5);
      expect(svc.overviews.last['latest'], isNull);
      expect(svc.supportedCount.value, 1);
    });

    test('refreshOverviews FFI 抛错被吞（列表页不因单次抓取失败崩掉）', () async {
      api.failSync('mijiaGetOverviews', StateError('模块未初始化'));
      await svc.refreshOverviews();
      expect(svc.overviews, isEmpty);
    });

    test('summary/trend/energyStats：透传参数并解码 JSON', () async {
      api.stubString(
        'mijiaGetSummary',
        '{"did":"1","today_kwh":0.5,"yesterday_kwh":0.4,"week_kwh":3.2,'
        '"month_kwh":12.0,"year_kwh":100.0,"current_power_w":61.5,'
        '"today_on_seconds":3600,"device_today_kwh":-1.0,"sample_count":42}',
      );
      final Map<String, dynamic> s = await svc.summary('1');
      expect(s['today_kwh'], 0.5);
      expect(api.lastCall('mijiaGetSummary').arg('did'), '1');

      api.stubString(
        'mijiaGetTrend',
        '[{"label":"10:00","timestamp":1,"avg_power":60.0,"max_power":80.0,'
        '"min_power":40.0,"energy_kwh":0.06}]',
      );
      final List<Map<String, dynamic>> t = await svc.trend('1', 'hour');
      expect(t.single['avg_power'], 60.0);
      expect(api.lastCall('mijiaGetTrend').arg('range'), 'hour');

      api.stubString(
        'mijiaGetEnergyStats',
        '{"did":"1","preset":"day","anchor":"2026-12-03","buckets":[],'
        '"total_kwh":0.5,"avg_power":20.0,"max_power":60.0,"max_power_at":"10:00",'
        '"on_seconds":3600,"peak_hour":10,"sample_count":120}',
      );
      final Map<String, dynamic> e = await svc.energyStats('1', 'day', '2026-12-03');
      expect(e['peak_hour'], 10);
      expect(api.lastCall('mijiaGetEnergyStats').arg('preset'), 'day');
      expect(api.lastCall('mijiaGetEnergyStats').arg('anchor'), '2026-12-03');
    });

    test('fetchOnce 成功：返回 Rust 文案并联动 status/overviews', () async {
      api.stubAsyncString('mijiaFetchOnce', '抓取 1 台设备');
      final int before = api.callCount('mijiaGetStatus');
      final String msg = await svc.fetchOnce();
      expect(msg, '抓取 1 台设备');
      expect(api.callCount('mijiaGetStatus'), before + 1);
    });

    test('fetchOnce 失败：写 lastResult 并上抛（页面要提示）', () async {
      api.failAsync('mijiaFetchOnce', StateError('小米云 401'));
      await expectLater(svc.fetchOnce(), throwsStateError);
      expect(svc.lastResult.value, contains('小米云 401'));
    });

    test('refreshStatus 即使 logged_in=true，也必须识别过期并打开重登入口', () async {
      api.stubString(
        'mijiaGetStatus',
        _statusJson
            .replaceFirst('"polling": false', '"polling": true')
            .replaceFirst('"last_result": "ok"', '"last_result": "SERVICETOKEN_EXPIRED"'),
      );

      await svc.refreshStatus();

      expect(svc.sessionExpired.value, isTrue);
      expect(svc.loggedIn.value, isFalse);
      expect(svc.isPolling.value, isFalse);
    });

    test('fetchOnce 收到令牌过期后，状态回读失败也保留重登状态', () async {
      api.failAsync(
        'mijiaFetchOnce',
        StateError('小米云返回异常 426: SERVICETOKEN_EXPIRED'),
      );
      api.failSync('mijiaGetStatus', StateError('节点暂时不可用'));

      await expectLater(svc.fetchOnce(), throwsStateError);

      expect(svc.sessionExpired.value, isTrue);
      expect(svc.loggedIn.value, isFalse);
      expect(svc.isPolling.value, isFalse);
    });

    test('重新登录成功后清除过期状态', () async {
      svc.sessionExpired.value = true;
      api.stubAsyncString('mijiaLogin', 'ok');
      api.stubAsyncString('mijiaRefreshDevices', '[]');

      await svc.login('tester@example.com', 'stored-pw');

      expect(svc.sessionExpired.value, isFalse);
      expect(svc.loggedIn.value, isTrue);
    });

    test('登录成功但状态回读失败时，不被旧的过期文案拖回重登状态', () async {
      svc.sessionExpired.value = true;
      svc.lastResult.value = 'SERVICETOKEN_EXPIRED';
      api.stubAsyncString('mijiaLogin', 'ok');
      api.failSync('mijiaGetStatus', StateError('状态暂时不可用'));
      api.stubAsyncString('mijiaRefreshDevices', '[]');

      await svc.login('tester@example.com', 'stored-pw');

      expect(svc.sessionExpired.value, isFalse);
      expect(svc.loggedIn.value, isTrue);
      expect(svc.lastResult.value, isNot(contains('SERVICETOKEN_EXPIRED')));
    });

    test('切换节点时清除上一节点的会话过期锁存，等待新节点状态', () async {
      svc.sessionExpired.value = true;
      svc.lastResult.value = 'SERVICETOKEN_EXPIRED';

      await svc.setSelectedNodeId('n2');

      expect(svc.sessionExpired.value, isFalse);
      expect(svc.loggedIn.value, isFalse);
      expect(svc.isPolling.value, isFalse);
      expect(svc.lastResult.value, isEmpty);
    });

    test('startPolling 以实际状态为准；失败不谎报轮询中', () async {
      api.stubString('mijiaGetStatus', _statusJson.replaceFirst('"polling": false', '"polling": true'));
      await svc.startPolling();
      expect(svc.isPolling.value, isTrue);
      await svc.stopPolling();
      expect(svc.isPolling.value, isFalse);

      api.failAsync('mijiaStartPolling', StateError('未登录'));
      await svc.startPolling();
      expect(svc.isPolling.value, isFalse);
    });

    test('startPolling 未登录时不把成功返回误标为轮询中', () async {
      api.stubString('mijiaGetStatus', '{"logged_in": false, "polling": false}');
      await svc.startPolling();
      expect(svc.loggedIn.value, isFalse);
      expect(svc.isPolling.value, isFalse);
    });

    test('setSwitch：参数透传 did/on_ 且成功后重读概览（不做乐观翻转）', () async {
      await svc.refreshOverviews();
      final int before = api.callCount('mijiaGetOverviews');
      await svc.setSwitch('1', true);
      expect(api.lastCall('mijiaSetSwitch').arg('did'), '1');
      expect(api.lastCall('mijiaSetSwitch').arg('on_'), isTrue);
      expect(api.callCount('mijiaGetOverviews'), before + 1);
    });

    test('setSwitch 失败上抛，不吞（用户要看到失败原因）', () async {
      api.failAsync('mijiaSetSwitch', StateError('设备离线'));
      await expectLater(svc.setSwitch('1', false), throwsStateError);
    });

    test('clearLogs：FFI 成功后本地列表清空', () async {
      api.stubString('mijiaGetLogs', '[{"timestamp":1,"success":true,"message":"ok"}]');
      await svc.refreshLogs();
      expect(svc.logs.length, 1);
      await svc.clearLogs();
      expect(svc.logs, isEmpty);
    });

    test('扫码：qrStart 取到二维码内容并置 pending', () async {
      api.stubAsyncString('mijiaQrStart', '{"login_url":"https://account.xiaomi.com/qr/x","expires_in":300}');
      await svc.qrStart();
      expect(svc.qrLoginUrl.value, 'https://account.xiaomi.com/qr/x');
      expect(svc.qrStatus.value, 'pending');
    });

    test('扫码：发起失败置 error 不上抛（页面就地展示原因并可重试）', () async {
      api.failAsync('mijiaQrStart', StateError('网络断开'));
      await svc.qrStart();
      expect(svc.qrStatus.value, 'error');
      expect(svc.qrMessage.value, contains('网络断开'));
    });

    test('扫码：轮询到 success 走账密同款收尾；迟到的 none 不打回状态', () async {
      api.stubAsyncString('mijiaQrStart', '{"login_url":"u","expires_in":300}');
      await svc.qrStart();
      api.stubString('mijiaQrStatus', '{"status":"success","message":"登录成功"}');
      api.stubAsyncString('mijiaRefreshDevices', _devicesJson);
      await svc.qrPollStatus();
      expect(svc.loggedIn.value, isTrue);
      expect(api.callCount('mijiaRefreshDevices'), 1);
      expect(svc.deviceCount.value, 2);

      api.stubString('mijiaQrStatus', '{"status":"none","message":""}');
      await svc.qrPollStatus();
      expect(svc.qrStatus.value, 'success', reason: '成功后不能被迟到的一致性查询打回');
    });

    test('扫码：qrCancel 通知 Rust 停任务并复位本地状态', () async {
      api.stubAsyncString('mijiaQrStart', '{"login_url":"u","expires_in":300}');
      api.stubVoid('mijiaQrCancel');
      await svc.qrStart();
      await svc.qrCancel();
      expect(api.callCount('mijiaQrCancel'), 1);
      expect(svc.qrStatus.value, 'none');
      expect(svc.qrLoginUrl.value, isEmpty);
    });
  });

  // ── 远程节点分支 ──────────────────────────────────────────────────────────

  group('MijiaService 远程节点调用', () {
    late FakeNodeServer server;
    late MijiaService svc;
    late int deadPort;

    setUp(() async {
      server = await FakeNodeServer.start();
      deadPort = await freeLoopbackPort();
      final NodeSettingsService nodeService = NodeSettingsService();
      await nodeService.init(startLocalServer: false);
      nodeService.remoteNodes.add(
        NodeEndpoint(id: 'n1', name: '假节点', apiBaseUrl: server.baseUrl, authCode: ''),
      );
      GetIt.instance.registerSingleton<NodeSettingsService>(nodeService);
      api.stubString('mijiaInit', '');
      svc = MijiaService();
      await svc.ensureInitialized();
      await svc.setSelectedNodeId('n1'); // 非本地 → 走远程分支，绕开全部 FFI
    });

    tearDown(() async {
      await server.dispose();
      svc.onClose();
    });

    test('warmUpAfterLaunch 远程：只读状态，不由客户端启动节点轮询', () async {
      svc.enabled.value = true;
      server.responder = (FakeNodeRequest r) {
        if (r.action == 'mijia_get_status') {
          return FakeNodeReply(statusCode: 502, json: <String, dynamic>{'error': '离线'});
        }
        return FakeNodeReply.successData(<String, dynamic>{});
      };

      await svc.warmUpAfterLaunch();

      expect(server.requests.where((r) => r.action == 'mijia_set_enabled'), isEmpty);
      expect(server.requests.where((r) => r.action == 'mijia_start_polling'), isEmpty);
    });

    test('warmUpAfterLaunch 远程：开关关闭时也不启动或改写节点配置', () async {
      svc.enabled.value = false;
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});

      await svc.warmUpAfterLaunch();

      expect(server.requests.where((r) => r.action == 'mijia_start_polling'), isEmpty);
      expect(server.requests.where((r) => r.action == 'mijia_set_enabled'), isEmpty);
    });

    test('setIntervalSecs 远程：只提交间隔补丁，不回传空账号', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});

      await svc.setIntervalSecs(600);

      final params = requestFor(server, 'mijia_update_config').params;
      final config = jsonDecode(params['config_json'] as String) as Map<String, dynamic>;
      expect(config, {'interval_secs': 600});
      expect(config.containsKey('username'), isFalse);
    });

    test('setEnabled 远程失败时回滚本地开关并抛出，避免假成功', () async {
      svc.enabled.value = false;
      server.responder = (FakeNodeRequest r) => FakeNodeReply(
        statusCode: 500,
        json: <String, dynamic>{'success': false, 'error': '节点写入失败'},
      );

      await expectLater(svc.setEnabled(true), throwsA(isA<Exception>()));

      expect(svc.enabled.value, isFalse);
    });

    test('refreshStatus 远程：同步节点实际轮询间隔', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'logged_in': true,
        'polling': false,
        'interval_secs': 600,
      });
      await svc.refreshStatus();
      expect(svc.intervalSecs.value, 600);
    });

    test('当前 LAN 地址不可达时，米家状态自动改走可用的 WAN 地址', () async {
      final nodeService = GetIt.instance<NodeSettingsService>();
      nodeService.remoteNodes[0] = NodeEndpoint(
        id: 'n1',
        name: '假节点',
        apiBaseUrl: server.baseUrl,
        lanApiBaseUrl: 'http://127.0.0.1:$deadPort',
      );
      server.responder = (r) => FakeNodeReply.successData(<String, dynamic>{
        'logged_in': true,
        'device_count': 2,
      });

      await svc.refreshStatus();

      expect(svc.loggedIn.value, isTrue);
      expect(svc.deviceCount.value, 2);
      expect(server.lastRequest.action, 'mijia_get_status');
    });

    test('refreshStatus 远程：解析 data 各字段写入响应式状态', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'logged_in': true,
        'polling': true,
        'last_fetch': '2026-12-03 10:00:00',
        'last_result': 'ok',
        'device_count': 3,
        'supported_count': 2,
      });
      await svc.refreshStatus();
      expect(svc.loggedIn.value, isTrue);
      expect(svc.isPolling.value, isTrue);
      expect(svc.deviceCount.value, 3);
      expect(svc.supportedCount.value, 2);
      expect(server.lastRequest.action, 'mijia_get_status');
    });

    test('refreshStatus 远程：节点旧版本仍报 logged_in=true 时也保留重登状态', () async {
      svc.sessionExpired.value = false;
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'logged_in': true,
        'polling': true,
        'last_result': '小米云返回异常 426: SERVICETOKEN_EXPIRED',
      });

      await svc.refreshStatus();

      expect(svc.sessionExpired.value, isTrue);
      expect(svc.loggedIn.value, isFalse);
      expect(svc.isPolling.value, isFalse);
    });

    test('fetchOnce 远程：节点鉴权 401 不误标为小米会话过期', () async {
      svc.loggedIn.value = true;
      server.responder = (FakeNodeRequest r) => FakeNodeReply(
        statusCode: 401,
        json: <String, dynamic>{'error': '节点授权码无效'},
      );

      await expectLater(svc.fetchOnce(), throwsException);

      expect(svc.sessionExpired.value, isFalse);
    });

    test('login 远程：口令只随请求发到节点，本机安全存储不落盘', () async {
      server.responder = (FakeNodeRequest r) {
        if (r.action == 'mijia_refresh_devices') {
          return FakeNodeReply.successData(<Map<String, dynamic>>[]);
        }
        return FakeNodeReply.successData(<String, dynamic>{'logged_in': true});
      };
      await svc.login('tester@example.com', '远程口令-7Y');
      expect(svc.loggedIn.value, isTrue);
      final Map<String, String> secure =
          await const FlutterSecureStorage().readAll();
      expect(
        secure.keys.where((key) => key.contains('mijia')),
        isEmpty,
        reason: '节点服务自身的授权码不属于米家口令；米家密码不得写入本机',
      );
      expect(requestFor(server, 'mijia_login').params['password'], '远程口令-7Y');
    });

    test('summary/energyStats 参数原样透传到 params', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'did': '1',
        'today_kwh': 0.7,
      });
      expect((await svc.summary('1'))['today_kwh'], 0.7);
      expect(server.lastRequest.action, 'mijia_get_summary');
      expect(server.lastRequest.params['did'], '1');

      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'preset': r.params['preset'],
      });
      final Map<String, dynamic> e = await svc.energyStats('1', 'month', '2026-12');
      expect(e['preset'], 'month');
      expect(server.lastRequest.params['anchor'], '2026-12');
    });

    test('trend 远程：data 为 List 时被包成 {data: [...]} 再解析', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<Map<String, dynamic>>[
        <String, dynamic>{'label': '10:00', 'avg_power': 60.0},
      ]);
      final List<Map<String, dynamic>> t = await svc.trend('1', 'hour');
      expect(t.single['avg_power'], 60.0);
    });

    test('setSwitch 远程：action 与 did/on 参数正确', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});
      await svc.setSwitch('7', false);
      // 成功后还会重读概览，lastRequest 未必是 set_switch，按 action 取
      final FakeNodeRequest req = requestFor(server, 'mijia_set_switch');
      expect(req.params['did'], '7');
      expect(req.params['on'], isFalse);
    });

    test('fetchOnce 远程：返回节点 result 字段，缺省回固定文案', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{
        'result': '节点抓取 2 台',
      });
      expect(await svc.fetchOnce(), '节点抓取 2 台');

      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});
      expect(await svc.fetchOnce(), '远程抓取完成');
    });

    test('业务失败：_remoteCall 抛错，fetchOnce 写 lastResult 并上抛', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.businessError('未登录小米云');
      await expectLater(svc.fetchOnce(), throwsException);
      expect(svc.lastResult.value, contains('未登录小米云'));
    });

    test('未选择节点（幽灵 id）：refreshStatus 静默捕获，不改写字段', () async {
      await svc.setSelectedNodeId('ghost');
      await svc.refreshStatus();
      expect(svc.loggedIn.value, isFalse);
    });

    test('updateConfig 远程：config_json 随节点请求发出且 db_path 置空（库在节点侧）', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});
      await svc.updateConfig();
      expect(server.lastRequest.action, 'mijia_update_config');
      final Map<String, dynamic> cfg =
          jsonDecode(server.lastRequest.params['config_json'] as String) as Map<String, dynamic>;
      expect(cfg['db_path'], '');
      expect(cfg['persist'], isTrue);
    });

    test('checkNodeMijiaAvailable：success:true 判可用，打 /node/call + mijia_get_status', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});
      expect(await svc.checkNodeMijiaAvailable(server.baseUrl), isTrue);
      expect(server.lastRequest.path, '/node/call');
      expect(server.lastRequest.action, 'mijia_get_status');
    });

    test('checkNodeMijiaAvailable：业务失败/500/死端口/坏 URL 一律 false 不抛', () async {
      server.responder = (FakeNodeRequest r) => FakeNodeReply.businessError('未启用米家');
      expect(await svc.checkNodeMijiaAvailable(server.baseUrl), isFalse);

      server.responder = (FakeNodeRequest r) =>
          FakeNodeReply(statusCode: 500, json: <String, dynamic>{'error': 'boom'});
      expect(await svc.checkNodeMijiaAvailable(server.baseUrl), isFalse);

      expect(await svc.checkNodeMijiaAvailable('http://127.0.0.1:$deadPort'), isFalse);
      expect(await svc.checkNodeMijiaAvailable('不是URL'), isFalse);
    });

    test('扫码远程：start/status/cancel 全部落到同名节点 action', () async {
      server.responder = (FakeNodeRequest r) {
        if (r.action == 'mijia_qr_start') {
          return FakeNodeReply.successData(<String, dynamic>{'login_url': 'https://qr', 'expires_in': 300});
        }
        if (r.action == 'mijia_qr_status') {
          return FakeNodeReply.successData(<String, dynamic>{'status': 'scanned', 'message': '已扫码，请在手机上确认'});
        }
        return FakeNodeReply.successData(<String, dynamic>{});
      };
      await svc.qrStart();
      expect(svc.qrLoginUrl.value, 'https://qr');
      expect(requestFor(server, 'mijia_qr_start'), isNotNull);
      await svc.qrPollStatus();
      expect(svc.qrStatus.value, 'scanned');
      expect(requestFor(server, 'mijia_qr_status'), isNotNull);

      // 节点确认成功后：登录态联动刷新，且都走远程而不是本机 FFI
      server.responder = (FakeNodeRequest r) {
        if (r.action == 'mijia_qr_status') {
          return FakeNodeReply.successData(<String, dynamic>{'status': 'success', 'message': '登录成功'});
        }
        if (r.action == 'mijia_refresh_devices') {
          return FakeNodeReply.successData(<Map<String, dynamic>>[]);
        }
        return FakeNodeReply.successData(<String, dynamic>{'logged_in': true});
      };
      await svc.qrPollStatus();
      expect(svc.loggedIn.value, isTrue);
      expect(requestFor(server, 'mijia_get_status'), isNotNull);
      expect(api.callCount('mijiaQrStart'), 0);

      server.responder = (FakeNodeRequest r) => FakeNodeReply.successData(<String, dynamic>{});
      await svc.qrCancel();
      expect(requestFor(server, 'mijia_qr_cancel'), isNotNull);
      expect(svc.qrStatus.value, 'none');
    });
  });
}
