import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/markdown/markdown_document_screen.dart';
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

  Future<void> pumpPage(WidgetTester tester, String documentId) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: MarkdownDocumentScreen(documentId: documentId),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('文档页加载完成后显示编辑器和正文', (tester) async {
    getIt.registerSingleton<MarkdownLibraryService>(FakeDocumentService());

    await pumpPage(tester, 'd1');

    expect(find.byKey(const ValueKey('markdown-editor')), findsOneWidget);
    expect(find.text('初始正文'), findsOneWidget);
  });

  testWidgets('文档加载失败显示错误，并可通过重试恢复', (tester) async {
    final service = FakeDocumentService()
      ..getDocumentError = MarkdownException(
        '文档不存在',
        code: 'markdown_not_found',
      );
    getIt.registerSingleton<MarkdownLibraryService>(service);

    await pumpPage(tester, 'missing');
    expect(find.text('无法打开文档'), findsOneWidget);
    expect(find.byKey(const ValueKey('markdown-retry-load')), findsOneWidget);

    service.getDocumentError = null;
    await tester.tap(find.byKey(const ValueKey('markdown-retry-load')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('markdown-editor')), findsOneWidget);
    expect(find.text('初始正文'), findsOneWidget);
  });
}
