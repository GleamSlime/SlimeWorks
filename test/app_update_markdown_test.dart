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

  test('弹窗正文隐藏重复版本标题和下载方式，保留构建号与提交记录', () {
    const source = '''
## SlimeWorks v1.0.0

构建号：20261211.11cc1ad

### 提交记录（本次推送，1 个非合并提交）

- `11cc1adc` fix(location): 外部 iOS 工具不继承高德 Web Key

### 下载

- **macOS**：自动更新（应用内）或 `.dmg` 拖进「应用程序」
- **Windows**：`.exe` 安装包（应用内弹窗跳转下载）
- **iOS**：`.ipa`（Ad Hoc，测试机 UDID 需已登记进描述文件）
''';

    final content = AppUpdateMarkdown.dialogContent(source);

    expect(content, isNot(contains('SlimeWorks v1.0.0')));
    expect(content, contains('构建号：20261211.11cc1ad'));
    expect(content, contains('提交记录'));
    expect(content, contains('11cc1adc'));
    expect(content, isNot(contains('### 下载')));
    expect(content, isNot(contains('macOS')));
    expect(content, isNot(contains('Windows')));
    expect(content, isNot(contains('`.dmg`')));
    expect(content, isNot(contains('`.exe`')));
    expect(content, isNot(contains('`.ipa`')));
  });
}
