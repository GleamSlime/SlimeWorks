import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:slime_works/pages/sentry_log/components/device_log_view.dart';
import 'package:slime_works/pages/sentry_log/sentry_log_screen.dart';
import 'package:slime_works/pages/settings/components/debug_log_settings_tab.dart';
import 'package:slime_works/core/services/debug_log/debug_log_models.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/view_models/sentry_log/device_log_viewmodel.dart';
import 'package:slime_works/core/provider/main.dart';
import '../helpers/page_golden.dart';

class FakeDebugLogService extends DebugLogService {
  FakeDebugLogService({super.settings})
    : super(nodeSettings: NodeSettingsService());

  String? lastNodeId;
  Map<String, dynamic> lastParams = {};
  Map<String, dynamic> lastExportParams = {};
  int queryCalls = 0;
  int exportCalls = 0;
  int settingsCalls = 0;
  int listDevicesCalls = 0;
  bool accessEnabled = true;
  bool emptyDevices = false;
  bool failReadToken = false;
  bool failNodeCalls = false;
  String nodeFailure = 'SocketException: Failed host lookup';

  @override
  Future<Map<String, dynamic>> getSettings({String? nodeId}) async {
    settingsCalls++;
    lastNodeId = nodeId;
    return <String, dynamic>{'http_enabled': accessEnabled};
  }

