import 'dart:async';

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
