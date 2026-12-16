import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';
import 'package:slime_works/pages/manga/components/manga_list_skeleton.dart';

Future<void> pumpSkeleton(
  WidgetTester tester,
  Widget child, {
  required Size size,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: size,
      builder: (context, _) {
        AppTheme.resetMetrics();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SizedBox(
              width: size.width,
              height: size.height,
              child: child,
            ),
          ),
        );
      },
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
}

void main() {
  testWidgets('漫画网格骨架按手机宽度保持三列且卡片等高', (tester) async {
    const width = 375.0;
    await pumpSkeleton(
      tester,
      const MangaComicGridSkeleton(itemCount: 9),
      size: const Size(width, 700),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(MangaComicCardSkeleton), findsWidgets);
    expect(find.byType(MangaComicCardLayout), findsWidgets);

    final cards = find.byType(MangaComicCardSkeleton);
    final firstTop = tester.getTopLeft(cards.at(0)).dy;
    final secondTop = tester.getTopLeft(cards.at(1)).dy;
    final thirdTop = tester.getTopLeft(cards.at(2)).dy;
    final fourthTop = tester.getTopLeft(cards.at(3)).dy;
    expect(secondTop, closeTo(firstTop, 0.5));
    expect(thirdTop, closeTo(firstTop, 0.5));
    expect(fourthTop, greaterThan(firstTop));

    final m = appMetrics;
    final contentWidth = mangaGridContentWidth(width, EdgeInsets.all(m.kSpace16));
    final expectedColumns = mangaGridColumnsFor(contentWidth);
    expect(expectedColumns, kMangaGridPhoneColumns);
    final cardWidth =
        (contentWidth - m.kSpace8 * (expectedColumns - 1)) / expectedColumns;
    final context = tester.element(cards.first);
    final cardSize = tester.getSize(cards.first);
    expect(cardSize.width, closeTo(cardWidth, 0.5));
    expect(
      cardSize.height,
      closeTo(mangaComicCardHeight(context, cardWidth), 0.5),
    );
  });

  testWidgets('漫画网格骨架在平板与桌面宽度跟随列数变化', (tester) async {
    for (final width in [768.0, 1440.0]) {
      await pumpSkeleton(
        tester,
        const MangaComicGridSkeleton(itemCount: 12),
        size: Size(width, 900),
      );
      expect(tester.takeException(), isNull);
      final contentWidth = mangaGridContentWidth(
        width,
        EdgeInsets.all(appMetrics.kSpace16),
      );
      final columns = mangaGridColumnsFor(contentWidth);
      expect(
        columns,
        width <= 1024 ? kMangaGridTabletColumns : greaterThanOrEqualTo(kMangaGridMinDesktopColumns),
      );
      final cards = find.byType(MangaComicCardSkeleton);
      final firstTop = tester.getTopLeft(cards.at(0)).dy;
      final sameRowTop = tester.getTopLeft(cards.at(columns - 1)).dy;
      final nextRowTop = tester.getTopLeft(cards.at(columns)).dy;
      expect(sameRowTop, closeTo(firstTop, 0.5));
      expect(nextRowTop, greaterThan(firstTop));
    }
  });

  testWidgets('漫画首页骨架包含精选横排与随机推荐网格', (tester) async {
    await pumpSkeleton(
      tester,
      const MangaHomeSkeleton(),
      size: const Size(375, 812),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(AppSkeleton), findsOneWidget);
    expect(find.byType(MangaComicCardSkeleton), findsAtLeastNWidgets(4));
  });
}
