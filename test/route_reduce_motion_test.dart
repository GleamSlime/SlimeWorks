import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/routes/app_routes.dart';

void main() {
  testWidgets('减弱动态效果时页面转场不使用缩放', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 200),
      value: 0.5,
    );
    addTearDown(controller.dispose);

    Future<void> pump({required bool reduceMotion}) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(reduceMotion: reduceMotion),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) => AppRoutes.defaultTransitionsBuilder(
                context,
                controller,
                kAlwaysDismissedAnimation,
                const Text('page'),
              ),
            ),
          ),
        ),
      );
    }

    await pump(reduceMotion: false);
    expect(find.byType(ScaleTransition), findsOneWidget);

    await pump(reduceMotion: true);
    expect(find.byType(ScaleTransition), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });
}
