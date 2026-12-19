import 'package:flutter/gestures.dart';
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

  testWidgets('下拉菜单选中项与悬停项高亮矩形一致，选中态不再铺满整行', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: AppDropdownButton<String>(
              value: 'updatedAt_desc',
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'updatedAt_desc', child: Text('最近更新')),
                DropdownMenuItem<String>(value: 'name_asc', child: Text('名称 A-Z')),
                DropdownMenuItem<String>(value: 'rating_desc', child: Text('评分高到低')),
                DropdownMenuItem<String>(value: 'last_played_desc', child: Text('最近游玩')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('最近更新'));
    await tester.pumpAndSettle();

    final BuildContext menuContext = tester.element(find.text('最近游玩').last);
    final AppSemantic s = AppSemantic.of(menuContext);
    Finder highlightFinder(String label) => find
        .ancestor(
          of: find.text(label).last,
          matching: find.byType(AnimatedContainer),
        )
        .first;
    AnimatedContainer highlightBox(String label) =>
        tester.widget<AnimatedContainer>(highlightFinder(label));
    Rect highlightRect(String label) => tester.getRect(highlightFinder(label));

    final Rect selectedRect = highlightRect('最近更新');
    final AnimatedContainer selectedBox = highlightBox('最近更新');
    expect((selectedBox.decoration! as BoxDecoration).color, s.accentContainer);

    // 悬停另一项：高亮矩形尺寸与水平位置必须与选中项完全一致。
    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('最近游玩').last));
    await tester.pumpAndSettle();
    final Rect hoverRect = highlightRect('最近游玩');
    final AnimatedContainer hoverBox = highlightBox('最近游玩');
    expect((hoverBox.decoration! as BoxDecoration).color, s.surfaceHover);
    expect(hoverRect.size, selectedRect.size);
    expect(hoverRect.left, selectedRect.left);
    expect(hoverRect.right, selectedRect.right);
    expect(selectedBox.padding, hoverBox.padding);
    expect(
      (selectedBox.decoration! as BoxDecoration).borderRadius,
      (hoverBox.decoration! as BoxDecoration).borderRadius,
    );

    // 悬停选中项本身时高亮矩形不偏移。
    await mouse.moveTo(tester.getCenter(find.text('最近更新').last));
    await tester.pumpAndSettle();
    expect(highlightRect('最近更新'), selectedRect);
  });

  testWidgets('表单下拉选中项高亮跟随当前值并与悬停几何一致', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: Form(
            child: Center(
              child: AppDropdownFormField<int>(
                initialValue: 1,
                items: <DropdownMenuItem<int>>[
                  DropdownMenuItem<int>(value: 1, child: Text('不删除')),
                  DropdownMenuItem<int>(value: 2, child: Text('永久删除')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder highlightFinder(String label) => find
        .ancestor(
          of: find.text(label).last,
          matching: find.byType(AnimatedContainer),
        )
        .first;
    AnimatedContainer highlightBox(String label) =>
        tester.widget<AnimatedContainer>(highlightFinder(label));
    BoxDecoration decorationOf(String label) =>
        highlightBox(label).decoration! as BoxDecoration;

    await tester.tap(find.text('不删除'));
    await tester.pumpAndSettle();
    final BuildContext menuContext = tester.element(find.text('永久删除').last);
    final AppSemantic s = AppSemantic.of(menuContext);
    expect(decorationOf('不删除').color, s.accentContainer);
    final Rect selectedRect = tester.getRect(highlightFinder('不删除'));

    await tester.tap(find.text('永久删除').last);
    await tester.pumpAndSettle();

    // 重新打开后高亮跟随表单内部的新值，且几何与悬停项一致。
    await tester.tap(find.text('永久删除').first);
    await tester.pumpAndSettle();
    expect(decorationOf('永久删除').color, s.accentContainer);
    final Rect newSelectedRect = tester.getRect(highlightFinder('永久删除'));
    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('不删除').last));
    await tester.pumpAndSettle();
    final Rect hoverRect = tester.getRect(highlightFinder('不删除'));
    expect(decorationOf('不删除').color, s.surfaceHover);
    expect(hoverRect.size, selectedRect.size);
    expect(hoverRect.size, newSelectedRect.size);
    expect(hoverRect.left, newSelectedRect.left);
    expect(
      (highlightBox('不删除').decoration! as BoxDecoration).borderRadius,
      (highlightBox('永久删除').decoration! as BoxDecoration).borderRadius,
      reason: '选中与悬停仅背景色不同，圆角等几何必须一致',
    );
    expect(highlightBox('不删除').padding, highlightBox('永久删除').padding);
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
