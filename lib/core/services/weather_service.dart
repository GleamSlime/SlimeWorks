import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 天气服务可预期的错误；消息可直接展示，不携带坐标等隐私信息。
class WeatherException implements Exception {
  final String message;

  const WeatherException(this.message);

  @override
  String toString() => message;
}

/// 组件配置中的位置。自动模式只保存模式本身；IP 解析结果仅留在服务内存。
class WeatherLocation {
  final double? latitude;
  final double? longitude;
  final String city;
  final String region;
  final String country;
  final bool automatic;

  const WeatherLocation({
    this.latitude,
    this.longitude,
    this.city = '',
    this.region = '',
    this.country = '',
    this.automatic = false,
  });

  /// 经纬度是否都在合法范围内；纬度、经度必须同时存在。
  bool get hasValidCoordinates {
    final lat = latitude;
    final lon = longitude;
    return lat != null &&
        lon != null &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180;
  }

  /// 写入 DashboardWidgetItem.config。自动模式不写入任何粗略位置或地名。
  Map<String, dynamic> toConfig() {
    if (automatic) return <String, dynamic>{'mode': 'auto'};
    if (!hasValidCoordinates) {
      throw const WeatherException('城市位置无效，请重新选择城市');
    }
    return <String, dynamic>{
      'mode': 'manual',
      'lat': latitude,
      'lon': longitude,
      'city': city,
      'region': region,
      'country': country,
    };
  }

  /// 从布局配置恢复位置。旧配置缺 mode 时按自动模式处理。
  ///
  /// 手动城市必须有合法经纬度，避免把损坏配置当成纬度 0、经度 0 的几内亚湾。
  factory WeatherLocation.fromConfig(Map<dynamic, dynamic> config) {
    final mode = config['mode'];
    final isAutomatic = mode != 'manual' && mode != 'automatic';
    if (isAutomatic) return const WeatherLocation(automatic: true);

    final lat = _coordinate(config['lat']);
    final lon = _coordinate(config['lon']);
    final location = WeatherLocation(
      latitude: lat,
      longitude: lon,
      city: _text(config['city']),
      region: _text(config['region']),
      country: _text(config['country']),
    );
    if (!location.hasValidCoordinates) {
      throw const WeatherException('城市位置无效，请重新选择城市');
    }
    return location;
  }

  static double? _coordinate(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static String _text(Object? value) => value is String ? value : '';
}

/// Open-Meteo 当前天气与当日高低温。缺失的可选字段保持 null，不补零。
class WeatherSnapshot {
  final double temperature;
  final double? apparentTemperature;
  final int weatherCode;
  final String weatherText;
  final double? tempMax;
  final double? tempMin;
  final DateTime? observedAt;

  const WeatherSnapshot({
    required this.temperature,
    this.apparentTemperature,
    required this.weatherCode,
    required this.weatherText,
    this.tempMax,
    this.tempMin,
    this.observedAt,
  });
}

/// 城市搜索结果；选择后应转换为 manual 位置写入组件配置。
class WeatherCity {
  final String name;
  final String region;
  final String country;
  final double latitude;
  final double longitude;

  const WeatherCity({
    required this.name,
    required this.region,
    required this.country,
    required this.latitude,
    required this.longitude,
  });

  WeatherLocation toLocation() => WeatherLocation(
    latitude: latitude,
    longitude: longitude,
    city: name,
    region: region,
    country: country,
  );
}

/// 无 API Key 的天气与粗略定位服务。
///
/// 预报按三位小数坐标缓存 15 分钟；同一位置的在途请求共享 Future。
/// 本服务不打印日志、不持久化 IP 定位结果，也不把位置写入共享布局以外的地方。
class WeatherService {
  static const Duration _cacheTtl = Duration(minutes: 15);
  static const Duration _locationTimeout = Duration(seconds: 6);
  static const Duration _searchTimeout = Duration(seconds: 8);
  static const Duration _forecastTimeout = Duration(seconds: 10);

  final http.Client _client;
  final DateTime Function() _clock;
  final Map<String, _CacheEntry> _forecastCache = {};
  final Map<String, Future<WeatherSnapshot>> _forecastRequests = {};

  WeatherLocation? _automaticLocation;
  DateTime? _automaticLocatedAt;
  Future<WeatherLocation?>? _automaticRequest;

