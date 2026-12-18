import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/reader/manga_reader_screen.dart';

import 'helpers/page_golden.dart';

/// 阅读器测试桩：不联网、不取图片字节，只给章节列表与空页列表。
class _StubMangaService implements MangaService {
  _StubMangaService({this.eps = const <MangaEps>[]});

  final List<MangaEps> eps;

  @override
  Future<MangaPageList> getEpsPages(
    String comicId,
    int epsOrder, {
    int page = 1,
  }) async {
    return const MangaPageList(
      pages: <MangaPage>[],
      pagination: MangaPagination(total: 0, limit: 40, page: 1, pages: 1),
    );
  }

  @override
  Future<MangaEpsList> getComicEps(String comicId, {int page = 1}) async {
    return MangaEpsList(
      eps: eps,
      pagination: MangaPagination(
        total: eps.length,
        limit: 20,
        page: 1,
        pages: 1,
      ),
    );
  }

  @override
  Future<List<MangaEps>> getComicEpsAll(
    String comicId,
    MangaEpsList first,
  ) async => first.eps;

  @override
  Future<MangaComic> getComicDetail(String comicId) async {
    return MangaComic.fromJson({'_id': comicId, 'title': '测试漫画'});
  }

  @override
  void cacheComicMeta(String comicId, String title, String thumbUrl) {}

  @override
  ({String title, String thumbUrl})? getComicMeta(String comicId) => null;

  @override
  void prefetchImages(List<MangaImage> images) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const _eps = <MangaEps>[
  MangaEps(id: 'e1', title: '第1话', order: 1, updatedAt: ''),
  MangaEps(id: 'e2', title: '第2话', order: 2, updatedAt: ''),
];

const _longTitle =
    '第 1 话 这是一个非常非常非常非常非常非常非常非常非常非常非常长的章节标题';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

MangaReaderScreen _screen({String epsTitle = '第 1 话'}) {
  return MangaReaderScreen(comicId: 'c1', epsOrder: 1, epsTitle: epsTitle);
}

void _registerMangaService() {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  getIt.registerSingleton<MangaService>(_StubMangaService(eps: _eps));
}

void main() {
  setUp(() {
    Get.reset();
  });

  tearDown(() async {
    Get.reset();
    await getIt.reset();
  });

  testWidgets('桌面宽屏：章节标题进外壳顶栏，页面不再叠第二层 AppBar/返回', (tester) async {
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(1440);
    _registerMangaService();
    final sidebar = SidebarController();
    sidebar.syncLocation('/manga/read/c1/1');
    Get.put<SidebarController>(sidebar, permanent: true);

    await pumpAppPage(tester, _screen(epsTitle: _longTitle), withTopBar: true);
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(DesktopTopBar), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);

    final topBarTitle = find.descendant(
      of: find.byType(DesktopTopBar),
      matching: find.text(_longTitle),
    );
    expect(topBarTitle, findsOneWidget);
    final titleText = tester.widget<Text>(topBarTitle);
    expect(titleText.maxLines, 1);
    expect(titleText.overflow, TextOverflow.ellipsis);

    expect(find.byKey(const ValueKey('manga-reader-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('manga-reader-more')), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byKey(const ValueKey('manga-reader-local-back')), findsNothing);

    // 原有阅读器入口不变
    expect(find.text('章节'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('移动端/窄窗：只保留阅读器自己的单层顶栏，沉浸手势仍可隐藏顶底栏', (tester) async {
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(375);
    _registerMangaService();

    await pumpAppPage(
      tester,
      _screen(epsTitle: _longTitle),
      size: const Size(375, 812),
    );
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byKey(const ValueKey('manga-reader-local-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('manga-reader-back')), findsNothing);

    final localTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text(_longTitle),
    );
    expect(localTitle, findsOneWidget);
    final titleText = tester.widget<Text>(localTitle);
    expect(titleText.maxLines, 1);
    expect(titleText.overflow, TextOverflow.ellipsis);

    expect(find.text('章节'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    // 点击正文切换沉浸：顶栏与底栏上滑/下滑隐藏
    await tester.tapAt(const Offset(180, 400));
    await tester.pump(const Duration(milliseconds: 200));
    final offsets = tester
        .widgetList<AnimatedSlide>(find.byType(AnimatedSlide))
        .map((w) => w.offset)
        .toList();
    expect(offsets, contains(const Offset(0, -1)));
    expect(offsets, contains(const Offset(0, 1)));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('返回按钮保持原有行为：栈为空时回漫画详情，有栈时 pop', (tester) async {
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(375);
    _registerMangaService();

    final router = GoRouter(
      initialLocation: '/manga/read/c1/1',
      routes: [
        GoRoute(
          path: '/manga/read/:comicId/:epsOrder',
          builder: (context, state) => _screen(),
        ),
        GoRoute(
          path: '/manga/comic/:comicId',
          builder: (context, state) => const Scaffold(body: Text('漫画详情占位')),
        ),
      ],
    );
    addTearDown(router.dispose);

    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 812),
        builder: (context, _) => MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          routerConfig: router,
        ),
      ),
    );
    await _settle(tester);

    expect(find.byKey(const ValueKey('manga-reader-local-back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('manga-reader-local-back')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/manga/comic/c1');
    expect(find.text('漫画详情占位'), findsOneWidget);
    expect(find.text('第 1 话'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('阅读设置可切换背景色并持久化生效', (tester) async {
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(375);
    _registerMangaService();

    await pumpAppPage(
      tester,
      _screen(),
      size: const Size(375, 812),
    );
    await _settle(tester);

    await tester.tap(find.text('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('阅读背景色'), findsOneWidget);
    expect(find.text('纯黑'), findsOneWidget);
    expect(find.text('米黄'), findsOneWidget);

    final beigeChip = find.ancestor(
      of: find.text('米黄'),
      matching: find.byType(ChoiceChip),
    );
    await tester.ensureVisible(beigeChip);
    await tester.pump();
    await tester.tap(beigeChip);
    await tester.pump();
    await tester.ensureVisible(find.text('保存'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final boxes = tester.widgetList<ColoredBox>(find.byType(ColoredBox));
    expect(
      boxes.any((box) => box.color == const Color(0xFFF5EFE0)),
      isTrue,
    );
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('manga_reader_settings')!) as Map;
    expect(saved['bgColor'], 0xFFF5EFE0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('桌面沉浸模式同步外壳，离开页面后恢复', (tester) async {
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(1440);
    _registerMangaService();
    final sidebar = SidebarController();
    sidebar.syncLocation('/manga/read/c1/1');
    Get.put<SidebarController>(sidebar, permanent: true);
    final provider = getIt<DesktopScreenProvider>();
    provider.desktopImmersiveMode.value = false;

    await pumpAppPage(tester, _screen(), withTopBar: true);
    await _settle(tester);

    await tester.tapAt(const Offset(720, 450));
    await tester.pump(const Duration(milliseconds: 100));
    expect(provider.desktopImmersiveMode.value, isTrue);

    // 强制卸载后恢复进入前的状态
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(provider.desktopImmersiveMode.value, isFalse);
  });
}
