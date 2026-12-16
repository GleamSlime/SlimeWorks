import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/platform/native_glass.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('cupertino_native');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    NativeGlass.debugReset();
  });

  test('通道返回平台版本时探测成功，只探测一次', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getPlatformVersion') {
        calls++;
        return 'Version 26.0';
      }
      return null;
    });

    final first = await NativeGlass.probe();
    final second = await NativeGlass.probe();

    expect(first, isTrue);
    expect(second, isTrue);
    expect(calls, 1);
    expect(NativeGlass.available, isTrue);
  });

  test('旧壳没有插件实现（MissingPluginException）时永久回落', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);

    final result = await NativeGlass.probe();

    expect(result, isFalse);
    expect(NativeGlass.available, isFalse);
  });

  test('原生视图创建失败时上报不可用，而不是反复尝试', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await NativeGlass.reportViewUnavailable();

    expect(NativeGlass.available, isFalse);
    expect(await NativeGlass.probe(), isFalse);
  });

  group('LiquidGlassContainer 能力探测', () {
    test('iOS 26+ 且平台视图工厂真实注册时可用，并立即释放探针视图', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final platformViewCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getPlatformVersion' => 'iOS 26.0',
          'getMajorOSVersion' => 26,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        platformViewCalls.add(call);
        return null;
      });

      final result = await NativeGlass.probeLiquidGlassContainer();

      expect(result, isTrue);
      expect(NativeGlass.available, isTrue);
      expect(NativeGlass.liquidGlassContainerAvailable, isTrue);
      expect(platformViewCalls, hasLength(2));
      expect(platformViewCalls.first.method, 'create');
      final args = platformViewCalls.first.arguments as Map;
      expect(args['viewType'], 'CupertinoNativeLiquidGlassContainer');
      expect(
        args['gestureBlockingPolicy'],
        'fallbackToPluginDefault',
      );
      expect(platformViewCalls.last.method, 'dispose');
      expect(platformViewCalls.last.arguments, args['id']);
    });

    test('旧壳能返回版本但未注册平台视图工厂时回落，不依赖 available', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var createCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getPlatformVersion' => 'iOS 26.0',
          'getMajorOSVersion' => 26,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          createCalls++;
          throw PlatformException(
            code: 'unregistered_view_type',
            message: 'CupertinoNativeLiquidGlassContainer 未注册',
          );
        }
        return null;
      });

      final first = await NativeGlass.probeLiquidGlassContainer();
      final second = await NativeGlass.probeLiquidGlassContainer();

      expect(first, isFalse);
      expect(second, isFalse);
      expect(createCalls, 1);
      // 插件通道仍然存在，但通用玻璃容器必须保持不可用。
      expect(NativeGlass.available, isTrue);
      expect(NativeGlass.liquidGlassContainerAvailable, isFalse);
      expect(NativeGlass.buildLiquidGlassContainer(
        child: const SizedBox(),
        cornerRadius: 12,
        tint: const Color(0xFFFFFFFF),
      ), isNull);
    });

    test('旧壳缺少 getMajorOSVersion 时从平台版本字符串解析', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getPlatformVersion') return 'Version 26.1';
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        return null;
      });

      expect(await NativeGlass.probeLiquidGlassContainer(), isTrue);
      expect(NativeGlass.liquidGlassContainerAvailable, isTrue);
    });

    test('iOS 26 以下不创建探测视图，直接回落', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var platformViewCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getPlatformVersion' => 'iOS 18.5',
          'getMajorOSVersion' => 18,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        platformViewCalls++;
        return null;
      });

      expect(await NativeGlass.probeLiquidGlassContainer(), isFalse);
      expect(platformViewCalls, 0);
      expect(NativeGlass.liquidGlassContainerAvailable, isFalse);
    });
  });
}
