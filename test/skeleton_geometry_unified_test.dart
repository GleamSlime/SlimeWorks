import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card.dart';
import 'package:slime_works/pages/manga/components/manga_home_sections.dart';
import 'package:slime_works/pages/manga/components/manga_list_skeleton.dart';
import 'package:slime_works/pages/manga/manga_home_screen.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/settings/components/manga_settings_layout.dart';
import 'package:slime_works/pages/settings/components/manga_settings_skeleton.dart';
import 'package:slime_works/pages/settings/components/manga_settings_tab.dart';

import 'helpers/page_golden.dart';

MangaComic _comic(String id) => MangaComic.fromJson({
  '_id': id,
  'title': '测试漫画 $id',
  'author': '作者',
  'thumb': {'path': '$id.jpg', 'fileServer': 'https://img.example'},
  'categories': const ['日常'],
  'epsCount': 12,
  'finished': false,
});

/// 首页联调桩：用 Completer 控制两个区块的到达顺序。
class _HomeMangaService implements MangaService {
  final collections = Completer<List<MangaCollection>>();
  final randomComics = Completer<List<MangaComic>>();

  @override
  bool get isLoggedIn => true;

  @override
  MangaUser? get currentUser => const MangaUser(
    id: 'u1',
    email: 'user@example.com',
    name: '测试用户',
    title: '测试',
    status: 'active',
    level: 1,
    exp: 0,
    isPunched: false,
  );

  @override
  Future<List<MangaCollection>> getCollections() => collections.future;

  @override
  Future<List<MangaComic>> getRandomComics() => randomComics.future;

  @override
  void prefetchImages(List<MangaImage> images) {}

  @override
  Future<Uint8List> fetchImageBytes(MangaImage image) =>
      Completer<Uint8List>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 设置页桩：返回默认配置，账号未登录。
class _SettingsMangaService implements MangaService {
  @override
  bool get isLoggedIn => false;

  @override
  MangaUser? get currentUser => null;

  @override
  Future<MangaChannelMode> getSavedChannel() async => MangaChannelMode.direct;

  @override
  Future<String> getSavedCustomIp() async => '';

  @override
  Future<String> getSavedProxy() async => '';

  @override
  Future<String> getSavedImageServer() async => 'storage1.picacomic.com';

  @override
  Future<void> setChannel(
    MangaChannelMode mode, {
    String customIp = '',
  }) async {}

  @override
  Future<void> setProxy(String proxyUrl) async {}

  @override
  Future<void> setImageServer(String server) async {}

