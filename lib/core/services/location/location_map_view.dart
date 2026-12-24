import 'package:amap_map/amap_map.dart' as amap;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/services/location/location_map_config.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:x_amap_base/x_amap_base.dart' as amap_base;

/// 地图主体的统一契约：输入、输出均为 WGS84。
typedef LocationMapTapCallback = void Function(LatLng point);
typedef LocationMapRetryCallback = VoidCallback;
typedef LocationMapTestBuilder =
    Widget Function(
      BuildContext context,
      LatLng wgsPoint,
      LocationMapTapCallback onTap,
      LocationMapRetryCallback retry,
    );

class LocationMapView extends StatelessWidget {
  const LocationMapView({
    super.key,
    required this.wgsPoint,
    required this.onTap,
    required this.tileUrl,
    required this.tileEpoch,
    required this.onTileFailed,
    required this.onRetry,
    this.iosKey = '',
  });

  final LatLng wgsPoint;
  final LocationMapTapCallback onTap;
  final String tileUrl;
  final int tileEpoch;
  final VoidCallback onTileFailed;
  final LocationMapRetryCallback onRetry;
  final String iosKey;

  /// Widget 测试不创建 iOS Platform View，也不发起瓦片请求。
  @visibleForTesting
  static LocationMapTestBuilder? debugBuilder;

  @override
  Widget build(BuildContext context) {
    final testBuilder = debugBuilder;
    if (testBuilder != null) {
      return testBuilder(context, wgsPoint, onTap, onRetry);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final resolvedIosKey = iosKey.isNotEmpty
          ? iosKey
          : LocationMapConfig.resolveIosKey();
      if (resolvedIosKey.isEmpty) {
        return ColoredBox(
          color: const Color(0xFFE9EDF2),
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
              child: const Text(
                '未配置 AMAP_IOS_KEY，地图暂不可用；仍可输入经纬度、搜索和收藏。',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        );
      }
      return _AmapIosView(
        wgsPoint: wgsPoint,
        iosKey: resolvedIosKey,
        onTap: onTap,
      );
    }
    return _RasterMapView(
      wgsPoint: wgsPoint,
      onTap: onTap,
      tileUrl: tileUrl,
      tileEpoch: tileEpoch,
      onTileFailed: onTileFailed,
    );
  }
}

class _RasterMapView extends StatefulWidget {
  const _RasterMapView({
    required this.wgsPoint,
    required this.onTap,
    required this.tileUrl,
    required this.tileEpoch,
    required this.onTileFailed,
  });

  final LatLng wgsPoint;
  final LocationMapTapCallback onTap;
  final String tileUrl;
  final int tileEpoch;
  final VoidCallback onTileFailed;

  @override
  State<_RasterMapView> createState() => _RasterMapViewState();
}

class _RasterMapViewState extends State<_RasterMapView> {
  final MapController _controller = MapController();
  bool _mapReady = false;

  void _moveToLatestPoint() {
    if (!_mapReady) return;
    final zoom = _controller.camera.zoom;
    _controller.move(LocationMapCoordinates.wgsToGcj(widget.wgsPoint), zoom);
  }

