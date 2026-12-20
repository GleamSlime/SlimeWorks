import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/components/window/desktop_window_frame.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/window_position_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';

import 'helpers/page_golden.dart';

const MethodChannel _windowManagerChannel = MethodChannel('window_manager');

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DesktopWindowFrame.debugResetForTest();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowManagerChannel, null);
    DesktopWindowFrame.debugResetForTest();
    Get.reset();
    await GetIt.instance.reset();
  });

  testWidgets('Windows 窄屏移动模式切换全出血并开启系统阴影，回到桌面恢复原外框', (
    tester,
  ) async {
    DesktopWindowFrame.debugForceWindowsForTest = true;
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowManagerChannel, (call) async {
          calls.add(call);
          return null;
        });

    await DesktopWindowFrame.sync(narrowMobile: true);
    expect(calls.map((call) => call.method).toList(), [
      'setAsFrameless',
      'setHasShadow',
    ]);
    expect(calls[1].arguments, {'hasShadow': true});

    // 同一模式重复同步不应重复触发原生重置。
    calls.clear();
    await DesktopWindowFrame.sync(narrowMobile: true);
    expect(calls, isEmpty);

    await DesktopWindowFrame.sync(narrowMobile: false);
    expect(calls.single.method, 'setTitleBarStyle');
    expect(calls.single.arguments, {
      'titleBarStyle': 'hidden',
      'windowButtonVisibility': false,
    });
  });

  testWidgets('DesktopScaffold 随窗口宽度跨越手机档自动切换窗口外框', (tester) async {
    registerPageServices();
    Get.put(WindowPositionService());
    DesktopWindowFrame.debugForceWindowsForTest = true;
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowManagerChannel, (call) async {
          calls.add(call);
          return null;
        });
    final provider = GetIt.instance<DesktopScreenProvider>()..setWidth(375);

    await tester.pumpWidget(
      MaterialApp(
        home: DesktopScaffold(
          child: SizedBox.expand(key: const ValueKey('mobile-shell-body')),
        ),
      ),
    );
    await tester.idle();
    await tester.pump();
    expect(calls.map((call) => call.method).toList(), [
      'setAsFrameless',
      'setHasShadow',
    ]);

    calls.clear();
    provider.setWidth(900);
    await tester.idle();
    await tester.pump();
    expect(calls.map((call) => call.method).toList(), ['setTitleBarStyle']);
  });

  testWidgets('移动端壳铺满视口，无透明内缩或外扩阴影', (tester) async {
    registerPageServices();
    Get.put(WindowPositionService());
    GetIt.instance<DesktopScreenProvider>().setWidth(375);

    await tester.pumpWidget(
      MaterialApp(
        home: DesktopScaffold(
          child: SizedBox.expand(key: const ValueKey('mobile-shell-body')),
        ),
      ),
    );

    final content = find.byKey(const ValueKey('mobile-shell-body'));
    expect(
      tester.getRect(content),
      Offset.zero & const Size(800, 600),
    );
    final rootMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(DesktopScaffold),
            matching: find.byType(Material),
          )
          .first,
    );
    // 根壳必须是实心画布色，不能再铺透明留边给系统缩略图截出白边。
    expect(rootMaterial.color, AppSemantic.light.canvas);
    expect(rootMaterial.color!.a, 1.0);
    // 外壳与正文之间不允许再加带投影的外扩容器。
    expect(
      find.ancestor(
        of: content,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (((widget.decoration as BoxDecoration).boxShadow?.isNotEmpty) ??
                  false),
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('移动端布局正文贴齐外壳边界，不额外内缩', (tester) async {
    registerPageServices();
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    Get.put(SidebarController(), permanent: true).initMobileMode();
    Get.put(WindowPositionService());

    await tester.pumpWidget(
      const MaterialApp(
        home: MobileLayout(
          sidebar: SizedBox.shrink(),
          child: Scaffold(
            body: SizedBox.expand(key: ValueKey('mobile-layout-body')),
          ),
        ),
      ),
    );
    await tester.pump();

    final body = find.byKey(const ValueKey('mobile-layout-body'));
    expect(
      tester.getRect(body),
      Offset.zero & const Size(800, 600),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