  @override
  Future<void> logout() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> settleTransition(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 360));
  }

  List<Rect> rectsOf(WidgetTester tester, Finder finder) {
    final count = finder.evaluate().length;
    return [for (var i = 0; i < count; i++) tester.getRect(finder.at(i))];
  }

  List<Rect> sortedRects(WidgetTester tester, Finder finder) {
    final rects = rectsOf(tester, finder);
    rects.sort((a, b) {
      final dy = a.top.compareTo(b.top);
      return dy != 0 ? dy : a.left.compareTo(b.left);
    });
    return rects;
  }

  void expectRectsClose(List<Rect> actual, List<Rect> expected) {
    expect(actual.length, expected.length);
    for (var i = 0; i < expected.length; i++) {
      expect(actual[i].left, closeTo(expected[i].left, 0.5));
      expect(actual[i].top, closeTo(expected[i].top, 0.5));
      expect(actual[i].width, closeTo(expected[i].width, 0.5));
      expect(actual[i].height, closeTo(expected[i].height, 0.5));
    }
  }

  testWidgets('Manga 首页骨架、部分数据、完整数据关键元素位置与尺寸一致', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = _HomeMangaService();
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(1440);
    getIt.registerSingleton<MangaService>(service);
    // DesktopTopBar 需要 SidebarController，测试结束卸载页面后清理。
    Get.put<SidebarController>(SidebarController());
    addTearDown(() async {
      await unmountPage(tester);
      Get.delete<SidebarController>(force: true);
      if (getIt.isRegistered<MangaService>()) {
        await getIt.unregister<MangaService>();
      }
    });

    await pumpAppPage(
      tester,
      const MangaHomeScreen(),
      size: const Size(1440, 900),
      designSize: const Size(1920, 1080),
      withTopBar: true,
    );
    await settleTransition(tester);
    expect(tester.takeException(), isNull);

    // 骨架态：两个区块、一个推荐集占位与铺满首屏的随机网格。
    final skeletonHeaders = rectsOf(tester, find.byType(MangaSectionHeader));
    expect(skeletonHeaders, hasLength(2));
    final skeletonCollectionSection = tester.getRect(
      find.byType(MangaCollectionSection),
    );
    final randomHeader = skeletonHeaders[1];
    final skeletonCards = sortedRects(
      tester,
      find.byType(MangaComicCardSkeleton),
    );
    final skeletonCollectionCards = skeletonCards
        .where((r) => r.top < randomHeader.top)
        .toList();
    final skeletonGridCards = skeletonCards
        .where((r) => r.top > randomHeader.bottom)
        .toList();
    expect(skeletonCollectionCards, hasLength(4));
    final firstRowCount = skeletonGridCards
        .where((r) => (r.top - skeletonGridCards.first.top).abs() < 0.5)
        .length;
    expect(firstRowCount, greaterThanOrEqualTo(2));
    expect(skeletonGridCards.length, greaterThanOrEqualTo(firstRowCount * 2));

    // 部分数据：推荐集合先到达，已加载区块原尺寸替换，随机区块继续占位。
    service.collections.complete([
      MangaCollection(
        title: '编辑推荐',
        comics: List.generate(4, (i) => _comic('c$i')),
      ),
    ]);
    await settleTransition(tester);
    expect(tester.takeException(), isNull);
    expectRectsClose(
      rectsOf(tester, find.byType(MangaSectionHeader)),
      skeletonHeaders,
    );
    expectRectsClose(
      [tester.getRect(find.byType(MangaCollectionSection))],
      [skeletonCollectionSection],
    );
    final partialCollectionCards = sortedRects(
      tester,
      find.descendant(
        of: find.byType(MangaCollectionSection),
        matching: find.byType(MangaComicCard),
      ),
    );
    expectRectsClose(partialCollectionCards, skeletonCollectionCards);
    final partialSkeletonGrid = sortedRects(
      tester,
      find.byType(MangaComicCardSkeleton),
    ).where((r) => r.top > randomHeader.bottom).toList();
    expectRectsClose(partialSkeletonGrid, skeletonGridCards);

    // 完整数据：随机区块替换时先交叉淡入，再与骨架槽位逐项对齐。
    service.randomComics.complete(
      List.generate(60, (i) => _comic('r$i')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(MangaComicCardSkeleton), findsWidgets);
    expect(tester.takeException(), isNull);
    await settleTransition(tester);
    expect(find.byType(MangaComicCardSkeleton), findsNothing);
    expect(tester.takeException(), isNull);
    final fullHeaders = rectsOf(tester, find.byType(MangaSectionHeader));
    expectRectsClose(fullHeaders, skeletonHeaders);
    final fullCollectionCards = sortedRects(
      tester,
      find.descendant(
        of: find.byType(MangaCollectionSection),
        matching: find.byType(MangaComicCard),
      ),
    );
    expectRectsClose(fullCollectionCards, skeletonCollectionCards);
    final fullGridCards = sortedRects(
      tester,
      find.byType(MangaComicCard),
    ).where((r) => r.top > fullHeaders[1].bottom).toList();
    final visibleFullGrid = fullGridCards
        .where((r) => r.top < 900)
        .toList();
    expect(visibleFullGrid, isNotEmpty);
    expect(
      skeletonGridCards.length,
      greaterThanOrEqualTo(visibleFullGrid.length),
    );
    expectRectsClose(
      visibleFullGrid,
      skeletonGridCards.take(visibleFullGrid.length).toList(),
    );
  });

  Future<void> pumpSettings(
    WidgetTester tester,
    Widget child,
  ) async {
    tester.view.physicalSize = const Size(1440, 1700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 1700),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 720,
                  height: 1650,
                  child: child,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  testWidgets('漫画设置页骨架按真实分组与卡片几何生成且卡片样式统一', (tester) async {
    getIt.registerSingleton<MangaService>(_SettingsMangaService());
    addTearDown(() async {
      if (getIt.isRegistered<MangaService>()) {
        await getIt.unregister<MangaService>();
      }
    });

    await pumpSettings(tester, const MangaSettingsSkeleton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(tester.takeException(), isNull);
    expect(
      find.byType(MangaSettingsCardShell),
      findsNWidgets(4),
    );

    const cardKeys = [
      ValueKey('manga-settings-account-card'),
      ValueKey('manga-settings-api-card'),
      ValueKey('manga-settings-proxy-card'),
      ValueKey('manga-settings-image-server-card'),
    ];
    final skeletonTitles = rectsOf(
      tester,
      find.byType(MangaSettingsSectionTitle),
    );
    expect(skeletonTitles, hasLength(4));
    final skeletonCards = [
      for (final key in cardKeys) tester.getRect(find.byKey(key)),
    ];
    // 骨架内部所有卡片都走同一外壳，圆角与卡片宽度一致。
    for (final key in cardKeys) {
      expect(
        find.descendant(
          of: find.byKey(key),
          matching: find.byType(Card),
        ),
        findsOneWidget,
      );
    }
    expect(
      skeletonCards.map((r) => r.width).toSet().length,
      1,
      reason: '骨架卡片宽度应一致',
    );

    await pumpSettings(tester, const MangaSettingsTab());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(find.byType(MangaSettingsSkeleton), findsNothing);

    final realTitles = rectsOf(
      tester,
      find.byType(MangaSettingsSectionTitle),
    );
    expect(realTitles, hasLength(4));
    for (var i = 0; i < skeletonTitles.length; i++) {
      expect(realTitles[i].left, closeTo(skeletonTitles[i].left, 0.5));
      expect(realTitles[i].top, closeTo(skeletonTitles[i].top, 0.5));
      expect(realTitles[i].height, closeTo(skeletonTitles[i].height, 0.5));
    }
    for (var i = 0; i < cardKeys.length; i++) {
      final realCard = tester.getRect(find.byKey(cardKeys[i]));
      expect(realCard.left, closeTo(skeletonCards[i].left, 0.5));
      expect(realCard.top, closeTo(skeletonCards[i].top, 0.5));
      expect(realCard.width, closeTo(skeletonCards[i].width, 0.5));
      expect(realCard.height, closeTo(skeletonCards[i].height, 0.5));
    }
  });

  testWidgets('SkeletonSwitcher 在关闭动画时直接切换', (tester) async {
    Future<void> pumpWith({required bool reduceMotion}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: reduceMotion,
              ),
              child: const SkeletonSwitcher(
                child: KeyedSubtree(
                  key: ValueKey('content'),
                  child: SizedBox(width: 10, height: 10),
                ),
              ),
            ),
          ),
        ),
      );
    }

    await pumpWith(reduceMotion: false);
    expect(find.byType(AnimatedSwitcher), findsOneWidget);
    await pumpWith(reduceMotion: true);
    expect(find.byType(AnimatedSwitcher), findsNothing);
  });
}
