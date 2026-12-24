part of 'reader_curl_fold_geometry.dart';

/// 翻动页可见区域：只保留未翻部分。
class ReaderCurlFrontClipper extends CustomClipper<Path> {
  const ReaderCurlFrontClipper(this.fold, {required this.mirror});

  final ReaderCurlFold fold;
  final bool mirror;

  @override
  Path getClip(Size size) {
    final front = fold.frontPath();
    if (fold.pageFullyTurned) return Path();
    if (fold.isFlat) return front;
    return mirror ? _mirrorPath(front, size.width) : front;
  }

  @override
  bool shouldReclip(ReaderCurlFrontClipper oldClipper) =>
      !identical(oldClipper.fold, fold) || oldClipper.mirror != mirror;
}

Path _mirrorPath(Path path, double width) {
  // 列主序变换矩阵：先沿 X 轴镜像，再平移回原画布。
  final matrix = Float64List.fromList(<double>[
    -1, 0, 0, 0, //
    0, 1, 0, 0,
    0, 0, 1, 0,
    width, 0, 0, 1,
  ]);
  return path.transform(matrix);
}

/// 不透明纸背与沿折痕轮廓绘制的多层渐变阴影。
class ReaderCurlFoldPainter extends CustomPainter {
  ReaderCurlFoldPainter({
    required this.fold,
    required this.paperColor,
    required this.isDark,
    required this.mirror,
  });

  final ReaderCurlFold fold;
  final Color paperColor;
  final bool isDark;
  final bool mirror;

  Color _black(double alpha) =>
      Colors.black.withValues(alpha: alpha.clamp(0.0, 1.0).toDouble());

  @override
  void paint(Canvas canvas, Size size) {
    if (fold.pageFullyTurned || fold.isFlat) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (mirror) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    if (fold.isSideDrag) {
      _paintSide(canvas, size);
    } else {
      _paintCorner(canvas, size);
    }
    canvas.restore();
  }

  /// 用同一条轮廓路径叠多层粗描边形成柔和阴影，保证阴影跟着弧线走。
  void _paintContourShadow(
    Canvas canvas,
    Path contour,
    Size size, {
    required double opacity,
    double? baseAlpha,
  }) {
    if (opacity <= 0) return;
    final unit = math.max(8.0, math.min(size.width, size.height) * 0.03);
    final alpha = baseAlpha ?? (isDark ? 0.34 : 0.20);
    final widths = <double>[unit * 2.2, unit * 1.3, unit * 0.65, unit * 0.24];
    final weights = <double>[0.16, 0.28, 0.5, 0.85];
    for (var index = 0; index < widths.length; index++) {
      canvas.drawPath(
        contour,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = widths[index]
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = _black(alpha * opacity * weights[index]),
      );
    }
  }

  void _paintPaperBackBase(Canvas canvas, Path flap) {
    // 先铺满整个折起轮廓，保证纸背不透明，下一页不会从折页里透出。
    canvas.drawPath(flap, Paint()..color = paperColor);
  }

  /// 在三角折角上叠加"从折痕到指尖"的卷曲渐变与折痕高光。
  void _paintCorner(Canvas canvas, Size size) {
    final flap = fold.flapPath();
    final front = fold.frontPath();
    final exposed = fold.exposedPath();
    final crease = fold.creasePath;
    final creaseMid = Offset(
      (fold.e.x + fold.h.x) / 2,
      (fold.e.y + fold.h.y) / 2,
    );
    final touch = Offset(fold.a.x, fold.a.y);
    final corner = Offset(fold.f.x, fold.f.y);
    final blurUnit = math.max(5.0, math.min(size.width, size.height) * 0.022);

    // 露出区域上的折痕投影：沿页角方向渐隐。
    canvas.save();
    canvas.clipPath(exposed);
    final toCorner = corner - creaseMid;
    final cornerDistance = toCorner.distance;
    if (cornerDistance > 0.5) {
      final spread = math.min(
        cornerDistance * 0.5,
        math.max(18.0, math.min(size.width, size.height) * 0.13),
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.linear(
            creaseMid,
            creaseMid + toCorner / cornerDistance * spread,
            <Color>[_black(isDark ? 0.52 : 0.36), _black(0)],
          ),
      );
    }
    canvas.restore();

    // 当前未翻页上的纸背投影。
    canvas.save();
    canvas.clipPath(front);
    canvas.drawPath(
      flap,
      Paint()
        ..color = _black(isDark ? 0.36 : 0.24)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurUnit),
    );
    _paintContourShadow(
      canvas,
      flap,
      size,
      opacity: 0.5,
      baseAlpha: isDark ? 0.30 : 0.16,
    );
    canvas.restore();

