import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';

import 'helpers/page_golden.dart' show loadAppFonts;

// 字体在全局 setUpAll 加载一次，而非每个测试各加载一遍：
// 反复加载会反复触发系统字体变更通知，relayout 帧回调挂到各自销毁的树上，
// 被 Flutter 3.50 判「树销毁后仍有动画在跑」。详见 loadAppFonts 的说明。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUpAll(() async {
    // 纯 Dart 测试的 main 可能尚未初始化 Binding，访问 messenger 前先补齐。
    TestWidgetsFlutterBinding.ensureInitialized();

    // 页面基类会监听网络变化；测试环境没有 connectivity 平台实现，
    // 未 mock 时 EventChannel 的 MissingPluginException 会在测试结束后才抛出。
    const connectivityMethod = MethodChannel(
      'dev.fluttercommunity.plus/connectivity',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityMethod, (call) async {
          if (call.method == 'check') return <String>['wifi'];
          return null;
        });
    const connectivityEvents = EventChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          connectivityEvents,
          MockStreamHandler.inline(
            onListen: (arguments, sink) {
              sink.success(<String>['wifi']);
            },
          ),
        );

    // 页面测试通常只验证业务结果，不应被无关 Toast 的自动关闭 Timer 判失败；
    // FeedbackCenter 的超时/暂停测试会自行创建开启计时的实例。
    FeedbackCenter.disableAutoDismissForTest = true;
    await loadAppFonts();
  });
  tearDown(() {
    if (GetIt.instance.isRegistered<FeedbackCenter>()) {
      GetIt.instance<FeedbackCenter>().resetForTest();
    }
    FeedbackStore.resetFallback();
  });
  await testMain();
}
