import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/settings/settings_page.dart';

import 'helpers/page_golden.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.supportDir);

  final Directory supportDir;

  @override
  Future<String?> getApplicationSupportPath() async => supportDir.path;
}

void main() {
  late Directory supportDir;
  late PathProviderPlatform previousPathProvider;

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('slime_settings_test_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider(supportDir);
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
    await GetIt.instance.reset();
  });

  testWidgets('远程节点状态不重复展示全局提示条', (tester) async {
    SharedPreferences.setMockInitialValues({});
    registerPageServices();
    final nodeService = GetIt.instance<NodeSettingsService>();
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'remote-test',
        name: '客厅 NAS',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    nodeService.activeNodeId.value = 'remote-test';

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 900),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SettingsPage()),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('当前节点：'), findsNothing);
    expect(find.textContaining('设置与数据均作用于该节点'), findsNothing);
    expect(find.byType(TabBarView), findsOneWidget);
  });

  testWidgets('设置顶部 tabs 首尾保留统一水平内边距', (tester) async {
    SharedPreferences.setMockInitialValues({});
    registerPageServices();
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    tester.view.physicalSize = const Size(375, 815);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const SettingsPage(),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final tabScroller = find.byWidgetPredicate(
      (widget) =>
          widget is SingleChildScrollView &&
          widget.scrollDirection == Axis.horizontal,
    );
    expect(tabScroller, findsOneWidget);

    // 第一个标签的文字还要再减去标签自身的 14pt 内距，因此 >20 足以证明
    // 滚动容器左侧还有约 12pt，而不是从屏幕边缘直接开始。
    expect(tester.getTopLeft(find.text('主体设置')).dx, greaterThan(20));

    await tester.drag(tabScroller, const Offset(-1000, 0));
    await tester.pumpAndSettle();

    // 滚到最右后，“其他设置”的文字右缘也必须给容器右内边距和标签内距
    // 留出空间；旧实现会停在约 355，新实现应不超过 349。
    expect(tester.getTopRight(find.text('其他设置')).dx, lessThan(350));
  });

  testWidgets('设置页顶部胶囊页签文字可见，选中与悬停态正确', (tester) async {
    SharedPreferences.setMockInitialValues({});
    registerPageServices();
    // 切到「其他设置」会构建资源库页，需要媒体偏好服务
    if (!GetIt.instance.isRegistered<MediaPrefsService>()) {
      GetIt.instance.registerLazySingleton<MediaPrefsService>(
        MediaPrefsService.new,
      );
    }
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    tester.view.physicalSize = const Size(375, 815);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const SettingsPage(),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AppPillTabBar), findsWidgets);
    final Finder topBar = find.ancestor(
      of: find.text('主体设置'),
      matching: find.byType(AppPillTabBar),
    );
    final Rect barRect = tester.getRect(topBar);
    final Rect textRect = tester.getRect(find.text('主体设置'));
    expect(textRect.height, greaterThan(10));
    expect(textRect.top, greaterThanOrEqualTo(barRect.top));
    expect(textRect.bottom, lessThanOrEqualTo(barRect.bottom));

    final AppSemantic s = AppSemantic.of(tester.element(topBar));
    BoxDecoration decorationOf(String label) {
      final AnimatedContainer container = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(ValueKey('app-pill-tab-$label')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      return container.decoration! as BoxDecoration;
    }

    Finder topIndicator() => find.descendant(
      of: topBar,
      matching: find.byKey(const ValueKey('app-pill-tab-indicator')),
    );
    BoxDecoration indicatorDecoration() {
      final DecoratedBox box = tester.widget<DecoratedBox>(topIndicator());
      return box.decoration as BoxDecoration;
    }

    expect(indicatorDecoration().color, s.accentContainer);
    expect(decorationOf('主体设置').color, Colors.transparent);
    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final Finder nodeTab = find.byKey(const ValueKey('app-pill-tab-节点设置'));
    await mouse.moveTo(tester.getCenter(nodeTab));
    await tester.pumpAndSettle();
    expect(decorationOf('节点设置').color, s.surfaceHover);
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
    final Rect nodeHoverRect = highlightRectOf('节点设置');
    final AnimatedContainer nodeHoverBox = highlightBoxOf('节点设置');
    final FontWeight? nodeHoverWeight =
        tester.widget<Text>(find.text('节点设置')).style?.fontWeight;

    // 点击「节点设置」后选中高亮矩形必须与悬停时一致。
    await tester.tap(nodeTab);
    await tester.pump();
    // 节点页含加载指示器，用有限时长推进页签切换动画，避免 pumpAndSettle 卡住。
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    expect(indicatorDecoration().color, s.accentContainer);
    expect(decorationOf('节点设置').color, Colors.transparent);
    expect(tester.getRect(topIndicator()), nodeHoverRect);
    expect(highlightRectOf('节点设置'), nodeHoverRect);
    final AnimatedContainer nodeSelectedBox = highlightBoxOf('节点设置');
    expect(nodeSelectedBox.padding, nodeHoverBox.padding);
    expect(
      (nodeSelectedBox.decoration! as BoxDecoration).borderRadius,
      (nodeHoverBox.decoration! as BoxDecoration).borderRadius,
    );
    expect(
      tester.widget<Text>(find.text('节点设置')).style?.fontWeight,
      nodeHoverWeight,
    );

    final Finder otherTab = find.text('其他设置');
    await Scrollable.ensureVisible(otherTab.evaluate().first, duration: Duration.zero);
    await tester.pump();
    await tester.tap(otherTab);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('资源库'), findsOneWidget);
    expect(tester.getRect(find.text('资源库')).height, greaterThan(10));
  });

  testWidgets('移动端资源库隐私开关可点击并持久化，文件检测行不触发材质断言', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'media_privacy_mode': false});
    registerPageServices();
    if (!GetIt.instance.isRegistered<MediaPrefsService>()) {
      GetIt.instance.registerLazySingleton<MediaPrefsService>(
        MediaPrefsService.new,
      );
    }
    GetIt.instance<DesktopScreenProvider>().setWidth(375);
    tester.view.physicalSize = const Size(375, 815);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SettingsPage()),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tapTab(String label) async {
      final tab = find.text(label);
      await Scrollable.ensureVisible(
        tab.evaluate().first,
        duration: Duration.zero,
      );
      await tester.pump();
      await tester.tap(tab);
      await tester.pumpAndSettle();
    }

    await tapTab('其他设置');
    await tapTab('资源库');

    final privacy = find.text('隐私模式');
    await Scrollable.ensureVisible(
      privacy.evaluate().first,
      alignment: 0.3,
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();

    final privacySwitch = find.descendant(
      of: find.ancestor(of: privacy, matching: find.byType(Row)).first,
      matching: find.byType(Switch),
    );
    expect(privacySwitch, findsOneWidget);
    expect(tester.widget<Switch>(privacySwitch).value, isFalse);

    await tester.tap(privacySwitch);
    await tester.pumpAndSettle();

    expect(tester.widget<Switch>(privacySwitch).value, isTrue);
    expect(GetIt.instance<MediaPrefsService>().privacyMode.value, isTrue);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('media_privacy_mode'), isTrue);

    // 这两个单选项位于带玻璃背景的 AppCard 内。透明 Material 既保留玻璃底色，
    // 也让 ListTile 的水波纹和选中背景绘制在装饰层之上。
    await Scrollable.ensureVisible(
      find.text('仅检测封面').evaluate().first,
      alignment: 0.5,
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
