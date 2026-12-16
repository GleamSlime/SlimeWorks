import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';

void main() {
  testWidgets('下拉菜单注入不透明浮层色，长列表使用可滚动区域', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: AppDropdownButton<int>(
              value: 1,
              items: [
                for (var i = 1; i <= 40; i++)
                  DropdownMenuItem(value: i, child: Text('选项 $i')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    final context = tester.element(find.byType(AppDropdownButton<int>));
    final expectedColor = AppSemantic.of(context).surfaceRaised;
    final button = tester.widget<DropdownButton<int>>(
      find.byType(DropdownButton<int>),
    );
    expect(button.dropdownColor, expectedColor);
    expect(button.dropdownColor!.a, 1.0);
    expect(button.borderRadius, AppTheme.metrics.radiusOverlay);
    expect(button.menuMaxHeight, greaterThan(0));

    await tester.tap(find.text('选项 1'));
    await tester.pumpAndSettle();

    expect(find.byType(Scrollbar), findsWidgets);
    final menuScrollable = find.byType(Scrollable).last;
    await tester.drag(menuScrollable, const Offset(0, -320));
    await tester.pumpAndSettle();

    final lastItem = find.text('选项 40', skipOffstage: false);
    expect(lastItem, findsOneWidget);
    expect(tester.getBottomLeft(lastItem).dy, lessThan(900));
    expect(tester.takeException(), isNull);
  });

  testWidgets('暗色主题使用暗色实色菜单，而不是透明 canvas', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: AppDropdownButton<String>(
            value: '删除',
            items: const [DropdownMenuItem(value: '删除', child: Text('删除'))],
            onChanged: (_) {},
          ),
        ),
      ),
    );

    final context = tester.element(find.byType(AppDropdownButton<String>));
    final button = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(button.dropdownColor, AppSemantic.of(context).surfaceRaised);
    expect(button.dropdownColor!.a, 1.0);
    expect(button.dropdownColor, isNot(Colors.transparent));
  });

  testWidgets('Dialog 内下拉仍可打开、滚动和选择', (tester) async {
    var selected = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => AppDialog.show<void>(
                context,
                title: '删除文件',
                body: StatefulBuilder(
                  builder: (context, setState) => AppDropdownButton<int>(
                    value: selected,
                    isExpanded: true,
                    items: [
                      for (var i = 1; i <= 12; i++)
                        DropdownMenuItem(value: i, child: Text('策略 $i')),
                    ],
                    onChanged: (value) =>
                        setState(() => selected = value ?? selected),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                ],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('策略 1'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -220));
    await tester.pumpAndSettle();
    await tester.tap(find.text('策略 8').last);
    await tester.pumpAndSettle();

    expect(selected, 8);
    expect(find.text('策略 8'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('表单下拉保留 initialValue、校验与 onChanged', (tester) async {
    final formKey = GlobalKey<FormState>();
    var saved = 0;
    var changed = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Form(
            key: formKey,
            child: AppDropdownFormField<int>(
              initialValue: 1,
              decoration: const InputDecoration(labelText: '删除策略'),
              validator: (value) => value == null ? '请选择' : null,
              onSaved: (value) => saved = value ?? 0,
              onChanged: (_) => changed++,
              items: const [
                DropdownMenuItem(value: 1, child: Text('不删除')),
                DropdownMenuItem(value: 2, child: Text('永久删除')),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('不删除'), findsOneWidget);
    expect(formKey.currentState!.validate(), isTrue);
    formKey.currentState!.save();
    expect(saved, 1);

    await tester.tap(find.text('不删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('永久删除').last);
    await tester.pumpAndSettle();
    expect(changed, 1);
    expect(find.text('永久删除'), findsOneWidget);
  });
}
