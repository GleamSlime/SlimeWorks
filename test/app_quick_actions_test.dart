import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/ios_quick_actions_service.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

void main() {
  const favorite = LocationPlace(
    id: 42,
    name: '公司',
    address: '',
    coordinate: LocationCoordinate(latitude: 30.2, longitude: 120.2),
    favorite: true,
    useCount: 2,
  );

  test('收藏定位优先于唤醒设备并占据第一个系统位置', () {
    const devices = [
      WakeDevice(id: 'a', name: '台式机', mac: 'AA:BB:CC:DD:EE:01'),
      WakeDevice(id: 'b', name: 'NAS', mac: 'AA:BB:CC:DD:EE:02'),
      WakeDevice(id: 'c', name: '笔记本', mac: 'AA:BB:CC:DD:EE:03'),
      WakeDevice(id: 'd', name: '主机', mac: 'AA:BB:CC:DD:EE:04'),
    ];

    final actions = buildAppQuickActions(
      devices,
      favoriteLocation: favorite,
      favoriteNodeId: 'node-pc',
    );

    expect(actions.take(4).map((action) => action.id), [
      'location-favorite:node-pc:42',
      'wake:a',
      'wake:b',
      'wake:c',
    ]);
    expect(actions.first.title, '公司');
    expect(actions.first.subtitle, '30.200000, 120.200000');
    expect(actions.first.icon, 'location');
  });

  test('没有收藏时保持原有唤醒设备与固定入口顺序', () {
    final actions = buildAppQuickActions(const [
      WakeDevice(id: 'a', name: '台式机', mac: 'AA:BB:CC:DD:EE:01'),
    ]);
    expect(actions.first.id, 'wake:a');
  });

  test('点击收藏定位直接执行快捷应用且不先打开页面', () async {
    final locations = <_LocationQuickActions>[];
    final routes = <String>[];
    var refreshCount = 0;
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: routes.add,
      showMessage: (_) {},
      refreshShortcuts: () async => refreshCount++,
      locationService: (nodeId) {
        final location = _LocationQuickActions(nodeId);
        locations.add(location);
        return location;
      },
      resolveNodeId: () => 'node-pc',
    );

    await performer.runId('location-favorite:node-pc:42');

    expect(locations.single.favoriteCalls, [42]);
    expect(locations.single.nodeId, 'node-pc');
    expect(routes, isEmpty);
    expect(refreshCount, 0);
  });

  test('未连接 iPhone 是可预期状态：记 INFO 并显示操作指引', () async {
    final levels = <String>[];
    Loggers.debugSink = (level, message, error, stackTrace) {
      levels.add(level);
    };
    addTearDown(() => Loggers.debugSink = null);
    final messages = <String>[];
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: (_) {},
      showMessage: messages.add,
      refreshShortcuts: () async {},
      locationService: (_) => _FailingLocation(
        const LocationException(
          '未检测到已连接的目标 iPhone',
          code: 'TARGET_DEVICE_NOT_FOUND',
        ),
      ),
      resolveNodeId: () => 'node-pc',
    );

    await performer.runId('location-favorite:node-pc:42');

    expect(levels, hasLength(1));
    expect(levels.single, isNot('error'));
    expect(messages.single, contains('没有检测到已连接的 iPhone'));
    expect(messages.single, contains('信任节点电脑'));
  });

  test('缺少无线定位组件时显示中文安装指引', () async {
    final messages = <String>[];
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: (_) {},
      showMessage: messages.add,
      refreshShortcuts: () async {},
      locationService: (_) => _FailingLocation(
        const LocationException(
          '请由节点管理员安装',
          code: 'WIRELESS_TOOL_NOT_INSTALLED',
        ),
      ),
      resolveNodeId: () => 'node-pc',
    );

    await performer.runId('location-favorite:node-pc:42');

    expect(messages.single, contains('节点尚未安装无线定位组件'));
    expect(messages.single, contains('SLIME_PYMOBILEDEVICE3'));
    expect(messages.single, isNot(contains('WIRELESS_TOOL_NOT_INSTALLED')));
  });

  test('定位服务未知异常仍按 ERROR 上报', () async {
    final levels = <String>[];
    Loggers.debugSink = (level, message, error, stackTrace) {
      levels.add(level);
    };
    addTearDown(() => Loggers.debugSink = null);
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: (_) {},
      showMessage: (_) {},
      refreshShortcuts: () async {},
      locationService: (_) => _FailingLocation(StateError('tunnel crashed')),
      resolveNodeId: () => 'node-pc',
    );

    await performer.runId('location-favorite:node-pc:42');

    expect(levels, ['error']);
  });

  test('来源节点不匹配的遗留收藏快捷项不会下发到当前节点', () async {
    final location = _LocationQuickActions();
    var refreshCount = 0;
    final messages = <String>[];
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: (_) {},
      showMessage: messages.add,
      refreshShortcuts: () async => refreshCount++,
      locationService: (_) => location,
      resolveNodeId: () => 'node-b',
    );

    await performer.runId('location-favorite:node-a:42');

    expect(location.favoriteCalls, isEmpty);
    expect(refreshCount, 1);
    expect(messages, ['该收藏属于另一台电脑节点，已刷新快捷菜单']);
  });

  test('非法收藏快捷 ID 不会调用定位服务', () async {
    final location = _LocationQuickActions();
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async {},
      navigate: (_) {},
      showMessage: (_) {},
      refreshShortcuts: () async {},
      locationService: (_) => location,
      resolveNodeId: () => '',
    );

    await performer.runId('location-favorite:not-a-number');

    expect(location.favoriteCalls, isEmpty);
  });

  test('切换节点后，旧节点的迟到收藏响应不能进入新节点菜单', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final requests = <String, Completer<List<LocationPlace>>>{};
    final nodeBRequested = Completer<void>();
    LocationService locationFactory(String nodeId) {
      final completer = Completer<List<LocationPlace>>();
      requests[nodeId] = completer;
      if (nodeId == 'node-b') nodeBRequested.complete();
      return _HistoryLocation(completer.future);
    }

    final channel = const MethodChannel('slime_works/quick_actions');
    final sentIds = <List<String>>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'setShortcuts') {
        final arguments = Map<Object?, Object?>.from(call.arguments as Map);
        final items = (arguments['items'] as List).cast<Map>();
        sentIds.add([for (final item in items) item['id'] as String]);
      }
      return null;
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final nodes = _SwitchingNodes();
    final service = IosQuickActionsService(
      nodes,
      locationServiceFactory: locationFactory,
    )..platformProbe = () => true;
    final firstSync = service.syncShortcuts();
    expect(requests, contains('node-a'));

    nodes.nodeId = 'node-b';
    unawaited(service.syncShortcuts());
    requests['node-a']!.complete(const [favorite]);
    await nodeBRequested.future;
    requests['node-b']!.complete(const [
      LocationPlace(
        id: 43,
        name: '新节点公司',
        address: '',
        coordinate: LocationCoordinate(latitude: 31.2, longitude: 121.2),
        favorite: true,
        useCount: 1,
      ),
    ]);
    await firstSync;

    expect(sentIds, isNotEmpty);
    expect(
      sentIds.every((ids) => !ids.contains('location-favorite:node-a:42')),
      isTrue,
      reason: '旧节点的收藏 ID 不得在切换后发布到新节点菜单',
    );
    expect(sentIds.last, contains('location-favorite:node-b:43'));
  });

  test('共享快捷动作保留设备顺序和三个固定入口', () {
    const devices = [
      WakeDevice(id: 'a', name: '台式机', mac: 'AA:BB:CC:DD:EE:01'),
      WakeDevice(id: 'b', name: 'NAS', mac: 'AA:BB:CC:DD:EE:02'),
    ];

    final actions = buildAppQuickActions(devices);

    expect(actions.map((a) => a.id), [
      'wake:a',
      'wake:b',
      'route:media-library',
      'route:book-library',
      'route:power-stats',
    ]);
    expect(actions.map((a) => a.title), ['台式机', 'NAS', '媒体库', '书库', '电力统计']);
    expect(actions.first.icon, 'play');
    expect(actions.first.subtitle, 'AA:BB:CC:DD:EE:01');
    expect(actions[2].route, '/collection/picture');
    expect(actions[3].route, '/collection/library');
    expect(actions[4].route, '/power-stats');
  });

  test('固定入口先显示窗口再导航', () async {
    final routes = <String>[];
    var showWindowCount = 0;
    final performer = AppQuickActionPerformer(
      nodes: _Nodes(),
      showWindow: () async => showWindowCount++,
      navigate: routes.add,
      showMessage: (_) {},
      refreshShortcuts: () async {},
    );

    await performer.run(
      const AppQuickAction(
        id: 'route:media-library',
        title: '媒体库',
        route: '/collection/picture',
      ),
    );

    expect(showWindowCount, 1);
    expect(routes, ['/collection/picture']);
  });

  test('唤醒设备复用节点服务并反馈结果', () async {
    final nodes = _Nodes();
    final messages = <String>[];
    final performer = AppQuickActionPerformer(
      nodes: nodes,
      showWindow: () async {},
      navigate: (_) {},
      showMessage: messages.add,
      refreshShortcuts: () async {},
    );
    const action = AppQuickAction(id: 'wake:a', title: '台式机');

    await performer.run(action);

    expect(nodes.wakeCalls, ['a']);
    expect(messages, ['台式机 已发往 192.0.2.1']);
  });

  test('已删除设备的遗留唤醒项会提示并刷新快捷菜单', () async {
    final nodes = _Nodes(deviceExists: false);
    final messages = <String>[];
    var refreshCount = 0;
    final performer = AppQuickActionPerformer(
      nodes: nodes,
      showWindow: () async {},
      navigate: (_) {},
      showMessage: messages.add,
      refreshShortcuts: () async => refreshCount++,
    );

    await performer.runId('wake:removed');

    expect(messages, ['该唤醒设备已不存在']);
    expect(refreshCount, 1);
    expect(nodes.wakeCalls, isEmpty);
  });
}

