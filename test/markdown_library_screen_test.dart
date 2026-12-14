import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/markdown/markdown_library_screen.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';

import 'markdown_document_viewmodel_test.dart';

void main() {
  final getIt = GetIt.instance;

  setUp(() async {
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
  });

  tearDown(() async {
    await getIt.reset();
  });

  Future<FakeDocumentService> pumpLibrary(WidgetTester tester) async {
    final service = FakeDocumentService();
    service.tree = MarkdownTree.fromJson({
      'revision': 1,
      'folders': <Object?>[],
      'documents': [
        {'id': 'd1', 'title': 'Alpha 周报', 'folder_id': ''},
        {'id': 'd2', 'title': 'Beta 笔记', 'folder_id': ''},
      ],
    });
    getIt.registerSingleton<MarkdownLibraryService>(service);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const MarkdownLibraryScreen(),
        ),
        GoRoute(
          path: '/sub',
          builder: (context, state) => const MarkdownLibraryScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    return service;
  }

  testWidgets('标题改为备忘录，新建文件夹和文档均使用右上角图标', (tester) async {
    await pumpLibrary(tester);

    expect(find.text('备忘录'), findsOneWidget);
    expect(find.text('Markdown 文档'), findsNothing);
    expect(find.byTooltip('新建文件夹'), findsOneWidget);
    expect(find.byTooltip('新建备忘录'), findsOneWidget);
    expect(find.text('新建文件夹'), findsNothing);
    expect(find.text('新建文档'), findsNothing);
  });

  testWidgets('新建图标仍打开原有文件夹和文档创建弹窗', (tester) async {
    await pumpLibrary(tester);

    await tester.tap(find.byTooltip('新建文件夹'));
    await tester.pumpAndSettle();
    expect(find.text('新建文件夹'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('新建备忘录'));
    await tester.pumpAndSettle();
    expect(find.text('新建备忘录'), findsOneWidget);
  });

  testWidgets('顶部搜索图标打开浮层，实时过滤当前目录并可清除', (tester) async {
    await pumpLibrary(tester);

    final searchButton = find.byTooltip('搜索当前目录');
    final refreshButton = find.byTooltip('刷新');
    expect(searchButton, findsOneWidget);
    expect(refreshButton, findsOneWidget);
    expect(
      tester.getRect(refreshButton).left - tester.getRect(searchButton).right,
      closeTo(8, 0.01),
    );
    expect(find.text('搜索当前目录'), findsNothing);

    await tester.tap(searchButton);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-library-search-overlay')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('markdown-library-search-input')),
      'Alpha',
    );
    await tester.pump();
    expect(find.text('Alpha 周报'), findsOneWidget);
    expect(find.text('Beta 笔记'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('markdown-library-search-clear')),
    );
    await tester.pump();
    expect(find.text('Alpha 周报'), findsOneWidget);
    expect(find.text('Beta 笔记'), findsOneWidget);
  });

  testWidgets('窄屏搜索浮层限制在页面内，点击外部关闭并保留关键词', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpLibrary(tester);

    await tester.tap(find.byTooltip('搜索当前目录'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('markdown-library-search-input')),
      'Alpha',
    );
    await tester.pump();
    final overlayRect = tester.getRect(
      find.byKey(const ValueKey('markdown-library-search-overlay')),
    );
    expect(overlayRect.left, greaterThanOrEqualTo(0));
    expect(overlayRect.right, lessThanOrEqualTo(390));

    await tester.tapAt(const Offset(200, 500));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-library-search-overlay')),
      findsNothing,
    );
    expect(find.text('Alpha 周报'), findsOneWidget);
    expect(find.text('Beta 笔记'), findsNothing);
  });

  testWidgets('搜索浮层关闭后保留筛选，Esc 关闭后可恢复输入', (tester) async {
    await pumpLibrary(tester);

    await tester.tap(find.byTooltip('搜索当前目录'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('markdown-library-search-input')),
      'Beta',
    );
    await tester.pump();
    expect(find.text('Alpha 周报'), findsNothing);
    expect(find.text('Beta 笔记'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-library-search-overlay')),
      findsNothing,
    );
    expect(find.text('Beta 笔记'), findsOneWidget);

    await tester.tap(find.byTooltip('搜索当前目录'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'Beta',
    );
    expect(find.text('Beta 笔记'), findsOneWidget);
  });
}
