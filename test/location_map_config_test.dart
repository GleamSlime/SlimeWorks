import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:slime_works/core/services/location/location_map_config.dart';

void main() {
  test('WGS84 and GCJ02 conversion round trips within one meter', () {
    const wgs = LatLng(30.21434834, 120.21842471);

    final gcj = LocationMapCoordinates.wgsToGcj(wgs);
    expect(gcj.latitude, closeTo(30.2129, 0.001));
    expect(gcj.longitude, closeTo(120.2233, 0.001));
    expect(gcj.latitude, isNot(wgs.latitude));
    expect(gcj.longitude, isNot(wgs.longitude));

    final restored = LocationMapCoordinates.gcjToWgs(gcj);
    expect(restored.latitude, closeTo(wgs.latitude, 0.00001));
    expect(restored.longitude, closeTo(wgs.longitude, 0.00001));
  });

  test('coordinates outside China are not shifted', () {
    const tokyo = LatLng(35.681236, 139.767125);
    expect(LocationMapCoordinates.wgsToGcj(tokyo), tokyo);
    expect(LocationMapCoordinates.gcjToWgs(tokyo), tokyo);
  });

  test('AMap SDK key value object reports whether it is configured', () {
    const config = LocationMapConfig(iosKey: 'test-ios-key');
    expect(config.iosKey, 'test-ios-key');
    expect(config.hasIosKey, isTrue);
    expect(const LocationMapConfig(iosKey: '').hasIosKey, isFalse);
  });

  test('iOS key resolution prefers dart define then local dotenv', () {
    expect(
      LocationMapConfig.resolveIosKey(
        compileTimeKey: 'define-test-key',
        runtimeEnv: const {'AMAP_IOS_KEY': 'dotenv-test-key'},
      ),
      'define-test-key',
    );
    expect(
      LocationMapConfig.resolveIosKey(
        compileTimeKey: '',
        runtimeEnv: const {'AMAP_IOS_KEY': ' dotenv-test-key '},
      ),
      'dotenv-test-key',
    );
    expect(
      LocationMapConfig.resolveIosKey(compileTimeKey: '', runtimeEnv: const {}),
      '',
    );
  });

  test('AMap raster tile template is the shared desktop source', () {
    expect(
      LocationMapConfig.desktopTileUrl,
      'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
    );
    expect(LocationMapConfig.desktopTileSubdomains, ['1', '2', '3', '4']);
    expect(LocationMapConfig.desktopAttribution, contains('高德'));
  });
}
