import 'package:flutter/services.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('纸张派生色板', () {
    test('面板色比纸张更有层次且石墨仍可辨认', () {
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.snow),
        const Color(0xFFF3F5F7),
      );
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.parchment),
        const Color(0xFFF2E8CD),
      );
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.mint),
        const Color(0xFFC2E3C5),
      );
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.sky),
        const Color(0xFFC8DCF2),
      );
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.graphite),
        const Color(0xFF2E2E2E),
      );
      expect(
        AppReaderPaper.panelFor(AppReaderPaper.snow),
        isNot(AppReaderPaper.snow),
      );
      expect(AppReaderPaper.isDark(AppReaderPaper.graphite), isTrue);
      expect(AppReaderPaper.isDark(AppReaderPaper.parchment), isFalse);
    });

    test('强调色沿用 RK 的四档纸张配色', () {
      expect(
        AppReaderPaper.accentFor(AppReaderPaper.snow),
        const Color(0xFF00BFA6),
      );
      expect(
        AppReaderPaper.accentFor(AppReaderPaper.parchment),
        const Color(0xFFE4AD20),
      );
      expect(
        AppReaderPaper.accentFor(AppReaderPaper.mint),
        const Color(0xFF52AA5A),
      );
      expect(
        AppReaderPaper.accentFor(AppReaderPaper.sky),
        const Color(0xFF46A0FF),
      );
    });

    test('次级文字保持实色且与纸张有足够差异', () {
      for (final paper in [
        AppReaderPaper.snow,
        AppReaderPaper.parchment,
        AppReaderPaper.mint,
        AppReaderPaper.sky,
        AppReaderPaper.graphite,
      ]) {
        final secondary = AppReaderPaper.secondaryForegroundFor(paper);
        expect(secondary.a, 1.0);
        expect(secondary, isNot(paper));
      }
    });
  });

  group('ReaderPaperTheme', () {
    testWidgets('石墨纸张把界面语义、图标与状态栏翻成亮色', (tester) async {
      late AppSemantic semantic;
      late ThemeData theme;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: ReaderPaperTheme(
            paperColor: AppReaderPaper.graphite,
            child: Builder(
              builder: (context) {
                semantic = AppSemantic.of(context);
                theme = Theme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(semantic.isDark, isTrue);
      expect(semantic.canvas, AppReaderPaper.graphite);
      expect(
        semantic.textPrimary,
        AppReaderPaper.foregroundFor(AppReaderPaper.graphite),
      );
      expect(theme.brightness, Brightness.dark);
      expect(theme.iconTheme.color, semantic.textPrimary);
      expect(theme.dividerColor, semantic.hairline);
      expect(theme.scaffoldBackgroundColor, AppReaderPaper.graphite);

      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(region.value.statusBarIconBrightness, Brightness.light);
      expect(region.value.statusBarBrightness, Brightness.dark);
    });

    testWidgets('羊皮纸沿用亮色状态栏并给出纸张强调色', (tester) async {
      late AppSemantic semantic;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ReaderPaperTheme(
            paperColor: AppReaderPaper.parchment,
            child: Builder(
              builder: (context) {
                semantic = AppSemantic.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      expect(semantic.isDark, isFalse);
      expect(semantic.accent, const Color(0xFFE4AD20));
      expect(semantic.surface, const Color(0xFFF2E8CD));

      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(region.value.statusBarIconBrightness, Brightness.dark);
      expect(region.value.statusBarBrightness, Brightness.light);
    });

    testWidgets('底部导航选中色与图标色跟随纸张', (tester) async {
      await tester.pumpWidget(
        ScreenMetricsScope(
          designSize: const Size(390, 844),
          builder: (_, _) => MaterialApp(
            home: ReaderPaperTheme(
              paperColor: AppReaderPaper.parchment,
              child: Scaffold(
                body: ReaderBottomBar(
                  backgroundColor: AppReaderPaper.parchment,
                  selectedIndex: 0,
                  onCatalogPressed: () {},
                  onNotesPressed: () {},
                  onSettingsPressed: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final selected = tester.widget<Text>(find.text('目录'));
      final unselected = tester.widget<Text>(find.text('设置'));
      expect(
        selected.style?.color,
        AppReaderPaper.accentFor(AppReaderPaper.parchment),
      );
      expect(
        unselected.style?.color,
        AppReaderPaper.foregroundFor(AppReaderPaper.parchment),
      );
    });
  });
}
