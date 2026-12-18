import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/widget/library_widget_snapshot.dart';
import 'package:slime_works/core/services/widget/widget_snapshot_fetcher.dart';
import 'package:slime_works/pages/collection/library/components/library_home_widgets_area.dart';
import 'package:slime_works/pages/collection/library/components/library_widget_card.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_library_cards.dart';

import 'helpers/page_golden.dart';

LibraryWidgetSnapshot _snapshot({String title = '星海旅人'}) {
  return LibraryWidgetSnapshot.fromEnvelope(<String, dynamic>{
    'schema_version': 1,
    'kind': 'library',
    'generated_at': 1765432200,
    'state': 'ok',
    'data': {
      'library': {
        'count': 3,
        'favorites': [
          {
            'id': 'favorite',
            'title': title,
            'author': '作者甲',
            'format': 'txt',
            'progress': 0.5,
            'last_read_at': 1765432100,
            'added_at': 1765000000,
            'reading_seconds': 3600,
            'is_favorite': true,
          },
        ],
        'longest_reading': [
          {
            'id': 'longest',
            'title': '读得最久的书',
            'progress': 0.6,
            'reading_seconds': 7200,
            'added_at': 1765000000,
          },
        ],
        'recent_reading': [
          {
            'id': 'recent',
            'title': '最近读的书',
            'progress': 0.3,
            'last_read_at': 1765432000,
            'added_at': 1765000000,
          },
        ],
        'continue_reading': [
          {
            'id': 'continue',
            'title': '读到一半的书',
            'progress': 0.45,
            'last_read_at': 1765432000,
            'added_at': 1765000000,
          },
        ],
        'recent_imports': [
          {
            'id': 'import',
            'title': '刚导入的书',
            'progress': 0,
            'added_at': 1765432000,
          },
        ],
      },
    },
  });
}

class _EmptyFetcher implements WidgetSnapshotFetcher {
  _EmptyFetcher(this.snapshot);

  final Map<String, dynamic> snapshot;
  int calls = 0;

  @override
  Future<Map<String, dynamic>> fetch({
    required String kind,
    required String nodeId,
    required bool local,
    String did = '',
  }) async {
    calls++;
    return snapshot;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await getIt.reset();
    Get.reset();
  });

  testWidgets('卡片内容按分类展示数据与空态', (tester) async {
    await pumpAppPage(
      tester,
      Scaffold(
        body: SizedBox(
          width: 280,
          height: 170,
          child: LibraryWidgetContent(
            category: LibraryWidgetCategory.favorites,
            snapshot: null,
            loading: false,
            failed: false,
            onRetry: _noop,
          ),
        ),
      ),
    );
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('还没有收藏的书籍'), findsOneWidget);
  });

  testWidgets('卡片展示沉底错误并可点击重试', (tester) async {
    var retried = 0;
    await pumpAppPage(
      tester,
      Scaffold(
        body: SizedBox(
          width: 280,
          height: 170,
          child: LibraryWidgetContent(
            category: LibraryWidgetCategory.recent,
            snapshot: null,
            loading: false,
            failed: true,
            onRetry: () => retried++,
          ),
        ),
      ),
    );
    expect(find.text('加载失败，点击重试'), findsOneWidget);
    await tester.tap(find.text('加载失败，点击重试'));
    expect(retried, 1);
  });

  testWidgets('隐私模式下书库组件标题与元信息被遮盖', (tester) async {
    final prefs = MediaPrefsService();
    prefs.privacyMode.value = true;
    getIt.registerSingleton<MediaPrefsService>(prefs);
    await pumpAppPage(
      tester,
      Scaffold(
        body: SizedBox(
          width: 280,
          height: 170,
          child: LibraryWidgetContent(
            category: LibraryWidgetCategory.favorites,
            snapshot: _snapshot(),
            loading: false,
            failed: false,
            onRetry: _noop,
          ),
        ),
      ),
    );
    expect(find.text('星海旅人'), findsNothing);
    expect(find.textContaining('作者甲'), findsNothing);
    expect(find.text('隐私内容'), findsWidgets);
  });

  testWidgets('书库首页组件区默认展示收藏与继续阅读并可管理', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final nodes = NodeSettingsService();
    final fetcher = _EmptyFetcher(<String, dynamic>{
      'schema_version': 1,
      'kind': 'library',
      'generated_at': 1,
      'state': 'ok',
      'data': {
        'library': {
          'count': 1,
          'favorites': [
            {'id': 'b1', 'title': '收藏之书', 'progress': 0.5},
          ],
        },
      },
    });
    getIt.registerSingleton<NodeSettingsService>(nodes);
    final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
    getIt.registerSingleton<LibraryWidgetService>(service);
    addTearDown(service.dispose);

    await pumpAppPage(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: LibraryHomeWidgetsArea(onOpenLibrary: () {}),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('首页小组件'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-home-widget-favorites')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('library-home-widget-continueReading')),
      findsOneWidget,
    );
    expect(find.text('收藏之书'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('library-home-widgets-manage')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('library-home-widget-toggle-longest')),
    );
    await tester.pump();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('library-home-widget-longest')),
      findsOneWidget,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList(kLibraryHomeWidgetsStorageKey),
      contains('longest_reading'),
    );
  });

  testWidgets('概览组件目录登记五个书库组件并渲染共享数据', (tester) async {
    for (final category in LibraryWidgetCategory.values) {
      final definition =
          DashboardWidgetCatalog.byId[category.dashboardWidgetId];
      expect(definition, isNotNull, reason: category.name);
      expect(definition!.title, category.title);
      expect(definition.kind, DashboardWidgetKind.insight);
    }
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final nodes = NodeSettingsService();
    final fetcher = _EmptyFetcher(<String, dynamic>{
      'schema_version': 1,
      'kind': 'library',
      'generated_at': 1,
      'state': 'ok',
      'data': {
        'library': {
          'count': 1,
          'favorites': [
            {'id': 'b1', 'title': '概览收藏书', 'progress': 0.5},
          ],
        },
      },
    });
    final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
    getIt.registerSingleton<LibraryWidgetService>(service);
    addTearDown(service.dispose);

    await pumpAppPage(
      tester,
      Scaffold(
        body: SizedBox(
          width: 320,
          height: 180,
          child: DashboardLibraryCard(
            widgetId: DashboardWidgets.libraryFavorites,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('概览收藏书'), findsOneWidget);
  });
}

void _noop() {}
