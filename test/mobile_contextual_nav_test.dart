import 'package:cupertino_native_better/cupertino_native_better.dart'
    show CNTabBar;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/mijia/mijia_screen.dart';

import 'helpers/page_golden.dart';

void main() {
  group('移动端 contextual nav', () {
    setUp(NativeGlass.debugReset);
    tearDown(NativeGlass.debugReset);

    testWidgets('2、3、4 个 tabs 全部渲染、可点击切换且选中态正确', (tester) async {
      final router = await _pumpShell(tester);
      final cases = <(String, List<String>)>[
        ('/selected-tabs', <String>['一', '二']),
        ('/three-tabs', <String>['甲', '乙', '丙']),
        ('/four-tabs', <String>['甲', '乙', '丙', '丁']),
      ];

      for (final (route, labels) in cases) {
        router.go(route);
        await tester.pumpAndSettle();
        expect(find.byType(MobileBottomNav), findsNothing, reason: route);
        expect(find.byType(MobileContextualNavBar), findsOneWidget, reason: route);
        expect(find.byType(AppPillTabBar), findsNothing, reason: route);

        final bottomTabs = find.byKey(
          const ValueKey('mobile-contextual-nav-tabs'),
        );
        for (final label in labels) {
          expect(
            find.descendant(of: bottomTabs, matching: find.text(label)),
            findsOneWidget,
            reason: '$route 缺少 tab「$label」',
          );
        }
        expect(
          tester
              .widgetList<InkWell>(
                find.descendant(
                  of: bottomTabs,
                  matching: find.byType(InkWell),
                ),
              )
              .length,
          labels.length,
          reason: route,
        );

        for (var i = 0; i < labels.length; i++) {
          await tester.tap(
            find.descendant(of: bottomTabs, matching: find.text(labels[i])),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(ValueKey('selected-body-$i')),
            findsOneWidget,
            reason: '$route 点击第 ${i + 1} 项未切换内容',
          );
          for (var j = 0; j < labels.length; j++) {
            final text = tester.widget<Text>(
              find.descendant(of: bottomTabs, matching: find.text(labels[j])),
            );
            expect(
              text.style?.fontWeight,
              j == i ? FontWeight.w600 : FontWeight.w400,
              reason: '$route 选中态错误：${labels[j]}',
            );
          }
        }
      }
    });

    testWidgets('合格页面底栏出现并替代顶部 tabs，控制器与回调两种模式均可切换', (
      tester,
    ) async {
      final router = await _pumpShell(tester);

      router.go('/controller-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byType(AppPillTabBar), findsNothing);
      expect(find.byKey(const ValueKey('top-tabs-controller')), findsNothing);
      expect(find.byKey(const ValueKey('controller-body-0')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileContextualNavBar),
          matching: find.byType(SizeTransition),
        ),
        findsWidgets,
      );

      final bottomTabs = find.byKey(
        const ValueKey('mobile-contextual-nav-tabs'),
      );
      for (final label in ['标签一', '标签二', '标签三']) {
        expect(
          find.descendant(of: bottomTabs, matching: find.text(label)),
          findsOneWidget,
        );
      }
      await tester.tap(
        find.descendant(of: bottomTabs, matching: find.text('标签二')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('controller-body-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-controller')), findsNothing);

      router.go('/selected-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-2')), findsNothing);
      expect(find.byKey(const ValueKey('selected-body-0')), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('mobile-contextual-nav-tabs')),
          matching: find.text('二'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selected-body-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-2')), findsNothing);

      router.go('/four-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-4')), findsNothing);
    });

    testWidgets('降级 nav 沿用移动端度量，contextual nav 与主 nav 同高同位置', (
      tester,
    ) async {
      final m = AppTheme.metrics;
      final router = await _pumpShell(tester);

      expect(find.byType(MobileBottomNav), findsOneWidget);
      final mainBar = find.byType(MobileBottomNav);
      final mainRect = tester.getRect(mainBar);
      expect(mainRect.height, 56);
      final mainIcons = tester
          .widgetList<DrawIcon>(
            find.descendant(of: mainBar, matching: find.byType(DrawIcon)),
          )
          .toList();
      expect(mainIcons, isNotEmpty);
      expect(mainIcons.every((icon) => icon.size == m.iconSize20), isTrue);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: mainBar, matching: find.text('概览')),
            )
            .style
            ?.fontSize,
        m.fontSize12,
      );

      router.go('/three-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byType(AppPillTabBar), findsNothing);

      final contextBar = find.byType(MobileContextualNavBar);
      final contextRect = tester.getRect(contextBar);
      expect(contextRect.height, mainRect.height);
      expect(contextRect.bottom, mainRect.bottom);
      expect(contextRect.width, mainRect.width);

      final contextIcons = tester
          .widgetList<DrawIcon>(
            find.descendant(
              of: find.byKey(const ValueKey('mobile-contextual-nav-tabs')),
              matching: find.byType(DrawIcon),
            ),
          )
          .toList();
      expect(contextIcons, hasLength(3));
      expect(contextIcons.every((icon) => icon.size == m.iconSize20), isTrue);
      for (final label in ['甲', '乙', '丙']) {
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(
                    const ValueKey('mobile-contextual-nav-tabs'),
                  ),
                  matching: find.text(label),
                ),
              )
              .style
              ?.fontSize,
          m.fontSize12,
          reason: label,
        );
      }
    });

    testWidgets('液态玻璃 nav 保持原生紧凑尺寸，contextual nav 复用同一玻璃组件', (
      tester,
    ) async {
      NativeGlass.debugSetAvailable(true);
      final router = await _pumpShell(tester);

      expect(NativeGlass.tabBarIconSize, 10);
      expect(NativeGlass.tabBarLabelFontSize, 9);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      final mainBar = find.byType(MobileBottomNav);
      final mainGlass = tester.widget<CNTabBar>(
        find.descendant(of: mainBar, matching: find.byType(CNTabBar)),
      );
      expect(mainGlass.items, hasLength(4));
      expect(mainGlass.iconSize, NativeGlass.tabBarIconSize);
      expect(mainGlass.labelFontSize, NativeGlass.tabBarLabelFontSize);
      expect(
        mainGlass.items.every((item) => item.icon?.size == 10),
        isTrue,
      );
      final mainRect = tester.getRect(mainBar);

      router.go('/three-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byType(AppPillTabBar), findsNothing);
      expect(find.byKey(const ValueKey('top-tabs-3')), findsNothing);

      final contextBar = find.byType(MobileContextualNavBar);
      final contextRect = tester.getRect(contextBar);
      expect(contextRect.height, mainRect.height);
      expect(contextRect.bottom, mainRect.bottom);
      expect(contextRect.width, mainRect.width);

      Finder glassFinder() => find.descendant(
        of: contextBar,
        matching: find.byType(CNTabBar),
      );
      var contextGlass = tester.widget<CNTabBar>(glassFinder());
      expect(
        contextGlass.items.map((item) => item.label).toList(),
        ['甲', '乙', '丙'],
      );
      expect(contextGlass.iconSize, mainGlass.iconSize);
      expect(contextGlass.labelFontSize, mainGlass.labelFontSize);
      expect(contextGlass.tint, mainGlass.tint);
      expect(contextGlass.autoHideOnPageTransition, false);
      expect(
        contextGlass.items.every((item) => item.icon?.size == 10),
        isTrue,
      );
      expect(contextGlass.currentIndex, 0);

      contextGlass.onTap(1);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selected-body-1')), findsOneWidget);
      contextGlass = tester.widget<CNTabBar>(glassFinder());
      expect(contextGlass.currentIndex, 1);
    });

    testWidgets('tabs 超过 4 个的页面不出现底栏，顶部 tabs 保持可切换', (tester) async {
      final router = await _pumpShell(tester);

      router.go('/five-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsNothing);
      expect(find.byKey(const ValueKey('top-tabs-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('selected-body-0')), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('top-tabs-5')),
          matching: find.text('五'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selected-body-4')), findsOneWidget);
      expect(find.byType(MobileContextualNavBar), findsNothing);
    });

    testWidgets('经 push 进入的 contextual 页面不被自身 overlay 状态隐藏底栏', (tester) async {
      final router = await _pumpShell(tester);
      final push = router.push('/controller-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-controller')), findsNothing);
      expect(find.byKey(const ValueKey('controller-body-0')), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      await push;
    });

    testWidgets('详情与侧栏页面隐藏底栏，返回 contextual 页面恢复', (tester) async {
      final router = await _pumpShell(tester, initialLocation: '/controller-tabs');
      expect(find.byType(MobileContextualNavBar), findsOneWidget);

      final push = router.push('/collection/library/book/42');
      await tester.pumpAndSettle();
      expect(find.text('书籍详情 42'), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsNothing);

      await tester.tap(find.byKey(const ValueKey('pop-book-detail')));
      await tester.pumpAndSettle();
      await push;
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byKey(const ValueKey('top-tabs-controller')), findsNothing);

      router.go('/device-wake');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsNothing);
    });

    testWidgets('四个根页仍显示主 nav，不受 contextual nav 影响', (tester) async {
      final router = await _pumpShell(tester);
      for (final destination in kMobileNavDestinations) {
        router.go(destination.location);
        await tester.pumpAndSettle();
        expect(
          find.byType(MobileBottomNav),
          findsOneWidget,
          reason: destination.location,
        );
        expect(
          find.byType(MobileContextualNavBar),
          findsNothing,
          reason: destination.location,
        );
      }

      NativeGlass.debugSetAvailable(true);
      for (final destination in kMobileNavDestinations) {
        router.go(destination.location);
        await tester.pumpAndSettle();
        expect(
          find.byType(MobileBottomNav),
          findsOneWidget,
          reason: destination.location,
        );
        expect(
          find.byType(MobileContextualNavBar),
           findsNothing,
          reason: destination.location,
        );
        final glass = tester.widget<CNTabBar>(
          find.descendant(
            of: find.byType(MobileBottomNav),
            matching: find.byType(CNTabBar),
          ),
        );
        expect(glass.items, hasLength(4), reason: destination.location);
        expect(glass.iconSize, 10, reason: destination.location);
        expect(glass.labelFontSize, 9, reason: destination.location);
      }
    });

    testWidgets('桌面宽屏不渲染移动底栏与 contextual nav，顶部 tabs 正常切换', (
      tester,
    ) async {
      await _pumpDesktopShell(tester);

      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsNothing);
      expect(find.byType(MobileLayout), findsNothing);
      expect(find.byKey(const ValueKey('top-tabs-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('selected-body-0')), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('top-tabs-3')),
          matching: find.text('乙'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selected-body-1')), findsOneWidget);
    });

    testWidgets('真实米家页在移动外壳下把三个页签移到底栏并可切换', (tester) async {
      final mijia = _FakeMijiaService()
        ..loggedIn.value = true
        ..username.value = 'tester@example.com'
        ..lastResult.value = '抓取成功: 1 台设备';
      final router = await _pumpShell(
        tester,
        initialLocation: '/mijia',
        mijia: mijia,
      );
      await tester.pumpAndSettle();

      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(find.byType(AppPillTabBar), findsNothing);
      expect(find.byKey(const ValueKey('top-tabs-controller')), findsNothing);
      final Finder bottomTabs = find.byKey(
        const ValueKey('mobile-contextual-nav-tabs'),
      );
      expect(
        find.descendant(of: bottomTabs, matching: find.text('设备')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bottomTabs, matching: find.text('统计')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bottomTabs, matching: find.text('日志')),
        findsOneWidget,
      );
      final icons = tester
          .widgetList<DrawIcon>(
            find.descendant(of: bottomTabs, matching: find.byType(DrawIcon)),
          )
          .toList();
      expect(icons, hasLength(3));
      expect(
        icons.every((icon) => icon.size == AppTheme.metrics.iconSize20),
        isTrue,
      );

      await tester.tap(
        find.descendant(of: bottomTabs, matching: find.text('日志')),
      );
      await tester.pumpAndSettle();
      expect(find.text('抓取日志'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: bottomTabs, matching: find.text('日志')),
            )
            .style
            ?.fontWeight,
        FontWeight.w600,
      );

      router.go('/dashboard');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(find.byType(MobileContextualNavBar), findsNothing);
    });

    testWidgets('真实米家页在液态玻璃下复用原生 glass 条目与 SF Symbol', (tester) async {
      NativeGlass.debugSetAvailable(true);
      final mijia = _FakeMijiaService()
        ..loggedIn.value = true
        ..username.value = 'tester@example.com'
        ..lastResult.value = '抓取成功: 1 台设备';
      await _pumpShell(tester, initialLocation: '/mijia', mijia: mijia);
      await tester.pumpAndSettle();

      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      final glass = tester.widget<CNTabBar>(
        find.descendant(
          of: find.byType(MobileContextualNavBar),
          matching: find.byType(CNTabBar),
        ),
      );
      expect(glass.items.map((item) => item.label).toList(), ['设备', '统计', '日志']);
      expect(
        glass.items.map((item) => item.icon?.name).toList(),
        ['house', 'chart.pie', 'list.bullet.rectangle'],
      );
      expect(glass.iconSize, 10);
      expect(glass.labelFontSize, 9);
    });

    testWidgets('reduceMotion 下 contextual nav 无过渡动画但状态正确', (tester) async {
      final router = await _pumpShell(tester, reduceMotion: true);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileBottomNav),
          matching: find.byType(SizeTransition),
        ),
        findsNothing,
      );

      router.go('/selected-tabs');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byKey(const ValueKey('selected-body-0')), findsOneWidget);
      expect(find.byType(MobileContextualNavBar), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MobileContextualNavBar),
          matching: find.byType(SizeTransition),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('top-tabs-2')), findsNothing);

      router.go('/dashboard');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsOneWidget);
      expect(find.byType(MobileContextualNavBar), findsNothing);
      expect(
        find.ancestor(
          of: find.byType(MobileBottomNav),
          matching: find.byType(SizeTransition),
        ),
        findsNothing,
      );
    });
  });
}

