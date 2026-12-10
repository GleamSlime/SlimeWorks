import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/widgets/app_update_markdown.dart';

void main() {
  testWidgets('更新说明将标题、列表、粗体和行内代码渲染为富文本', (tester) async {
    const source = '''
## SlimeWorks v1.0.0

构建号：20261208.771ed86

### 提交记录

- `48580b14` fix(ci): 修复参数错误

### 下载

- **macOS**：自动更新或 `.dmg` 安装
''';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppUpdateMarkdown(data: source)),
      ),
    );
    await tester.pumpAndSettle();

    final text = tester
        .widgetList<EditableText>(find.byType(EditableText))
        .map((widget) => widget.controller.text)
        .join('\n');
    expect(text, contains('SlimeWorks v1.0.0'));
    expect(text, contains('提交记录'));
    expect(text, contains('48580b14'));
    expect(text, contains('macOS'));
    expect(text, isNot(contains('###')));
    expect(text, isNot(contains('**')));
    expect(text, isNot(contains('`48580b14`')));
  });
}
