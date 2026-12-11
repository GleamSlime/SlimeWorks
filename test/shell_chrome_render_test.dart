import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/widgets/breadcrumb.dart';
import 'package:slime_works/core/widgets/navigation_back_button.dart';

import 'helpers/page_golden.dart';

// 顶栏标题格的两张脸
//
// 同一个格子：单级页渲染标题，有父链的页渲染面包屑，面包屑的上级取侧栏的叫法、
// 叶子取页面自己报的名字。这三条只在像素上才看得出来对不对，所以出图。

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
  });
  tearDown(Get.reset);

  testWidgets('顶层页：标题格是单级标题', tags: 'golden', (tester) async {
    await loadAppFonts();
    await _mountTopBar(tester, location: const DashboardRoute().location, title: '概览');
    await advance(tester, steps: 6);

    expect(tester.takeException(), isNull);
    await expectLater(find.byType(DesktopTopBar), matchesGoldenFile('goldens/shell_topbar_title_light.png'));
    await unmountPage(tester);
  });

  testWidgets('子页：标题格换成面包屑，上级跟侧栏同名', tags: 'golden', (tester) async {
    await loadAppFonts();
    await _mountTopBar(tester, location: const GameCategoriesRoute().location, title: '游戏分类');
    await advance(tester, steps: 6);

    expect(tester.takeException(), isNull);
    await expectLater(find.byType(DesktopTopBar), matchesGoldenFile('goldens/shell_topbar_breadcrumb_light.png'));
    await unmountPage(tester);
  });

  testWidgets('桌面二级页未提供 leading 时只补一个返回', (tester) async {
    await _mountTopBar(tester, location: const LedgerRecordsRoute().location, title: '全部流水');

    expect(find.byKey(const ValueKey('shared-back-button')), findsOneWidget);
    expect(find.byType(Breadcrumb), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmountPage(tester);
  });

  test('顶层模块从侧栏进入时不补返回，概览或深链进入时保留退出入口', () {
    expect(
      shouldShowSharedBackButton(location: const ToolsRoute().location, canPop: false, fromSidebar: true),
      isFalse,
    );
    expect(
      shouldShowSharedBackButton(location: const ToolsRoute().location, canPop: false, fromSidebar: false),
      isTrue,
    );
    expect(
      shouldShowSharedBackButton(location: const LedgerRecordsRoute().location, canPop: false, fromSidebar: true),
      isTrue,
    );
  });

  testWidgets('桌面共享返回优先 pop 全局路由栈，而不是跳父级', (tester) async {
    final router = GoRouter(
      initialLocation: '/ledger',
      routes: [
        GoRoute(path: '/ledger', builder: (_, _) => const SizedBox()),
        GoRoute(
          path: '/ledger/records',
          builder: (_, _) => const SizedBox(),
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
    // push 的 Future 在目标路由 pop 后才完成，这里不能 await。
    unawaited(router.push('/ledger/records'));
    await tester.pumpAndSettle();
    expect(router.canPop(), isTrue);

    await _mountTopBar(
      tester,
      location: const LedgerRecordsRoute().location,
      title: '全部流水',
    );
    await tester.tap(find.byKey(const ValueKey('shared-back-button')));
    await tester.pump();
    // canPop 由 RouterDelegate 同步更新；随后测试夹具会卸载 Router，
    // 因此这里不断言已经来不及刷新的 URI。
    expect(router.canPop(), isFalse);
    await unmountPage(tester);
  });

  testWidgets('桌面主根页不补返回，页面已有 leading 时也不重复添加', (tester) async {
    await _mountTopBar(tester, location: const CollectionPictureRoute().location, title: '媒体库');
    expect(find.byKey(const ValueKey('shared-back-button')), findsNothing);
    await unmountPage(tester);

    await _mountTopBar(
      tester,
      location: const MangaComicDetailRoute(comicId: '1').location,
      title: '漫画详情',
      leading: IconButton(
        key: const ValueKey('page-back-button'),
        onPressed: () {},
        icon: const Icon(Icons.arrow_back),
      ),
    );
    expect(find.byKey(const ValueKey('shared-back-button')), findsNothing);
    expect(find.byKey(const ValueKey('page-back-button')), findsOneWidget);
    await unmountPage(tester);
  });

  // 详情页那一级：静态路由名（"游戏详情"）在那儿是废话，页面报的实体名才有用
  testWidgets('详情页：面包屑叶子用页面报名', tags: 'golden', (tester) async {
    await loadAppFonts();
    await _mountTopBar(
      tester,
      location: const GameDetailRoute(gameId: 'still-sea').location,
      title: '寂静之海',
    );
    await advance(tester, steps: 6);

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(Breadcrumb),
      matchesGoldenFile('goldens/shell_topbar_breadcrumb_leaf_light.png'),
    );
    await unmountPage(tester);
  });
}

/// 只挂顶栏 + 一个报出 chrome 的空页面：标题格要按真机那条链路来判定，
/// 直接在图上摆 Breadcrumb 只能证明它自己没画歪，证明不了选错了脸。
Future<void> _mountTopBar(
  WidgetTester tester, {
  required String location,
  required String title,
  Widget? leading,
}) async {
  final controller = SidebarController();
  controller.isExpanded.value = true;
  controller.syncLocation(location);
  Get.put<SidebarController>(controller, permanent: true);

  await pumpAppPage(
    tester,
    ScreenChrome(
      data: ScreenChromeData(title: title, leading: leading),
      child: const SizedBox.expand(),
    ),
    withTopBar: true,
  );
  await tester.pump();
}
