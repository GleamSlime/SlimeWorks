import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

void main() {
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
    expect(actions.map((a) => a.title), [
      '台式机',
      'NAS',
      '媒体库',
      '书库',
      '电力统计',
    ]);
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
      const AppQuickAction(id: 'route:media-library', title: '媒体库', route: '/collection/picture'),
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
