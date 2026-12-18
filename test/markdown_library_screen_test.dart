import 'package:material_ui/material_ui.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/markdown/markdown_library_screen.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';

import 'markdown_document_viewmodel_test.dart';

/// 以桌面顶栏的渲染方式呈现 [ScreenChrome] 注册的标题与操作，便于在无外壳测试里断言。
class _ChromeHost extends StatelessWidget {
  const _ChromeHost({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final provider = getIt<DesktopScreenProvider>();
    return Obx(() {
      final data = provider.screenChrome.value.data;
      final hasBar =
          data.title != null || data.titleWidget != null || data.actions.isNotEmpty;
      return Scaffold(
        appBar: hasBar
            ? AppBar(
                leading: data.leading,
                title: data.titleWidget ?? (data.title != null ? Text(data.title!) : null),
                actions: data.actions,
              )
            : null,
        body: child,
      );
    });
  }
}

class _FakeLibraryService extends FakeDocumentService {
  @override
  Future<MarkdownBackupConfig> getBackupConfig() async =>
      const MarkdownBackupConfig();

  @override
  Future<MarkdownBackupStatus> getBackupStatus() async =>
      const MarkdownBackupStatus();
}

void main() {
  final getIt = GetIt.instance;

  setUp(() async {
    dotenv.loadFromString(
      envString: 'APP_SIZE_WIDTH=1440\nAPP_SIZE_HEIGHT=900',
    );
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    getIt.registerSingleton<DesktopScreenProvider>(DesktopScreenProviderImpl());
  });

  tearDown(() async {
    await getIt.reset();
  });

  Future<FakeDocumentService> pumpLibrary(
    WidgetTester tester, {
    FakeDocumentService? documentService,
  }) async {
    final service = documentService ?? _FakeLibraryService();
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
          builder: (context, state) => const _ChromeHost(child: MarkdownLibraryScreen()),
        ),
        GoRoute(
          path: '/sub',
          builder: (context, state) => const _ChromeHost(child: MarkdownLibraryScreen()),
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
    expect(find.byTooltip('邮件备份'), findsOneWidget);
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
      greaterThanOrEqualTo(0),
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

  testWidgets('宽屏只有顶部一个邮件备份入口并打开设置', (tester) async {
    await pumpLibrary(tester);
    expect(find.byKey(const ValueKey('markdown-backup-menu')), findsNothing);
    await tester.tap(find.byTooltip('邮件备份'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-backup-dialog')),
      findsOneWidget,
    );
  });

  testWidgets('320px 窄屏邮件备份只在更多菜单中且无标题栏溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpLibrary(tester);

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('邮件备份'), findsNothing);
    expect(find.byKey(const ValueKey('markdown-backup-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('markdown-backup-menu')));
    await tester.pumpAndSettle();
    expect(find.text('邮件备份'), findsOneWidget);
    await tester.tap(find.text('邮件备份'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-backup-dialog')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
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
