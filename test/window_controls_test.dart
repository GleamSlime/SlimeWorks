import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_top_bar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';

import 'helpers/page_golden.dart';

/// 窗口操作区：Windows 自绘三按钮在沉浸模式下必须仍然在场，图标必须跟着真实
/// 的最大化状态走；macOS 的原生灯占位在窄窗下不能丢。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
    WindowsWindowButtons.debugForceVisibleForTest = null;
    DesktopLayout.debugForceDesktopShellForTest = true;
    ScreenTopBar.isMaximized.value = false;
  });

  tearDown(() {
    WindowsWindowButtons.debugForceVisibleForTest = null;
    DesktopLayout.debugForceDesktopShellForTest = null;
    ScreenTopBar.isMaximized.value = false;
    Get.reset();
  });

  testWidgets('沉浸模式下 Windows 三按钮仍然在场且贴在窗口右上角', (tester) async {
    WindowsWindowButtons.debugForceVisibleForTest = true;
    await _mountDesktopLayout(tester);

    // 常规态：三按钮挂在顶栏末尾
    expect(find.byType(WindowsWindowButtons), findsOneWidget);

    getIt<DesktopScreenProvider>().desktopImmersiveMode.value = true;
    await tester.pumpAndSettle();

    // 沉浸态把整条顶栏收走了，三按钮改由外壳常驻在内容区之上
    expect(find.byType(WindowsWindowButtons), findsOneWidget);
    final rect = tester.getRect(find.byType(WindowsWindowButtons));
    expect(rect.top, lessThanOrEqualTo(1));
    expect(rect.right, greaterThanOrEqualTo(1440 - 1));
  });

  testWidgets('最大化 / 还原图标跟着窗口状态走', (tester) async {
    WindowsWindowButtons.debugForceVisibleForTest = true;
    await _mountDesktopLayout(tester);

    expect(_maximizeIcon(tester), StrokeIcons.assetWindowsToolsMin);

    ScreenTopBar.isMaximized.value = true;
    await tester.pump();
    expect(_maximizeIcon(tester), StrokeIcons.assetWindowsToolsMax);

    ScreenTopBar.isMaximized.value = false;
    await tester.pump();
    expect(_maximizeIcon(tester), StrokeIcons.assetWindowsToolsMin);
  });

  testWidgets('Windows 移动端顶栏显示窗口操作按钮，桌面模式仍只有一组', (tester) async {
    WindowsWindowButtons.debugForceVisibleForTest = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: MobileChromeScaffold(
          location: '/collection/library',
          chrome: ScreenChromeData(title: '书库', actions: [Text('动作')]),
          child: SizedBox.expand(),
        ),
      ),
    );
    expect(find.byType(WindowsWindowButtons), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(WindowsWindowButtons),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('动作'),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await _mountDesktopLayout(tester);
    expect(find.byType(WindowsWindowButtons), findsOneWidget);
  });

  testWidgets(
    '非 Windows 平台移动端顶栏不显示自绘窗口按钮',
    skip: Platform.isWindows,
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MobileChromeScaffold(
            location: '/collection/library',
            chrome: ScreenChromeData(title: '书库'),
            child: SizedBox.expand(),
          ),
        ),
      );
      expect(find.byType(WindowsWindowButtons), findsNothing);
    },
  );

  // 原生灯只在 macOS 上存在，其他平台上这条分支本来就不画
  testWidgets('窄窗下 macOS 灯位占位不丢弃', (tester) async {
    await _mountSidebar(tester, window: const Size(500, 900));
    expect(find.byType(MacWindowButtonsReserve), findsOneWidget);
  }, skip: !Platform.isMacOS);
}

StrokeIcon _maximizeIcon(WidgetTester tester) => tester
    .widget<DrawIcon>(
      find.byWidgetPredicate(
        (w) => w is DrawIcon && w.semanticLabel == '最大化/还原',
      ),
    )
    .icon;

Future<void> _mountDesktopLayout(WidgetTester tester) async {
  registerPageServices();
  _prepare(tester, const Size(1440, 900));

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
  await tester.pumpAndSettle();
}

Future<void> _mountSidebar(WidgetTester tester, {required Size window}) async {
  registerPageServices();
  _prepare(tester, window);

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
              // 窄窗走的是 MobileLayout：侧栏浮在内容之上，整窗给的是有界约束
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: AppSemantic.of(context).surface)),
                  CollapsibleSidebar(groups: DesktopLayout.getDefaultSidebarGroups()),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  await tester.pumpAndSettle();
}

/// 先把视口按目标窗口定好，度量表由 [ScreenMetricsScope] 的 builder 重算
void _prepare(WidgetTester tester, Size window) {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  getIt<DesktopScreenProvider>()
    ..setWidth(window.width)
    ..setHeight(window.height);
}
