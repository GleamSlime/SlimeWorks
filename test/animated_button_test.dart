import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

void main() {
  Future<AppSemantic> pumpHost(WidgetTester tester, Widget child) async {
    late AppSemantic semantic;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildCustomLight(1),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) {
                semantic = AppSemantic.of(context);
                return child;
              },
            ),
          ),
        ),
      ),
    );
    return semantic;
  }

  testWidgets('默认主按钮：点击生效且标签只渲染一份文本', (tester) async {
    var taps = 0;
    await pumpHost(
      tester,
      AnimatedButton(
        key: const ValueKey('primary-btn'),
        onTap: () => taps++,
        label: '保存',
      ),
    );

    expect(find.text('保存'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('primary-btn')));
    expect(taps, 1);
  });

  testWidgets('onTap 为 null 时禁用且不响应点击', (tester) async {
    await pumpHost(
      tester,
      const AnimatedButton(key: ValueKey('disabled-btn'), label: '保存'),
    );

    await tester.tap(
      find.byKey(const ValueKey('disabled-btn')),
      warnIfMissed: false,
    );
    final gesture = tester.widget<GestureDetector>(
      find.descendant(
        of: find.byKey(const ValueKey('disabled-btn')),
        matching: find.byType(GestureDetector),
      ),
    );
    expect(gesture.onTap, isNull);
  });

  testWidgets('loading 时显示转圈并拦截点击', (tester) async {
    var taps = 0;
    await pumpHost(
      tester,
      AnimatedButton(
        key: const ValueKey('loading-btn'),
        onTap: () => taps++,
        label: '保存',
        loading: true,
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('loading-btn')),
      warnIfMissed: false,
    );
    expect(taps, 0);
  });

  testWidgets('图标按钮渲染 DrawIcon，loading 时替换为转圈', (tester) async {
    await pumpHost(
      tester,
      AnimatedButton(
        key: const ValueKey('icon-btn'),
        onTap: () {},
        icon: StrokeIcons.add,
        label: '新增',
      ),
    );
    expect(find.byType(DrawIcon), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await pumpHost(
      tester,
      AnimatedButton(
        key: const ValueKey('icon-btn'),
        onTap: () {},
        icon: StrokeIcons.add,
        label: '新增',
        loading: true,
      ),
    );
    expect(find.byType(DrawIcon), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('四个视觉档位使用对应语义色', (tester) async {
    const primaryKey = ValueKey('v-primary');
    const secondaryKey = ValueKey('v-secondary');
    const dangerKey = ValueKey('v-danger');
    const dangerTonalKey = ValueKey('v-danger-tonal');
    final semantic = await pumpHost(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedButton(key: primaryKey, onTap: _noop, label: '主'),
          AnimatedButton(
            key: secondaryKey,
            onTap: _noop,
            label: '次',
            variant: AnimatedButtonVariant.secondary,
          ),
          AnimatedButton(
            key: dangerKey,
            onTap: _noop,
            label: '危险',
            variant: AnimatedButtonVariant.danger,
          ),
          AnimatedButton(
            key: dangerTonalKey,
            onTap: _noop,
            label: '危险柔和',
            variant: AnimatedButtonVariant.dangerTonal,
          ),
        ],
      ),
    );

    BoxDecoration decorationOf(Key key) {
      final container = tester.widget<Container>(
        find
            .descendant(of: find.byKey(key), matching: find.byType(Container))
            .first,
      );
      return container.decoration! as BoxDecoration;
    }

    final preset = AppTheme.accentPresetObs.value;
    expect(decorationOf(primaryKey).color, preset.buttonFor(semantic.isDark));
    expect(decorationOf(secondaryKey).color, semantic.accentContainer);
    expect(decorationOf(secondaryKey).border, isNotNull);
    expect(decorationOf(dangerKey).color, semantic.danger.color);
    expect(decorationOf(dangerTonalKey).color, semantic.danger.container);
  });

  testWidgets('keepColorsWhenDisabled 保留原底色，background 铺在按钮底层', (tester) async {
    final semantic = await pumpHost(
      tester,
      AnimatedButton(
        key: const ValueKey('keep-btn'),
        label: '下载中',
        keepColorsWhenDisabled: true,
        background: const ColoredBox(
          key: ValueKey('btn-background'),
          color: Colors.red,
        ),
      ),
    );

    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const ValueKey('keep-btn')),
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = container.decoration! as BoxDecoration;
    expect(
      decoration.color,
      AppTheme.accentPresetObs.value.buttonFor(semantic.isDark),
    );
    expect(find.byKey(const ValueKey('btn-background')), findsOneWidget);
  });

  testWidgets('labelPrefix 不变时只让后缀滚动，前缀保持静止', (tester) async {
    var suffix = '10%';
    late StateSetter setHostState;
    await pumpHost(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          setHostState = setState;
          return AnimatedButton(
            onTap: () {},
            labelPrefix: '下载中……',
            label: suffix,
          );
        },
      ),
    );

    expect(find.text('下载中……10%'), findsOneWidget);

    suffix = '11%';
    setHostState(() {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // 前缀只有一份且不做位移/淡入淡出；新旧后缀同时存在以完成滚动换字。
    expect(find.text('下载中……'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('11%'), findsOneWidget);
    expect(find.text('下载中……10%'), findsNothing);
    expect(
      find.ancestor(of: find.text('下载中……'), matching: find.byType(Opacity)),
      findsNothing,
    );
    expect(
      find.ancestor(of: find.text('11%'), matching: find.byType(Opacity)),
      findsOneWidget,
    );

    await tester.pumpAndSettle();
    expect(find.text('下载中……11%'), findsOneWidget);
    expect(find.text('下载中……10%'), findsNothing);
    expect(find.text('下载中……'), findsNothing);
  });

  testWidgets('labelPrefix 变化时仍对整块标签做换字动画', (tester) async {
    var prefix = '下载中……';
    var suffix = '10%';
    late StateSetter setHostState;
    await pumpHost(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          setHostState = setState;
          return AnimatedButton(
            onTap: () {},
            labelPrefix: prefix,
            label: suffix,
          );
        },
      ),
    );

    prefix = '';
    suffix = '安装中……';
    setHostState(() {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('下载中……10%'), findsOneWidget);
    expect(find.text('安装中……'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('安装中……'), findsOneWidget);
    expect(find.text('下载中……10%'), findsNothing);
  });

  testWidgets('标签变化动画结束后只保留新标签文本', (tester) async {
    var label = '旧标签';
    late StateSetter setHostState;
    await pumpHost(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          setHostState = setState;
          return AnimatedButton(label: label, onTap: () {});
        },
      ),
    );

    label = '新标签';
    setHostState(() {});
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('新标签'), findsOneWidget);
    expect(find.text('旧标签'), findsNothing);
  });
}

void _noop() {}
