import 'package:flutter_test/flutter_test.dart';
import 'package:super_editor/super_editor.dart';

void main() {
  test('probe super editor markdown roundtrip', () {
    const source = '''# 标题

**粗体** *斜体* ~~删除~~ [附件](assets/a.pdf)

- [x] 已完成
- 无序项

1. 有序项

> 引用

```dart
void main() => print('hi');
```

| 列 1 | 列 2 |
| --- | --- |
| A | B |

![图片](assets/b.png)
''';
    final document = deserializeMarkdownToDocument(source);
    final encoded = serializeDocumentToMarkdown(document);
    // ignore: avoid_print
    print('ROUNDTRIP:\n$encoded');
    expect(encoded, contains('assets/a.pdf'));
    expect(encoded, contains('assets/b.png'));
    expect(encoded, contains('void main'));
    expect(encoded, contains('列 1'));
  });
}
