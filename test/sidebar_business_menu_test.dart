import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';

import 'helpers/page_golden.dart';

void main() {
  test('业务菜单可用性同步与切换：进入自动开启，离开回到主导航', () {
    SharedPreferences.setMockInitialValues({});
    final controller = SidebarController();

    controller.setBusinessMenuActive(true);
    expect(controller.businessMenuActive.value, isFalse);

    controller.syncBusinessMenuAvailability(true);
    expect(controller.businessMenuAvailable.value, isTrue);
    expect(controller.businessMenuActive.value, isTrue);

    controller.setBusinessMenuActive(false);
    expect(controller.businessMenuActive.value, isFalse);
    controller.toggleBusinessMenu();
    expect(controller.businessMenuActive.value, isTrue);

    controller.syncBusinessMenuAvailability(false);
    expect(controller.businessMenuAvailable.value, isFalse);
    expect(controller.businessMenuActive.value, isFalse);

    controller.toggleBusinessMenu();
    expect(controller.businessMenuActive.value, isFalse);
  });

  testWidgets('展开态：自动显示业务内菜单，并可动画切换回主导航', (tester) async {
    final controller = await _mountSidebar(tester, expanded: true);
    await advance(tester, steps: 20);

    controller.syncBusinessMenuAvailability(true);
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
    await advance(tester, steps: 12);

    expect(tester.takeException(), isNull);
    expect(find.text('播放列表业务菜单内容'), findsOneWidget);
    expect(find.byType(AppPillTabBar), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-mode-main')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-mode-business')), findsOneWidget);
    expect(tester.getRect(find.text('导航')).height, greaterThan(8));
    expect(tester.getRect(find.text('播放列表')).height, greaterThan(8));

    await tester.tap(find.byKey(const ValueKey('sidebar-mode-main')));
    await tester.pump();
    await advance(tester, steps: 20);
    expect(tester.takeException(), isNull);
    expect(find.text('播放列表业务菜单内容'), findsNothing);
    expect(find.text('游戏库'), findsWidgets);

    // 侧栏切换条悬停与选中的高亮矩形、内边距、圆角与字重保持一致。
    final Finder businessTab = find.byKey(const ValueKey('sidebar-mode-business'));
    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(businessTab));
    await tester.pumpAndSettle();
    Rect highlightRect() => tester.getRect(
      find.descendant(of: businessTab, matching: find.byType(AnimatedContainer)),
    );
    AnimatedContainer highlightBox() => tester.widget<AnimatedContainer>(
      find.descendant(of: businessTab, matching: find.byType(AnimatedContainer)),
    );
    FontWeight? labelWeight() => tester
        .widget<Text>(
          find.descendant(of: businessTab, matching: find.text('播放列表')),
        )
        .style
        ?.fontWeight;
    final Rect hoverRect = highlightRect();
    final AnimatedContainer hoverBox = highlightBox();
    final FontWeight? hoverWeight = labelWeight();

    await tester.tap(businessTab);
    await tester.pump();
    await advance(tester, steps: 20);
    expect(find.text('播放列表业务菜单内容'), findsOneWidget);
    expect(highlightRect(), hoverRect);
    final AnimatedContainer selectedBox = highlightBox();
    expect(selectedBox.padding, hoverBox.padding);
    expect(
      (selectedBox.decoration! as BoxDecoration).borderRadius,
      (hoverBox.decoration! as BoxDecoration).borderRadius,
    );
    expect(labelWeight(), hoverWeight);

    controller.syncBusinessMenuAvailability(false);
    await tester.pump();
    await advance(tester, steps: 24);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('播放列表业务菜单内容'), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-mode-main')), findsNothing);
    expect(find.text('游戏库'), findsWidgets);

    await _unmount(tester);
  });

  testWidgets('收起态：图标条可切换两套菜单，点击业务占位可展开', (tester) async {
    final controller = await _mountSidebar(tester, expanded: false);
    controller.syncBusinessMenuAvailability(true);
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('sidebar-business-expand')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar-rail-main')));
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
    await tester.pump();
    expect(controller.businessMenuActive.value, isFalse);
    expect(find.text('播放列表业务菜单内容'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('sidebar-rail-business')));
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
    await tester.pump();
    expect(controller.businessMenuActive.value, isTrue);
    expect(find.byKey(const ValueKey('sidebar-business-expand')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar-business-expand')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.isExpanded.value, isTrue);
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));
    await advance(tester, steps: 16);
    expect(find.text('播放列表业务菜单内容'), findsOneWidget);

    await _unmount(tester);
  });
}

Future<SidebarController> _mountSidebar(
  WidgetTester tester, {
  required bool expanded,
}) async {
  SharedPreferences.setMockInitialValues({});
  Get.reset();
  AppTheme.fontScaleObs.value = 1.0;
  registerPageServices();

  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    const ScreenMetricsScope(designSize: Size(1920, 1080), child: SizedBox.shrink()),
  );
  AppTheme.resetMetrics();

  final controller = SidebarController();
  controller.isExpanded.value = expanded;
  controller.isHidden.value = false;
  Get.put<SidebarController>(controller, permanent: true);

  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: const Size(1920, 1080),
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Material(
            color: AppSemantic.of(context).canvas,
            child: Row(
              children: [
                CollapsibleSidebar(
                  groups: DesktopLayout.getDefaultSidebarGroups(),
                  businessMenu: const ColoredBox(
                    key: ValueKey('business-menu'),
                    color: Colors.transparent,
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Text('播放列表业务菜单内容'),
                      ),
                    ),
                  ),
                  businessMenuTitle: '播放列表',
                  businessMenuIcon: StrokeIcons.queueMusic,
                ),
                Expanded(child: ColoredBox(color: AppSemantic.of(context).surface)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  expect(scaleW(100), greaterThan(0));
  return controller;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}
