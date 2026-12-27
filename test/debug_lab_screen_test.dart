import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/core/services/app_update_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/about/about_page.dart';
import 'package:slime_works/pages/debug_lab/debug_lab_screen.dart';
import 'package:slime_works/pages/debug_lab/lab_task_simulator.dart';
import 'package:slime_works/pages/general_lab/general_lab_screen.dart';
import 'package:slime_works/pages/interaction_lab/interaction_lab_screen.dart';
import 'package:slime_works/pages/motion_lab/motion_lab_screen.dart';
import 'package:slime_works/pages/surface_lab/surface_lab_screen.dart';

import 'helpers/page_golden.dart';

const Size _mobileSize = Size(375, 815);

Future<void> _pumpLab(
  WidgetTester tester, {
  LabTaskSimulator? simulator,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  registerPageServices();
  GetIt.instance<DesktopScreenProvider>().setWidth(_mobileSize.width);
  tester.view.physicalSize = _mobileSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: _mobileSize,
      builder: (context, _) {
        AppTheme.resetMetrics();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          home: DebugLabScreen(taskSimulator: simulator),
        );
      },
    ),
  );
  await tester.pump();
}

Future<void> _ensureVisible(WidgetTester tester, Finder finder) async {
  // 正文顶部会滑到移动端 AppBar 背后，居中滚动避免点击落到顶栏。
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: 0.2,
    duration: Duration.zero,
  );
  await tester.pump();
}

