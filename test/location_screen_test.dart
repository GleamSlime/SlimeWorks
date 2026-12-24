import 'dart:async';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/services/location/location_map_view.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/location/location_screen.dart';

void main() {
  setUp(() {
    AppTheme.resetMetrics();
    dotenv.loadFromString(
      envString: 'APP_SIZE_WIDTH=390\nAPP_SIZE_HEIGHT=844\n',
    );
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<DesktopScreenProvider>()) {
      getIt.registerSingleton<DesktopScreenProvider>(
        DesktopScreenProviderImpl(),
      );
    }
  });

  tearDown(() async {
    LocationService.debugServiceFactory = null;
    LocationMapView.debugBuilder = null;
    if (GetIt.instance.isRegistered<NodeSettingsService>()) {
      await GetIt.instance.unregister<NodeSettingsService>();
    }
  });

  testWidgets(
    'mobile location screen builds map, device guidance and history',
    (tester) async {
      LocationService.debugServiceFactory = (_) =>
          LocationService(transport: _FakeTransport(), nodeId: 'remote-1');
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ScreenMetricsScope(
          designSize: const Size(375, 815),
          builder: (context, _) => MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Material(child: LocationScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('虚拟定位'), findsOneWidget);
      expect(find.text('应用到 iPhone'), findsOneWidget);
      expect(find.text('还原真实位置'), findsOneWidget);
      expect(find.textContaining('未检测到设备'), findsOneWidget);
      expect(find.text('历史与收藏'), findsOneWidget);
      expect(find.text('经度'), findsOneWidget);
      expect(find.text('纬度'), findsOneWidget);
      expect(find.text('地点名称（可选）'), findsOneWidget);
    },
  );
  testWidgets(
    'old node session response cannot overwrite newly selected node',
    (tester) async {
      final nodes = NodeSettingsService();
      nodes.remoteNodes.addAll([
        NodeEndpoint(id: 'node-a', name: 'A', apiBaseUrl: 'http://127.0.0.1:1'),
        NodeEndpoint(id: 'node-b', name: 'B', apiBaseUrl: 'http://127.0.0.1:2'),
      ]);
      nodes.activeNodeId.value = 'node-a';
      GetIt.instance.registerSingleton<NodeSettingsService>(nodes);

      final transports = <String, _SwitchingTransport>{};
      LocationService.debugServiceFactory = (nodeId) {
        final transport = _SwitchingTransport(nodeId);
        transports[nodeId] = transport;
        return LocationService(transport: transport, nodeId: nodeId);
      };
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ScreenMetricsScope(
          designSize: const Size(375, 815),
          builder: (context, _) => MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Material(child: LocationScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final oldTransport = transports['node-a']!;
      expect(oldTransport.sessionStarted.isCompleted, isTrue);

      nodes.activeNodeId.value = 'node-b';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final newTransport = transports['node-b']!;
      newTransport.respond(sessionMarker: 'node-b-session');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('iPhone node-b'), findsOneWidget);

      oldTransport.respond(sessionMarker: 'node-a-session');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('iPhone node-a'), findsNothing);
      expect(find.text('iPhone node-b'), findsOneWidget);
    },
  );

  testWidgets('map tap keeps WGS84 draft and updates coordinate inputs', (
    tester,
  ) async {
    LocationService.debugServiceFactory = (_) =>
        LocationService(transport: _FakeTransport(), nodeId: 'remote-1');
    LocationMapView.debugBuilder = (context, point, onTap, retry) {
      return ColoredBox(
        color: const Color(0xFFEEEEEE),
        child: Center(
          child: TextButton(
            onPressed: () => onTap(const LatLng(30.21434834, 120.21842471)),
            child: const Text('simulate-map-tap'),
          ),
        ),
      );
    };
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          home: const Material(child: LocationScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('simulate-map-tap'));
    await tester.pump();

    final longitude = tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(AppTextField, '经度'),
        matching: find.byType(EditableText),
      ),
    );
    final latitude = tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(AppTextField, '纬度'),
        matching: find.byType(EditableText),
      ),
    );
    expect(longitude.controller.text, '120.21842471');
    expect(latitude.controller.text, '30.21434834');
  });

  testWidgets('missing enumeration tools distinguishes USB and Wi-Fi setup', (
    tester,
  ) async {
    LocationService.debugServiceFactory = (_) => LocationService(
      transport: _MissingToolsTransport(),
      nodeId: 'remote-1',
    );
    LocationMapView.debugBuilder = (context, point, onTap, retry) =>
        const SizedBox.shrink();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          home: const Material(child: LocationScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('USB 可安装 go-ios'), findsOneWidget);
    expect(find.textContaining('Wi-Fi 需由节点管理员自行安装'), findsOneWidget);
    expect(find.textContaining('无线模式需要节点管理员自行安装'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '安装组件'), findsOneWidget);
  });

  testWidgets('wireless install error shows self-install guidance', (
    tester,
  ) async {
    final transport = _WirelessErrorTransport();
    LocationService.debugServiceFactory = (_) =>
        LocationService(transport: transport, nodeId: 'remote-1');
    LocationMapView.debugBuilder = (context, point, onTap, retry) =>
        const SizedBox.shrink();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          home: const Material(child: LocationScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('无线模式需要节点管理员自行安装'), findsOneWidget);

    final applyButton = find.text('应用到 iPhone');
    await tester.ensureVisible(applyButton);
    await tester.pumpAndSettle();
    await tester.tap(applyButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('应用不会自动安装该组件'), findsWidgets);
    expect(find.text('节点尚未安装 iOS 设备组件，请先点击“安装组件”。'), findsNothing);

    // 顶部 Toast 浮层可能覆盖顶部“重新检测”按钮，先关闭提示再刷新能力。
    while (find.byTooltip('关闭提示').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('关闭提示').first);
      await tester.pumpAndSettle();
    }
    transport.wirelessReady = true;
    await tester.tap(find.byTooltip('重新检测'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('无线后端已就绪'), findsOneWidget);

    // 居中 Toast 浮层可能覆盖居中的“准备设备”按钮，先关闭提示再点击。
    while (find.byTooltip('关闭提示').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('关闭提示').first);
      await tester.pumpAndSettle();
    }
    final prepareButton = find.widgetWithText(OutlinedButton, '准备设备');
    await Scrollable.ensureVisible(
      tester.element(prepareButton),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(prepareButton).dy, greaterThan(120));
    await tester.tap(prepareButton);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('连接会在应用定位时建立'), findsWidgets);
  });

  testWidgets('manual coordinate favorite dialog saves name and WGS84 point', (
    tester,
  ) async {
    final transport = _FavoriteTransport();
    LocationService.debugServiceFactory = (_) =>
        LocationService(transport: transport, nodeId: 'remote-1');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          home: const Material(child: LocationScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(AppTextField, '经度'),
        matching: find.byType(EditableText),
      ),
      '120.21842471',
    );
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(AppTextField, '纬度'),
        matching: find.byType(EditableText),
      ),
      '30.21434834',
    );
    final favoriteButton = find.text('新建收藏');
    await tester.ensureVisible(favoriteButton);
    await tester.pumpAndSettle();
    await tester.tap(favoriteButton);
    await tester.pumpAndSettle();

    expect(find.text('新建快捷收藏'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(AppTextField, '收藏名称（必填）'),
        matching: find.byType(EditableText),
      ),
      '公司',
    );
    await tester.tap(find.widgetWithText(AnimatedButton, '保存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(transport.favoriteParams, isNotNull);
    expect(transport.favoriteParams!['name'], '公司');
    expect(transport.favoriteParams!['latitude'], 30.21434834);
    expect(transport.favoriteParams!['longitude'], 120.21842471);
    expect(transport.favoriteParams!['favorite'], isTrue);
  });
}

