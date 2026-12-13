import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/music_player/components/eq_panel.dart';

void main() {
  testWidgets('手机宽度下十个频段不溢出，最后一个频段可滚动到达', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: EqBandsEditor(
              bands: List<double>.filled(10, 0),
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('16k'), findsOneWidget);
    final scroll = find.byKey(const ValueKey('eq-bands-scroll'));
    expect(scroll, findsOneWidget);
    await tester.scrollUntilVisible(find.text('16k'), 120, scrollable: find.descendant(of: scroll, matching: find.byType(Scrollable)));
    await tester.pumpAndSettle();
    expect(find.text('16k').hitTestable(), findsOneWidget);
  });

  testWidgets('宽屏下十个频段直接平铺，不出现横向滚动区', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: EqBandsEditor(
            bands: List<double>.filled(10, 0),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('eq-bands-scroll')), findsNothing);
    expect(find.text('16k'), findsOneWidget);
  });
}
