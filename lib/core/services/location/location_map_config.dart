import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// 高德地图配置。Web 搜索 Key 只由节点 Rust 侧持有，不能放进 Flutter 包。
class LocationMapConfig {
  const LocationMapConfig({required this.iosKey});

  final String iosKey;

  bool get hasIosKey => iosKey.trim().isNotEmpty;

  /// CI 使用编译期 dart define；本地直接运行时允许从已加载的 .env 兜底。
  /// [runtimeEnv] 由调用方传入，便于测试且避免读取或记录真实密钥。
  static String resolveIosKey({
    String compileTimeKey = const String.fromEnvironment('AMAP_IOS_KEY'),
    Map<String, String> runtimeEnv = const {},
  }) {
    final defined = compileTimeKey.trim();
    if (defined.isNotEmpty) return defined;
    return runtimeEnv['AMAP_IOS_KEY']?.trim() ?? '';
  }

  // 高德栅格瓦片使用 GCJ-02；subdomains 与 flutter_map 的 {s} 占位符对应。
  static const desktopTileUrl =
      'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}';
  static const desktopTileSubdomains = ['1', '2', '3', '4'];
  static const desktopAttribution = '© 高德地图';
}

/// WGS84（GPS / iOS 模拟定位）与 GCJ-02（高德地图 / POI）转换。
///
/// 中国境外不做偏移；境内使用标准公开偏移算法。转换只用于地图展示和
/// POI 坐标归一化，历史记录、收藏和下发给 iPhone 的坐标始终保持 WGS84。
class LocationMapCoordinates {
  const LocationMapCoordinates._();

  static const double _a = 6378245.0;
  static const double _ee = 0.00669342162296594323;

  static LatLng wgsToGcj(LatLng wgs) {
    if (!_isInChina(wgs)) return wgs;
    var dLat = _transformLat(wgs.longitude - 105.0, wgs.latitude - 35.0);
    var dLon = _transformLon(wgs.longitude - 105.0, wgs.latitude - 35.0);
    final radLat = wgs.latitude / 180.0 * math.pi;
    var magic = math.sin(radLat);
    magic = 1 - _ee * magic * magic;
    final sqrtMagic = math.sqrt(magic);
    dLat = (dLat * 180.0) / ((_a * (1 - _ee)) / (magic * sqrtMagic) * math.pi);
    dLon = (dLon * 180.0) / (_a / sqrtMagic * math.cos(radLat) * math.pi);
    return LatLng(wgs.latitude + dLat, wgs.longitude + dLon);
  }

  /// 逆向偏移。一次迭代的误差通常在 1 米内，足够地图选点使用。
  static LatLng gcjToWgs(LatLng gcj) {
    if (!_isInChina(gcj)) return gcj;
    final shifted = wgsToGcj(gcj);
    return LatLng(
      gcj.latitude * 2 - shifted.latitude,
      gcj.longitude * 2 - shifted.longitude,
    );
  }

  static bool _isInChina(LatLng point) {
    return point.longitude >= 72.004 &&
        point.longitude <= 137.8347 &&
        point.latitude >= 0.8293 &&
        point.latitude <= 55.8271;
  }

  static double _transformLat(double x, double y) {
    var result =
        -100.0 +
        2.0 * x +
        3.0 * y +
        0.2 * y * y +
        0.1 * x * y +
        0.2 * math.sqrt(x.abs());
    result +=
        (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    result +=
        (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) *
        2.0 /
        3.0;
    result +=
        (160.0 * math.sin(y / 12.0 * math.pi) +
            320.0 * math.sin(y * math.pi / 30.0)) *
        2.0 /
        3.0;
    return result;
  }

  static double _transformLon(double x, double y) {
    var result =
        300.0 +
        x +
        2.0 * y +
        0.1 * x * x +
        0.1 * x * y +
        0.1 * math.sqrt(x.abs());
    result +=
        (20.0 * math.sin(6.0 * x * math.pi) +
            20.0 * math.sin(2.0 * x * math.pi)) *
        2.0 /
        3.0;
    result +=
        (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) *
        2.0 /
        3.0;
    result +=
        (150.0 * math.sin(x / 12.0 * math.pi) +
            300.0 * math.sin(x / 30.0 * math.pi)) *
        2.0 /
        3.0;
    return result;
  }
}
