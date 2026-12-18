import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_image.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_renderer.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.tempPath);

  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

class _DownloadFakeService extends MarkdownLibraryService {
  _DownloadFakeService() : super(nodeSettings: NodeSettingsService());

  final pending = Completer<File>();

  @override
  Future<File> downloadAttachmentFile({
    required String documentId,
    required String ref,
    required String destinationPath,
    void Function(int received, int total)? onProgress,
    MarkdownTransferCancelToken? cancelToken,
  }) {
    final file = File(destinationPath);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync([1, 2, 3]);
    onProgress?.call(30, 100);
    return pending.future;
  }

  void cancelPending() {
    if (pending.isCompleted) return;
    pending.completeError(
      const MarkdownException('已取消传输', code: 'markdown_transfer_cancelled'),
    );
  }
}

void main() {
  test('附件引用拒绝目录穿越和外部协议', () {
    expect(resolveMarkdownImageRef('unknown/a1.png'), isNull);
    expect(resolveMarkdownImageRef('../a1.png'), isNull);
    expect(resolveMarkdownImageRef('/tmp/a1.png'), isNull);
    expect(resolveMarkdownImageRef('file:///tmp/a1.png'), isNull);
    expect(resolveMarkdownImageRef('data:image/png;base64,aaaa'), isNull);
    expect(resolveMarkdownImageRef('a1.png'), 'a1.png');
    expect(resolveMarkdownImageRef('assets/a1.png'), 'a1.png');
    expect(resolveMarkdownImageRef('a1.png?x=1'), isNull);
  });

  testWidgets('渲染模式点击附件弹出下载进度并支持取消', (tester) async {
    final original = PathProviderPlatform.instance;
    final temp = Directory.systemTemp.createTempSync(
      'markdown-renderer-download',
    );
    PathProviderPlatform.instance = _FakePathProvider(temp.path);
    addTearDown(() {
      PathProviderPlatform.instance = original;
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final service = _DownloadFakeService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownRenderer(
            data: '[report.pdf](assets/a.pdf)',
            documentId: 'd1',
            service: service,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.textContaining('report.pdf').last);
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('markdown-download-dialog')), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('markdown-download-cancel')));
    await tester.pump();
    service.cancelPending();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown-download-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('渲染标题、列表、任务、引用、表格和代码块', (tester) async {
    const source = '''
# 标题

**粗体** 与 *斜体*

- [x] 已完成
- 列表项

> 引用内容

| 列 A | 列 B |
| --- | --- |
| 1 | 2 |

```dart
void main() {}
```
''';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownRenderer(
            data: source,
            documentId: 'd1',
            service: MarkdownLibraryService(nodeSettings: NodeSettingsService()),
          ),
        ),
      ),
    );
    await tester.pump();

    final text = tester
        .widgetList<EditableText>(find.byType(EditableText))
        .map((widget) => widget.controller.text)
        .join('\n');
    expect(text, contains('标题'));
    expect(text, contains('粗体'));
    expect(text, contains('已完成'));
    expect(text, contains('引用内容'));
    expect(text, contains('列 A'));
    expect(text, contains('void main()'));
    expect(text, isNot(contains('###')));
    expect(tester.takeException(), isNull);
  });
}
