import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_effect.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_fold_geometry.dart';

Future<ui.Image> _image(Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 30, 60), Paint()..color = color);
  final picture = recorder.endRecording();
  return picture.toImage(30, 60);
}

Future<void> _mount(WidgetTester tester, GlobalKey<ReaderCurlEffectState> key) {
  return tester.pumpWidget(
    Theme(
      data: ThemeData(canvasColor: const Color(0xFFF4EEDF)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 200,
            height: 400,
            child: ReaderCurlEffect(key: key),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('向前翻页同时绘制当前页和下一页，折角跟随进度', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final current = await _image(const Color(0xFFFFFFFF));
    final next = await _image(const Color(0xFFEEEEEE));
    addTearDown(current.dispose);
    addTearDown(next.dispose);
    await _mount(tester, key);

    key.currentState!.begin(
      direction: ReaderCurlDirection.forward,
      turningPage: current,
      targetPage: next,
      touchPosition: const Offset(180, 300),
    );
    key.currentState!.updateProgress(0.35);
    await tester.pump();

    final images = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    expect(images, hasLength(2));
    expect(images.first.image!.isCloneOf(next), isTrue);
    expect(images.last.image!.isCloneOf(current), isTrue);
    expect(find.byType(ClipPath), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('当前页只显示未翻部分，纸背不透明，下一页在底层露出', (tester) async {
    final effectKey = GlobalKey<ReaderCurlEffectState>();
    final boundaryKey = GlobalKey();
    final current = await _image(const Color(0xFFFFFFFF));
    final next = await _image(const Color(0xFF00FF00));
    addTearDown(current.dispose);
    addTearDown(next.dispose);
    await tester.pumpWidget(
      Theme(
        data: ThemeData(canvasColor: const Color(0xFFF4EEDF)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 200,
                height: 400,
                child: ReaderCurlEffect(key: effectKey),
              ),
            ),
          ),
        ),
      ),
    );

    effectKey.currentState!.begin(
      direction: ReaderCurlDirection.forward,
      turningPage: current,
      targetPage: next,
      touchPosition: const Offset(110, 300),
    );
    effectKey.currentState!.updateProgress(
      0.45,
      touchPosition: const Offset(110, 300),
    );
    await tester.pump();

    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final snapshot = await boundary.toImage(pixelRatio: 1);
      final data = await snapshot.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      snapshot.dispose();
      return data!;
    });
    final fold = ReaderCurlFold(const Offset(110, 300), const Size(200, 400));
    int pixel(int x, int y) => (y * 200 + x) * 4;
    int channel(int x, int y, int offset) =>
        bytes!.getUint8(pixel(x, y) + offset);

    // 折起纸背区域必须不透明且为纸张底色，不能透出下一页绿色。
    final flapPoint = Offset(
      (fold.a.x + fold.e.x + fold.h.x) / 3,
      (fold.a.y + fold.e.y + fold.h.y) / 3,
    );
    expect(fold.flapPath().contains(flapPoint), isTrue);
    final fx = flapPoint.dx.round();
    final fy = flapPoint.dy.round();
    expect(channel(fx, fy, 3), 255, reason: '纸背必须不透明');
    expect(channel(fx, fy, 0), greaterThan(150), reason: '纸背不是纸张底色');
    expect(channel(fx, fy, 1), lessThan(245), reason: '下一页绿色透到了纸背');
    expect(channel(fx, fy, 2), greaterThan(90), reason: '纸背不是纸张底色');

    // 折角露出的区域应显示下一层页面（绿色），而不是当前页残留。
    final exposedPoint = Offset(
      (fold.f.x + fold.e.x + fold.h.x) / 3,
      (fold.f.y + fold.e.y + fold.h.y) / 3,
    );
    expect(fold.exposedPath().contains(exposedPoint), isTrue);
    expect(fold.frontPath().contains(exposedPoint), isFalse);
    final ex = exposedPoint.dx.round();
    final ey = exposedPoint.dy.round();
    expect(channel(ex, ey, 0), lessThan(60), reason: '露出区域仍残留当前页');
    expect(channel(ex, ey, 1), greaterThan(180), reason: '下一页未在底层露出');
    expect(channel(ex, ey, 2), lessThan(60), reason: '露出区域仍残留当前页');

    // 未翻区域仍显示当前页白色快照。
    expect(fold.frontPath().contains(const Offset(20, 20)), isTrue);
    expect(channel(20, 20, 0), greaterThan(230));
    expect(channel(20, 20, 1), greaterThan(230));
    expect(channel(20, 20, 2), greaterThan(230));
  });

  testWidgets('向后翻页保留同一当前页快照并镜像折角', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final current = await _image(const Color(0xFFFFFFFF));
    final previous = await _image(const Color(0xFFDDDDDD));
    addTearDown(current.dispose);
    addTearDown(previous.dispose);
    await _mount(tester, key);

    key.currentState!.begin(
      direction: ReaderCurlDirection.backward,
      turningPage: current,
      targetPage: previous,
      touchPosition: const Offset(20, 300),
    );
    key.currentState!.updateProgress(0.35);
    await tester.pump();

    final images = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    expect(images.first.image!.isCloneOf(previous), isTrue);
    expect(images.last.image!.isCloneOf(current), isTrue);
    final painter =
        tester.widget<CustomPaint>(find.byType(CustomPaint).last).painter
            as ReaderCurlFoldPainter;
    expect(painter.mirror, isTrue);
    expect(
      painter.paperColor,
      Color.alphaBlend(
        Colors.black.withValues(alpha: 0.06),
        const Color(0xFFF4EEDF),
      ),
    );
    expect(painter.paperColor.a, 1.0);
  });

  test('侧边折痕与裁剪边缘共用同一条曲线，阴影不会退化成直线', () {
    const size = Size(240, 420);
    final fold = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 210),
      start: const Offset(220, 210),
      size: size,
    );

    final top = fold.creasePointAt(0);
    final mid = fold.creasePointAt(0.5);
    final bottom = fold.creasePointAt(1);
    expect(top.dx, closeTo(fold.sideFoldX, 0.01));
    expect(bottom.dx, closeTo(fold.sideFoldX, 0.01));
    expect(mid.dy, closeTo(210, 1));
    expect(
      mid.dx,
      greaterThan(fold.sideFoldX + 1),
      reason: '侧边折痕必须是弧线，否则阴影会与翻页边缘错位',
    );

    // 弧线右侧是露出的下一页，纸背内侧是弧形折页，未翻当前页在其左侧。
    expect(fold.exposedPath().contains(Offset(mid.dx + 3, mid.dy)), isTrue);
    expect(
      fold.flapPath().contains(Offset(fold.sideFoldX - 4, mid.dy)),
      isTrue,
    );
    expect(
      fold.frontPath().contains(
        Offset(fold.sideFoldX - fold.sideCurlWidth - 3, mid.dy),
      ),
      isTrue,
    );
    expect(fold.frontPath().contains(Offset(mid.dx + 3, mid.dy)), isFalse);
  });

  test('左侧起手向后翻页整体镜像，右侧仍保留未翻当前页', () {
    const size = Size(240, 420);
    final fold = ReaderCurlFold.sideDrag(
      touch: const Offset(90, 210),
      start: const Offset(20, 210),
      size: size,
    );
    expect(fold.sideFoldX, closeTo(170, 0.001));
    final mirrorClip = ReaderCurlFrontClipper(fold, mirror: true).getClip(size);
    expect(mirrorClip.contains(const Offset(239, 210)), isTrue);
    expect(mirrorClip.contains(const Offset(5, 210)), isFalse);
  });

  test('右上角与右下角使用不同卷曲方向、曲率与阴影高度', () {
    const size = Size(240, 420);
    final bottom = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 350),
      start: const Offset(220, 390),
      size: size,
    );
    final top = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 70),
      start: const Offset(220, 30),
      size: size,
    );

    expect(bottom.region, ReaderCurlFoldRegion.bottomCorner);
    expect(bottom.f.y, size.height);
    expect(bottom.isTopCorner, isFalse);
    expect(top.region, ReaderCurlFoldRegion.topCorner);
    expect(top.f.y, 0);
    expect(top.isTopCorner, isTrue);
    expect(top.curvature, lessThan(bottom.curvature));
    expect(top.shadowElevation, lessThan(bottom.shadowElevation));

    // 上角卷曲移除右上区域，下角保留右上区域。
    expect(bottom.frontPath().contains(const Offset(239, 1)), isTrue);
    expect(top.frontPath().contains(const Offset(239, 1)), isFalse);
    expect(top.frontPath().contains(const Offset(239, 419)), isTrue);
    expect(bottom.frontPath().contains(const Offset(239, 419)), isFalse);

    // 上下折角的纸背与露出区域都必须有有限路径，阴影点同步翻转。
    for (final fold in <ReaderCurlFold>[top, bottom]) {
      expect(fold.flapPath().getBounds().isFinite, isTrue);
      expect(fold.exposedPath().getBounds().isFinite, isTrue);
      expect(fold.creasePath.getBounds().isFinite, isTrue);
      expect(fold.p1.x.isFinite && fold.p1.y.isFinite, isTrue);
      expect(fold.p2.x.isFinite && fold.p2.y.isFinite, isTrue);
    }
  });

  test('同一折页状态复用路径缓存，避免每帧重复构造', () {
    final fold = ReaderCurlFold(const Offset(110, 300), const Size(200, 400));
    expect(identical(fold.flapPath(), fold.flapPath()), isTrue);
    expect(identical(fold.exposedPath(), fold.exposedPath()), isTrue);
    expect(identical(fold.frontPath(), fold.frontPath()), isTrue);
    expect(identical(fold.creasePath, fold.creasePath), isTrue);
  });

  testWidgets('更新进度只刷新折页绘制层，不重建页面快照图层', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final current = await _image(const Color(0xFFFFFFFF));
    final next = await _image(const Color(0xFFEEEEEE));
    addTearDown(current.dispose);
    addTearDown(next.dispose);
    await _mount(tester, key);

    key.currentState!.begin(
      direction: ReaderCurlDirection.forward,
      turningPage: current,
      targetPage: next,
      touchPosition: const Offset(180, 300),
    );
    await tester.pump();
    final before = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    key.currentState!.updateProgress(
      0.2,
      touchPosition: const Offset(160, 300),
    );
    await tester.pump();
    final after = tester.widgetList<RawImage>(find.byType(RawImage)).toList();

    expect(after, hasLength(2));
    expect(identical(before[0], after[0]), isTrue, reason: '下一页底图被重建');
    expect(identical(before[1], after[1]), isTrue, reason: '当前页快照被重建');
  });

  test('右侧中部横向拖动从右侧掀起，不折向页面右下角', () {
    const size = Size(240, 420);
    final fold = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 210),
      start: const Offset(220, 210),
      size: size,
    );

    expect(fold.isSideDrag, isTrue);
    // 从 220 起手、拖到 150，实际位移 70；右边缘为 240，
    // 折痕应位于 170，而不是直接跳到手指的绝对坐标 150。
    expect(fold.a.x, closeTo(170, 0.001));
    final clip = ReaderCurlFrontClipper(
      ReaderCurlFold.sideDrag(
        touch: Offset(150, 210),
        start: Offset(220, 210),
        size: size,
      ),
      mirror: false,
    ).getClip(size);
    final removed = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      clip,
    );
    final bounds = removed.getBounds();
    expect(bounds.right, 240);
    expect(bounds.top, 0);
    expect(bounds.bottom, 420);
    expect(fold.flapPath().getBounds().height, 420);
    expect(fold.f.y, isNot(size.height));
  });

  test('右下角起手仍使用书角几何，不被误判为侧边拖动', () {
    const size = Size(240, 420);
    final fold = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 350),
      start: const Offset(220, 390),
      size: size,
    );

    expect(fold.isSideDrag, isFalse);
    expect(fold.f.y, size.height);
  });

  test('折角起点不裁剪纸面，拖动后才移除右下角区域', () {
    const size = Size(200, 400);
    final flat = ReaderCurlFold(const Offset(200, 400), size);
    final clippedAtStart = ReaderCurlFrontClipper(
      flat,
      mirror: false,
    ).getClip(size);
    expect(clippedAtStart.getBounds(), const Rect.fromLTWH(0, 0, 200, 400));

    final folded = ReaderCurlFold(const Offset(110, 300), size);
    final clipped = ReaderCurlFrontClipper(folded, mirror: false).getClip(size);
    expect(clipped.getBounds(), const Rect.fromLTWH(0, 0, 200, 400));
    expect(folded.flapPath().getBounds().width, greaterThan(0));
    expect(folded.flapPath().getBounds().height, greaterThan(0));
  });

  test('折角几何覆盖页角、中部和翻出边界，不产生非有限坐标', () {
    const size = Size(240, 480);
    final points = <Offset>[
      const Offset(239.5, 479.5),
      const Offset(220, 430),
      const Offset(180, 360),
      const Offset(120, 250),
      const Offset(40, 390),
      const Offset(0, 480),
      const Offset(-240, 480),
    ];
    for (final point in points) {
      final fold = ReaderCurlFold(point, size);
      final path = fold.flapPath();
      final bounds = path.getBounds();
      expect(bounds.isFinite, isTrue, reason: '$point');
      final clip = ReaderCurlFrontClipper(
        fold,
        mirror: point.dx < 0,
      ).getClip(size);
      expect(clip.getBounds().isFinite, isTrue, reason: '$point');
    }
  });

  testWidgets('松手动画从固定起始进度插值，完成后只通知一次', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final current = await _image(const Color(0xFFFFFFFF));
    var completed = 0;
    bool? committed;
    await _mount(tester, key);
    key.currentState!.begin(
      direction: ReaderCurlDirection.forward,
      turningPage: current,
    );
    key.currentState!.updateProgress(0.5);

    key.currentState!.settle(
      commit: true,
      onComplete: (value) {
        completed++;
        committed = value;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(completed, 1);
    expect(committed, isTrue);
    expect(key.currentState!.isActive, isFalse);
  });

  testWidgets('同一组件连续两次翻页都能完成，不重复创建 Ticker', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final first = await _image(const Color(0xFFFFFFFF));
    final second = await _image(const Color(0xFFEEEEEE));
    var completed = 0;
    await _mount(tester, key);

    for (var turn = 0; turn < 2; turn++) {
      key.currentState!.begin(
        direction: ReaderCurlDirection.forward,
        turningPage: turn == 0 ? first : second,
      );
      key.currentState!.settle(commit: true, onComplete: (_) => completed++);
      await tester.pumpAndSettle();
    }

    expect(tester.takeException(), isNull);
    expect(completed, 2);
  });

  testWidgets('透明页面快照时当前页仍铺不透明纸底，下一页不会与本页重合', (tester) async {
    final effectKey = GlobalKey<ReaderCurlEffectState>();
    final boundaryKey = GlobalKey();
    final current = await _image(const Color(0x00000000));
    final next = await _image(const Color(0xFF00FF00));
    addTearDown(current.dispose);
    addTearDown(next.dispose);
    await tester.pumpWidget(
      Theme(
        data: ThemeData(canvasColor: const Color(0xFFF4EEDF)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 200,
                height: 400,
                child: ReaderCurlEffect(key: effectKey),
              ),
            ),
          ),
        ),
      ),
    );

    effectKey.currentState!.begin(
      direction: ReaderCurlDirection.forward,
      turningPage: current,
      targetPage: next,
      touchPosition: const Offset(110, 300),
    );
    effectKey.currentState!.updateProgress(
      0.45,
      touchPosition: const Offset(110, 300),
    );
    await tester.pump();

    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final snapshot = await boundary.toImage(pixelRatio: 1);
      final data = await snapshot.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      snapshot.dispose();
      return data!;
    });
    int pixel(int x, int y) => (y * 200 + x) * 4;
    int channel(int x, int y, int offset) =>
        bytes!.getUint8(pixel(x, y) + offset);

    // 当前页快照透明时，未翻区域必须是纸张底色，而不是下一页绿色透出来。
    final fold = ReaderCurlFold(const Offset(110, 300), const Size(200, 400));
    expect(fold.frontPath().contains(const Offset(20, 20)), isTrue);
    expect(channel(20, 20, 3), 255, reason: '当前页必须铺不透明纸底');
    expect(channel(20, 20, 0), greaterThan(200), reason: '当前页透出了下一页');
    expect(channel(20, 20, 1), greaterThan(200), reason: '当前页透出了下一页');
    expect(channel(20, 20, 2), greaterThan(180), reason: '当前页透出了下一页');

    // 折角露出的区域仍应显示下一页（绿色）。
    final ex = ((fold.f.x + fold.e.x + fold.h.x) / 3).clamp(0, 199).toInt();
    final ey = ((fold.f.y + fold.e.y + fold.h.y) / 3).clamp(0, 399).toInt();
    expect(channel(ex, ey, 1), greaterThan(180), reason: '下一页未在露出区域显示');
    expect(channel(ex, ey, 0), lessThan(60));
  });

  test('右下角、侧面、左上角三种起手方式使用不同折页几何', () {
    const size = Size(240, 420);
    final bottomRight = ReaderCurlFold.sideDrag(
      touch: const Offset(130, 350),
      start: const Offset(220, 390),
      size: size,
      direction: ReaderCurlDirection.forward,
    );
    final side = ReaderCurlFold.sideDrag(
      touch: const Offset(150, 210),
      start: const Offset(220, 210),
      size: size,
      direction: ReaderCurlDirection.forward,
    );
    final topLeft = ReaderCurlFold.sideDrag(
      touch: const Offset(110, 90),
      start: const Offset(20, 30),
      size: size,
      direction: ReaderCurlDirection.backward,
    );

    expect(bottomRight.isSideDrag, isFalse);
    expect(bottomRight.region, ReaderCurlFoldRegion.bottomCorner);
    expect(bottomRight.f.y, closeTo(420, 0.001));
    expect(bottomRight.flapPath().getBounds().height, lessThan(420));

    expect(side.isSideDrag, isTrue);
    expect(side.region, ReaderCurlFoldRegion.side);
    expect(side.flapPath().getBounds().height, closeTo(420, 0.01));

    expect(topLeft.isSideDrag, isFalse);
    expect(topLeft.region, ReaderCurlFoldRegion.topCorner);
    expect(topLeft.f.y, closeTo(0, 0.001));
    // 向后翻页几何按右侧规范坐标计算，绘制/裁剪时水平镜像到左上角。
    final clip = ReaderCurlFrontClipper(topLeft, mirror: true).getClip(size);
    expect(clip.contains(const Offset(239, 419)), isTrue);
    expect(clip.contains(const Offset(1, 1)), isFalse);

    // 同一组件内三种起手区域可以自由切换，不会残留上一种模式。
    final switchedSide = ReaderCurlFold.sideDrag(
      touch: const Offset(130, 200),
      start: const Offset(20, 210),
      size: size,
      direction: ReaderCurlDirection.backward,
    );
    expect(switchedSide.isSideDrag, isTrue);
    expect(switchedSide.region, ReaderCurlFoldRegion.side);
  });

  testWidgets('短拖松手回弹时回调 false，不执行换页', (tester) async {
    final key = GlobalKey<ReaderCurlEffectState>();
    final current = await _image(const Color(0xFFFFFFFF));
    final previous = await _image(const Color(0xFFDDDDDD));
    var completed = 0;
    bool? committed;
    await _mount(tester, key);
    key.currentState!.begin(
      direction: ReaderCurlDirection.backward,
      turningPage: current,
      targetPage: previous,
    );
    key.currentState!.updateProgress(0.15);
    key.currentState!.settle(
      commit: false,
      onComplete: (value) {
        completed++;
        committed = value;
      },
    );
    await tester.pumpAndSettle();

    expect(completed, 1);
    expect(committed, isFalse);
    expect(key.currentState!.progress, 0);
  });
}
