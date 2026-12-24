import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/widgets/app_update_action_button.dart';

void main() {
  testWidgets('下载进度显示在按钮文案和背景中，下载时禁止重复点击', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateActionButton(
            idleLabel: '立即更新（自动安装）',
            stage: AppUpdateActionStage.downloading,
            progress: 0.1,
            onPressed: null,
          ),
        ),
      ),
    );

    expect(find.text('下载中……10%'), findsOneWidget);
    final fill = tester.widget<FractionallySizedBox>(
      find.byKey(const ValueKey('app-update-download-fill')),
    );
    expect(fill.widthFactor, closeTo(0.1, 0.0001));
    final button = tester.widget<AnimatedButton>(find.byType(AnimatedButton));
    expect(button.onTap, isNull);
  });

  testWidgets('总大小未知时不显示虚假的 0%', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateActionButton(
            idleLabel: '立即更新（自动安装）',
            stage: AppUpdateActionStage.downloading,
            onPressed: null,
          ),
        ),
      ),
    );

    expect(find.text('下载中……'), findsOneWidget);
    expect(find.text('下载中……0%'), findsNothing);
    expect(
      find.byKey(const ValueKey('app-update-download-fill')),
      findsNothing,
    );
  });

  testWidgets('安装阶段显示安装状态并保持禁用', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateActionButton(
            idleLabel: '立即更新（自动安装）',
            stage: AppUpdateActionStage.installing,
            progress: 1,
            onPressed: null,
          ),
        ),
      ),
    );

    expect(find.text('安装中……'), findsOneWidget);
    expect(find.text('下载中……100%'), findsNothing);
    final button = tester.widget<AnimatedButton>(find.byType(AnimatedButton));
    expect(button.onTap, isNull);
  });
}
