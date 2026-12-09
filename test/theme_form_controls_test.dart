import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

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
}
