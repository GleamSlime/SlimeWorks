import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:slime_works/core/services/weather_service.dart';

void main() {
  group('WeatherLocation 配置', () {
    test('手动城市经纬度与 JSON 往返，使用 lat/lon 键', () {
      const location = WeatherLocation(
        latitude: 30.25,
        longitude: 120.16,
        city: '杭州',
        region: '浙江',
        country: '中国',
      );

      final config = location.toConfig();
      expect(config['mode'], 'manual');
      expect(config['lat'], 30.25);
      expect(config['lon'], 120.16);
      expect(config['city'], '杭州');

      final restored = WeatherLocation.fromConfig(config);
      expect(restored.latitude, 30.25);
      expect(restored.longitude, 120.16);
      expect(restored.city, '杭州');
      expect(restored.region, '浙江');
      expect(restored.country, '中国');
      expect(restored.automatic, isFalse);
    });

    test('自动模式不要求经纬度，无效手动配置会被拒绝', () {
      final automatic = WeatherLocation.fromConfig(const {
        'mode': 'auto',
        'city': '不应写入',
      });
      expect(automatic.automatic, isTrue);
      expect(automatic.hasValidCoordinates, isFalse);

      expect(
        () => WeatherLocation.fromConfig(const {
          'mode': 'manual',
          'lat': 91,
          'lon': 120,
          'city': '无效城市',
        }),
        throwsA(isA<WeatherException>()),
      );
      expect(
        () => WeatherLocation.fromConfig(const {'mode': 'manual', 'lat': 30}),
        throwsA(isA<WeatherException>()),
      );
      expect(
        () => const WeatherLocation(latitude: 91, longitude: 120).toConfig(),
        throwsA(isA<WeatherException>()),
      );
    });
  });

  group('WeatherService 天气预报', () {
    test('成功解析当前温度、天气码和当日高低温', () async {
      late Uri requestUri;
      final client = MockClient((request) async {
        requestUri = request.url;
        return http.Response(
          jsonEncode({
            'current': {
              'time': '2026-12-09T14:30',
              'temperature_2m': 24.6,
              'apparent_temperature': 23.1,
              'weather_code': 2,
            },
            'daily': {
              'temperature_2m_max': [27.2],
              'temperature_2m_min': [18.4],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = WeatherService(client: client);

      final snapshot = await service.currentWeather(
        const WeatherLocation(latitude: 30.25, longitude: 120.16),
      );

      expect(snapshot.temperature, 24.6);
      expect(snapshot.apparentTemperature, 23.1);
      expect(snapshot.weatherCode, 2);
      expect(snapshot.weatherText, '多云');
      expect(snapshot.tempMax, 27.2);
      expect(snapshot.tempMin, 18.4);
      expect(requestUri.host, 'api.open-meteo.com');
      expect(requestUri.queryParameters['latitude'], '30.25');
      expect(requestUri.queryParameters['longitude'], '120.16');
      expect(requestUri.queryParameters['forecast_days'], '1');
    });

    test('当前温度缺失时抛错，绝不伪造零度', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'current': {'weather_code': 0},
          }),
          200,
        );
      });
      final service = WeatherService(client: client);

      await expectLater(
        service.currentWeather(
          const WeatherLocation(latitude: 30, longitude: 120),
        ),
        throwsA(isA<WeatherException>()),
      );
    });

    test('非 200 响应抛出 WeatherException', () async {
      final client = MockClient((request) async {
        return http.Response('service unavailable', 503);
      });
      final service = WeatherService(client: client);

      await expectLater(
        service.searchCities('杭州'),
        throwsA(isA<WeatherException>()),
      );
    });

    test('三位小数坐标在 15 分钟内复用缓存，强制刷新会重新请求', () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(_forecastJson(requestCount == 1 ? 20 : 21), 200);
      });
      final service = WeatherService(client: client);
      const first = WeatherLocation(latitude: 30.2501, longitude: 120.1601);
      const second = WeatherLocation(latitude: 30.2504, longitude: 120.1604);

      final one = await service.currentWeather(first);
      final two = await service.currentWeather(second);
      expect(requestCount, 1);
      expect(two.temperature, one.temperature);

      await service.currentWeather(first, forceRefresh: true);
      expect(requestCount, 2);
    });

    test('缓存超过 15 分钟后重新请求', () async {
      var now = DateTime(2026, 12, 9, 12);
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(_forecastJson(20), 200);
      });
      final service = WeatherService(client: client, clock: () => now);
      const location = WeatherLocation(latitude: 30, longitude: 120);

      await service.currentWeather(location);
      now = now.add(const Duration(minutes: 14));
      await service.currentWeather(location);
      expect(requestCount, 1);

      now = now.add(const Duration(minutes: 2));
      await service.currentWeather(location);
      expect(requestCount, 2);
    });

    test('同一坐标的并发请求共享同一个 Future', () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return http.Response(_forecastJson(19), 200);
      });
      final service = WeatherService(client: client);
      const location = WeatherLocation(latitude: 30, longitude: 120);

      final futures = await Future.wait([
        service.currentWeather(location),
        service.currentWeather(location),
      ]);

      expect(requestCount, 1);
      expect(futures.first.temperature, 19);
      expect(identical(futures.first, futures.last), isTrue);
    });

    test('自动定位失败时转换为明确的手动选择提示', () async {
      final client = MockClient((request) async {
        return http.Response('rate limited', 429);
      });
      final service = WeatherService(client: client);

      expect(await service.locateAutomatically(), isNull);
      await expectLater(
        service.resolveLocation(const WeatherLocation(automatic: true)),
        throwsA(
          isA<WeatherException>().having(
            (error) => error.message,
            'message',
            '自动定位失败，请手动选择城市',
          ),
        ),
      );
    });
  });

  group('WeatherService 城市搜索', () {
    test('空白 query 直接返回空列表且不发请求', () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response('{}', 200);
      });
      final service = WeatherService(client: client);

      expect(await service.searchCities('   '), isEmpty);
      expect(requestCount, 0);
    });

    test('解析城市搜索结果并携带完整行政区信息', () async {
      late Uri requestUri;
      final client = MockClient((request) async {
        requestUri = request.url;
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': '杭州',
                'latitude': 30.29365,
                'longitude': 120.16142,
                'admin1': '浙江省',
                'country': '中国',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = WeatherService(client: client);

      final cities = await service.searchCities(' 杭州 ');

      expect(cities, hasLength(1));
      expect(cities.single.name, '杭州');
      expect(cities.single.region, '浙江省');
      expect(cities.single.country, '中国');
      expect(cities.single.latitude, 30.29365);
      expect(requestUri.queryParameters['name'], '杭州');
    });
  });
}

String _forecastJson(double temperature) {
  return jsonEncode({
    'current': {'temperature_2m': temperature, 'weather_code': 0},
    'daily': {
      'temperature_2m_max': [temperature + 2],
      'temperature_2m_min': [temperature - 3],
    },
  });
}
