import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/collection/library/components/library_clear_confirm_dialog.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    void Function(ClearLibraryDialogResult?)? onResult,
  }) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1000, 800),
        builder: (context, child) => MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final result = await showClearLibraryConfirmDialog(context);
                onResult?.call(result);
              },
              child: const Text('清空'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
  }

  testWidgets('默认不勾选，确认后保留 AI 标签缓存', (tester) async {
    ClearLibraryDialogResult? result;
    await open(tester, onResult: (value) => result = value);

    expect(find.text('清空 AI 解析标签缓存'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
      reason: '默认保留缓存，避免清空后重复消耗模型',
    );

    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(result?.clearAiCache, isFalse);
  });

  testWidgets('勾选后确认才连带清空缓存', (tester) async {
    ClearLibraryDialogResult? result;
    await open(tester, onResult: (value) => result = value);

    await tester.tap(find.text('清空 AI 解析标签缓存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pumpAndSettle();
    expect(result?.clearAiCache, isTrue);
  });

  testWidgets('取消时不返回清空结果', (tester) async {
    ClearLibraryDialogResult? result;
    await open(tester, onResult: (value) => result = value);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
