import 'package:amap_map/amap_map.dart' as amap;
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/location/location_map_config.dart';
import 'package:slime_works/core/services/location/location_map_view.dart';

void main() {
  testWidgets('iOS 高德地图独占拖动手势，避免带动外层页面滚动', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'location_amap_privacy_agreed_v1': true,
    });
    await SharedPreferences.getInstance();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 390,
            height: 360,
            child: LocationMapView(
              wgsPoint: LatLng(30.21434834, 120.21842471),
              onTap: _noopTap,
              tileUrl: LocationMapConfig.desktopTileUrl,
              tileEpoch: 0,
              onTileFailed: _noopVoid,
              onRetry: _noopVoid,
              iosKey: 'test-ios-key',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final map = tester.widget<amap.AMapWidget>(find.byType(amap.AMapWidget));
    expect(map.mapType, amap.MapType.night);
    expect(
      map.gestureRecognizers.any(
        (factory) => factory.constructor() is EagerGestureRecognizer,
      ),
      isTrue,
      reason: 'UiKitView 需要 EagerGestureRecognizer 才能在滚动页面中优先接管地图手势',
    );
  });

  testWidgets('窄屏滚动页面中拖动高德栅格地图不会滚动外层页面', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scrollController,
            child: Column(
              children: [
                SizedBox(
                  width: 390,
                  height: 360,
                  child: LocationMapView(
                    wgsPoint: const LatLng(30.21434834, 120.21842471),
                    onTap: _noopTap,
                    tileUrl: LocationMapConfig.desktopTileUrl,
                    tileEpoch: 0,
                    onTileFailed: _noopVoid,
                    onRetry: _noopVoid,
                  ),
                ),
                const SizedBox(height: 1000, child: Text('页面下方内容')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(FlutterMap), findsOneWidget);
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.tileBuilder, isNotNull);
    final mapCenter = tester.getCenter(find.byType(FlutterMap));
    await tester.dragFrom(mapCenter, const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(scrollController.offset, 0);
  });
}

void _noopTap(LatLng point) {}

void _noopVoid() {}