class _SwitchingTransport implements LocationTransport {
  _SwitchingTransport(this.nodeId);

  final String nodeId;
  final Completer<void> sessionStarted = Completer<void>();
  Completer<Map<String, dynamic>>? _sessionCompleter;

  void respond({required String sessionMarker}) {
    _sessionCompleter?.complete({
      'session': {
        'device_id': sessionMarker,
        'latitude': 30.2,
        'longitude': 120.2,
        'phase': 'running',
        'effective': true,
        'last_error': sessionMarker,
      },
    });
  }

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    switch (action) {
      case 'location_get_capabilities':
        return {
          'tool_installed': true,
          'map': {'tile_url': 'https://example.invalid/{z}/{x}/{y}.png'},
        };
      case 'location_list_devices':
        return {
          'devices': [
            {
              'device_id': 'device-$nodeId',
              'name': 'iPhone $nodeId',
              'product_version': '27.2.1',
              'connection_type': 'USB',
              'supported': true,
            },
          ],
        };
      case 'location_history_list':
        return {'places': <dynamic>[]};
      case 'location_get_session':
        _sessionCompleter = Completer<Map<String, dynamic>>();
        if (!sessionStarted.isCompleted) sessionStarted.complete();
        return _sessionCompleter!.future;
      default:
        return {};
    }
  }
}