  @override
  void didUpdateWidget(covariant _RasterMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wgsPoint != widget.wgsPoint) _moveToLatestPoint();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final gcjPoint = LocationMapCoordinates.wgsToGcj(widget.wgsPoint);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        onMapReady: () {
          _mapReady = true;
          // 首帧前收到的搜索结果只更新了 marker，这里补一次相机同步。
          _moveToLatestPoint();
        },
        initialCenter: gcjPoint,
        initialZoom: 13,
        minZoom: 3,
        maxZoom: 19,
        onTap: (_, point) =>
            widget.onTap(LocationMapCoordinates.gcjToWgs(point)),
      ),
      children: [
        TileLayer(
          key: ValueKey('amap-tiles-${widget.tileEpoch}'),
          urlTemplate: widget.tileUrl,
          subdomains: LocationMapConfig.desktopTileSubdomains,
          userAgentPackageName: 'com.slime.works',
          maxZoom: 19,
          // 高德公开栅格瓦片没有与 iOS MapType.night 对等的稳定夜间参数；
          // 使用 flutter_map 官方矩阵只反转底图，不影响红色选点标记和手势。
          tileBuilder: dark ? darkModeTileBuilder : null,
          errorTileCallback: (tile, error, stackTrace) {
            // 单次瓦片错误可能由取消/离开页面引起，真正可见性由页面判断。
            widget.onTileFailed();
          },
        ),
        MarkerLayer(
          markers: [
            Marker(
              point: gcjPoint,
              width: m.kSpace48,
              height: m.kSpace48,
              child: Icon(
                Icons.location_on,
                size: m.iconSize44,
                color: const Color(0xFFD32F2F),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AmapIosView extends StatefulWidget {
  const _AmapIosView({
    required this.wgsPoint,
    required this.iosKey,
    required this.onTap,
  });

  final LatLng wgsPoint;
  final String iosKey;
  final LocationMapTapCallback onTap;

  @override
  State<_AmapIosView> createState() => _AmapIosViewState();
}

class _AmapIosViewState extends State<_AmapIosView> {
  static const _privacyAgreementKey = 'location_amap_privacy_agreed_v1';
  static bool _initialized = false;
  amap.AMapController? _controller;
  bool _loadingConsent = true;
  bool _agreed = false;
  bool _declined = false;

  @override
  void initState() {
    super.initState();
    _restoreConsent();
  }

  Future<void> _restoreConsent() async {
    final preferences = await SharedPreferences.getInstance();
    final agreed = preferences.getBool(_privacyAgreementKey) == true;
    if (!mounted) return;
    setState(() {
      _loadingConsent = false;
      _agreed = agreed;
    });
    if (agreed) _initializeSdk();
  }

  void _initializeSdk() {
    // 插件全局初始化只能执行一次，避免重建 Platform View。
    if (_initialized) return;
    _initialized = true;
    amap.AMapInitializer.init(
      context,
      apiKey: amap_base.AMapApiKey(iosKey: widget.iosKey),
    );
    amap.AMapInitializer.updatePrivacyAgree(
      const amap_base.AMapPrivacyStatement(
        hasContains: true,
        hasShow: true,
        hasAgree: true,
      ),
    );
  }

  Future<void> _acceptPrivacy() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_privacyAgreementKey, true);
    if (!mounted) return;
    setState(() {
      _agreed = true;
      _declined = false;
    });
    _initializeSdk();
  }

  Future<void> _openPrivacyPolicy() async {
    final uri = Uri.parse('https://lbs.amap.com/pages/privacy/');
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      AppFeedback.warning('无法打开高德隐私政策');
    }
  }

  @override
  void didUpdateWidget(covariant _AmapIosView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wgsPoint != widget.wgsPoint) {
      _moveToPoint(widget.wgsPoint);
    }
  }

  void _moveToPoint(LatLng wgsPoint) {
    final target = LocationMapCoordinates.wgsToGcj(wgsPoint);
    _controller?.moveCamera(
      amap.CameraUpdate.newLatLng(
        amap_base.LatLng(target.latitude, target.longitude),
      ),
    );
  }

  Widget _buildConsent() {
    final m = AppTheme.metrics;
    return ColoredBox(
      color: const Color(0xFFE9EDF2),
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(m.kSpace24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.map_outlined, size: scaleS(36)),
              SizedBox(height: m.kSpace12),
              const Text(
                '地图由高德地图提供。加载地图时，高德 SDK 会收集设备信息与网络位置，用于展示地图和定位服务。',
                textAlign: TextAlign.center,
              ),
              SizedBox(height: m.kSpace8),
              TextButton(
                onPressed: _openPrivacyPolicy,
                child: const Text('查看高德隐私政策'),
              ),
              if (_declined)
                Padding(
                  padding: EdgeInsets.only(bottom: m.kSpace8),
                  child: const Text(
                    '未加载高德地图；仍可使用坐标输入、地点搜索和收藏。',
                    textAlign: TextAlign.center,
                  ),
                ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: m.kSpace12,
                children: [
                  if (!_declined)
                    TextButton(
                      onPressed: () => setState(() => _declined = true),
                      child: const Text('暂不使用地图'),
                    ),
                  AnimatedButton(
                    onTap: _acceptPrivacy,
                    label: _declined ? '同意并加载地图' : '同意并继续',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loadingConsent) {
      return const ColoredBox(
        color: Color(0xFFE9EDF2),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (!_agreed) return _buildConsent();
    final target = LocationMapCoordinates.wgsToGcj(widget.wgsPoint);
    final position = amap_base.LatLng(target.latitude, target.longitude);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return amap.AMapWidget(
      // 地图位于可滚动页面中；平台视图必须赢得手势竞技场，否则垂直拖动
      // 会被外层 SingleChildScrollView 当成页面滚动，无法平移/缩放地图。
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      initialCameraPosition: amap.CameraPosition(target: position, zoom: 15),
      mapType: dark ? amap.MapType.night : amap.MapType.normal,
      minMaxZoomPreference: const amap.MinMaxZoomPreference(3, 19),
      compassEnabled: false,
      scaleEnabled: true,
      myLocationStyleOptions: null,
      onMapCreated: (controller) {
        _controller = controller;
        _moveToPoint(widget.wgsPoint);
      },
      onTap: (point) => widget.onTap(
        LocationMapCoordinates.gcjToWgs(
          LatLng(point.latitude, point.longitude),
        ),
      ),
      markers: {
        amap.Marker(
          position: position,
          icon: amap.BitmapDescriptor.defaultMarkerWithHue(
            amap.BitmapDescriptor.hueRed,
          ),
        ),
      },
    );
  }
}
