import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/app_quick_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/services/system_tray_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('托盘图标按系统外观和桌面平台选择资源', () {
    expect(
      trayIconAssetForBrightness(Brightness.dark, windows: false),
      'assets/image/tray/tray_icon_dark.png',
    );
    expect(
      trayIconAssetForBrightness(Brightness.light, windows: false),
      'assets/image/tray/tray_icon.png',
    );
    expect(
      trayIconAssetForBrightness(Brightness.dark, windows: true),
      'assets/image/tray/tray_icon_dark.ico',
    );
    expect(
      trayIconAssetForBrightness(Brightness.light, windows: true),
      'assets/image/tray/tray_icon.ico',
    );
  });

  test('明暗托盘资源均已打包且是有效 PNG', () async {
    for (final path in [
      'assets/image/tray/tray_icon.png',
      'assets/image/tray/tray_icon_dark.png',
    ]) {
      final data = await rootBundle.load(path);
      final bytes = data.buffer.asUint8List();
      expect(bytes, isNotEmpty, reason: path);
      expect(bytes.sublist(0, 8), <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    }
  });

  test('托盘包含 App 全部快捷动作，并保留窗口专属项', () {
    const actions = [
      AppQuickAction(id: 'wake:a', title: '台式机'),
      AppQuickAction(id: 'route:media-library', title: '媒体库'),
      AppQuickAction(id: 'route:book-library', title: '书库'),
      AppQuickAction(id: 'route:power-stats', title: '电力统计'),
    ];

    final menu = buildSystemTrayMenu(actions);
    final items = menu.items!;
    final keys = items.map((item) => item.key).whereType<String>().toList();

    expect(keys, [
      'show_window',
      'hide_window',
      'wake:a',
      'route:media-library',
      'route:book-library',
      'route:power-stats',
      'exit_app',
    ]);
    expect(items.where((item) => item.type == 'separator').length, 2);
  });

  test('节点设备加载或变化后自动重建托盘菜单', () async {
    final nodes = NodeSettingsService();
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(nodes);
    final metrics = _Metrics();
    getIt.registerSingleton<SystemMetricsService>(metrics);

    final menus = <List<Map<String, dynamic>>>[];
    const trayChannel = MethodChannel('tray_manager');
    const windowChannel = MethodChannel('window_manager');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(trayChannel, (call) async {
          if (call.method == 'setContextMenu') {
            final menu = (call.arguments as Map)['menu'] as Map;
            menus.add(
              (menu['items'] as List)
                  .map((item) => Map<String, dynamic>.from(item as Map))
                  .toList(),
            );
          }
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async => null);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(trayChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, null);
      await getIt.reset();
    });

    final service = SystemTrayService();
    await service.init();
    nodes.wakeDevices.add(
      const WakeDevice(id: 'a', name: '台式机', mac: 'AA:BB:CC:DD:EE:01'),
    );
    await Future<void>.delayed(Duration.zero);
    service.onClose();

    expect(menus.length, greaterThanOrEqualTo(2));
    final initialKeys = menus.first.map((item) => item['key']).whereType<String>();
    final updatedKeys = menus.last.map((item) => item['key']).whereType<String>();
    expect(initialKeys, isNot(contains('wake:a')));
    expect(updatedKeys, containsAllInOrder(['wake:a', 'route:media-library']));
  });
}

class _Metrics extends SystemMetricsService {
  @override
  void setBackground(bool value) {}
}
