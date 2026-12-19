import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/game_library_service.dart';
import 'package:slime_works/core/services/game_process_tracker.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_header.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_moegirl_panel.dart';
import 'package:slime_works/pages/game_library/detail/game_detail_screen.dart';
import 'package:slime_works/pages/game_library/library/game_library_screen.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/pages/game_library/models/game_library_tab.dart';

import 'helpers/page_golden.dart';

class _FakeDetailGameLibraryService implements GameLibraryService {
  GameItem? game;

  @override
  Future<void> init() async {}

  @override
  Future<GameItem?> getGameById(String gameId) async => game;

  @override
  Future<List<PlaySession>> getPlaySessionsByGameId(String gameId) async =>
      <PlaySession>[];

  @override
  Future<GameProgress?> getProgressByGameId(String gameId) async => null;

  @override
  Future<List<GameCategory>> getCategories() async => <GameCategory>[];

  @override
  Future<Set<String>> getCategoryIdsByGameId(String gameId) async => <String>{};

  @override
  Future<GameLibrarySettings> getSettings() async =>
      GameLibrarySettings.defaultValue();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUnifiedGameLibraryService implements GameLibraryService {
  GameItem? _game;

  GameItem get game => _game ??= GameItem(
    id: 'g1',
    name: '测试游戏',
    coverPath: '',
    company: '测试工作室',
    summary: '简介',
    rating: 8.5,
    releaseDate: '2026-01-01',
    path: '',
    status: GameStatus.playing,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    totalPlayTimeSec: 3660,
  );

  @override
  Future<void> init() async {}

  @override
  Future<List<GameItem>> getGames() async => <GameItem>[game];

  @override
  Future<Set<String>> getFavoriteIds() async => <String>{'g1'};

  @override
  Future<List<GameCategory>> getCategories() async => <GameCategory>[
    GameCategory(
      id: 'c1',
      name: 'RPG',
      emoji: '🎮',
      isSystem: false,
      createdAt: DateTime(2026),
      gameCount: 1,
    ),
  ];

  @override
  Future<GameLibraryHomeData> getHomeData() async => GameLibraryHomeData(
    lastPlayedGame: game,
    todayPlayTimeSec: 1200,
    weekPlayTimeSec: 5400,
    totalGames: 1,
    totalPlayTimeSec: 3660,
  );

  @override
  Future<GameStatsData> getStats({
    required DateTime start,
    required DateTime end,
  }) async => GameStatsData(
    totalPlayTimeSec: 3660,
    sessionCount: 3,
    timeline: <DayPlayTime>[
      DayPlayTime(date: DateTime(2026, 12, 18), durationSec: 1800),
      DayPlayTime(date: DateTime(2026, 12, 19), durationSec: 1860),
    ],
  );

  @override
  Future<GameLibrarySettings> getSettings() async =>
      GameLibrarySettings.defaultValue();

  @override
  Future<void> updateSettings(GameLibrarySettings next) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GameItem _detailGame() => GameItem(
  id: 'g1',
  name: '',
  coverPath: '',
  company: '',
  summary: '',
  rating: 0,
  releaseDate: '',
  path: '',
  status: GameStatus.notStarted,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  totalPlayTimeSec: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Get.reset();
  });
  tearDown(Get.reset);

  group('GameLibraryTab 查询参数解析', () {
    test('旧路由 tab 值映射到对应页签，未知值回落游戏库列表', () {
      expect(GameLibraryTab.fromQuery('home'), GameLibraryTab.overview);
      expect(GameLibraryTab.fromQuery('overview'), GameLibraryTab.overview);
      expect(GameLibraryTab.fromQuery('library'), GameLibraryTab.library);
      expect(GameLibraryTab.fromQuery('categories'), GameLibraryTab.categories);
      expect(GameLibraryTab.fromQuery('stats'), GameLibraryTab.stats);
      expect(GameLibraryTab.fromQuery('settings'), GameLibraryTab.settings);
      expect(GameLibraryTab.fromQuery(null), GameLibraryTab.library);
      expect(GameLibraryTab.fromQuery('unknown'), GameLibraryTab.library);
      expect(
        GameLibraryTab.values.map((GameLibraryTab tab) => tab.label).toList(),
        <String>['概览', '游戏库', '分类', '统计', '设置'],
      );
    });
  });