class _FavoriteTransport extends _FakeTransport {
  Map<String, dynamic>? favoriteParams;

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    if (action == 'location_history_save') {
      favoriteParams = params;
      return {'place': <String, dynamic>{}};
    }
    if (action == 'location_history_list') {
      return {'places': <dynamic>[]};
    }
    return super.invoke(action, params);
  }
}

class _MissingToolsTransport extends _FakeTransport {
  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    if (action == 'location_get_capabilities') {
      final data = await super.invoke(action, params);
      return {...data, 'tool_installed': false};
    }
    if (action == 'location_list_devices') {
      throw const LocationException(
        'USB 请安装 go-ios；Wi-Fi 需由节点管理员自行安装 pymobiledevice3',
        code: 'DEVICE_TOOLS_NOT_INSTALLED',
      );
    }
    return super.invoke(action, params);
  }
}

class _WirelessErrorTransport extends _FakeTransport {
  bool wirelessReady = false;

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    if (action == 'location_get_capabilities') {
      final data = await super.invoke(action, params);
      return {
        ...data,
        'wireless_tool_installed': wirelessReady,
        'wireless_tool_version': wirelessReady ? '11.76.0' : '',
        'wireless_min_version': '11.76.0',
      };
    }
    if (action == 'location_prepare_device') {
      return {
        'prepared': true,
        'message': '外部无线定位组件可用；连接会在应用定位时建立。首次配对和开发者镜像准备仍需先通过 USB 完成',
      };
    }
    if (action == 'location_list_devices') {
      return {
        'devices': [
          {
            'device_id': 'ios-wifi-test',
            'name': 'iPhone',
            'product_version': '27.2.1',
            'connection_type': 'Network',
          },
        ],
      };
    }
    if (action == 'location_apply') {
      throw const LocationException(
        '请由节点管理员自行安装 pymobiledevice3',
        code: 'WIRELESS_TOOL_NOT_INSTALLED',
      );
    }
    return super.invoke(action, params);
  }
}

class _FakeTransport implements LocationTransport {
  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    switch (action) {
      case 'location_get_capabilities':
        return {
          'tool_installed': true,
          'tool_version': 'v1.3.2',
          'map': {
            'tile_url': 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            'attribution': '© OSM',
          },
          'notes': <dynamic>[],
        };
      case 'location_list_devices':
        return {'devices': <dynamic>[]};
      case 'location_history_list':
        return {'places': <dynamic>[]};
      case 'location_get_session':
        return {'session': null};
      default:
        return {};
    }
  }
}