  // preferences 仅保留可选注入位；自动定位结果按隐私要求只存在内存中。
  WeatherService({
    http.Client? client,
    SharedPreferences? preferences,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  /// IP 级粗略定位。限流、超时、响应异常均返回 null，由调用方引导手动选城。
  Future<WeatherLocation?> locateAutomatically() {
    final cached = _automaticLocation;
    final locatedAt = _automaticLocatedAt;
    if (cached != null &&
        locatedAt != null &&
        _clock().difference(locatedAt) < _cacheTtl) {
      return Future<WeatherLocation?>.value(cached);
    }
    final pending = _automaticRequest;
    if (pending != null) return pending;

    final request = _locateAutomaticallyOnce();
    _automaticRequest = request;
    return request.whenComplete(() {
      if (identical(_automaticRequest, request)) _automaticRequest = null;
    });
  }

  Future<WeatherLocation?> _locateAutomaticallyOnce() async {
    try {
      final response = await _client
          .get(Uri.parse('https://ipapi.co/json/'))
          .timeout(_locationTimeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) return null;
      final lat = WeatherLocation._coordinate(decoded['latitude']);
      final lon = WeatherLocation._coordinate(decoded['longitude']);
      final location = WeatherLocation(
        latitude: lat,
        longitude: lon,
        city: WeatherLocation._text(decoded['city']),
        region: WeatherLocation._text(decoded['region']),
        country: WeatherLocation._text(decoded['country_name']),
        automatic: true,
      );
      if (!location.hasValidCoordinates) return null;
      _automaticLocation = location;
      _automaticLocatedAt = _clock();
      return location;
    } catch (_) {
      // 定位失败属于可预期降级；不记录响应体、IP 或精确位置。
      _automaticLocation = null;
      _automaticLocatedAt = null;
      return null;
    }
  }

  /// Open-Meteo 城市搜索。空 query 不发请求；网络与格式错误抛出明确异常。
  Future<List<WeatherCity>> searchCities(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const <WeatherCity>[];

    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': keyword,
      'count': '10',
      'language': 'zh',
      'format': 'json',
    });
    final response = await _getJson(uri, _searchTimeout, '城市搜索');
    final results = response['results'];
    if (results == null) return const <WeatherCity>[];
    if (results is! List) {
      throw const WeatherException('城市搜索结果格式异常');
    }

    final cities = <WeatherCity>[];
    for (final raw in results) {
      if (raw is! Map) {
        throw const WeatherException('城市搜索结果格式异常');
      }
      final name = WeatherLocation._text(raw['name']);
      final lat = WeatherLocation._coordinate(raw['latitude']);
      final lon = WeatherLocation._coordinate(raw['longitude']);
      if (name.isEmpty || lat == null || lon == null) {
        throw const WeatherException('城市搜索结果格式异常');
      }
      final location = WeatherLocation(latitude: lat, longitude: lon);
      if (!location.hasValidCoordinates) {
        throw const WeatherException('城市搜索结果包含无效坐标');
      }
      cities.add(
        WeatherCity(
          name: name,
          region: WeatherLocation._text(raw['admin1']),
          country: WeatherLocation._text(raw['country']),
          latitude: lat,
          longitude: lon,
        ),
      );
    }
    return cities;
  }

  /// 获取当前天气。失败不会返回 0° 或其他占位数据。
  Future<WeatherSnapshot> currentWeather(
    WeatherLocation location, {
    bool forceRefresh = false,
  }) {
    if (!location.hasValidCoordinates) {
      return Future.error(const WeatherException('城市位置无效，请重新选择城市'));
    }
    final key = _cacheKey(location.latitude!, location.longitude!);
    final pending = _forecastRequests[key];
    if (pending != null) return pending;

    if (!forceRefresh) {
      final cached = _forecastCache[key];
      if (cached != null && _clock().difference(cached.fetchedAt) < _cacheTtl) {
        return Future<WeatherSnapshot>.value(cached.snapshot);
      }
    }

    final request = _fetchAndCache(key, location);
    _forecastRequests[key] = request;
    return request;
  }

  Future<WeatherSnapshot> _fetchAndCache(
    String key,
    WeatherLocation location,
  ) async {
    try {
      final snapshot = await _requestWeather(location);
      _forecastCache[key] = _CacheEntry(snapshot, _clock());
      return snapshot;
    } finally {
      final pending = _forecastRequests[key];
      // 正常实现中 key 对应自身；身份判断避免未来强制刷新产生新旧请求误删。
      if (pending != null && identical(pending, _forecastRequests[key])) {
        _forecastRequests.remove(key);
      }
    }
  }

