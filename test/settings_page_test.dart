import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/settings/settings_page.dart';

import 'helpers/page_golden.dart';

void main() {
  tearDown(() async {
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
}
