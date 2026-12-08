import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/theme/app_accent_preset.dart';
import 'package:slime_works/core/theme/app_atmosphere.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/settings/components/theme_settings_tab.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppTheme.accentPresetObs.value = AppAccentPreset.amber;
  });

  tearDown(() {
    AppTheme.accentPresetObs.value = AppAccentPreset.amber;
  });

  test('预设注册表包含默认琥珀，未知持久化值安全回退', () {
    expect(AppAccentPreset.values.map((p) => p.id), [
      'amber',
      'ocean',
      'forest',
      'violet',
    ]);
    expect(AppAccentPreset.byId('unknown'), AppAccentPreset.amber);
    expect(AppAccentPreset.byId('ocean'), AppAccentPreset.ocean);
  });

  testWidgets('启动时恢复已保存的主题色', (tester) async {
    SharedPreferences.setMockInitialValues({'accent_preset_id': 'violet'});
    await AppTheme.loadSavedTheme();
    expect(AppTheme.accentPresetObs.value, AppAccentPreset.violet);
  });

  testWidgets('切换预设会同时改变语义色、主按钮和氛围色', (tester) async {
    AppTheme.accentPresetObs.value = AppAccentPreset.ocean;

    final light = AppTheme.buildCustomLight(1);
    final lightSemantic = light.extension<AppSemantic>()!;
    final lightAtmosphere = light.extension<AppAtmosphere>()!;
    expect(lightSemantic.accent, AppAccentPreset.ocean.lightAccent);
    expect(lightSemantic.accentText, AppAccentPreset.ocean.lightText);
    expect(
      light.elevatedButtonTheme.style?.backgroundColor?.resolve({}),
      AppAccentPreset.ocean.lightButton,
    );
    expect(lightAtmosphere.accent, AppAccentPreset.ocean.lightAccent);

    final dark = AppTheme.buildCustomDark(1);
    final darkSemantic = dark.extension<AppSemantic>()!;
    final darkAtmosphere = dark.extension<AppAtmosphere>()!;
    expect(darkSemantic.accent, AppAccentPreset.ocean.darkAccent);
    expect(darkSemantic.accentText, AppAccentPreset.ocean.darkAccent);
    expect(darkAtmosphere.accent, AppAccentPreset.ocean.darkAccent);
    expect(
      dark.colorScheme.onPrimary,
      AppAccentPreset.ocean.darkButtonOn,
    );
    expect(
      _contrastRatio(dark.colorScheme.onPrimary, dark.colorScheme.primary),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('所有预设的正文强调字与实心按钮文字满足 AA 对比度', () {
    for (final preset in AppAccentPreset.values) {
      final light = preset.resolveSemantic(AppSemantic.light);
      final dark = preset.resolveSemantic(AppSemantic.dark);
      expect(
        _contrastRatio(light.accentText, light.canvas),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 亮色正文强调字对比度不足',
      );
      expect(
        _contrastRatio(dark.accentText, dark.canvas),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 暗色正文强调字对比度不足',
      );
      // 实心选中底在亮/暗模式都使用深色底 + 白字。
      expect(
        _contrastRatio(light.accentOn, light.accentSolid),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 亮色实心按钮对比度不足',
      );
      expect(
        _contrastRatio(dark.accentOn, dark.accentSolid),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 暗色实心按钮对比度不足',
      );
      expect(
        _contrastRatio(
          preset.buttonOnFor(false),
          preset.buttonFor(false),
        ),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 亮色主按钮对比度不足',
      );
      expect(
        _contrastRatio(preset.buttonOnFor(true), preset.buttonFor(true)),
        greaterThanOrEqualTo(4.5),
        reason: '${preset.id} 暗色主按钮对比度不足',
      );
    }
  });

  testWidgets('暗色模式下所有预设都使用各自的强调色与可读前景', (tester) async {
    tester.view.physicalSize = const Size(375, 815);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final preset in AppAccentPreset.values) {
      AppTheme.accentPresetObs.value = preset;
      await tester.pumpWidget(
        ScreenMetricsScope(
          designSize: const Size(375, 815),
          builder: (context, _) {
            AppTheme.resetMetrics();
            return MaterialApp(
              theme: AppTheme.buildCustomDark(1),
              home: Scaffold(
                body: TextButton(onPressed: () {}, child: const Text('主题色测试')),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.text('主题色测试'));
      final semantic = AppSemantic.of(context);
      expect(semantic.isDark, isTrue);
      expect(semantic.accent, preset.darkAccent);
      expect(
        _contrastRatio(semantic.accentText, semantic.canvas),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets('设置页点击主题色后即时生效并持久化', (tester) async {
    tester.view.physicalSize = const Size(375, 815);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return Obx(() {
            AppTheme.accentPresetObs.value;
            return MaterialApp(
              theme: AppTheme.buildCustomLight(1),
              home: const Scaffold(body: ThemeSettingsTab()),
            );
          });
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('accent-preset-ocean')));
    await tester.pumpAndSettle();

    expect(AppTheme.accentPresetObs.value, AppAccentPreset.ocean);
    final context = tester.element(find.byType(ThemeSettingsTab));
    expect(AppSemantic.of(context).accent, AppAccentPreset.ocean.lightAccent);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('accent_preset_id'), 'ocean');
  });
}
