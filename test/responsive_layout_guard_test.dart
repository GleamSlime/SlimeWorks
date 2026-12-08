import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/dashboard_screen.dart';

import 'helpers/page_golden.dart';

/// 宽屏移动设备与平板档窗口的布局守卫。
///
/// 只断言「排得出来、不溢出」，不出图：golden 本期停用（Q8），而溢出是这轮
/// 响应式改动最直接的失败方式——设计稿按 375 画，窗口放到 iPad 尺寸后系数钳在
/// 上限，固定高度的容器最容易在这一档被顶破。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
  });

  tearDown(Get.reset);

  // 移动端平台的设计稿恒为 375x815，iPad 全屏 / 分屏 / 横屏 iPhone 都是这一套系数
  const mobileDesign = Size(375, 815);

  for (final window in <Size>[
    Size(768, 1024), // iPad 分屏
    Size(1024, 1366), // iPad 全屏竖
    Size(1366, 1024), // iPad 全屏横
    Size(844, 390), // iPhone 横屏
  ]) {
    testWidgets('概览页在 ${window.width.toInt()}x${window.height.toInt()} 下不溢出', (tester) async {
      await _mountDashboard(tester, window: window, design: mobileDesign);
      expect(
        tester.takeException(),
        isNull,
        reason: '${window.width.toInt()}x${window.height.toInt()} 下排版溢出',
      );
      await unmountPage(tester);
    });
  }

  // 桌面端把窗口拖到平板档宽度：侧栏 + 顶栏 + 内容区这一整套外壳不许破
  for (final window in <Size>[
    Size(700, 900),
    Size(1024, 768),
  ]) {
    testWidgets('桌面外壳在 ${window.width.toInt()}x${window.height.toInt()} 窗口下不溢出', (tester) async {
      await _mountDesktopLayout(tester, window: window);
      expect(
        tester.takeException(),
        isNull,
        reason: '${window.width.toInt()}x${window.height.toInt()} 下排版溢出',
      );
      await unmountPage(tester);
      await _drainEntranceTimers(tester);
    });
  }
}

/// 侧栏入场动画是 `Future.delayed(slow + entranceGap * index)` 起跳的，
/// 上面推的那点时间盖不住靠后的几条；卸树之后延时器仍挂在 fake async 里，
/// binding 会在收尾时判「还有挂起的 Timer」。这里把时间推过最长的那一条。
Future<void> _drainEntranceTimers(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _mountDashboard(
  WidgetTester tester, {
  required Size window,
  required Size design,
}) async {
  registerPageServices();
  Get.put(SidebarController()..selectedRoute.value = const DashboardRoute().location);

  // 曲线要有形状才排得出图表：真实数据要跑 FFI，这里直接往历史里塞一段斜坡
  final metrics = pageMetrics();
  metrics.cpuHistory
    ..clear()
    ..addAll([for (var i = 0; i < 40; i++) 20.0 + (i % 7) * 9.0]);
  metrics.memHistory
    ..clear()
    ..addAll([for (var i = 0; i < 40; i++) 1200.0 + i * 12.0]);
  metrics.rxHistory
    ..clear()
    ..addAll([for (var i = 0; i < 40; i++) (i.isEven ? 800.0 : 120.0)]);
  metrics.txHistory
    ..clear()
    ..addAll([for (var i = 0; i < 40; i++) 60.0 + (i % 5) * 20.0]);

  await pumpAppPage(
    tester,
    const DashboardScreen(),
    size: window,
    designSize: design,
  );
  // 入场是 120ms 起跳 + 900ms 主控 + 每张卡再错开 6%，逐步推进才排得到途中帧
  await advance(tester, steps: 45);
}

Future<void> _mountDesktopLayout(WidgetTester tester, {required Size window}) async {
  registerPageServices();
  // CI 的 test job 跑在 ubuntu，不强制的话这里量到的是 MobileLayout，
  // 用例名说的"桌面外壳"就名不副实了。
  DesktopLayout.debugForceDesktopShellForTest = true;
  addTearDown(() => DesktopLayout.debugForceDesktopShellForTest = null);

  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  getIt<DesktopScreenProvider>()
    ..setWidth(window.width)
    ..setHeight(window.height);

  Get.put<SidebarController>(SidebarController(), permanent: true);

  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: const Size(1920, 1080),
      builder: (context, _) {
        // 度量表是静态快照，必须等这一层把视口灌进 ScreenMetrics 之后再重算
        AppTheme.resetMetrics();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) => Material(
              color: AppSemantic.of(context).canvas,
              child: const DesktopLayout(child: SizedBox.expand()),
            ),
          ),
        );
      },
    ),
  );
  await advance(tester, steps: 12);
}
