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

  testWidgets('进度更新时只滚动百分比，下载中前缀保持静止', (tester) async {
    var progress = 0.1;
    late StateSetter setHostState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return AppUpdateActionButton(
                idleLabel: '立即更新（自动安装）',
                stage: AppUpdateActionStage.downloading,
                progress: progress,
                onPressed: null,
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('下载中……10%'), findsOneWidget);

    progress = 0.2;
    setHostState(() {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('下载中……'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('20%'), findsOneWidget);
    expect(find.text('下载中……10%'), findsNothing);
    expect(
      find.ancestor(of: find.text('下载中……'), matching: find.byType(Opacity)),
      findsNothing,
    );

    await tester.pumpAndSettle();
    expect(find.text('下载中……20%'), findsOneWidget);
    expect(find.text('20%'), findsNothing);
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
