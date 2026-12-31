import 'dart:async';
import 'dart:math' as math;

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
    expect(captured!.rect.width, 160);
    expect(captured.rect.height, 220);
    final origin = ExpandableCardOrigin.take();
    expect(origin, isNotNull);
    expect(ExpandableCardOrigin.take(), isNull);
    // 路由页重建时按 pageKey 固定展开起点，避免后续取不到起点退化成普通路由。
    ExpandableCardOrigin.capture(tester.element(find.byKey(cardKey)));
    ExpandableCardOrigin.bind('expand-book');
    const routeKey = ValueKey<String>('detail-route');
    final routeOrigin = ExpandableCardOrigin.routeOriginFor(routeKey, 'expand-book');
    expect(routeOrigin, isNotNull);
    expect(routeOrigin!.rect.width, 160);
    expect(
      ExpandableCardOrigin.routeOriginFor(routeKey, 'expand-book'),
      routeOrigin,
    );
    ExpandableCardOrigin.releaseRouteOrigin(routeKey);

    final navigator = Navigator.of(tester.element(find.byKey(cardKey)));
    unawaited(
      navigator.push<void>(
        ExpandableCardRoute<void>(
          settings: const RouteSettings(name: 'book-detail'),
          startRect: origin!.rect,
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
    expect(find.byType(Transform), findsWidgets);
  });

  testWidgets('媒体库子页顶部下拉跟手并超过阈值返回上一级', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final pulls = <double>[];
    final controller = ExpandablePullScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: ExpandableInPageSurface(
              scrollController: controller,
              onDismiss: pulls.add,
              child: Builder(
                builder: (context) => SingleChildScrollView(
                  controller:
                      ExpandablePullScope.maybeControllerOf(context) ??
                      controller,
                  child: const SizedBox(
                    height: 1400,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: EdgeInsets.only(top: 80),
                        child: Text('资源子页'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('资源子页')),
    );
    await gesture.moveBy(const Offset(0, 220));
    await tester.pump();
    expect(pulls, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    // 松手瞬间的下拉位移随 onDismiss 交给退出转场（收回动画从中断处继续）。
    expect(pulls, isNotEmpty);
    expect(pulls.single, greaterThan(160));
    controller.dispose();
  });

  testWidgets('媒体库展开完成后内容尺寸保持满屏，不逐次缩小', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: MediaAnimatedSwitcherWrapper(
              animation: const AlwaysStoppedAnimation<double>(1),
              navForward: true,
              pageContentKey: 'detail_1',
              expandOrigin: const Rect.fromLTWH(20, 40, 80, 120),
              child: const KeyedSubtree(
                key: ValueKey<String>('detail_1'),
                child: SizedBox(
                  key: ValueKey<String>('media-page-content'),
                  width: 400,
                  height: 600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final size = tester.getSize(
      find.byKey(const ValueKey<String>('media-page-content')),
    );
    expect(size.width, 400);
    expect(size.height, 600);
  });

  group('#195 转场动画回归', () {
    const originRect = Rect.fromLTWH(20, 40, 160, 200);
    const markerKey = ValueKey<String>('probe-marker');
    const coverKey = ValueKey<String>('probe-cover');

    // 卡片宽 160 / 内容区宽 400 —— 起始帧的预期缩放。
    const beginScale = 0.4;

    double minMarkerScale(WidgetTester tester) {
      var minScale = 1.0;
      for (final transform in tester.widgetList<Transform>(
        find.ancestor(
          of: find.byKey(markerKey),
          matching: find.byType(Transform),
        ),
      )) {
        final sx = transform.transform.entry(0, 0);
        if (sx < minScale) minScale = sx;
      }
      return minScale;
    }

    Future<void> pumpHarness(
      WidgetTester tester, {
      required bool forward,
      WidgetBuilder? cover,
      double exitStartPull = 0,
    }) async {
      await tester.pumpWidget(
        _SwitcherHarness(
          forward: forward,
          origin: originRect,
          cover: cover,
          exitStartPull: exitStartPull,
        ),
      );
    }

    testWidgets('展开转场逐帧更新，中途尺寸严格介于卡片与满屏之间', (tester) async {
      await pumpHarness(tester, forward: true);
      await tester.pump();
      expect(minMarkerScale(tester), closeTo(beginScale, 0.02));

      // 关键回归断言：动画中途页面必须在卡片与满屏之间连续变化。
      // transitionBuilder 产出的组件若不监听动画，页面会永远停在起始帧
      // （表现为点开文件夹后页面一直保持缩小状态）。
      await tester.pump(const Duration(milliseconds: 150));
      final midScale = minMarkerScale(tester);
      expect(midScale, greaterThan(beginScale + 0.05), reason: '动画应从卡片开始长大');
      expect(midScale, lessThan(0.98), reason: '动画尚未结束，不应提前到达满屏');

      await tester.pumpAndSettle();
      expect(minMarkerScale(tester), closeTo(1.0, 0.01));
    });

    testWidgets('展开初期封面副本可见，正文延迟淡入，结束时封面移除', (tester) async {
      await pumpHarness(
        tester,
        forward: true,
        cover: (context) =>
            const SizedBox(key: coverKey, width: 160, height: 200),
      );
      await tester.pump();
      // t=0：封面在、正文透明度 0（旧卡片视觉先顶着）。
      expect(find.byKey(coverKey), findsOneWidget);
      double opacityOf(Key key) {
        final opacity = tester.widgetList<Opacity>(
          find.ancestor(of: find.byKey(key), matching: find.byType(Opacity)),
        ).first;
        return opacity.opacity;
      }

      expect(opacityOf(coverKey), greaterThan(0.9));
      await tester.pump(const Duration(milliseconds: 30));
      expect(opacityOf(markerKey), lessThan(0.15));
      await tester.pumpAndSettle();
      expect(minMarkerScale(tester), closeTo(1.0, 0.01));
      // 封面淡出后从树中移除，正文完全显示。
      expect(find.byKey(coverKey), findsNothing);
      expect(opacityOf(markerKey), closeTo(1.0, 0.01));
    });

    testWidgets('返回上一级时旧页面收回到卡片矩形', (tester) async {
      await pumpHarness(tester, forward: false);
      await tester.pump();
      // 返回起点：满屏。
      expect(minMarkerScale(tester), closeTo(1.0, 0.02));
      await tester.pump(const Duration(milliseconds: 150));
      final midScale = minMarkerScale(tester);
      expect(midScale, greaterThan(beginScale + 0.05));
      expect(midScale, lessThan(0.98));
      await tester.pumpAndSettle();
      // 收回终点：恰好是卡片矩形大小（而不是滑走或停在中间尺寸）。
      expect(minMarkerScale(tester), closeTo(beginScale, 0.02));
    });

    testWidgets('松手关闭时收回动画从下拉位移延续', (tester) async {
      await pumpHarness(tester, forward: false, exitStartPull: 120);
      await tester.pump();
      // 起始帧应包含下拉位移（与松手时页面状态连续，而不是先弹回全屏）。
      final transforms = tester.widgetList<Transform>(
        find.ancestor(of: find.byKey(markerKey), matching: find.byType(Transform)),
      );
      final maxDy = transforms.fold<double>(
        0,
        (max, t) => math.max(max, t.transform.getTranslation().y.abs()),
      );
      expect(maxDy, greaterThan(100));
      await tester.pumpAndSettle();
      expect(minMarkerScale(tester), closeTo(beginScale, 0.02));
    });

    testWidgets('系统打断下拉（PointerCancel）时回弹且不触发关闭', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pulls = <double>[];
      final controller = ExpandablePullScrollController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 700,
              child: ExpandableInPageSurface(
                scrollController: controller,
                onDismiss: pulls.add,
                child: Builder(
                  builder: (context) => SingleChildScrollView(
                    controller:
                        ExpandablePullScope.maybeControllerOf(context) ??
                        controller,
                    child: const SizedBox(
                      height: 1400,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Text('资源子页'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('资源子页')),
      );
      await gesture.moveBy(const Offset(0, 300));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      // 打断不是松手：不关闭，页面回弹到原位。
      expect(pulls, isEmpty);
      controller.dispose();
    });
  });
}

/// 驱动 MediaAnimatedSwitcherWrapper 的动画 harness。
class _SwitcherHarness extends StatefulWidget {
  const _SwitcherHarness({
    required this.forward,
    required this.origin,
    this.cover,
    this.exitStartPull = 0,
  });

  final bool forward;
  final Rect origin;
  final WidgetBuilder? cover;
  final double exitStartPull;

  /// 前进时子页 key 命中 pageContentKey（展开新页）；
  /// 返回时子页 key 不命中（被收回的旧页）。
  String get childKey => forward ? 'target' : 'previous';

  @override
  State<_SwitcherHarness> createState() => _SwitcherHarnessState();
}

class _SwitcherHarnessState extends State<_SwitcherHarness>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.forward) {
      _controller.value = 0;
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 600,
          child: MediaAnimatedSwitcherWrapper(
            animation: _controller,
            navForward: widget.forward,
            pageContentKey: 'target',
            expandOrigin: widget.origin,
            expandCover: widget.cover,
            exitStartPull: widget.exitStartPull,
            child: KeyedSubtree(
              key: ValueKey<String>(widget.childKey),
              child: const ColoredBox(
                color: Colors.white,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    key: ValueKey<String>('probe-marker'),
                    width: 400,
                    height: 600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
