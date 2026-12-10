import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_switch.dart';

void main() {
  testWidgets('紧凑开关保留点击回调，选中态使用统一轨道与白滑块', (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme.copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => AppSwitch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );

    final switchFinder = find.byType(Switch);
    expect(switchFinder, findsOneWidget);
    expect(tester.getSize(find.byType(AppSwitch)).height, lessThanOrEqualTo(32));

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(value, isTrue);

    final sw = tester.widget<Switch>(switchFinder);
    final states = <WidgetState>{WidgetState.selected};
    final theme = SwitchTheme.of(tester.element(switchFinder));
    expect(sw.activeThumbColor, isNull);
    expect(sw.activeTrackColor, isNull);
    expect(theme.thumbColor?.resolve(states), Colors.white);
    expect(
      theme.trackColor?.resolve(states),
      AppTheme.lightTheme.colorScheme.primary,
    );
  });

  testWidgets('移动端开关保留足够触摸高度', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSwitch(value: true, onChanged: (_) {}),
        ),
      ),
    );

    expect(tester.getSize(find.byType(AppSwitch)).height, greaterThanOrEqualTo(44));
  });
}
