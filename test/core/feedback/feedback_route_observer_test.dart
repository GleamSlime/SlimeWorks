import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_route_observer.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';

void main() {
  late FeedbackCenter center;
  late FeedbackRouteObserver observer;
  late BuildContext homeContext;

  setUp(() {
    center = FeedbackCenter();
    FeedbackStore.overrideForTest(center);
    observer = FeedbackRouteObserver();
  });

  tearDown(() {
    FeedbackStore.overrideForTest(null);
    center.dispose();
  });

  testWidgets('普通页面转场不暂停，多个 PopupRoute 全部关闭后才恢复', (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [observer],
      home: Builder(
        builder: (context) {
          homeContext = context;
          return Scaffold(
          body: Column(
            children: [
              ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const Scaffold()),
                ),
                child: const Text('page'),
              ),
              ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AlertDialog(title: Text('one')),
                ),
                child: const Text('dialog'),
              ),
            ],
          ),
          );
        },
      ),
    ));

    await tester.tap(find.text('page'));
    await tester.pumpAndSettle();
    expect(center.modalOpen, isFalse);

    Navigator.of(homeContext).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('dialog'));
    await tester.pumpAndSettle();
    expect(center.modalOpen, isTrue);

    // 直接在导航栈上再推一个 Dialog，模拟极端的多层弹层。
    final dialogContext = tester.element(find.text('one'));
    showDialog<void>(
      context: dialogContext,
      builder: (_) => const AlertDialog(title: Text('two')),
    );
    await tester.pumpAndSettle();
    Navigator.of(dialogContext).pop();
    await tester.pumpAndSettle();
    expect(center.modalOpen, isTrue);

    Navigator.of(dialogContext).pop();
    await tester.pumpAndSettle();
    expect(center.modalOpen, isFalse);
  });
}
