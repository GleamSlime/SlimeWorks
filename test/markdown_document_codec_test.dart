import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_document_codec.dart';

void main() {
  const codec = MarkdownDocumentCodec();

  test('常见 Markdown 往返保留代码语言、附件、任务、表格和图片', () {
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

    final encoded = codec.encode(codec.decode(source));

    expect(encoded, contains('~~删除~~'));
    expect(encoded, isNot(contains(RegExp(r'(?<!~)~删除~(?!~)'))));
    expect(encoded, contains('```dart'));
    expect(encoded, isNot(contains("print('hi');\n\n```")));
    expect(encoded, contains("void main() => print('hi');"));
    expect(encoded, contains('[附件](assets/a.pdf)'));
    expect(encoded, contains('- [x] 已完成'));
    expect(encoded, contains('无序项'));
    expect(encoded, contains('有序项'));
    expect(encoded, contains('> 引用'));
    expect(encoded, contains('列 1'));
    expect(encoded, contains('| A | B |'));
    expect(encoded, contains('![图片](assets/b.png)'));
  });

  test('无法识别的扩展块和 HTML 块逐字保留，不被富文本解析吞掉', () {
    const source = '''前言

::: warning
自定义 **扩展** 语法
:::

<!-- 保留这段注释 -->

<div class="custom">
原始 HTML
</div>
''';

    final encoded = codec.encode(codec.decode(source));

    expect(encoded, contains('::: warning\n自定义 **扩展** 语法\n:::'));
    expect(encoded, contains('<!-- 保留这段注释 -->'));
    expect(encoded, contains('<div class="custom">\n原始 HTML\n</div>'));
    expect(encoded, contains('前言'));
  });

  test('用户正文恰好包含 raw 占位文本时不会被误替换', () {
    const source = '''SLIMERAWBLOCK0TOKEN

<!-- 保留注释 -->

SLIMERAWPROTECT0TOKEN''';

    final document = codec.decode(source);
    final encoded = codec.encode(document);

    expect(encoded, contains('SLIMERAWBLOCK0TOKEN'));
    expect(encoded, contains('<!-- 保留注释 -->'));
    expect(encoded, contains('SLIMERAWPROTECT0TOKEN'));
    expect(
      document.whereType<MarkdownRawBlockNode>().map((node) => node.markdown),
      ['<!-- 保留注释 -->'],
    );
  });

  test('无语言代码块不会被改写成其他语言或丢失正文', () {
    const source = '```\nplain text\n```';
    final encoded = codec.encode(codec.decode(source));

    expect(encoded, contains('```'));
    expect(encoded, contains('plain text'));
  });
}
