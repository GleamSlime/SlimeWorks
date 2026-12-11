import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_image.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_renderer.dart';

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
