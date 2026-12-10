import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:slime_works/core/services/weather_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_ambient_cards.dart';

void main() {
  testWidgets('时钟显示固定时间、日期与星期，紧凑模式省略秒', (tester) async {
    final fixed = DateTime(2026, 12, 9, 14, 5, 9);

    await tester.pumpWidget(
      _host(
        DashboardClockCard(compact: false, timeProvider: () => fixed),
        height: 190,
      ),
    );

    expect(find.text('14:05:09'), findsOneWidget);
    expect(find.text('2026-12-09'), findsOneWidget);
    expect(find.text('星期三'), findsOneWidget);

    await tester.pumpWidget(
      _host(
        DashboardClockCard(compact: true, timeProvider: () => fixed),
        height: 170,
      ),
    );
    expect(find.text('14:05'), findsOneWidget);
    expect(find.text('14:05:09'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('天气与气温共享请求并显示真实温度、天气与体感', (tester) async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      return http.Response(_forecastJson(24.6), 200);
    });
    final service = WeatherService(client: client);
    final config = const WeatherLocation(
      latitude: 30.25,
      longitude: 120.16,
      city: '杭州',
      region: '浙江',
      country: '中国',
    ).toConfig();

    await tester.pumpWidget(
      _host(
        Row(
          children: [
            SizedBox(
              width: 290,
              child: DashboardWeatherCard(
                config: config,
                compact: false,
                service: service,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 220,
              child: DashboardTemperatureCard(
                config: config,
                compact: true,
                service: service,
              ),
            ),
          ],
        ),
        height: 190,
        width: 560,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('杭州'), findsWidgets);
    expect(find.text('多云'), findsOneWidget);
    expect(find.text('24.6°'), findsNWidgets(2));
    expect(find.text('最高 27° · 最低 18°'), findsOneWidget);
    expect(find.text('体感 23.1°'), findsNWidgets(2));
    expect(requestCount, 1);
  });

  testWidgets('天气请求失败不显示零度，点击重试后恢复真实数据', (tester) async {
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      if (requestCount == 1) {
        return http.Response('bad gateway', 502);
      }
      return http.Response(_forecastJson(18.2), 200);
    });
    final service = WeatherService(client: client);
    final config = const WeatherLocation(
      latitude: 30,
      longitude: 120,
      city: '杭州',
    ).toConfig();

    await tester.pumpWidget(
      _host(
        DashboardWeatherCard(config: config, compact: true, service: service),
        width: 210,
        height: 168,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('0°'), findsNothing);
    expect(find.text('天气加载失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('选择城市'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(requestCount, 2);
    expect(find.text('18.2°'), findsOneWidget);
    expect(find.text('天气加载失败'), findsNothing);
  });

  testWidgets('卡片设置入口选择城市后保存 manual 配置', (tester) async {
    final client = MockClient((request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': '杭州',
                'latitude': 30.29,
                'longitude': 120.16,
                'admin1': '浙江省',
                'country': '中国',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response(_forecastJson(22), 200);
    });
    final service = WeatherService(client: client);
    final changes = <WeatherLocation>[];

    await tester.pumpWidget(
      _host(
        DashboardWeatherCard(
          config: const {},
          compact: false,
          service: service,
          onLocationChanged: changes.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('设置城市'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '杭州');
    await tester.tap(find.byTooltip('搜索城市'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('杭州').last);
    await tester.pumpAndSettle();

    expect(changes, hasLength(1));
    expect(changes.single.city, '杭州');
    expect(changes.single.automatic, isFalse);
    expect(find.text('22°'), findsOneWidget);
  });

  testWidgets('城市搜索选中后回调 manual 配置', (tester) async {
    final client = MockClient((request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'name': '杭州',
                'latitude': 30.29,
                'longitude': 120.16,
                'admin1': '浙江省',
                'country': '中国',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });
    final service = WeatherService(client: client);
    WeatherLocation? selected;

    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showWeatherCityPicker(context, service: service);
            },
            child: const Text('打开城市选择'),
          ),
        ),
        height: 400,
      ),
    );

    await tester.tap(find.text('打开城市选择'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '杭州');
    await tester.tap(find.byTooltip('搜索城市'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(ListTile), matching: find.text('杭州')),
    );
    await tester.pumpAndSettle();

    expect(selected, isNotNull);
    expect(selected!.automatic, isFalse);
    expect(selected!.city, '杭州');
    expect(selected!.latitude, 30.29);
    expect(selected!.longitude, 120.16);
  });
}

Widget _host(Widget child, {double width = 320, double height = 184}) {
  return MaterialApp(
    theme: AppTheme.lightTheme,
    home: Scaffold(
      body: Center(
        child: SizedBox(width: width, height: height, child: child),
      ),
    ),
  );
}

String _forecastJson(double temperature) {
  return jsonEncode({
    'current': {
      'temperature_2m': temperature,
      'apparent_temperature': temperature - 1.5,
      'weather_code': 2,
    },
    'daily': {
      'temperature_2m_max': [27.2],
      'temperature_2m_min': [18.4],
    },
  });
}