class _LocationQuickActions extends LocationService {
  _LocationQuickActions([String nodeId = ''])
    : super(transport: _NoopLocationTransport(), nodeId: nodeId);

  final List<int> favoriteCalls = [];

  @override
  Future<LocationSession?> applyFavorite(int placeId) async {
    favoriteCalls.add(placeId);
    return null;
  }
}

class _FailingLocation extends LocationService {
  _FailingLocation(this.error)
    : super(transport: _NoopLocationTransport(), nodeId: 'node-pc');

  final Object error;

  @override
  Future<LocationSession?> applyFavorite(int placeId) async {
    throw error;
  }
}

class _HistoryLocation extends LocationService {
  _HistoryLocation(this.places)
    : super(transport: _NoopLocationTransport(), nodeId: 'test-node');

  final Future<List<LocationPlace>> places;

  @override
  Future<List<LocationPlace>> history({
    bool favoritesOnly = false,
    String? query,
    int limit = 80,
  }) => places;
}

class _SwitchingNodes extends _Nodes {
  String nodeId = 'node-a';

  @override
  String resolveNodeSelection(String localSelection) => nodeId;
}

class _NoopLocationTransport implements LocationTransport {
  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async => {};
}

class _Nodes extends NodeSettingsService {
  _Nodes({this.deviceExists = true});

  final List<String> wakeCalls = [];
  final bool deviceExists;

  @override
  WakeDevice? getWakeDeviceById(String id) => deviceExists
      ? const WakeDevice(id: 'a', name: '台式机', mac: 'AA:BB:CC:DD:EE:01')
      : null;

  @override
  Future<WakeReport> wakeDevice(String id) async {
    wakeCalls.add(id);
    return const WakeReport(targets: ['192.0.2.1']);
  }
}
