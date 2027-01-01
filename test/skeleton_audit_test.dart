import 'package:flutter_motion_studio/flutter_motion_studio.dart'
    show SkeletonShimmer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/game_library/library/game_library_states.dart';
import 'package:slime_works/pages/location/widgets/location_skeleton.dart';
import 'package:slime_works/pages/mijia/mijia_stats_skeleton.dart';
import 'package:slime_works/pages/module_management_skeleton.dart';
import 'package:slime_works/pages/music_player/components/music_library_states.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_skeleton.dart';
import 'package:slime_works/pages/sentry_log/components/sentry_log_skeleton.dart';
import 'package:slime_works/pages/settings/components/manga_settings_skeleton.dart';
import 'package:slime_works/pages/settings/components/node_settings_skeleton.dart';

import 'helpers/page_golden.dart';

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> pumpSkeleton(
    WidgetTester tester,
    Widget child, {
    double width = 1200,
    double height = 800,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpAppPage(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, height: height, child: child),
      ),
      designSize: const Size(1920, 1080),
    );
    // 骨架微光无限循环，不能 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  testWidgets('虚拟定位骨架复用真实断点、左右栏宽度与地图高度', (tester) async {
    await pumpSkeleton(
      tester,
      const LocationSkeleton(),
      width: 1280,
      height: 800,
    );
    expect(find.byKey(const ValueKey('location-map-skeleton')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('location-controls-skeleton')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('location-history-skeleton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const LocationSkeleton(),
      width: 390,
      height: 844,
    );
    expect(find.byKey(const ValueKey('location-map-skeleton')), findsOneWidget);
    final mapSize = tester.getSize(
      find.byKey(const ValueKey('location-map-skeleton')),
    );
    expect(mapSize.height, 360);
    expect(tester.takeException(), isNull);
  });

  testWidgets('游戏库骨架列数/比例/间距与真实网格同源', (tester) async {
    await pumpSkeleton(
      tester,
      const GameLibraryGridSkeleton(),
      width: 1000,
      height: 700,
    );
    final m = AppTheme.metrics;
    final grid = tester.widget<GridView>(
      find.byKey(const ValueKey('game-library-grid-skeleton')),
    );
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, gameGridCrossAxisCount(1000));
    expect(delegate.childAspectRatio, kGameGridAspectRatio);
    expect(delegate.crossAxisSpacing, m.kSpace12);
    expect(delegate.mainAxisSpacing, m.kSpace12);
    expect(grid.padding, EdgeInsets.all(m.kSpace16));
    expect(find.byType(Card), findsNothing);
    expect(find.byType(Container), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('概览骨架包含头部、三个分区与默认组件卡片', (tester) async {
    await pumpSkeleton(
      tester,
      const DashboardSkeleton(),
      width: 1000,
      height: 800,
    );
    expect(find.byKey(const ValueKey('dashboard-skeleton')), findsOneWidget);
    // 5 张指标卡 + 3 张业务概览卡 + 6 张功能模块卡
    expect(find.byType(SkeletonCard), findsNWidgets(14));
    expect(
      find.byKey(const ValueKey('dashboard-skeleton-insight-0')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('音乐列表骨架按 dense ListTile 行排布', (tester) async {
    await pumpSkeleton(
      tester,
      const MusicListSkeleton(itemCount: 4),
      width: 600,
      height: 400,
    );
    expect(find.byKey(const ValueKey('music-list-skeleton')), findsOneWidget);
    expect(find.byType(SkeletonCircle), findsNWidgets(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('节点设置、漫画设置、模块管理、Sentry、统计页使用专用骨架', (tester) async {
    await pumpSkeleton(
      tester,
      const NodeSettingsSkeleton(),
      width: 500,
      height: 700,
    );
    expect(
      find.byKey(const ValueKey('node-settings-skeleton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const MangaSettingsSkeleton(),
      width: 720,
      height: 1200,
    );
    expect(
      find.byKey(const ValueKey('manga-settings-skeleton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const ModuleManagementSkeleton(itemCount: 3),
      width: 700,
      height: 700,
    );
    expect(
      find.byKey(const ValueKey('module-management-skeleton')),
      findsOneWidget,
    );
    expect(find.byType(Card), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const SentryLogListSkeleton(itemCount: 4),
      width: 700,
      height: 700,
    );
    expect(
      find.byKey(const ValueKey('sentry-log-list-skeleton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const PowerStatsSkeleton(),
      width: 1000,
      height: 800,
    );
    expect(
      find.byKey(const ValueKey('power-stats-skeleton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const MijiaStatsSkeleton(),
      width: 1000,
      height: 800,
    );
    expect(find.byKey(const ValueKey('mijia-stats-skeleton')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('骨架微光使用组件库 SkeletonShimmer，减少动效时退回静态占位', (tester) async {
    await pumpSkeleton(
      tester,
      const ListSkeleton(itemCount: 2),
      width: 500,
      height: 400,
    );
    expect(find.byType(SkeletonShimmer), findsWidgets);
    expect(find.byType(SkeletonLine), findsWidgets);
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: ListSkeleton(itemCount: 2),
      ),
      width: 500,
      height: 400,
    );
    expect(find.byType(SkeletonShimmer), findsNothing);
    expect(find.byType(SkeletonLine), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧 SkeletonBox 同样走组件库 SkeletonShimmer', (tester) async {
    await pumpSkeleton(
      tester,
      const SkeletonBox(width: 80, height: 12),
      width: 300,
      height: 200,
    );
    expect(find.byType(SkeletonShimmer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
