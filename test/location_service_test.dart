import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';

void main() {
  test('coordinate input validates ranges and rejects empty values', () {
    final coordinate = LocationCoordinate.tryParse(
      '30.21434834',
      '120.21842471',
    );
    expect(coordinate, isNotNull);
    expect(coordinate!.latitude, 30.21434834);
    expect(LocationCoordinate.tryParse('91', '120'), isNull);
    expect(LocationCoordinate.tryParse('30', '181'), isNull);
    expect(LocationCoordinate.tryParse('abc', '120'), isNull);
  });

  test('node response envelope is unwrapped before model parsing', () {
    final data = unwrapNodeLocationData({
      'success': true,
      'data': {
        'devices': [
          {
            'device_id': 'ios-hash',
            'name': 'iPhone 13 Pro Max',
            'product_version': '27.2.1',
          },
        ],
      },
    });
    final devices = LocationDevice.listFromJson(data);
    expect(devices, hasLength(1));
    expect(devices.single.id, 'ios-hash');
    expect(unwrapNodeLocationData({'success': true}), isEmpty);
  });

  test(
    'non-AMap or empty tile urls fall back to shared AMap raster source',
    () {
      for (final tileUrl in [
        null,
        '   ',
        'https://tile.openstreetmap.de/{z}/{x}/{y}.png',
        'http://webrd01.is.autonavi.com/{z}/{x}/{y}.png',
        'https://example.com/{z}/{x}/{y}.png',
      ]) {
        final capabilities = LocationCapabilities.fromJson({
          'map': {'tile_url': tileUrl, 'attribution': '© OSM'},
        });
        expect(capabilities.tileUrl, LocationCapabilities.defaultTileUrl);
        expect(capabilities.attribution, '© 高德地图');
      }

      final amap = LocationCapabilities.fromJson({
        'map': {
          'tile_url':
              'https://webrd0{s}.is.autonavi.com/appmaptile?x={x}&y={y}&z={z}',
          'attribution': '© 高德地图',
        },
      });
      expect(amap.tileUrl, contains('autonavi.com'));
      expect(amap.attribution, '© 高德地图');
    },
  );

  test('capabilities expose optional user-installed wireless CLI state', () {
    final missing = LocationCapabilities.fromJson(const {});
    expect(missing.wirelessToolInstalled, isFalse);
    expect(missing.wirelessToolVersion, isEmpty);

    final ready = LocationCapabilities.fromJson({
      'wireless_tool_installed': true,
      'wireless_tool_version': '11.76.0',
      'wireless_min_version': '11.76.0',
    });
    expect(ready.wirelessToolInstalled, isTrue);
    expect(ready.wirelessToolVersion, '11.76.0');
    expect(ready.wirelessMinVersion, '11.76.0');
  });

  test('network device label explains external wireless backend', () {
    final devices = LocationDevice.listFromJson({
      'devices': [
        {
          'device_id': 'ios-wifi',
          'name': 'iPhone',
          'product_version': '27.2.1',
          'connection_type': 'Network',
        },
      ],
    });
    expect(devices.single.usesWirelessBackend, isTrue);
    expect(devices.single.displayVersion, contains('Wi-Fi'));
  });

  test('parses devices and keeps unsupported preparation state explicit', () {
    final devices = LocationDevice.listFromJson({
      'devices': [
        {
          'device_id': 'ios-1',
          'name': 'iPhone 13 Pro Max',
          'product_version': '27.2.1',
          'connection_type': 'USB',
          'validation_profile': 'iphone13promax-ios27',
        },
      ],
    });
    expect(devices.single.id, 'ios-1');
    expect(devices.single.isValidationProfile, isTrue);
    expect(devices.single.displayVersion, 'iOS 27.2.1 · USB');
  });

  test('parses history and preserves favorite state', () {
    final places = LocationPlace.listFromJson({
      'places': [
        {
          'id': 7,
          'name': '滨江',
          'address': '杭州',
          'latitude': 30.2,
          'longitude': 120.2,
          'favorite': true,
          'use_count': 3,
          'last_used_at': 123,
        },
      ],
    });
    expect(places.single.id, 7);
    expect(places.single.favorite, isTrue);
    expect(places.single.coordinate.longitude, 120.2);
  });

  test(
    'service unwraps node data and sends action through transport',
    () async {
      final transport = _FakeTransport({'count': 1, 'devices': <dynamic>[]});
      final service = LocationService(transport: transport);
      final result = await service.listDevices();
      expect(result, isEmpty);
      expect(transport.actions.single, 'location_list_devices');
    },
  );

  test('manual favorite saves name and coordinates without applying', () async {
    final transport = _FakeTransport({'place': <String, dynamic>{}});
    final service = LocationService(transport: transport);

    await service.saveFavorite(
      name: '公司',
      coordinate: const LocationCoordinate(latitude: 30.2, longitude: 120.2),
    );

    expect(transport.actions.single, 'location_history_save');
    expect(transport.params.single, {
      'name': '公司',
      'address': '',
      'latitude': 30.2,
      'longitude': 120.2,
      'favorite': true,
    });
  });

  test('favorite shortcut applies by stable place id on node', () async {
    final transport = _FakeTransport({'session': null});
    final service = LocationService(transport: transport, nodeId: 'node-pc');

    await service.applyFavorite(42);

    expect(transport.actions.single, 'location_apply_favorite');
    expect(transport.params.single, {'place_id': 42});
    expect(service.nodeId, 'node-pc');
  });

  test('service surfaces bridge error code without swallowing it', () async {
    final service = LocationService(
      transport: _FakeTransport({}, error: 'IOS_TOOL_NOT_INSTALLED: 尚未安装'),
    );
    await expectLater(
      service.installTool(),
      throwsA(
        isA<LocationException>().having(
          (error) => error.code,
          'code',
          'IOS_TOOL_NOT_INSTALLED',
        ),
      ),
    );
  });
}

class _FakeTransport implements LocationTransport {
  _FakeTransport(this.response, {this.error});

  final Map<String, dynamic> response;
  final String? error;
  final List<String> actions = [];
  final List<Map<String, dynamic>> params = [];

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    actions.add(action);
    this.params.add(params);
    if (error != null) throw LocationException.fromMessage(error!);
    return response;
  }
}