  @override
  Future<Map<String, dynamic>> listDevices({String? nodeId}) async {
    listDevicesCalls++;
    lastNodeId = nodeId;
    if (failNodeCalls) throw StateError(nodeFailure);
    return <String, dynamic>{
      'devices': emptyDevices
          ? <Map<String, dynamic>>[]
          : <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'dev_1',
                'name': 'iPhone',
                'platform': 'ios',
                'app_version': '1.0.0',
                'last_seen_ms': 1700000000000,
                'dates': <String>['2026-12-04'],
              },
            ],
    };
  }

  @override
  Future<Map<String, dynamic>> queryEvents({
    String? nodeId,
    required Map<String, dynamic> params,
  }) async {
    queryCalls++;
    lastNodeId = nodeId;
    lastParams = Map<String, dynamic>.from(params);
    if (failNodeCalls) throw StateError(nodeFailure);
    return <String, dynamic>{
      'events': <Map<String, dynamic>>[
        <String, dynamic>{
          'timestamp_ms': 1700000000000,
          'received_at_ms': 1700000000100,
          'level': 'info',
          'category': 'click',
          'message': '点击 设置',
          'device_id': 'dev_1',
          'device_name': 'iPhone',
        },
      ],
      'has_more': false,
      'next_cursor': null,
      'counts': <String, dynamic>{
        'debug': 2,
        'info': 5,
        'warn': 3,
        'error': 7,
        'total': 17,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> createReadToken({String? nodeId}) async {
    if (failReadToken) {
      throw StateError('节点不支持临时链接');
    }
    return <String, dynamic>{
      'token': 'test-token',
      'expires_in_secs': 1800,
      'web_path': '/logs',
    };
  }

  @override
  Future<Map<String, dynamic>> exportEvents({
    String? nodeId,
    required Map<String, dynamic> params,
  }) async {
    exportCalls++;
    lastNodeId = nodeId;
    lastExportParams = Map<String, dynamic>.from(params);
    return <String, dynamic>{
      'events': <Map<String, dynamic>>[
        for (var i = 0; i < 3; i++)
          <String, dynamic>{
            'timestamp_ms': 1700000000000 + i,
            'level': 'warn',
            'category': 'test',
            'message': '导出 $i',
            'device_id': 'dev_1',
            'device_name': 'iPhone',
            'extra': <String, dynamic>{'attempt': i},
          },
      ],
    };
  }
}

DebugLogEvent localLogEvent(
  String message, {
  int timestampMs = 1700000000000,
  DebugLogLevel level = DebugLogLevel.info,
  String category = 'click',
}) => DebugLogEvent(
  timestamp: DateTime.fromMillisecondsSinceEpoch(timestampMs),
  level: level,
  category: category,
  message: message,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('查询携带设备/级别/关键词，远程模式强制全局节点', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
      const NodeEndpoint(id: 'remote-b', name: 'B', apiBaseUrl: 'http://b'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.switchNode('remote-b');
    expect(service.lastNodeId, 'remote-a', reason: '远程模式不允许页面覆盖全局节点');

    vm.selectedDeviceId.value = 'dev_1';
    vm.selectedDate.value = '2026-12-04';
    vm.keyword.value = '设置';
    vm.levels
      ..clear()
      ..addAll(<String>{'warn', 'error'});
    await vm.query();

    expect(service.lastNodeId, 'remote-a');
    expect(service.lastParams['device_id'], 'dev_1');
    expect(service.lastParams['date'], '2026-12-04');
    expect(service.lastParams['query'], '设置');
    expect(
      service.lastParams['levels'],
      unorderedEquals(<String>['warn', 'error']),
    );
    expect(vm.events.single.message, '点击 设置');
    expect(vm.devices.single.name, 'iPhone');
    expect(vm.levelCounts['error'], 7);
    expect(vm.levelCounts['warn'], 3);
    expect(vm.levelCounts['info'], 5);
    expect(vm.levelCounts['debug'], 2);
    expect(vm.totalCount.value, 17);
    expect(vm.autoRefresh.value, isTrue, reason: '打开日志页默认实时刷新');
    Get.reset();
  });

  test('HTTP 网页读取关闭时，App 内查询仍可用', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService()..accessEnabled = false;
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.loadInitial();

    expect(vm.errorText.value, isEmpty);
    expect(vm.events, hasLength(1));
    expect(service.settingsCalls, 0, reason: 'App 查询无需读取网页公开开关');
  });

  test('本机设备 ID 直达页直接读本机采集，不查询节点', () async {
    final nodes = NodeSettingsService();
    final service = FakeDebugLogService()..emptyDevices = true;
    service.queue.add(localLogEvent('本机点击', category: 'click'));
    final vm = DeviceLogViewModel(
      service: service,
      nodeSettings: nodes,
      initialDeviceId: 'dev_new_phone',
    );
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.loadInitial();

    expect(vm.isLocalSource, isTrue);
    expect(vm.selectedDeviceId.value, 'dev_new_phone');
    expect(vm.devices.single.id, 'dev_new_phone');
    expect(vm.devices.single.name, '本机');
    expect(vm.events.single.message, '本机点击');
    expect(service.listDevicesCalls, 0);
    expect(service.queryCalls, 0);
  });

  test('本机模式离线打开本设备日志，筛选与导出均不请求节点', () async {
    final nodes = NodeSettingsService();
    final service = FakeDebugLogService()..failNodeCalls = true;
    service.queue
      ..add(localLogEvent('点击 设置', timestampMs: 1700000000000))
      ..add(
        localLogEvent(
          '接口失败',
          timestampMs: 1700000001000,
          level: DebugLogLevel.error,
          category: 'network',
        ),
      );
    final vm = DeviceLogViewModel(
      service: service,
      nodeSettings: nodes,
      initialDeviceId: 'dev_local',
    );
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.loadInitial();
    vm.keyword.value = '失败';
    await vm.query();
    final exported = await vm.exportAll();

    expect(vm.isLocalSource, isTrue);
    expect(vm.errorText.value, isEmpty);
    expect(vm.events.single.message, '接口失败');
    expect(exported.single.message, '接口失败');
    expect(vm.levelCounts['info'], 0);
    expect(vm.levelCounts['error'], 1);
    expect(service.listDevicesCalls, 0);
    expect(service.queryCalls, 0);
    expect(service.exportCalls, 0);
    expect(service.settingsCalls, 0);
  });

  test('节点熔断时本设备日志仍显示已有本地采集', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService()
      ..failNodeCalls = true
      ..nodeFailure = '节点已熔断: remote-a';
    service.queue.add(localLogEvent('熔断前的本机日志'));
    final vm = DeviceLogViewModel(
      service: service,
      nodeSettings: nodes,
      initialDeviceId: 'dev_local',
    );
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.loadInitial();

    expect(vm.isLocalSource, isTrue);
    expect(vm.errorText.value, isEmpty);
    expect(vm.events.single.message, '熔断前的本机日志');
    expect(service.listDevicesCalls, 0);
    expect(service.queryCalls, 0);
  });

  test('远程模式查看节点日志失败时保留节点状态提示', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService()..failNodeCalls = true;
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.loadInitial();

    expect(vm.isLocalSource, isFalse);
    expect(vm.errorText.value, '节点连接失败，请检查节点在线状态');
    expect(service.listDevicesCalls, 1);
  });

  test('本机模式查看远程节点日志失败时屏蔽节点错误文案', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    final service = FakeDebugLogService()..failNodeCalls = true;
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);

    await vm.switchNode('remote-a');

    expect(vm.isLocalSource, isFalse);
    expect(vm.errorText.value, isEmpty);
    expect(service.listDevicesCalls, 1);
  });

  test('定时实时刷新只查事件，不重复读取设置和设备列表', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);
    await vm.loadInitial();
    final beforeQueries = service.queryCalls;
    final beforeSettings = service.settingsCalls;

    await vm.refreshEvents();

    expect(service.queryCalls, beforeQueries + 1);
    expect(service.settingsCalls, beforeSettings);
    expect(vm.events, hasLength(1));
  });

  test('自定义时间进入查询，导出复用筛选且不携带分页游标', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);
    await vm.loadInitial();
    vm
      ..selectedDeviceId.value = 'dev_1'
      ..start = DateTime(2026, 12, 4, 10, 30)
      ..end = DateTime(2026, 12, 4, 11, 45)
      ..keyword.value = '失败';
    await vm.query();
    final all = await vm.exportAll();

    expect(all, hasLength(3));
    expect(service.exportCalls, 1);
    expect(
      service.lastExportParams['start_ms'],
      vm.start!.millisecondsSinceEpoch,
    );
    expect(service.lastExportParams['end_ms'], vm.end!.millisecondsSinceEpoch);
    expect(service.lastExportParams['query'], '失败');
    expect(service.lastExportParams.containsKey('cursor'), isFalse);
    expect(vm.exportText(all), contains('"attempt": 2'));
    expect(vm.truncated.value, isFalse);

    vm.levels
      ..clear()
      ..add('error');
    vm.setLevel('error', false);
    expect(vm.levels, contains('error'), reason: '不能取消最后一个级别');
    Get.reset();
  });

  test('快捷时间范围随刷新滑动，自定义时间不再滑动', () async {
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);

    vm.setQuickRange(const Duration(hours: 1));
    await vm.refreshEvents();
    final firstEnd = service.lastParams['end_ms'] as int;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await vm.refreshEvents();
    final laterEnd = service.lastParams['end_ms'] as int;
    expect(laterEnd, greaterThan(firstEnd));
    expect(laterEnd - (service.lastParams['start_ms'] as int), 3600000);

    final customStart = DateTime(2026, 12, 4, 10, 30);
    final customEnd = DateTime(2026, 12, 4, 11, 45);
    vm
      ..start = customStart
      ..end = customEnd;
    await vm.refreshEvents();
    expect(
      service.lastParams['start_ms'],
      customStart.millisecondsSinceEpoch,
    );
    expect(service.lastParams['end_ms'], customEnd.millisecondsSinceEpoch);
  });

  testWidgets('360px 窄窗口筛选栏和操作栏不溢出', (tester) async {
    const windowSize = Size(360, 760);
    final nodes = NodeSettingsService();
    nodes.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(id: 'remote-a', name: 'A', apiBaseUrl: 'http://a'),
    ]);
    nodes.activeNodeId.value = 'remote-a';
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(service: service, nodeSettings: nodes);
    vm.onInit();
    addTearDown(vm.onClose);
    await vm.loadInitial();
    await pumpAppPage(
      tester,
      DeviceLogView(viewModel: vm),
      size: windowSize,
      designSize: const Size(375, 815),
    );
    await advance(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('设备日志'), findsNothing);
    expect(find.text('导出全部'), findsOneWidget);
    expect(find.text('网页地址'), findsOneWidget);
    expect(find.textContaining('ERROR 7'), findsOneWidget);
    expect(find.textContaining('WARN 3'), findsOneWidget);
    expect(find.textContaining('共 17 条'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pump();
    expect(tester.takeException(), isNull);
    Get.reset();
  });

  testWidgets('本机设备日志无数据时展示空态而不是节点错误', (tester) async {
    final nodes = NodeSettingsService();
    final service = FakeDebugLogService();
    final vm = DeviceLogViewModel(
      service: service,
      nodeSettings: nodes,
      initialDeviceId: 'dev_local',
    );
    vm.onInit();
    addTearDown(vm.onClose);
    await vm.loadInitial();

    expect(vm.isLocalSource, isTrue);
    expect(vm.errorText.value, isEmpty);
    expect(vm.events, isEmpty);

    await pumpAppPage(
      tester,
      DeviceLogView(viewModel: vm),
      size: const Size(390, 844),
      designSize: const Size(375, 815),
    );
    await advance(tester);

    expect(find.text('暂无本机日志'), findsOneWidget);
    expect(find.textContaining('节点连接失败'), findsNothing);
    expect(find.textContaining('读取失败'), findsNothing);
    expect(find.text('网页地址'), findsNothing);
    expect(tester.takeException(), isNull);
    Get.reset();
  });

  testWidgets('移动端直达页不初始化 Sentry，离线仍显示本地日志', (tester) async {
    final nodes = NodeSettingsService();
    final service = FakeDebugLogService()..failNodeCalls = true;
    service.queue.add(localLogEvent('本机离线日志'));
    if (getIt.isRegistered<DebugLogService>()) {
      getIt.unregister<DebugLogService>();
    }
    if (!getIt.isRegistered<NodeSettingsService>()) {
      getIt.registerSingleton<NodeSettingsService>(nodes);
    }
    getIt.registerSingleton<DebugLogService>(service);
    addTearDown(() async {
      await getIt.unregister<DebugLogService>();
    });

    await pumpAppPage(
      tester,
      const SentryLogScreen(deviceOnly: true, initialDeviceId: 'dev_1'),
      size: const Size(390, 844),
      designSize: const Size(375, 815),
    );
    await advance(tester);

    expect(find.byType(DeviceLogView), findsOneWidget);
    expect(find.text('日志列表'), findsNothing);
    expect(find.text('应用日志'), findsNothing);
    expect(find.text('本机离线日志'), findsOneWidget);
    expect(find.textContaining('节点连接失败'), findsNothing);
    expect(service.listDevicesCalls, 0);
    expect(service.queryCalls, 0);
    expect(tester.takeException(), isNull);
    Get.find<DeviceLogViewModel>().onClose();
    Get.reset();
  });

  testWidgets('立即发送失败时显示可见错误，而不是静默无反应', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final service = FakeDebugLogService(
      settings: DebugLogSettings(preferences: preferences),
    );
    await service.settings.init();
    service.nodeSettings.remoteNodes.assignAll(<NodeEndpoint>[
      const NodeEndpoint(
        id: 'remote-a',
        name: '不可达测试节点',
        apiBaseUrl: 'http://127.0.0.1:9',
      ),
    ]);
    service.nodeSettings.activeNodeId.value = 'remote-a';
    if (getIt.isRegistered<DebugLogService>()) {
      getIt.unregister<DebugLogService>();
    }
    getIt.registerSingleton<DebugLogService>(service);
    addTearDown(() async {
      await service.dispose();
      getIt.unregister<DebugLogService>();
    });

    await pumpAppPage(
      tester,
      const DebugLogSettingsTab(),
      size: const Size(360, 760),
      designSize: const Size(375, 815),
    );
    await advance(tester);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(find.text('立即发送'), findsOneWidget);

    await tester.tap(find.text('立即发送'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await advance(tester);

    expect(find.textContaining('发送失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
    Get.reset();
  });

  testWidgets('复制日志地址会请求临时 token 并放在 URL fragment', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final service = FakeDebugLogService(
      settings: DebugLogSettings(preferences: preferences),
    );
    await service.settings.init();
    if (getIt.isRegistered<DebugLogService>()) {
      getIt.unregister<DebugLogService>();
    }
    getIt.registerSingleton<DebugLogService>(service);
    addTearDown(() async {
      await service.dispose();
      getIt.unregister<DebugLogService>();
    });
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'].toString());
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pumpAppPage(
      tester,
      const DebugLogSettingsTab(),
      size: const Size(900, 900),
      designSize: const Size(1440, 900),
    );
    await advance(tester);
    await tester.tap(find.text('复制临时地址'));
    await tester.pump();

    expect(clipboard, hasLength(1));
    final uri = Uri.parse(clipboard.single);
    expect(uri.path, endsWith('/logs'));
    expect(uri.query, isEmpty);
    expect(uri.fragment, contains('token=test-token'));
    expect(uri.fragment, isNot(contains('auth=')));
    Get.reset();
  });

  testWidgets('本机节点未运行时设置页不探测节点访问且不显示节点错误', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final service = FakeDebugLogService(
      settings: DebugLogSettings(preferences: preferences),
    );
    await service.settings.init();
    final nodes = NodeSettingsService();
    if (getIt.isRegistered<DebugLogService>()) {
      getIt.unregister<DebugLogService>();
    }
    if (getIt.isRegistered<NodeSettingsService>()) {
      getIt.unregister<NodeSettingsService>();
    }
    getIt.registerSingleton<NodeSettingsService>(nodes);
    getIt.registerSingleton<DebugLogService>(service);
    addTearDown(() async {
      await service.dispose();
      getIt.unregister<DebugLogService>();
      getIt.unregister<NodeSettingsService>();
    });

    await pumpAppPage(
      tester,
      const DebugLogSettingsTab(),
      size: const Size(900, 900),
      designSize: const Size(1440, 900),
    );
    await advance(tester);

    expect(find.textContaining('本机节点服务未运行'), findsOneWidget);
    expect(find.textContaining('无法连接当前节点'), findsNothing);
    expect(find.textContaining('没有可用的节点'), findsNothing);
    expect(service.settingsCalls, 0);
    expect(tester.takeException(), isNull);
    Get.reset();
  });

  testWidgets('设置页开关即时更新且窄屏操作区不溢出', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();
    final service = FakeDebugLogService(
      settings: DebugLogSettings(preferences: preferences),
    );
    await service.settings.init();
    if (getIt.isRegistered<DebugLogService>()) {
      getIt.unregister<DebugLogService>();
    }
    getIt.registerSingleton<DebugLogService>(service);
    addTearDown(() async {
      await service.dispose();
      getIt.unregister<DebugLogService>();
    });

    await pumpAppPage(
      tester,
      const DebugLogSettingsTab(),
      size: const Size(360, 760),
      designSize: const Size(375, 815),
    );
    await advance(tester);
    expect(find.text('调试日志模式'), findsOneWidget);
    expect(find.text('查看本设备日志'), findsOneWidget);
    Switch sw = tester.widget<Switch>(find.byType(Switch).first);
    expect(sw.value, isFalse);
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    sw = tester.widget<Switch>(find.byType(Switch).first);
    expect(sw.value, isTrue);
    expect(service.settings.enabled, isTrue);
    expect(tester.takeException(), isNull);
    Get.reset();
  });
}
