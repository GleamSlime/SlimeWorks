import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/utils/size_utils.dart';

void main() {
  testWidgets('主按钮配色与卡片圆角对齐 DESIGN.md 令牌', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    ThemeData? light;
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1920, 1080),
        builder: (context, _) {
          AppTheme.resetMetrics();
          light = AppTheme.buildCustomLight(1);
          return MaterialApp(theme: light, home: const SizedBox());
        },
      ),
    );

    final theme = light!;
    final buttonStyle = theme.filledButtonTheme.style!;
    expect(
      buttonStyle.backgroundColor!.resolve(<WidgetState>{}),
      AppBrand.glow,
    );
    expect(
      buttonStyle.foregroundColor!.resolve(<WidgetState>{}),
      AppSurfaces.lightTextPrimary,
    );

    final elevatedStyle = theme.elevatedButtonTheme.style!;
    expect(
      elevatedStyle.backgroundColor!.resolve(<WidgetState>{}),
      AppBrand.glow,
    );
    expect(
      elevatedStyle.foregroundColor!.resolve(<WidgetState>{}),
      AppSurfaces.lightTextPrimary,
    );

    final metrics = AppTheme.metrics;
    expect(metrics.radiusCard.topLeft.x, scaleR(24));
    expect(metrics.radiusPanel.topLeft.x, scaleR(26));
    expect(metrics.radiusOverlay.topLeft.x, scaleR(28));

    final semantic = AppSemantic.of(tester.element(find.byType(SizedBox)));
    expect(semantic.onStatusBadge, const Color(0xFFFFFFFF));
  });
}