  group('统一游戏页', () {
    late _FakeUnifiedGameLibraryService service;

    setUp(() {
      service = _FakeUnifiedGameLibraryService();
      getIt.registerSingleton<GameLibraryService>(service);
      getIt.registerSingleton<GameProcessTracker>(
        GameProcessTracker(service: service),
      );
    });

    tearDown(() {
      getIt.unregister<GameLibraryService>();
      getIt.unregister<GameProcessTracker>();
    });

    testWidgets('单页五页签可切换并保留全部功能入口', (tester) async {
      await pumpAppPage(
        tester,
        const GameLibraryScreen(),
        size: const Size(1400, 900),
        designSize: const Size(1400, 900),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AppPillTabBar), findsOneWidget);
      expect(find.text('测试游戏'), findsOneWidget);

      // 悬停与选中同一项时，高亮层矩形、内边距、圆角与字重保持一致。
      final Finder categoryTab = find.byKey(const ValueKey('app-pill-tab-分类'));
      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(categoryTab));
      await tester.pumpAndSettle();
      Rect highlightRectOf(String label) => tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey('app-pill-tab-$label')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      AnimatedContainer highlightBoxOf(String label) =>
          tester.widget<AnimatedContainer>(
            find.descendant(
              of: find.byKey(ValueKey('app-pill-tab-$label')),
              matching: find.byType(AnimatedContainer),
            ),
          );
      final Rect hoverRect = highlightRectOf('分类');
      final AnimatedContainer hoverBox = highlightBoxOf('分类');
      final FontWeight? hoverWeight =
          tester.widget<Text>(find.text('分类')).style?.fontWeight;
      await tester.tap(categoryTab);
      await tester.pumpAndSettle();
      expect(find.text('RPG'), findsOneWidget);
      expect(highlightRectOf('分类'), hoverRect);
      final AnimatedContainer selectedBox = highlightBoxOf('分类');
      expect(selectedBox.padding, hoverBox.padding);
      expect(
        (selectedBox.decoration! as BoxDecoration).borderRadius,
        (hoverBox.decoration! as BoxDecoration).borderRadius,
      );
      expect(
        tester.widget<Text>(find.text('分类')).style?.fontWeight,
        hoverWeight,
      );

      await tester.tap(find.byKey(const ValueKey('app-pill-tab-概览')));
      await tester.pumpAndSettle();
      expect(find.text('今日游玩'), findsOneWidget);
      expect(find.text('继续游玩'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-pill-tab-分类')));
      await tester.pumpAndSettle();
      expect(find.text('RPG'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-pill-tab-统计')));
      await tester.pumpAndSettle();
      expect(find.text('会话次数'), findsOneWidget);
      expect(find.text('日维度趋势'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-pill-tab-设置')));
      await tester.pumpAndSettle();
      expect(find.text('功能开关'), findsOneWidget);
      expect(find.text('数据备份'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄屏统一游戏页不溢出', (tester) async {
      await pumpAppPage(
        tester,
        const GameLibraryScreen(initialTab: GameLibraryTab.overview),
        size: const Size(390, 844),
        designSize: const Size(390, 844),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AppPillTabBar), findsOneWidget);
      expect(find.text('今日游玩'), findsOneWidget);
    });

    testWidgets('窄屏游戏库五页签文字可见且可横向滚动不换行', (tester) async {
      await pumpAppPage(
        tester,
        const GameLibraryScreen(),
        size: const Size(390, 844),
        designSize: const Size(390, 844),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Finder bar = find.byType(AppPillTabBar);
      for (final String label in <String>['概览', '游戏库', '分类', '统计', '设置']) {
        final Finder text = find.descendant(of: bar, matching: find.text(label));
        expect(text, findsOneWidget, reason: label);
        expect(tester.getRect(text).height, greaterThan(8), reason: label);
      }
      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.descendant(of: bar, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
    });
  });

  group('AppPillTabBar 应用风格页签', () {
    testWidgets('选中与悬停都走圆角状态层，不使用 Material TabBar 与分割线', (tester) async {
      int selected = 0;
      await pumpAppPage(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setState) {
            return Center(
              child: AppPillTabBar(
                items: const <AppTabItem>[
                  AppTabItem(label: '统计', key: ValueKey('pill-stats')),
                  AppTabItem(label: '编辑', key: ValueKey('pill-edit')),
                ],
                selectedIndex: selected,
                onSelected: (int index) => setState(() => selected = index),
              ),
            );
          },
        ),
        size: const Size(600, 240),
        designSize: const Size(600, 240),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(Divider), findsNothing);

      BoxDecoration decorationOf(String key) {
        final AnimatedContainer container = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(AnimatedContainer),
          ),
        );
        return container.decoration! as BoxDecoration;
      }

      final BuildContext barContext = tester.element(find.byType(AppPillTabBar));
      final AppSemantic s = AppSemantic.of(barContext);
      BoxDecoration indicatorDecoration() {
        final DecoratedBox box = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('app-pill-tab-indicator')),
        );
        return box.decoration as BoxDecoration;
      }

      expect(indicatorDecoration().color, s.accentContainer);
      expect(decorationOf('pill-stats').color, Colors.transparent);
      expect(decorationOf('pill-edit').color, Colors.transparent);

      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('pill-edit'))));
      await tester.pumpAndSettle();
      expect(decorationOf('pill-edit').color, s.surfaceHover);

      await tester.tap(find.byKey(const ValueKey('pill-edit')));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(indicatorDecoration().color, s.accentContainer);
      expect(
        tester.getRect(find.byKey(const ValueKey('app-pill-tab-indicator'))),
        tester.getRect(
          find.descendant(
            of: find.byKey(const ValueKey('pill-edit')),
            matching: find.byType(AnimatedContainer),
          ),
        ),
      );
      expect(decorationOf('pill-edit').color, Colors.transparent);
      expect(decorationOf('pill-stats').color, Colors.transparent);
    });
  });

  group('游戏详情页重构', () {
    late _FakeDetailGameLibraryService service;

    setUp(() {
      service = _FakeDetailGameLibraryService()..game = _detailGame();
      getIt.registerSingleton<GameLibraryService>(service);
      getIt.registerSingleton<GameProcessTracker>(
        GameProcessTracker(service: service),
      );
    });

    tearDown(() {
      getIt.unregister<GameLibraryService>();
      getIt.unregister<GameProcessTracker>();
    });

    testWidgets('宽屏百科位于右侧并占据约 4/6 宽度，页签无底部分割线', (tester) async {
      await pumpAppPage(
        tester,
        const GameDetailScreen(gameId: 'g1'),
        size: const Size(1400, 900),
        designSize: const Size(1400, 900),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(GameDetailHeader), findsOneWidget);
      expect(find.byType(GameDetailMoegirlPanel), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AppPillTabBar),
          matching: find.byType(Divider),
        ),
        findsNothing,
      );

      final Size leftSize = tester.getSize(find.byType(GameDetailHeader));
      final Size rightSize = tester.getSize(find.byType(GameDetailMoegirlPanel));
      final double ratio = rightSize.width / (leftSize.width + rightSize.width);
      expect(ratio, closeTo(4 / 6, 0.02));
      expect(rightSize.width, greaterThan(leftSize.width * 1.9));

      // 详情页签文字可见，hover 走公共组件水洗层。
      for (final String label in <String>['统计', '编辑', '启动', '分类', '进度']) {
        expect(tester.getRect(find.text(label)).height, greaterThan(8), reason: label);
      }
      final BuildContext barContext = tester.element(find.byType(AppPillTabBar));
      final AppSemantic s = AppSemantic.of(barContext);
      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('app-pill-tab-编辑'))));
      await tester.pumpAndSettle();
      final Finder editTab = find.byKey(const ValueKey('app-pill-tab-编辑'));
      final AnimatedContainer hovered = tester.widget<AnimatedContainer>(
        find.descendant(of: editTab, matching: find.byType(AnimatedContainer)),
      );
      expect((hovered.decoration! as BoxDecoration).color, s.surfaceHover);
      final Rect hoverRect = tester.getRect(
        find.descendant(of: editTab, matching: find.byType(AnimatedContainer)),
      );
      final FontWeight? hoverWeight =
          tester.widget<Text>(find.text('编辑')).style?.fontWeight;
      await tester.tap(editTab);
      await tester.pumpAndSettle();
      final AnimatedContainer selected = tester.widget<AnimatedContainer>(
        find.descendant(of: editTab, matching: find.byType(AnimatedContainer)),
      );
      final DecoratedBox indicator = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('app-pill-tab-indicator')),
      );
      expect((indicator.decoration as BoxDecoration).color, s.accentContainer);
      expect((selected.decoration! as BoxDecoration).color, Colors.transparent);
      expect(tester.getRect(find.byKey(const ValueKey('app-pill-tab-indicator'))), hoverRect);
      expect(
        tester.getRect(
          find.descendant(of: editTab, matching: find.byType(AnimatedContainer)),
        ),
        hoverRect,
      );
      expect(selected.padding, hovered.padding);
      expect(
        (selected.decoration! as BoxDecoration).borderRadius,
        (hovered.decoration! as BoxDecoration).borderRadius,
      );
      expect(tester.widget<Text>(find.text('编辑')).style?.fontWeight, hoverWeight);
      await _flushDetailDisposeTimer(tester);
    });

    testWidgets('窄屏不溢出并保留统计页签', (tester) async {
      await pumpAppPage(
        tester,
        const GameDetailScreen(gameId: 'g1'),
        size: const Size(390, 844),
        designSize: const Size(390, 844),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(AppPillTabBar), findsOneWidget);
      expect(find.text('统计'), findsOneWidget);
      await _flushDetailDisposeTimer(tester);
    });
  });
}

/// 卸载详情页并推进动画计时器，避免离开页面的背景清理延时留在测试尾部。
Future<void> _flushDetailDisposeTimer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}