Future<void> _openTab(WidgetTester tester, String label) async {
  final finder = find.byKey(ValueKey('app-pill-tab-$label'));
  expect(finder, findsOneWidget, reason: '缺少页签 $label');
  await _ensureVisible(tester, finder);
  await tester.tap(finder);
  await tester.pump();
  // 页签切换动画固定时长推进，避免 mock 网格等无限动画导致 pumpAndSettle 卡住。
  await tester.pump(const Duration(milliseconds: 450));
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey<String>(key));
  expect(finder, findsOneWidget, reason: '缺少控件 $key');
  await _ensureVisible(tester, finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _clearFeedback(WidgetTester tester) async {
  // 居中浮层会挡住后续弹窗与按钮，断言后走公开接口清理再继续。
  final center = FeedbackStore.instance;
  for (final message in center.messages.toList()) {
    center.clearMessage(message.key);
  }
  for (var i = 0; i < 8 && center.toasts.isNotEmpty; i++) {
    for (final toast in center.toasts.toList()) {
      center.dismissToast(toast.id);
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() async {
    await GetIt.instance.reset();
  });

  testWidgets('关于页连点版本号 9 次不进入，第 10 次进入自测实验室', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    registerPageServices();
    // 关于页构建依赖更新服务，测试前注入独立实例。
    if (!GetIt.instance.isRegistered<AppUpdateService>()) {
      GetIt.instance.registerSingleton<AppUpdateService>(AppUpdateService());
    }
    GetIt.instance<DesktopScreenProvider>().setWidth(_mobileSize.width);
    tester.view.physicalSize = _mobileSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final simulator = LabTaskSimulator();
    addTearDown(simulator.dispose);
    final router = GoRouter(
      initialLocation: '/about',
      routes: [
        GoRoute(path: '/about', builder: (_, _) => const AboutPage()),
        GoRoute(
          path: const AboutLabRoute().location,
          builder: (_, _) => DebugLabScreen(taskSimulator: simulator),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: _mobileSize,
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            routerConfig: router,
            builder: (context, child) =>
                FeedbackPortal(child: child ?? const SizedBox.shrink()),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final badge = find.byKey(const ValueKey('about-version-badge'));
    expect(badge, findsOneWidget);

    for (var i = 0; i < 9; i++) {
      await tester.tap(badge);
      await tester.pump();
    }
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.byType(DebugLabScreen), findsNothing);

    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(find.byType(DebugLabScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('lab-toast-success')), findsOneWidget);
  });

  test('隐藏路由已登记、不展示侧栏入口且允许直达', () {
    RoleManager.setUserRole(UserRole.creator);
    final route = AppRoutes.routeAt('/settings/about/lab');
    expect(route, isA<AboutLabRoute>());
    expect(route!.showInSidebar, isFalse);
    expect(route.sidebarParent, '/about');
    expect(route.permission, Permission.viewDashboard);
    expect(
      RouteAccessPolicy.redirectPath(
        '/settings/about/lab',
        remoteMode: false,
        canAccess: (_) => true,
      ),
      isNull,
    );
    expect(
      RouteAccessPolicy.redirectPath(
        '/settings/about/lab',
        remoteMode: true,
        canAccess: (_) => true,
      ),
      isNull,
    );

    final locations = <String>{};
    for (final group in buildSidebarGroupsFromRoutes()) {
      for (final item in group.items) {
        locations.add(item.route.location);
        for (final child in item.children ?? const <SidebarMenuItem>[]) {
          locations.add(child.route.location);
        }
      }
    }
    expect(locations, isNot(contains('/settings/about/lab')));
  });

  testWidgets('页面主要分组与公共组件标注均可渲染', (tester) async {
    await _pumpLab(tester);
    expect(find.byType(TabBarView), findsOneWidget);
    expect(find.text('Toast 类型'), findsOneWidget);
    expect(find.text('Message 类型'), findsOneWidget);
    expect(find.text('AppFeedback.success'), findsOneWidget);

    await _openTab(tester, '弹窗与面板');
    expect(find.text('Dialog 与确认框'), findsOneWidget);
    expect(find.text('面板与菜单'), findsOneWidget);
    expect(find.text('AppDialog.show'), findsOneWidget);
    expect(find.byKey(const ValueKey('lab-dropdown')), findsOneWidget);

    await _openTab(tester, '任务坞');
    expect(find.text('任务操作'), findsOneWidget);
    expect(find.text('任务坞面板预览'), findsOneWidget);
    expect(find.text('暂无任务'), findsOneWidget);

    await _openTab(tester, '状态页');
    expect(find.text('加载与空状态'), findsOneWidget);
    expect(find.text('错误态与重试'), findsOneWidget);
    expect(find.text('骨架屏'), findsOneWidget);
    expect(find.textContaining('正在加载（AppLoading）'), findsOneWidget);
    expect(find.text('尚未重试'), findsOneWidget);
    final retryButton = find.text('重新加载');
    await _ensureVisible(tester, retryButton);
    await tester.tap(retryButton);
    await tester.pump();
    expect(find.text('已重试 1 次'), findsOneWidget);

    await _openTab(tester, '动画演示');
    expect(find.text('动画时长'), findsOneWidget);
    expect(find.text('动画开关'), findsOneWidget);
    expect(find.byKey(const ValueKey('lab-motion-duration-label')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('lab-disable-state-label')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('app-pill-tab-快 fast')));
    await tester.pump();
    expect(find.text('当前时长：160ms'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lab-disable-animations')));
    await tester.pump();
    expect(find.text('当前时长：0ms'), findsOneWidget);
    expect(find.text('子树 disableAnimations = true'), findsOneWidget);

    // 原侧栏三个实验室页并入自测实验室，release 下也能从隐藏入口验收。
    await _openTab(tester, '动效实验室');
    expect(find.byType(MotionLabScreen), findsOneWidget);
    await _openTab(tester, '交互实验室');
    expect(find.byType(InteractionLabScreen), findsOneWidget);
    await _openTab(tester, '表面实验室');
    expect(find.byType(SurfaceLabScreen), findsOneWidget);

    await _openTab(tester, '通用实验室');
    expect(find.byType(GeneralLabScreen), findsOneWidget);
    expect(find.text('实验 01 · 内容解析'), findsOneWidget);
    expect(find.text('实验 02 · 运行卡片'), findsOneWidget);
    // 等自动骨架演示走完，避免遗留定时器/动画。
    for (var i = 0; i < 36; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('解析完成'), findsOneWidget);
  });

  testWidgets('Toast 与 Message 各类型按钮产生对应反馈并在退出时清理', (tester) async {
    await _pumpLab(tester);

    await _tapKey(tester, 'lab-toast-success');
    expect(find.text('操作成功'), findsOneWidget);
    await _clearFeedback(tester);
    await _tapKey(tester, 'lab-toast-error');
    expect(find.text('操作失败'), findsOneWidget);
    await _clearFeedback(tester);
    await _tapKey(tester, 'lab-toast-warning');
    expect(find.text('注意风险'), findsOneWidget);
    await _clearFeedback(tester);
    await _tapKey(tester, 'lab-toast-info');
    expect(find.text('提示信息'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-toast-multiline');
    expect(find.textContaining('第二行：校验通过'), findsOneWidget);
    await _clearFeedback(tester);
    await _tapKey(tester, 'lab-toast-action');
    await tester.pumpAndSettle();
    expect(find.textContaining('可撤销操作'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('已撤销'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-toast-stack');
    expect(
      FeedbackStore.instance.toasts.where(
        (toast) => toast.title.startsWith('连续叠加'),
      ),
      isNotEmpty,
    );
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-message-info');
    expect(find.text('Message 信息'), findsOneWidget);
    expect(find.text('带副标题的常驻消息说明'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-message-actions');
    await tester.pumpAndSettle();
    expect(find.text('Message 带关闭与取消'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('message-close-lab-message-actions')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Message 带关闭与取消'), findsNothing);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-message-sticky');
    await tester.pumpAndSettle();
    expect(find.text('Message 不可关闭'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('message-close-lab-message-sticky')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('message-action-lab-message-sticky-lab-message-ack')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Message 不可关闭'), findsNothing);
    await _clearFeedback(tester);

    // 留一条实验室消息，验证页面销毁时自动清理。
    await _tapKey(tester, 'lab-message-info');
    expect(find.text('Message 信息'), findsOneWidget);
    await unmountPage(tester);
    expect(
      FeedbackStore.instance.messages.where(
        (message) => message.key.startsWith('lab-message-'),
      ),
      isEmpty,
    );
  });

  testWidgets('弹窗、确认框、底部面板、菜单、下拉与输入弹窗可交互', (tester) async {
    await _pumpLab(tester);
    await _openTab(tester, '弹窗与面板');

    await _tapKey(tester, 'lab-dialog-generic');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-dialog-close')), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('已确认 Dialog'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-dialog-confirm');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('已确认操作'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-dialog-input');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('lab-dialog-input-field')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('lab-dialog-input-field')),
      '测试输入',
    );
    await tester.tap(find.byKey(const ValueKey('lab-input-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('输入内容：测试输入'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-sheet');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lab-sheet-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lab-sheet-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Sheet 已确认'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-popup-menu');
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(find.text('菜单选择：copy'), findsOneWidget);
    await _clearFeedback(tester);

    await _tapKey(tester, 'lab-dropdown');
    await tester.pumpAndSettle();
    await tester.tap(find.text('选项 B').last);
    await tester.pumpAndSettle();
    expect(find.text('下拉选择：b'), findsOneWidget);
    expect(find.text('选项 B'), findsOneWidget);
  });

  testWidgets('模拟任务支持推进、暂停恢复、失败重试、取消、明细与叠加，退出时清理', (
    tester,
  ) async {
    final simulator = LabTaskSimulator(
      tickInterval: const Duration(milliseconds: 200),
    );
    addTearDown(simulator.dispose);

    await _pumpLab(tester, simulator: simulator);
    await _openTab(tester, '任务坞');
    expect(find.text('暂无任务'), findsOneWidget);

    await _tapKey(tester, 'lab-task-start');
    expect(simulator.tasks, hasLength(1));
    expect(simulator.tasks.first.status, AppTaskStatus.running);
    expect(simulator.isTicking, isTrue);
    expect(find.text('模拟任务 #1'), findsOneWidget);

    await _tapKey(tester, 'lab-task-advance');
    expect(simulator.tasks.first.progress, greaterThan(0));

    await _tapKey(tester, 'lab-task-pause');
    expect(simulator.tasks.first.status, AppTaskStatus.paused);
    expect(simulator.isTicking, isFalse);

    await _tapKey(tester, 'lab-task-pause');
    expect(simulator.tasks.first.status, AppTaskStatus.running);
    expect(simulator.isTicking, isTrue);

    await _tapKey(tester, 'lab-task-fail');
    expect(simulator.tasks.first.status, AppTaskStatus.failed);
    await _tapKey(tester, 'lab-task-retry');
    expect(simulator.tasks.first.status, AppTaskStatus.running);

    await _tapKey(tester, 'lab-task-cancel');
    expect(simulator.tasks.first.status, AppTaskStatus.cancelled);
    expect(simulator.isTicking, isFalse);

    await _tapKey(tester, 'lab-task-items');
    final itemTask = simulator.tasks.last;
    expect(itemTask.title, '单文件明细任务');
    expect(itemTask.items, hasLength(3));

    final beforeStack = simulator.tasks.length;
    await _tapKey(tester, 'lab-task-stack');
    expect(simulator.tasks, hasLength(beforeStack + 3));
    expect(simulator.isTicking, isTrue);

    await unmountPage(tester);
    expect(simulator.tasks, isEmpty);
    expect(simulator.isTicking, isFalse);
  });
}
