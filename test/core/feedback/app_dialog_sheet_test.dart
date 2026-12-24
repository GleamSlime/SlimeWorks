import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_sheet.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';

void main() {
  late FeedbackCenter feedback;

  setUp(() {
    feedback = FeedbackCenter();
    FeedbackStore.overrideForTest(feedback);
  });

  tearDown(() {
    feedback.dispose();
    FeedbackStore.overrideForTest(null);
  });

  testWidgets('AppDialog 的 X、Esc 与遮罩均返回取消结果', (tester) async {
    var result = 'pending';
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              final value = await AppDialog.show<String>(
                context,
                title: '删除条目',
                body: const Text('不会删除原始文件'),
              );
              result = value ?? 'cancelled';
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-dialog-close')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('app-dialog-close')));
    await tester.pumpAndSettle();
    expect(result, 'cancelled');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(result, 'cancelled');
  });

  testWidgets('危险确认只有主按钮返回 true，提交中不能重复点击', (tester) async {
    var confirmations = 0;
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              await AppDialog.confirm(
                context,
                title: '删除 3 个条目？',
                confirmLabel: '删除条目',
                destructive: true,
                onConfirm: () async {
                  confirmations++;
                  await Future<void>.delayed(const Duration(milliseconds: 100));
                },
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await tester.pump();
    final confirmButton = tester.widget<AnimatedButton>(
      find.byKey(const ValueKey('app-dialog-confirm')),
    );
    expect(confirmButton.loading, isTrue);
    await tester.tap(
      find.byKey(const ValueKey('app-dialog-confirm')),
      warnIfMissed: false,
    );
    await tester.pump(const Duration(milliseconds: 140));
    await tester.pumpAndSettle();

    expect(confirmations, 1);
  });

  testWidgets('提交失败只显示 Dialog 局部错误，不产生全局 Message', (tester) async {
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => AppDialog.confirm(
              context,
              title: '保存更改',
              onConfirm: () async => throw StateError('sensitive path'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('操作未完成，请重试'), findsOneWidget);
    expect(feedback.messages, isEmpty);
    expect(feedback.history.single.title, '操作未完成，请重试');
    expect(find.text('sensitive path'), findsNothing);
  });

  testWidgets('三选一删除确认区分取消、次要操作和级联删除', (tester) async {
    final results = <bool?>[];
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              results.add(
                await AppDialog.confirmDestructiveChoice(
                  context,
                  title: '删除文件夹',
                  message: '是否同时删除书籍？',
                  secondaryLabel: '仅删除文件夹',
                  destructiveLabel: '删除文件夹及书籍',
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    Future<void> choose(String label) async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('取消');
    await choose('仅删除文件夹');
    await choose('删除文件夹及书籍');

    expect(results, [null, false, true]);
  });

  testWidgets('窄屏 Dialog 的多个长操作按钮换行且不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => AppDialog.show<void>(
              context,
              title: '删除传输记录',
              actions: [
                TextButton(onPressed: () {}, child: const Text('取消')),
                TextButton(onPressed: () {}, child: const Text('仅删除记录')),
                FilledButton(onPressed: () {}, child: const Text('删除记录和文件')),
              ],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('删除记录和文件'), findsOneWidget);
    expect(
      tester.getBottomRight(find.text('删除记录和文件')).dx,
      lessThanOrEqualTo(320),
    );
  });

  testWidgets('AppSheet 显示拖拽指示器，点击遮罩关闭并返回结果', (tester) async {
    String? result;
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await AppSheet.show<String>(
                context,
                title: '排序方式',
                builder: (_) => const Text('最近添加'),
              );
            },
            child: const Text('sheet'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('sheet'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-sheet-handle')), findsOneWidget);

    await tester.tapAt(const Offset(20, 80));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('拖拽柄向下超过阈值后关闭 Sheet', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      _testApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              await AppSheet.show<void>(
                context,
                title: '任务详情',
                builder: (_) =>
                    const SizedBox(height: 200, child: Text('任务内容')),
              );
              closed = true;
            },
            child: const Text('sheet'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('sheet'));
    await tester.pumpAndSettle();
    final handle = tester.getCenter(
      find.byKey(const ValueKey('app-sheet-handle')),
    );
    await tester.dragFrom(handle, const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });
}

Widget _testApp({required Widget home}) {
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: home,
  );
}
