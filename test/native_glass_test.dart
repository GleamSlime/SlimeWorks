import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/platform/native_glass.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('cupertino_native');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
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
}
