import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_menu_style.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

void main() {
  testWidgets('弹出菜单不裁剪面板阴影，菜单项悬停层使用胶囊圆角', (tester) async {
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(520, 420),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.buildCustomLight(1.0),
            home: Scaffold(
              body: Builder(
                builder: (context) => AppPopupMenuButton<String>(
                  itemBuilder: (_) => const [
                    AppMenuItem<String>(value: 'a', child: Text('选项 A')),
                  ],
                  child: const Text('打开'),
                ),
              ),
            ),
          );
        },
      ),
    );
    final button = tester.widget<PopupMenuButton<String>>(
      find.byType(PopupMenuButton<String>),
    );
    expect(AppMenuStyle.clipBehavior, Clip.none);
    expect(button.clipBehavior, AppMenuStyle.clipBehavior);

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final item = find.byType(AppMenuItem<String>);
    expect(item, findsOneWidget);
    final ink = tester.widget<InkWell>(
      find.descendant(of: item, matching: find.byType(InkWell)),
    );
    expect(ink.borderRadius, AppTheme.metrics.radiusControl);
    expect(ink.hoverColor, AppSemantic.light.surfaceHover);
  });

  testWidgets('下拉菜单项悬停使用圆角水洗层而不是方形高亮', (tester) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: AppDropdownButton<int>(
              value: 1,
              items: const [
                DropdownMenuItem(value: 1, child: Text('选项一')),
                DropdownMenuItem(value: 2, child: Text('选项二')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选项一'));
    await tester.pumpAndSettle();

    final menuItemText = find.text('选项二').last;
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer();
    await hover.moveTo(tester.getCenter(menuItemText));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final containers = tester.widgetList<AnimatedContainer>(
      find.ancestor(
        of: menuItemText,
        matching: find.byType(AnimatedContainer),
      ),
    );
    final hoverBox = containers
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((decoration) => decoration.color != Colors.transparent);
    expect(hoverBox.borderRadius, AppTheme.metrics.radiusControl);
    expect(hoverBox.color, AppSemantic.light.surfaceHover);
    await hover.removePointer();
  });
}
