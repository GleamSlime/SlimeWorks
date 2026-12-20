import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/collection/library/components/library_async_states.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_load_states.dart';
import 'package:slime_works/pages/novel_library/components/novel_library_states.dart';

import 'helpers/page_golden.dart';

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> pumpSkeleton(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 900),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Align(alignment: Alignment.topLeft, child: child),
          ),
        ),
      ),
    );
    // 骨架微光是无限循环动画，不能用 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  testWidgets('书库骨架沿用真实网格的列宽、比例、间距与卡片结构', (tester) async {
    await pumpSkeleton(
      tester,
      const SizedBox(
        width: 1000,
        height: 700,
        child: LibraryGridSkeleton(),
      ),
    );

    final m = AppTheme.metrics;
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('library-grid-skeleton')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
    expect(delegate.maxCrossAxisExtent, scaleW(200));
    expect(delegate.childAspectRatio, 0.65);
    expect(delegate.mainAxisSpacing, m.kSpace12);
    expect(delegate.crossAxisSpacing, m.kSpace12);
    expect(grid.padding, EdgeInsets.all(m.kSpace12));

    expect(
      find.byKey(const ValueKey('library-book-card-skeleton')),
      findsWidgets,
    );
    // 骨架统一为同一种卡片样式，不再按固定序号混入文件夹骨架造成视觉差异。
    expect(
      find.byKey(const ValueKey('library-folder-card-skeleton')),
      findsNothing,
    );
    // 书籍卡骨架保留封面、标签、收藏入口、标题/作者/进度与格式信息块。
    final book = find
        .byKey(const ValueKey('library-book-card-skeleton'))
        .first;
    expect(
      find.descendant(of: book, matching: find.byType(SkeletonLine)),
      findsAtLeastNWidgets(6),
    );
    expect(
      find.descendant(of: book, matching: find.byType(SkeletonCircle)),
      findsWidgets,
    );
  });

  testWidgets('书库网格骨架响应式列数与真实 maxExtent 一致', (tester) async {
    Future<int> columnsAt(double width) async {
      await pumpSkeleton(
        tester,
        SizedBox(width: width, height: 700, child: const LibraryGridSkeleton()),
      );
      final grid = tester.widget<GridView>(
        find.byKey(const ValueKey('library-grid-skeleton')),
      );
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
      // 与真实 SliverGridDelegateWithMaxCrossAxisExtent 同一规则：按可用宽度
      // 减左右 padding 后除以 maxExtent 向上取整。
      final usable = width - 2 * AppTheme.metrics.kSpace12;
      final count =
          (usable / (delegate.maxCrossAxisExtent + delegate.crossAxisSpacing))
              .ceil();
      return count;
    }

    final narrow = await columnsAt(390);
    final wide = await columnsAt(1200);
    expect(narrow, greaterThanOrEqualTo(1));
    expect(wide, greaterThan(narrow));
  });

  testWidgets('旧书库页骨架沿用 NovelCard 网格参数与卡片结构', (tester) async {
    await pumpSkeleton(
      tester,
      const SizedBox(
        width: 900,
        height: 700,
        child: NovelLibraryGridSkeleton(isNarrow: false),
      ),
    );

    final m = AppTheme.metrics;
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('novel-library-grid-skeleton')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
    expect(delegate.maxCrossAxisExtent, scaleW(200));
    expect(delegate.childAspectRatio, 0.65);
    expect(delegate.mainAxisSpacing, m.kSpace16);
    expect(delegate.crossAxisSpacing, m.kSpace16);
    expect(find.byKey(const ValueKey('novel-card-skeleton')), findsWidgets);
  });

  testWidgets('媒体浏览骨架复用镂空卡几何与响应式列宽', (tester) async {
    await pumpSkeleton(
      tester,
      const SizedBox(
        width: 1000,
        height: 700,
        child: MediaGridLoadingSkeleton(),
      ),
    );

    final m = AppTheme.metrics;
    final (_, cellWidth) = MediaCutoutGeometry.gridColumnsFor(1000);
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('media-browse-grid-skeleton')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
    expect(delegate.maxCrossAxisExtent, MediaCutoutGeometry.maxCellWidth);
    expect(
      delegate.childAspectRatio,
      closeTo(MediaCutoutGeometry.aspectFor(cellWidth), 0.0001),
    );
    expect(delegate.mainAxisSpacing, m.kSpace12);
    expect(delegate.crossAxisSpacing, m.kSpace12);
    expect(find.byType(SkeletonLine), findsWidgets);
    expect(find.byType(SkeletonCircle), findsWidgets);
  });

  testWidgets('媒体集合详情骨架按列数/瀑布流复用真实卡片比例', (tester) async {
    await pumpSkeleton(
      tester,
      const SizedBox(
        width: 900,
        height: 700,
        child: MediaCollectionLoadingSkeleton(columnCount: 3),
      ),
    );

    final m = AppTheme.metrics;
    final spacing = m.kSpace12;
    final cellWidth = (900 - 2 * spacing - spacing * 2) / 3;
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('media-collection-grid-skeleton')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 3);
    expect(delegate.mainAxisSpacing, spacing);
    expect(delegate.crossAxisSpacing, spacing);
    expect(
      delegate.childAspectRatio,
      closeTo(
        MediaCutoutGeometry.aspectFor(
          cellWidth,
          withFoot: false,
          titleLines: 2,
        ),
        0.0001,
      ),
    );

    await pumpSkeleton(
      tester,
      const SizedBox(
        width: 900,
        height: 700,
        child: MediaCollectionLoadingSkeleton(columnCount: 3, masonry: true),
      ),
    );
    expect(
      find.byKey(const ValueKey('media-collection-masonry-skeleton')),
      findsOneWidget,
    );
    expect(find.byType(SkeletonLine), findsWidgets);
  });
}
