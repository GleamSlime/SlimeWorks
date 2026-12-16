import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_detail_layout.dart';
import 'package:slime_works/pages/manga/components/manga_comic_detail_skeleton.dart';

import 'helpers/page_golden.dart';

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> pumpDetail(
    WidgetTester tester,
    Widget child, {
    Size designSize = const Size(1440, 900),
    double width = 720,
  }) async {
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: designSize,
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );
    // 骨架微光是无限循环动画，不能用 pumpAndSettle 等待。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  testWidgets('漫画详情骨架复用真实布局组件并按同一顺序排布', (tester) async {
    await pumpDetail(tester, const MangaComicDetailSkeleton());

    expect(find.byType(AppSkeleton), findsOneWidget);
    expect(find.byType(MangaDetailCard), findsNWidgets(3));
    expect(find.byType(MangaDetailHeaderFrame), findsOneWidget);
    expect(find.byType(MangaDetailCover), findsOneWidget);
    expect(find.byType(MangaDetailActionButton), findsNWidgets(3));
    expect(find.byType(MangaDetailChapterHeader), findsOneWidget);
    expect(find.byType(MangaDetailChapterButton), findsNWidgets(8));

    // 头部卡片、简介卡片、Tags+元数据卡片必须从上到下顺序出现
    final headerTop = tester
        .getTopLeft(find.byType(MangaDetailHeaderFrame))
        .dy;
    final actionTop = tester
        .getTopLeft(find.byType(MangaDetailActionButton).first)
        .dy;
    final tagsTop = tester.getTopLeft(find.byType(MangaDetailChapterHeader)).dy;
    expect(headerTop, lessThan(actionTop));
    expect(actionTop, lessThan(tagsTop));

    // 封面保持 3:4 比例
    final cover = tester.getSize(find.byType(MangaDetailCover));
    expect(
      cover.height / cover.width,
      closeTo(4 / 3, 0.01),
    );
  });

  testWidgets('漫画详情骨架互动按钮与真实按钮等高', (tester) async {
    await pumpDetail(
      tester,
      Row(
        children: [
          Expanded(
            child: MangaDetailActionButton(
              key: const ValueKey('real-manga-action'),
              icon: StrokeIcons.star,
              label: '128',
            ),
          ),
          SizedBox(width: AppTheme.metrics.kSpace8),
          Expanded(
            child: MangaDetailActionButton(
              key: const ValueKey('skeleton-manga-action'),
              icon: StrokeIcons.star,
              label: '128',
              placeholder: true,
            ),
          ),
        ],
      ),
    );

    final real = tester.getSize(
      find.byKey(const ValueKey('real-manga-action')),
    );
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-manga-action')),
    );
    expect(skeleton, equals(real));
  });

  testWidgets('漫画详情章节骨架与真实章节按钮同高', (tester) async {
    await pumpDetail(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 240,
            child: MangaDetailChapterButton(
              key: const ValueKey('real-manga-chapter'),
              title: '第 1 话',
              onTap: () {},
            ),
          ),
          SizedBox(height: AppTheme.metrics.kSpace8),
          const SizedBox(
            width: 240,
            child: MangaDetailChapterButton(
              key: ValueKey('skeleton-manga-chapter'),
              placeholder: true,
            ),
          ),
        ],
      ),
    );

    final real = tester.getSize(
      find.byKey(const ValueKey('real-manga-chapter')),
    );
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-manga-chapter')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));
  });
}
