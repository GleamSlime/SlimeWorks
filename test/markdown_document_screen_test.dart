import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/markdown/markdown_document_screen.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_toolbar.dart';
import 'package:super_editor/super_editor.dart';
import 'package:super_editor/super_editor_test.dart';
import 'package:slime_works/view_models/markdown/markdown_document_viewmodel.dart';

import 'markdown_document_viewmodel_test.dart';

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

  Future<void> pumpPage(
    WidgetTester tester,
    String documentId, {
    ThemeData? theme,
    ThemeMode? themeMode,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        themeMode: themeMode ?? ThemeMode.light,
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
    expect(
      (SuperEditorInspector.findDocument()!.firstOrNull! as TextNode).text
          .toPlainText(),
      '初始正文',
    );
  });

  testWidgets('暗色主题编辑正文使用语义浅色，而不是固定黑色', (tester) async {
    getIt.registerSingleton<MarkdownLibraryService>(FakeDocumentService());
    await pumpPage(
      tester,
      'd1',
      theme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
    );
    await tester.pumpAndSettle();

    final nodeId = SuperEditorInspector.findDocument()!.first.id;
    final span = SuperEditorInspector.findRichTextInParagraph(nodeId);
    final colors = <Color?>[
      span.style?.color,
      for (final child in span.children ?? const <InlineSpan>[])
        if (child is TextSpan) child.style?.color,
    ];
    expect(colors, contains(AppSemantic.dark.textPrimary));
    expect(colors.whereType<Color>(), isNot(contains(Colors.black)));
  });

  testWidgets('编辑模式正确显示 Markdown 表格且不出现未知节点错误框', (tester) async {
    final service = FakeDocumentService();
    service.current = MarkdownDocumentContent(
      document: service.current.document,
      content: '| 名称 | 数量 |\n| --- | ---: |\n| 苹果 | 3 |\n| 梨 | 5 |',
    );
    getIt.registerSingleton<MarkdownLibraryService>(service);
    await pumpPage(tester, 'd1');

    final table = tester.widget<MarkdownTableComponent>(
      find.byType(MarkdownTableComponent),
    );
    final cells = table.viewModel.cells
        .expand((row) => row)
        .map((cell) => cell.text.toPlainText())
        .toList();
    expect(cells, ['名称', '数量', '苹果', '3', '梨', '5']);
    expect(find.byType(UnknownComponent), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('底部模式按钮按 编辑→渲染→源码→编辑 循环，顶部切换器不存在', (tester) async {
    getIt.registerSingleton<MarkdownLibraryService>(FakeDocumentService());
    await pumpPage(tester, 'd1');

    expect(find.byType(SegmentedButton<MarkdownEditorMode>), findsNothing);
    final mode = find.byKey(const ValueKey('markdown-mode-button'));
    final encoding = find.text('Markdown · UTF-8');
    expect(mode, findsOneWidget);
    expect(encoding, findsOneWidget);
    expect(
      tester.getTopLeft(mode).dx < tester.getTopLeft(encoding).dx,
      isTrue,
      reason: '模式按钮必须位于编码文字左侧',
    );
    expect(find.byType(MarkdownToolbar), findsOneWidget);

    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown-render-view')), findsOneWidget);
    expect(find.byType(MarkdownToolbar), findsNothing);
    expect(find.text('渲染模式 · 点击切换到源码'), findsOneWidget);

    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown-source-view')), findsOneWidget);
    expect(find.byType(EditableText), findsOneWidget);
    expect(find.byType(MarkdownToolbar), findsOneWidget);

    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown-editor')), findsOneWidget);
    expect(find.byType(MarkdownToolbar), findsOneWidget);
  });

  testWidgets('富文本可继续输入中文，连续切换模式不丢最新正文', (tester) async {
    getIt.registerSingleton<MarkdownLibraryService>(FakeDocumentService());
    await pumpPage(tester, 'd1');

    await tester.placeCaretInParagraph(
      SuperEditorInspector.findDocument()!.first.id,
      4,
    );
    await tester.typeImeText('，中文输入');
    await tester.pump();

    final state = tester.state<State>(find.byType(MarkdownDocumentScreen));
    final vm = (state as dynamic).viewModel as MarkdownDocumentViewModel;
    expect(vm.controller.text, contains('初始正文，中文输入'));
    final before = vm.controller.text;

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('markdown-mode-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('markdown-mode-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('markdown-mode-button')));
      await tester.pumpAndSettle();
    }

    expect(vm.controller.text, before);
    expect(find.byKey(const ValueKey('markdown-editor')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('390px 与桌面宽度工具栏换行且无横向滚动/溢出', (tester) async {
    getIt.registerSingleton<MarkdownLibraryService>(FakeDocumentService());
    for (final width in [390.0, 1440.0]) {
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpPage(tester, 'd1');

      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('markdown-toolbar')),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );
      final wrap = tester.widget<Wrap>(
        find.descendant(
          of: find.byKey(const ValueKey('markdown-toolbar')),
          matching: find.byType(Wrap),
        ),
      );
      expect(wrap.spacing, greaterThanOrEqualTo(0));
      expect(
        tester
                .getBottomRight(
                  find.byKey(const ValueKey('markdown-pick-image')),
                )
                .dy <=
            844,
        isTrue,
      );
    }
  });

  testWidgets('图片附件保留且图片后的段落可继续输入', (tester) async {
    final service = FakeDocumentService()
      ..imageBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
    service.current = MarkdownDocumentContent(
      document: service.current.document,
      content:
          '前文\n\n![图](assets/01234567-89ab-cdef-0123-456789abcdef.png)\n\n图后段落',
    );
    getIt.registerSingleton<MarkdownLibraryService>(service);
    await pumpPage(tester, 'd1');
    await tester.pump();

    final document = SuperEditorInspector.findDocument()!;
    final paragraph = document.whereType<TextNode>().last;
    await tester.placeCaretInParagraph(paragraph.id, 4);
    await tester.typeImeText('继续写');
    await tester.pump();

    final state = tester.state<State>(find.byType(MarkdownDocumentScreen));
    final vm = (state as dynamic).viewModel as MarkdownDocumentViewModel;
    expect(
      vm.controller.text,
      contains('01234567-89ab-cdef-0123-456789abcdef.png'),
    );
    expect(vm.controller.text, contains('图后段落继续写'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('上传附件显示真实百分比与进度条，点击取消后移除占位', (tester) async {
    final service = FakeDocumentService();
    service.progressUploadHandler = (onProgress, cancelToken) async {
      onProgress(25, 100);
      while (!cancelToken.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      cancelToken.throwIfCancelled();
      throw StateError('取消后不应继续上传');
    };
    getIt.registerSingleton<MarkdownLibraryService>(service);
    await pumpPage(tester, 'd1');
    final state = tester.state<State>(find.byType(MarkdownDocumentScreen));
    final vm = (state as dynamic).viewModel as MarkdownDocumentViewModel;

    final upload = vm.uploadImageBytes(<int>[1, 2, 3], 'big.bin');
    await tester.pump();
    expect(find.byKey(const ValueKey('markdown-image-uploading')), findsOneWidget);
    expect(find.text('25%'), findsWidgets);
    final progress = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('markdown-upload-progress')),
    );
    expect(progress.value, isNotNull);

    await tester.tap(find.byKey(const ValueKey('markdown-upload-cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(await upload, isFalse);
    expect(vm.lastUploadCancelled, isTrue);
    expect(find.byKey(const ValueKey('markdown-image-uploading')), findsNothing);
    expect(vm.controller.text, isNot(contains('sw-upload:')));
    expect(tester.takeException(), isNull);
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
    expect(
      (SuperEditorInspector.findDocument()!.firstOrNull! as TextNode).text
          .toPlainText(),
      '初始正文',
    );
  });

  testWidgets('复制图片写入 Markdown 图片语法，粘贴资源路径还原为图片节点', (tester) async {
    const ref = '01234567-89ab-cdef-0123-456789abcdef.png';
    final service = FakeDocumentService()
      ..imageBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
    service.current = MarkdownDocumentContent(
      document: service.current.document,
      content: '前文\n\n![图](assets/$ref)\n\n后文',
    );
    getIt.registerSingleton<MarkdownLibraryService>(service);
    String? clipboardText = '';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), (
      call,
    ) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText =
            (call.arguments as Map<Object?, Object?>)['text'] as String?;
      } else if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': clipboardText ?? ''};
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(const MethodChannel('pasteboard'), null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await pumpPage(tester, 'd1');
    final state = tester.state<State>(find.byType(MarkdownDocumentScreen));
    final vm = (state as dynamic).viewModel as MarkdownDocumentViewModel;
    final image = vm.richEditor.document.whereType<ImageNode>().single;
    vm.richEditor.editor.execute([
      ChangeSelectionRequest(
        DocumentSelection(
          base: DocumentPosition(
            nodeId: image.id,
            nodePosition: const UpstreamDownstreamNodePosition.upstream(),
          ),
          extent: DocumentPosition(
            nodeId: image.id,
            nodePosition: const UpstreamDownstreamNodePosition.downstream(),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);
    vm.editorFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();

    expect(clipboardText, '![图](assets/$ref)');

    clipboardText = 'assets/$ref';
    final lastParagraph = vm.richEditor.document.whereType<TextNode>().last;
    await tester.placeCaretInParagraph(
      lastParagraph.id,
      lastParagraph.text.length,
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(vm.richEditor.document.whereType<ImageNode>().length, 2);
    expect(vm.controller.text, contains('![](assets/$ref)'));
    expect(tester.takeException(), isNull);
  });
}
