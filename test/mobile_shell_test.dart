import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/screen_chrome_title.dart';

import 'helpers/page_golden.dart';

void main() {
  group('移动端主导航选中映射', () {
    test('四个主落点各自命中自己的 tab', () {
      expect(mobileTabIndexForLocation('/dashboard'), 0);
      expect(mobileTabIndexForLocation('/collection/library'), 1);
      expect(mobileTabIndexForLocation('/collection/picture'), 2);
      expect(mobileTabIndexForLocation('/settings'), 3);
    });

    test('模块子页跟随所属主 tab，而不是一律落回概览', () {
      expect(mobileTabIndexForLocation('/manga/comic/123'), 1);
      expect(mobileTabIndexForLocation('/novel-library'), 1);
      expect(mobileTabIndexForLocation('/music'), 2);
      expect(mobileTabIndexForLocation('/about'), 3);
    });

    test('不属于四个主分区的页面不误标概览', () {
      expect(mobileTabIndexForLocation('/device-wake'), isNull);
      expect(mobileTabIndexForLocation('/ledger/records'), isNull);
      expect(mobileTabIndexForLocation('/game/detail/9'), isNull);
    });

    test('阅读器、沉浸页和非主分区工具页隐藏全局底栏', () {
      expect(mobileBottomNavVisibleForLocation('/novel-reader/x'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/manga/read/x/1'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/device-wake'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/ledger/records'), isFalse);
      expect(mobileBottomNavVisibleForLocation('/dashboard'), isTrue);
    });

    test('设置从底部进入保留底栏，从侧栏进入按二级页隐藏', () {
      expect(mobileBottomNavVisibleForLocation('/settings'), isTrue);
      expect(
        mobileBottomNavVisibleForLocation(
          '/settings',
          extra: kSidebarNavigationExtra,
        ),
        isFalse,
      );
      expect(
        mobileBottomNavVisibleForLocation(
          '/dashboard',
          extra: kSidebarNavigationExtra,
        ),
        isTrue,
      );
    });

    test('书库和媒体库即使从侧栏进入也保留主 tab 底栏', () {
      for (final location in ['/collection/library', '/collection/picture']) {
        expect(
          mobileBottomNavVisibleForLocation(
            location,
            extra: kSidebarNavigationExtra,
          ),
          isTrue,
          reason: location,
        );
      }
    });

    test('只有登记过的页面可以保留页面级底栏', () {
      expect(mobilePageBottomBarAllowedForLocation('/lan-transfer'), isTrue);
      expect(mobilePageBottomBarAllowedForLocation('/ledger/records'), isFalse);
    });
  });

  group('侧栏路由选中同步', () {
    test('工具页选中自己，未登记页面清空，不残留概览', () {
      final controller = SidebarController();
      controller.selectItem('/dashboard');
      controller.syncLocation('/device-wake');
      expect(controller.selectedRoute.value, '/device-wake');

      controller.selectItem('/dashboard');
      controller.syncLocation('/style-showcase');
      expect(controller.selectedRoute.value, isEmpty);
    });

    test('流水账子页统一回落到流水账入口，未展示的页面选中最近的可见父模块', () {
      final controller = SidebarController();
      controller.syncLocation('/ledger/records');
      expect(controller.selectedRoute.value, '/ledger');

      controller.syncLocation('/ledger/detail/9');
      expect(controller.selectedRoute.value, '/ledger');

      controller.syncLocation('/game/detail/9');
      expect(controller.selectedRoute.value, '/game/library');
      expect(controller.currentLocation.value, '/game/detail/9');

      controller.syncLocation('/game/category/9');
      expect(controller.selectedRoute.value, '/game/library');

      controller.syncLocation('/manga/search');
      expect(controller.selectedRoute.value, '/manga');

      controller.syncLocation('/manga/read/1/1');
      expect(controller.selectedRoute.value, '/manga');
    });

    test('设置与设备唤醒均属于可同步的侧栏路由', () {
      final groups = buildSidebarGroupsFromRoutes();
      final locations = groups
          .expand((group) => group.items)
          .expand(
            (item) => [
              item.route.location,
              ...?item.children?.map((child) => child.route.location),
            ],
          )
          .toSet();
      expect(locations, containsAll(['/settings', '/device-wake']));
    });
  });

  testWidgets('移动外壳与桌面共用远程入口过滤，节点切换后即时更新', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    registerPageServices();
    final nodeService = GetIt.instance<NodeSettingsService>();
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'remote-m2',
        name: 'M2',
        apiBaseUrl: 'https://example.invalid/slime/work',
      ),
    );
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    final sidebar = SidebarController();
    Get.put<SidebarController>(sidebar, permanent: true);
    sidebar.initMobileMode();
    addTearDown(() async {
      Get.reset();
      await GetIt.instance.reset();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: MobileLayout(child: Scaffold(body: Text('正文'))),
      ),
    );
    sidebar.isExpanded.value = true;
    sidebar.showExtends.value = true;
    await tester.pump();

    expect(find.text('互传'), findsOneWidget);
    expect(find.byTooltip('切换节点'), findsOneWidget);

    nodeService.activeNodeId.value = 'remote-m2';
    await tester.pump();

    expect(find.text('互传'), findsNothing);
    expect(find.byTooltip('切换节点'), findsOneWidget);
    // 节点切换会重建分组列表，新的入场定时器同样要推进到触发之后。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('底部主导航图标与标签采用全局移动端尺寸', (tester) async {
    final m = AppTheme.metrics;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: MobileBottomNav(
            location: '/dashboard',
            onTap: (_) {},
          ),
        ),
      ),
    );

    final icons = tester
        .widgetList<DrawIcon>(
          find.descendant(
            of: find.byType(MobileBottomNav),
            matching: find.byType(DrawIcon),
          ),
        )
        .toList();
    expect(icons, isNotEmpty);
    expect(icons.every((icon) => icon.size == m.iconSize20), isTrue);
    final label = tester.widget<Text>(
      find.descendant(
        of: find.byType(MobileBottomNav),
        matching: find.text('概览'),
      ),
    );
    expect(label.style?.fontSize, m.fontSize12);
    expect(tester.getSize(find.byType(MobileBottomNav)).height, 56);
  });

  testWidgets('移动外壳标题在纯文字与自定义 titleWidget 下字号一致', (tester) async {
    const titleStyle = TextStyle(
      fontSize: 21,
      fontWeight: FontWeight.w600,
      color: Color(0xFF112233),
    );

    TextStyle? resolvedTitleStyle(String text) {
      final richText = tester.widget<RichText>(
        find.descendant(of: find.text(text), matching: find.byType(RichText)),
      );
      return richText.text.style;
    }

    Widget buildShell(ScreenChromeData chrome) => MaterialApp(
      theme: ThemeData(appBarTheme: const AppBarTheme(titleTextStyle: titleStyle)),
      home: MobileChromeScaffold(
        location: '/settings',
        chrome: chrome,
        child: const SizedBox.shrink(),
      ),
    );

    await tester.pumpWidget(buildShell(const ScreenChromeData(title: '设置')));
    final plainStyle = resolvedTitleStyle('设置');
    expect(plainStyle?.fontSize, 21);

    await tester.pumpWidget(
      buildShell(const ScreenChromeData(titleWidget: ScreenChromeTitleText('书库'))),
    );
    final customStyle = resolvedTitleStyle('书库');
    expect(customStyle?.fontSize, plainStyle?.fontSize);
    expect(customStyle?.fontWeight, plainStyle?.fontWeight);
    expect(customStyle?.color, plainStyle?.color);
  });

  testWidgets('统一外壳只渲染 AppBar 与页面状态条，不再携带全局 tab', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MobileChromeScaffold(
          location: '/lan-transfer',
          chrome: const ScreenChromeData(
            title: '互传',
            bottomBar: Text('附近设备'),
            bottomBarHeight: 32,
          ),
          child: const Text('页面正文'),
        ),
      ),
    );

    expect(find.text('互传'), findsOneWidget);
    expect(find.text('页面正文'), findsOneWidget);
    expect(find.text('附近设备'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsNothing);

    // 顶栏改为透明底 + 半透明着色 + 高斯模糊。
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.backgroundColor, Colors.transparent);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    // 模糊层必须撑满 AppBar，否则透明底会变成没有模糊也没有着色。
    expect(tester.getSize(find.byType(BackdropFilter)).height, kToolbarHeight);
  });

  testWidgets('声明自行处理 Insets 的页面正文延伸到顶栏背后并取得顶栏高度', (tester) async {
    double? bodyTopInset;
    await tester.pumpWidget(
      MaterialApp(
        home: MobileChromeScaffold(
          location: '/collection/library',
          chrome: const ScreenChromeData(
            title: '书库',
            mobileBodyHandlesInsets: true,
          ),
          child: Builder(
            builder: (context) {
              bodyTopInset = MediaQuery.paddingOf(context).top;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.extendBodyBehindAppBar, isTrue);
    expect(bodyTopInset, kToolbarHeight);
  });

  testWidgets('可返回的子页使用统一的描边返回按钮', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MobileChromeScaffold(
                  location: '/manga/search',
                  chrome: const ScreenChromeData(title: '搜索'),
                  child: const Text('搜索正文'),
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mobile-back-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('点击 tab 只切换正文，全局导航实例与位置保持不变', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    registerPageServices();
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    final sidebar = SidebarController();
    Get.put<SidebarController>(sidebar, permanent: true);
    sidebar.initMobileMode();
    addTearDown(() async {
      Get.reset();
      await GetIt.instance.reset();
    });

    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        ShellRoute(
          builder: (context, state, child) => MobileLayout(child: child),
          routes: [
            GoRoute(
              path: '/dashboard',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/dashboard',
                  chrome: ScreenChromeData(title: '概览'),
                  child: KeyedSubtree(
                    key: ValueKey('dashboard-content'),
                    child: SizedBox.expand(child: Text('概览正文')),
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/collection/library',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/collection/library',
                  chrome: ScreenChromeData(title: '书库'),
                  child: Text('书库正文'),
                ),
              ),
            ),
            GoRoute(
              path: '/settings',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/settings',
                  chrome: ScreenChromeData(title: '设置'),
                  child: Text('设置正文'),
                ),
              ),
            ),
            GoRoute(
              path: '/device-wake',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/device-wake',
                  chrome: ScreenChromeData(title: '设备唤醒'),
                  child: Text('设备唤醒正文'),
                ),
              ),
            ),
            GoRoute(
              path: '/manga/read/:comicId/:epsOrder',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/manga/read/1/1',
                  chrome: ScreenChromeData(title: '阅读'),
                  child: Text('阅读正文'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(useMaterial3: true),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    final navElement = tester.element(find.byType(MobileBottomNav));
    final navTopLeft = tester.getTopLeft(find.byType(MobileBottomNav));
    expect(find.byType(MobileBottomNav), findsOneWidget);
    final contentRect = tester.getRect(
      find.byKey(const ValueKey('dashboard-content')),
    );
    final navRect = tester.getRect(find.byType(MobileBottomNav));
    // 正文应铺满 Shell 并延伸到悬浮导航背后，而不是在导航上边缘被截断。
    expect(contentRect.bottom, greaterThan(navRect.top));
    final contentContext = tester.element(
      find.byKey(const ValueKey('dashboard-content')),
    );
    // Shell 把实测导航高度交给页面；滚动视图即使自己设置了 padding，也应
    // 显式合并这份底部 MediaQuery，否则最后一张卡会永久留在导航背后。
    expect(MediaQuery.paddingOf(contentContext).bottom, navRect.height);

    await tester.tap(
      find
          .descendant(
            of: find.byType(MobileBottomNav),
            matching: find.byType(InkWell),
          )
          .at(1),
    );
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/collection/library');
    expect(router.state.extra, kMobileTabNavigationExtra);
    // 无动画切换在首帧后就只应存在当前正文，不能残留上一页。
    await tester.pump();
    expect(find.text('概览正文'), findsNothing);
    expect(find.text('书库正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsOneWidget);
    expect(tester.element(find.byType(MobileBottomNav)), same(navElement));
    expect(tester.getTopLeft(find.byType(MobileBottomNav)), navTopLeft);

    await tester.pumpAndSettle();
    expect(find.text('书库正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsOneWidget);
    expect(tester.element(find.byType(MobileBottomNav)), same(navElement));
    expect(tester.getTopLeft(find.byType(MobileBottomNav)), navTopLeft);

    await tester.tap(
      find
          .descendant(
            of: find.byType(MobileBottomNav),
            matching: find.byType(InkWell),
          )
          .at(3),
    );
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
    expect(find.text('设置正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-back-button')), findsNothing);

    // 同一路径从侧栏重新进入时，extra 也必须驱动页面切换为二级导航。
    router.go('/settings', extra: kSidebarNavigationExtra);
    await tester.pumpAndSettle();
    expect(find.byType(MobileBottomNav), findsNothing);
    expect(find.byKey(const ValueKey('mobile-back-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/dashboard');
    expect(find.byType(MobileBottomNav), findsOneWidget);

    router.go('/dashboard', extra: kSidebarNavigationExtra);
    await tester.pumpAndSettle();
    expect(find.byType(MobileBottomNav), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-back-button')), findsNothing);

    router.go('/device-wake');
    await tester.pumpAndSettle();
    expect(find.text('设备唤醒正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsNothing);
    expect(find.byKey(const ValueKey('mobile-back-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/dashboard');
    expect(find.byType(MobileBottomNav), findsOneWidget);

    router.go('/manga/read/1/1');
    await tester.pumpAndSettle();
    expect(find.text('阅读正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsNothing);
  });

  testWidgets('书库分支保留侧栏来源时，底部 tab 恢复仍显示导航', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    registerPageServices();
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    final sidebar = SidebarController();
    Get.put<SidebarController>(sidebar, permanent: true);
    sidebar.initMobileMode();
    addTearDown(() async {
      Get.reset();
      await GetIt.instance.reset();
    });

    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: AppRoutes.preserveNavigationState([
        ShellRoute(
          builder: (context, state, child) => MobileLayout(child: child),
          routes: [
            GoRoute(
              path: '/dashboard',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/dashboard',
                  chrome: ScreenChromeData(title: '概览'),
                  child: Text('概览正文'),
                ),
              ),
            ),
            GoRoute(
              path: '/collection/library',
              pageBuilder: (context, state) => AppRoutes.buildPage(
                context,
                state,
                const MobileChromeScaffold(
                  location: '/collection/library',
                  chrome: ScreenChromeData(title: '书库'),
                  child: Text('书库正文'),
                ),
              ),
            ),
          ],
        ),
      ]),
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(useMaterial3: true),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    router.go('/collection/library', extra: kSidebarNavigationExtra);
    await tester.pumpAndSettle();
    expect(find.byType(MobileBottomNav), findsOneWidget);

    router.go('/dashboard');
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(MobileBottomNav),
            matching: find.byType(InkWell),
          )
          .at(1),
    );
    await tester.pumpAndSettle();

    expect(find.text('书库正文'), findsOneWidget);
    expect(router.state.uri.path, '/collection/library');
    expect(find.byType(MobileBottomNav), findsOneWidget);
  });

  testWidgets('深链进入游戏详情且无路由栈时，返回游戏库父级', (tester) async {
    final router = GoRouter(
      initialLocation: '/game/detail/9',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => const Scaffold(body: Text('概览')),
        ),
        GoRoute(
          path: '/game/library',
          builder: (context, state) => const Scaffold(body: Text('游戏库')),
        ),
        GoRoute(
          path: '/game/detail/:id',
          builder: (context, state) => MobileChromeScaffold(
            location: '/game/detail/9',
            chrome: const ScreenChromeData(title: '游戏详情'),
            child: const Text('游戏详情正文'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router),
    );
    await tester.pumpAndSettle();

    final back = find.byKey(const ValueKey('mobile-back-button'));
    expect(back, findsOneWidget);
    expect(
      tester.widget<IconButton>(back).tooltip,
      '返回上级模块',
    );
    await tester.tap(back);
    await tester.pumpAndSettle();

    expect(find.text('游戏库'), findsOneWidget);
    expect(router.state.uri.path, '/game/library');
    expect(router.canPop(), isFalse);
  });

  testWidgets('无父级元数据的工具页空栈返回概览', (tester) async {
    final router = GoRouter(
      initialLocation: '/device-wake',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => const Scaffold(body: Text('概览')),
        ),
        GoRoute(
          path: '/device-wake',
          builder: (context, state) => MobileChromeScaffold(
            location: '/device-wake',
            chrome: const ScreenChromeData(title: '设备唤醒'),
            child: const Text('设备唤醒正文'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final back = find.byKey(const ValueKey('mobile-back-button'));
    expect(tester.widget<IconButton>(back).tooltip, '返回概览');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('概览'), findsOneWidget);
  });

  testWidgets('有上一级时返回按钮仍 pop，而不是强制回概览', (tester) async {
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('/game/detail/9'),
              child: const Text('打开详情'),
            ),
          ),
        ),
        GoRoute(
          path: '/game/detail/:id',
          builder: (context, state) => MobileChromeScaffold(
            location: '/game/detail/9',
            chrome: const ScreenChromeData(title: '游戏详情'),
            child: const Text('游戏详情正文'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();

    expect(
      router.routeInformationProvider.value.uri.path,
      '/dashboard',
    );
    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('游戏详情正文'), findsNothing);
  });

  testWidgets('根 Navigator 手动打开的预览页没有 GoRouterState 也能返回', (tester) async {
    final router = GoRouter(
      initialLocation: '/collection/library',
      routes: [
        GoRoute(
          path: '/collection/library',
          builder: (context, state) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  Navigator.of(context, rootNavigator: true).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => const MobileChromeScaffold(
                        // 故意保留模块路径：全局路由仍指向书库，但当前页面
                        // 是手动 push 的预览，context 不在 RouteBase 子树。
                        location: '/collection/library',
                        chrome: ScreenChromeData(title: '书籍预览'),
                        child: Text('预览正文'),
                      ),
                    ),
                  );
                },
                child: const Text('打开预览'),
              ),
            ),
          ),
        ),
      ],
    );
    final previousRouter = AppRoutes.router;
    AppRoutes.router = router;
    addTearDown(() {
      AppRoutes.router = previousRouter;
      router.dispose();
    });

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开预览'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('预览正文'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-back-button')));
    await tester.pumpAndSettle();
    expect(find.text('打开预览'), findsOneWidget);
    expect(find.text('预览正文'), findsNothing);
  });

  testWidgets('沉浸式阅读器不叠加外壳 AppBar，由页面自绘返回', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MobileChromeScaffold(
                  location: '/novel-reader',
                  chrome: const ScreenChromeData(
                    enableMobileImmersiveMode: true,
                  ),
                  child: Center(
                    child: IconButton(
                      key: const ValueKey('reader-own-back'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('打开阅读器'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开阅读器'));
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsNothing);
    expect(find.byKey(const ValueKey('mobile-back-button')), findsNothing);
    expect(find.byKey(const ValueKey('reader-own-back')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reader-own-back')));
    await tester.pumpAndSettle();
    expect(find.text('打开阅读器'), findsOneWidget);
  });

  testWidgets('阅读器路由不挂全局底栏，正文仍在', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MobileChromeScaffold(
          location: '/manga/read/1/1',
          chrome: const ScreenChromeData(title: '阅读'),
          child: const Text('阅读正文'),
        ),
      ),
    );

    expect(find.text('阅读正文'), findsOneWidget);
    expect(find.byType(MobileBottomNav), findsNothing);
  });
}
