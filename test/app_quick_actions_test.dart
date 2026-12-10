import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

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

    final actions = buildAppQuickActions(devices, favoriteLocation: favorite);

    expect(actions.take(4).map((action) => action.id), [
      'location-favorite:42',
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

    await performer.runId('location-favorite:42');

    expect(locations.single.favoriteCalls, [42]);
    expect(locations.single.nodeId, 'node-pc');
    expect(routes, isEmpty);
    expect(refreshCount, 0);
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