    // 折起纸背：不透明底色 + 折痕向指尖渐亮的卷曲明暗。
    canvas.save();
    canvas.clipPath(flap);
    _paintPaperBackBase(canvas, flap);
    final strong = _black(isDark ? 0.30 : 0.20);
    final soft = _black(isDark ? 0.12 : 0.06);
    final clear = _black(0);
    canvas.drawPath(
      flap,
      Paint()
        ..shader = ui.Gradient.linear(
          creaseMid,
          touch,
          <Color>[strong, soft, clear],
          <double>[0.0, 0.5, 1.0],
        ),
    );
    // 卷曲高光：纸背靠近外沿处叠一层非常淡的亮部，让纸面有弯曲感。
    if (!isDark) {
      canvas.drawPath(
        flap,
        Paint()
          ..shader = ui.Gradient.linear(
            touch,
            creaseMid,
            <Color>[
              Colors.white.withValues(alpha: 0),
              Colors.white.withValues(alpha: 0.10),
              Colors.white.withValues(alpha: 0),
            ],
            <double>[0.0, 0.16, 0.45],
          ),
      );
    }
    _paintContourShadow(
      canvas,
      crease,
      size,
      opacity: 0.85,
      baseAlpha: isDark ? 0.30 : 0.20,
    );
    canvas.restore();

    // 折痕线。
    canvas.drawPath(
      crease,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = _black(isDark ? 0.30 : 0.20),
    );
  }

  /// 侧边整页卷曲：贯穿全高的弧形折痕、带状纸背与两侧投影。
  void _paintSide(Canvas canvas, Size size) {
    final flap = fold.flapPath();
    final front = fold.frontPath();
    final exposed = fold.exposedPath();
    final crease = fold.creasePath;
    final foldX = fold.sideFoldX;
    final strip = math.max(1.0, fold.sideCurlWidth);
    final tip = foldX - strip;
    final blurUnit = math.max(6.0, math.min(size.width, size.height) * 0.026);

    // 下一页上的卷曲投影：从折痕向右渐隐。
    canvas.save();
    canvas.clipPath(exposed);
    final spread = math.min(
      size.width * 0.16,
      math.max(20.0, size.width * 0.06),
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(foldX, 0),
          Offset(foldX + spread, 0),
          <Color>[_black(isDark ? 0.50 : 0.36), _black(0)],
        ),
    );
    canvas.restore();

    // 当前未翻页上的纸背投影。
    canvas.save();
    canvas.clipPath(front);
    canvas.drawPath(
      flap,
      Paint()
        ..color = _black(isDark ? 0.34 : 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurUnit),
    );
    _paintContourShadow(
      canvas,
      flap,
      size,
      opacity: 0.45,
      baseAlpha: isDark ? 0.28 : 0.16,
    );
    canvas.restore();

    // 纸背主体：不透明底色 + 横向卷曲渐变。
    canvas.save();
    canvas.clipPath(flap);
    _paintPaperBackBase(canvas, flap);
    final strong = _black(isDark ? 0.30 : 0.20);
    final edge = _black(isDark ? 0.16 : 0.08);
    final clear = _black(0);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(tip, 0),
          Offset(foldX, 0),
          <Color>[edge, clear, strong],
          <double>[0.0, 0.42, 1.0],
        ),
    );
    // 纵向高光：中间手指位置弯曲最明显，两侧略暗。
    final mid = size.height * 0.5;
    final highlight = isDark
        ? Colors.white.withValues(alpha: 0.03)
        : Colors.white.withValues(alpha: 0.14);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, 0),
          Offset(0, size.height),
          <Color>[_black(0.05), highlight, _black(0.05)],
          <double>[0.0, (mid / size.height).clamp(0.0, 1.0), 1.0],
        ),
    );
    _paintContourShadow(
      canvas,
      crease,
      size,
      opacity: 0.85,
      baseAlpha: isDark ? 0.30 : 0.20,
    );
    canvas.restore();

    // 折痕线。
    canvas.drawPath(
      crease,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = _black(isDark ? 0.28 : 0.18),
    );
  }

  @override
  bool shouldRepaint(ReaderCurlFoldPainter oldDelegate) =>
      !identical(oldDelegate.fold, fold) ||
      oldDelegate.paperColor != paperColor ||
      oldDelegate.isDark != isDark ||
      oldDelegate.mirror != mirror;
}
