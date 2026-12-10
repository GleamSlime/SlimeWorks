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

  test('empty tile url falls back to default OSM mirror', () {
    final empty = LocationCapabilities.fromJson({
      'map': {'tile_url': '   '},
    });
    expect(empty.tileUrl, LocationCapabilities.defaultTileUrl);
    final custom = LocationCapabilities.fromJson({
      'map': {'tile_url': 'https://example.com/{z}/{x}/{y}.png'},
    });
    expect(custom.tileUrl, 'https://example.com/{z}/{x}/{y}.png');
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

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    actions.add(action);
    if (error != null) throw LocationException.fromMessage(error!);
    return response;
  }
}