/// 构造移动端外壳路由并注入测试服务。
Future<GoRouter> _pumpShell(
  WidgetTester tester, {
  String initialLocation = '/dashboard',
  bool reduceMotion = false,
  _FakeMijiaService? mijia,
}) async {
  SharedPreferences.setMockInitialValues({});
  Get.reset();
  registerPageServices();
  if (mijia != null) {
    GetIt.instance.registerSingleton<MijiaService>(mijia);
  }
  GetIt.instance<DesktopScreenProvider>().setWidth(375);
  final sidebar = SidebarController();
  Get.put<SidebarController>(sidebar, permanent: true);
  sidebar.initMobileMode();
  addTearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  final router = GoRouter(
    initialLocation: initialLocation,
    routes: AppRoutes.preserveNavigationState([
      ShellRoute(
        builder: (context, state, child) => MobileLayout(child: child),
        routes: _testRoutes(),
      ),
    ]),
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    MaterialApp.router(
      theme: ThemeData(useMaterial3: true),
      routerConfig: router,
      builder: (context, child) {
        if (!reduceMotion) return child!;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(reduceMotion: true),
          child: child!,
        );
      },
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// 构造宽屏桌面外壳，验证移动端 contextual nav 不介入桌面布局。
Future<GoRouter> _pumpDesktopShell(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  Get.reset();
  registerPageServices();
  DesktopLayout.debugForceDesktopShellForTest = true;
  addTearDown(() => DesktopLayout.debugForceDesktopShellForTest = null);
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  GetIt.instance<DesktopScreenProvider>()
    ..setWidth(1440)
    ..setHeight(900);
  Get.put<SidebarController>(SidebarController(), permanent: true);
  addTearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  final router = GoRouter(
    initialLocation: '/three-tabs',
    routes: _testRoutes(),
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    MaterialApp.router(
      theme: ThemeData(useMaterial3: true),
      routerConfig: router,
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

List<GoRoute> _testRoutes() {
  GoRoute root(String path, String label) => GoRoute(
    path: path,
    builder: (context, state) => Scaffold(
      body: Center(child: Text(label, key: ValueKey('page:$path'))),
    ),
  );

  return <GoRoute>[
    root('/dashboard', '概览'),
    root('/collection/library', '书库'),
    root('/collection/picture', '媒体'),
    root('/settings', '设置'),
    root('/device-wake', '设备唤醒'),
    GoRoute(
      path: '/controller-tabs',
      builder: (context, state) => const _ControllerTabsPage(),
    ),
    GoRoute(
      path: '/selected-tabs',
      builder: (context, state) => const _SelectedTabsPage(
        key: ValueKey('selected-2'),
        topKey: ValueKey('top-tabs-2'),
        labels: <String>['一', '二'],
      ),
    ),
    GoRoute(
      path: '/three-tabs',
      builder: (context, state) => const _SelectedTabsPage(
        key: ValueKey('selected-3'),
        topKey: ValueKey('top-tabs-3'),
        labels: <String>['甲', '乙', '丙'],
      ),
    ),
    GoRoute(
      path: '/four-tabs',
      builder: (context, state) => const _SelectedTabsPage(
        key: ValueKey('selected-4'),
        topKey: ValueKey('top-tabs-4'),
        labels: <String>['甲', '乙', '丙', '丁'],
      ),
    ),
    GoRoute(
      path: '/five-tabs',
      builder: (context, state) => const _SelectedTabsPage(
        key: ValueKey('selected-5'),
        topKey: ValueKey('top-tabs-5'),
        labels: <String>['一', '二', '三', '四', '五'],
      ),
    ),
    GoRoute(
      path: '/collection/library/book/:bookId',
      builder: (context, state) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('书籍详情 ${state.pathParameters['bookId']}'),
              TextButton(
                key: const ValueKey('pop-book-detail'),
                onPressed: () => context.pop(),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    ),
    GoRoute(
      path: '/mijia',
      builder: (context, state) => const MijiaScreen(),
    ),
  ];
}

class _ControllerTabsPage extends StatefulWidget {
  const _ControllerTabsPage();

  @override
  State<_ControllerTabsPage> createState() => _ControllerTabsPageState();
}

class _ControllerTabsPageState extends State<_ControllerTabsPage>
    with SingleTickerProviderStateMixin {
  static const List<AppTabItem> _items = <AppTabItem>[
    AppTabItem(
      label: '标签一',
      icon: StrokeIcons.book,
      sfSymbol: 'book',
    ),
    AppTabItem(
      label: '标签二',
      icon: StrokeIcons.search,
      sfSymbol: 'magnifyingglass',
    ),
    AppTabItem(
      label: '标签三',
      icon: StrokeIcons.description,
      sfSymbol: 'doc.text',
    ),
  ];

  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: _items.length, vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MobileContextualNav(
      items: _items,
      controller: _controller,
      builder: (context, usesContextualNav) => Scaffold(
        body: Column(
          children: [
            if (!usesContextualNav)
              AppPillTabBar(
                key: const ValueKey('top-tabs-controller'),
                controller: _controller,
                items: _items,
              ),
            Expanded(
              child: TabBarView(
                controller: _controller,
                children: <Widget>[
                  for (var i = 0; i < _items.length; i++)
                    Center(
                      child: Text(
                        '控制器内容 $i',
                        key: ValueKey('controller-body-$i'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectedTabsPage extends StatefulWidget {
  const _SelectedTabsPage({
    super.key,
    required this.topKey,
    required this.labels,
  });

  final Key topKey;
  final List<String> labels;

  @override
  State<_SelectedTabsPage> createState() => _SelectedTabsPageState();
}

class _SelectedTabsPageState extends State<_SelectedTabsPage> {
  static const List<StrokeIcon> _icons = <StrokeIcon>[
    StrokeIcons.book,
    StrokeIcons.search,
    StrokeIcons.description,
    StrokeIcons.folder,
  ];
  static const List<String> _symbols = <String>[
    'book',
    'magnifyingglass',
    'doc.text',
    'folder',
  ];

  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final items = <AppTabItem>[
      for (var i = 0; i < widget.labels.length; i++)
        AppTabItem(
          label: widget.labels[i],
          icon: _icons[i % _icons.length],
          sfSymbol: _symbols[i % _symbols.length],
        ),
    ];
    return MobileContextualNav(
      items: items,
      selectedIndex: _index,
      onSelected: (index) => setState(() => _index = index),
      builder: (context, usesContextualNav) => Scaffold(
        body: Column(
          children: [
            if (!usesContextualNav)
              AppPillTabBar(
                key: widget.topKey,
                items: items,
                selectedIndex: _index,
                onSelected: (index) => setState(() => _index = index),
              ),
            Expanded(
              child: Center(
                child: Text(
                  '选中：${widget.labels[_index]}',
                  key: ValueKey('selected-body-$_index'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FakeMijiaService extends MijiaService {
  @override
  bool get isLocal => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<void> refreshStatus({bool throwOnError = false}) async {}

  @override
  Future<void> refreshOverviews({bool throwOnError = false}) async {}

  @override
  Future<void> refreshLogs({bool throwOnError = false}) async {}

  @override
  Future<void> qrStart() async {}

  @override
  Future<void> qrPollStatus() async {}

  @override
  Future<void> qrCancel() async {}
}
