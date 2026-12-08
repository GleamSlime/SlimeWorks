import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_motion.dart';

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
    expect(find.byType(Transform), findsOneWidget);
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(FadeTransition), findsOneWidget);

    await pump(reduceMotion: true);
    expect(find.byType(Transform), findsNothing);
    expect(find.byType(FadeTransition), findsOneWidget);
    expect(find.text('page'), findsOneWidget);

    controller.value = 1;
    await pump(reduceMotion: false);
    expect(find.byType(ImageFiltered), findsNothing);
  });

  test('fadeUp 退场使用 slow 的相邻低档 base', () {
    final route = AppPageTransitions.fadeUp(
      const SizedBox(),
      settings: const RouteSettings(name: '/test'),
    );

    expect(route.transitionDuration, AppMotion.slow);
    expect(route.reverseTransitionDuration, AppMotion.base);
  });
}
