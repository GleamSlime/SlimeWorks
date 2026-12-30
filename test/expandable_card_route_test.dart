import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/pages/collection/picture/components/media_switcher.dart';

void main() {
  testWidgets('卡片详情路由从卡片矩形展开，下拉超过阈值可跟手关闭', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const cardKey = ValueKey<String>('expand-card');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                key: cardKey,
                width: 160,
                height: 220,
                child: const Text('卡片'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final captured = ExpandableCardOrigin.capture(
      tester.element(find.byKey(cardKey)),
    );
    expect(captured, isNotNull);
    expect(captured!.width, 160);
    expect(captured.height, 220);
    final origin = ExpandableCardOrigin.take();
    expect(origin, isNotNull);
    expect(ExpandableCardOrigin.take(), isNull);

    final navigator = Navigator.of(tester.element(find.byKey(cardKey)));
    unawaited(
      navigator.push<void>(
        ExpandableCardRoute<void>(
          settings: const RouteSettings(name: 'book-detail'),
          startRect: origin!,
          builder: (context) {
            final controller = ExpandablePullScope.maybeControllerOf(context);
            return Scaffold(
              body: SingleChildScrollView(
                controller: controller,
                child: const SizedBox(
                  height: 1600,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: 100),
                      child: Text('详情内容'),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('详情内容'), findsOneWidget);

    await tester.drag(
      find.text('详情内容'),
      const Offset(0, 260),
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
    expect(find.text('详情内容'), findsNothing);
    expect(find.text('卡片'), findsOneWidget);
  });

  testWidgets('disableAnimations 时展开壳直接显示内容且不缩放', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: ExpandableCardSurface(
            animation: const AlwaysStoppedAnimation<double>(1),
            startRect: const Rect.fromLTWH(20, 30, 120, 180),
            child: const Text('无动画详情'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('无动画详情'), findsOneWidget);
    expect(find.byType(FittedBox), findsNothing);
  });

  testWidgets('媒体库切换支持从卡片矩形展开', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: MediaAnimatedSwitcherWrapper(
              animation: const AlwaysStoppedAnimation<double>(0.5),
              navForward: true,
              pageContentKey: 'detail_1',
              expandOrigin: const Rect.fromLTWH(40, 60, 120, 160),
              child: const KeyedSubtree(
                key: ValueKey<String>('detail_1'),
                child: Text('资源集合'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('资源集合'), findsOneWidget);
    expect(find.byType(FittedBox), findsOneWidget);
  });
}