  Future<WeatherSnapshot> _requestWeather(WeatherLocation location) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': _coordinateText(location.latitude!),
      'longitude': _coordinateText(location.longitude!),
      'current':
          'temperature_2m,relative_humidity_2m,apparent_temperature,weather_code',
      'daily': 'temperature_2m_max,temperature_2m_min',
      'timezone': 'auto',
      'forecast_days': '1',
    });
    final json = await _getJson(uri, _forecastTimeout, '天气');
    final current = json['current'];
    if (current is! Map) {
      throw const WeatherException('天气数据缺少当前观测');
    }
    final temperature = current['temperature_2m'];
    final weatherCode = current['weather_code'];
    if (temperature is! num || weatherCode is! num) {
      throw const WeatherException('天气数据缺少有效温度或天气状况');
    }

    final daily = json['daily'];
    return WeatherSnapshot(
      temperature: temperature.toDouble(),
      apparentTemperature: _optionalNumber(current['apparent_temperature']),
      weatherCode: weatherCode.toInt(),
      weatherText: weatherCodeText(weatherCode.toInt()),
      tempMax: _dailyExtreme(daily, 'temperature_2m_max'),
      tempMin: _dailyExtreme(daily, 'temperature_2m_min'),
      observedAt: DateTime.tryParse(WeatherLocation._text(current['time'])),
    );
  }

  Future<Map<dynamic, dynamic>> _getJson(
    Uri uri,
    Duration timeout,
    String operation,
  ) async {
    late final http.Response response;
    try {
      response = await _client.get(uri).timeout(timeout);
    } on TimeoutException {
      throw WeatherException('$operation请求超时，请稍后重试');
    } catch (_) {
      throw WeatherException('$operation网络连接失败，请稍后重试');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw WeatherException('$operation服务暂时不可用（HTTP ${response.statusCode}）');
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) throw const FormatException('响应不是 JSON 对象');
      return decoded;
    } on FormatException {
      throw WeatherException('$operation数据格式异常');
    }
  }

  /// 解析配置位置：自动模式先做 IP 粗略定位，失败时明确引导手动选城。
  Future<WeatherLocation> resolveLocation(WeatherLocation configured) async {
    if (!configured.automatic) {
      if (!configured.hasValidCoordinates) {
        throw const WeatherException('城市位置无效，请重新选择城市');
      }
      return configured;
    }
    final located = await locateAutomatically();
    if (located == null) {
      throw const WeatherException('自动定位失败，请手动选择城市');
    }
    return located;
  }

  static String _cacheKey(double latitude, double longitude) =>
      '${latitude.toStringAsFixed(3)},${longitude.toStringAsFixed(3)}';

  static String _coordinateText(double value) {
    final text = value.toString();
    return text;
  }

  static double? _optionalNumber(Object? value) =>
      value is num ? value.toDouble() : null;

  static double? _dailyExtreme(Object? daily, String key) {
    if (daily is! Map) return null;
    final values = daily[key];
    if (values is! List || values.isEmpty) return null;
    final first = values.first;
    return first is num ? first.toDouble() : null;
  }
}

class _CacheEntry {
  final WeatherSnapshot snapshot;
  final DateTime fetchedAt;

  const _CacheEntry(this.snapshot, this.fetchedAt);
}

/// WMO 天气码中文文案；未知码不抛异常，避免新增编码让整张卡片失败。
String weatherCodeText(int code) {
  switch (code) {
    case 0:
      return '晴';
    case 1:
      return '晴间多云';
    case 2:
      return '多云';
    case 3:
      return '阴';
    case 45:
    case 48:
      return '雾';
    case 51:
      return '小毛毛雨';
    case 53:
      return '毛毛雨';
    case 55:
      return '浓毛毛雨';
    case 56:
    case 57:
      return '冻毛毛雨';
    case 61:
      return '小雨';
    case 63:
      return '中雨';
    case 65:
      return '大雨';
    case 66:
    case 67:
      return '冻雨';
    case 71:
      return '小雪';
    case 73:
      return '中雪';
    case 75:
      return '大雪';
    case 77:
      return '雪粒';
    case 80:
      return '小阵雨';
    case 81:
      return '阵雨';
    case 82:
      return '强阵雨';
    case 85:
    case 86:
      return '阵雪';
    case 95:
      return '雷阵雨';
    case 96:
    case 99:
      return '雷阵雨伴冰雹';
    default:
      return '未知天气';
  }
}
