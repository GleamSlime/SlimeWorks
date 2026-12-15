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

  testWidgets('折起纸背完全遮住下一页，不与当前页文字重叠', (tester) async {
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
    var checked = 0;
    for (var y = 320; y < 400; y += 8) {
      for (var x = 120; x < 200; x += 8) {
        if (!fold.flapPath().contains(Offset(x.toDouble(), y.toDouble()))) {
          continue;
        }
        final offset = (y * 200 + x) * 4;
        final red = bytes!.getUint8(offset);
        final green = bytes.getUint8(offset + 1);
        final blue = bytes.getUint8(offset + 2);
        final alpha = bytes.getUint8(offset + 3);
        expect(alpha, 255, reason: '纸背 ($x,$y) 必须不透明');
        expect(blue, greaterThan(90), reason: '下一页绿色透到了纸背 ($x,$y)');
        expect(red, greaterThan(150), reason: '纸背 ($x,$y) 不是纸张底色');
        expect(green, lessThan(245), reason: '下一页绿色透到了纸背 ($x,$y)');
        checked++;
      }
    }
    expect(checked, greaterThan(3));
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
