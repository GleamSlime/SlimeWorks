import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/widgets/app_update_dialog.dart';

List<AppUpdateVersionNotes> _notes() {
  const body = '''
### 提交记录
- `1111111` fix: 修复弹窗错位
- `2222222` feat: 新增版本聚合
- `3333333` remove: 删除旧入口
### 下载
- macOS: .dmg
''';
  return [
    AppUpdateVersionNotes(
      version: '1.2.0',
      buildNumber: '20261218.abc1234',
      buildTime: '2026-12-18 19:20 UTC+8',
      groups: groupUpdateChanges(parseUpdateChangeItems(body)),
    ),
    const AppUpdateVersionNotes(
      version: '1.1.0',
      buildNumber: '20261215.def5678',
      buildTime: '',
      groups: [],
    ),
  ];
}

Widget _host({
  required List<AppUpdateVersionNotes> versions,
  bool supportsAutoInstall = false,
  bool busy = false,
  VoidCallback? onDismiss,
  VoidCallback? onUpdate,
}) {
  return MaterialApp(
    home: Scaffold(
      body: AppUpdateDialog(
        currentVersion: '1.0.0',
        versions: versions,
        supportsAutoInstall: supportsAutoInstall,
        actionLabel: supportsAutoInstall ? '立即更新（自动安装）' : '前往下载页面',
        busy: busy,
        installing: false,
        onDismiss: onDismiss ?? () {},
        onUpdate: onUpdate ?? () {},
      ),
    ),
  );
}

void main() {
  testWidgets('聚合展示多个版本、按大类分组且不显示提交 hash', (tester) async {
    await tester.pumpWidget(_host(versions: _notes()));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.2.0'), findsOneWidget);
    expect(find.text('v1.2.0'), findsOneWidget);
    expect(find.text('v1.1.0'), findsOneWidget);
    expect(find.text('当前版本 v1.0.0 · 共 2 个版本 · 3 项变更'), findsOneWidget);

    expect(find.text('修复'), findsOneWidget);
    expect(find.text('新增'), findsOneWidget);
    expect(find.text('移除'), findsOneWidget);
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(find.text('新增版本聚合'), findsOneWidget);
    expect(find.text('删除旧入口'), findsOneWidget);

    final text = tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data ?? '')
        .join('\n');
    expect(text, isNot(contains('1111111')));
    expect(text, isNot(contains('2222222')));
    expect(text, isNot(contains('abc1234')));
    expect(text, isNot(contains('macOS')));
  });

  testWidgets('显示构建时间，缺失时兜底为未知', (tester) async {
    await tester.pumpWidget(_host(versions: _notes()));
    await tester.pumpAndSettle();

    expect(find.text('构建时间：2026-12-18 19:20 UTC+8'), findsOneWidget);
    expect(find.text('构建时间：未知'), findsOneWidget);
    expect(find.text('该版本暂无详细更新说明'), findsOneWidget);
  });

  testWidgets('保留原有按钮交互：稍后提醒与前往下载页面', (tester) async {
    var dismissed = 0;
    var updated = 0;
    await tester.pumpWidget(
      _host(
        versions: _notes(),
        onDismiss: () => dismissed++,
        onUpdate: () => updated++,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('稍后提醒'));
    await tester.tap(find.text('前往下载页面'));
    await tester.pumpAndSettle();

    expect(dismissed, 1);
    expect(updated, 1);
  });

  testWidgets('showAppUpdateDialog 通过全局 showDialog 展示弹窗', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAppUpdateDialog(
                context: context,
                builder: (_) => const Text('更新弹窗内容'),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('更新弹窗内容'), findsOneWidget);
  });
}
