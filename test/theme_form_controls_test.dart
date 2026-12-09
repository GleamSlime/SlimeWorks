import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

void main() {
  testWidgets('带标签的紧凑输入框，浮动标签不与输入值重叠', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppTheme.fontScaleObs.value = 1.3;
    addTearDown(() => AppTheme.fontScaleObs.value = 1);

    final controller = TextEditingController(text: '本机节点');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1920, 1080),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.buildCustomLight(1.3),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 600,
                  child: AppTextField(
                    controller: controller,
                    decoration: const InputDecoration(labelText: 'API节点名'),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final labelRect = tester.getRect(find.text('API节点名'));
    final valueRect = tester.getRect(find.byType(EditableText));
    final fieldSize = tester.getSize(find.byType(AppTextField));
    // 失败时保留现场数值，便于区分是标签越界还是正文被压缩。
    expect(
      labelRect.bottom <= valueRect.top || labelRect.top >= valueRect.bottom,
      isTrue,
      reason: 'label=$labelRect value=$valueRect field=$fieldSize',
    );
    expect(fieldSize.height, greaterThanOrEqualTo(36));
  });

  testWidgets('桌面紧凑窗口的主按钮和线框按钮不低于输入框档位', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppTheme.fontScaleObs.value = 1;
    addTearDown(() => AppTheme.fontScaleObs.value = 1);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1920, 1080),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.buildCustomLight(1),
            home: const Scaffold(
              body: Row(
                children: [
                  FilledButton(onPressed: null, child: Text('保存')),
                  OutlinedButton(onPressed: null, child: Text('切换模式')),
                ],
              ),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final filledHeight = tester.getSize(find.byType(FilledButton)).height;
    final outlinedHeight = tester.getSize(find.byType(OutlinedButton)).height;
    expect(filledHeight, greaterThanOrEqualTo(35));
    expect(outlinedHeight, greaterThanOrEqualTo(35));
  });

  testWidgets('输入框前后缀图标保持调用方尺寸，不被 48px 最小点击区撑大', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppTheme.fontScaleObs.value = 1;
    addTearDown(() => AppTheme.fontScaleObs.value = 1);
    const iconSize = 18.0;

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1920, 1080),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.buildCustomLight(1),
            home: const Scaffold(
              body: SizedBox(
                width: 240,
                child: TextField(
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜索事件...',
                    prefixIcon: DrawIcon(StrokeIcons.search, size: iconSize),
                    suffixIcon: DrawIcon(StrokeIcons.close, size: 14),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    Size glyphSize(int index) => tester.getSize(
      find
          .descendant(
            of: find.byType(DrawIcon).at(index),
            matching: find.byType(CustomPaint),
          )
          .first,
    );

    final prefixSize = glyphSize(0);
    final suffixSize = glyphSize(1);
    expect(prefixSize.width, closeTo(iconSize, 0.01));
    expect(prefixSize.height, closeTo(iconSize, 0.01));
    expect(suffixSize.width, closeTo(14, 0.01));
    expect(suffixSize.height, closeTo(14, 0.01));
    // 外层仍保留 InputDecorator 的 48px 布局槽位，避免图标修复后文字左移、
    // 可点击后缀的热区也跟着缩小。
    expect(tester.getSize(find.byType(DrawIcon).at(0)).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(find.byType(DrawIcon).at(1)).width, greaterThanOrEqualTo(44));
  });

  testWidgets('IconButton 和按钮内的 DrawIcon 保持声明尺寸', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppTheme.fontScaleObs.value = 1;
    addTearDown(() => AppTheme.fontScaleObs.value = 1);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1920, 1080),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.buildCustomLight(1),
            home: Scaffold(
              body: Row(
                children: [
                  IconButton(
                    onPressed: () {},
                    icon: const DrawIcon(StrokeIcons.close, size: 14),
                  ),
                  TextButton.icon(
                    onPressed: () {},
                    icon: const DrawIcon(StrokeIcons.listAlt, size: 16),
                    label: const Text('日志列表'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await tester.pump();

    final closeSize = tester.getSize(find.byType(DrawIcon).at(0));
    final listSize = tester.getSize(find.byType(DrawIcon).at(1));
    expect(closeSize, const Size(14, 14));
    expect(listSize, const Size(16, 16));
  });
}
