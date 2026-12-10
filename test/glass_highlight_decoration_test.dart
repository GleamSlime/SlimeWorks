import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

void main() {
  testWidgets('玻璃装饰自带顶缘高光，且保留 BoxDecoration 诊断口径', (tester) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );

    final decoration = AppCard.glassDecoration(
      captured,
      borderRadius: BorderRadius.circular(16),
    );

    expect(decoration, isA<BoxDecoration>());
    expect(decoration, isA<GlassDecoration>());
    expect(decoration.borderRadius, BorderRadius.circular(16));
    expect(decoration.color, isNotNull);
    expect(decoration.border, isNotNull);
    expect(decoration.boxShadow, isNotNull);

    final other = AppCard.glassDecoration(
      captured,
      borderRadius: BorderRadius.circular(16),
    );
    expect(decoration, other);
    expect(decoration.hashCode, other.hashCode);

    final glass = decoration as GlassDecoration;
    final mid = GlassDecoration.lerp(glass, other as GlassDecoration, 0.5);
    expect(mid, isA<GlassDecoration>());
    expect(mid!.highlightColor, glass.highlightColor);
  });

  testWidgets('玻璃高光颜色跟随材质层，明暗主题不是同一条固定白线', (tester) async {
    Color? light;
    Color? dark;

    Future<void> pump(Brightness brightness) async {
      await tester.pumpWidget(
        Theme(
          data: brightness == Brightness.dark
              ? AppTheme.darkTheme
              : AppTheme.lightTheme,
          child: Builder(
            builder: (context) {
              expect(Theme.of(context).brightness, brightness);
              final d = AppCard.glassDecoration(context) as GlassDecoration;
              if (brightness == Brightness.light) {
                light = d.highlightColor;
              } else {
                dark = d.highlightColor;
              }
              return const SizedBox();
            },
          ),
        ),
      );
    }

    await pump(Brightness.light);
    await pump(Brightness.dark);

    expect(light, isNotNull);
    expect(dark, isNotNull);
    expect(light, isNot(dark));
  });
}
