import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 右下角折角几何与纸背绘制。
///
/// 几何算法移植自 flutter_book_reader 1.5.13 的 SimulationReader：
/// https://pub.dev/packages/flutter_book_reader
///
/// MIT License
/// Copyright (c) 2026 ck
///
/// Permission is hereby granted, free of charge, to any person obtaining a copy
/// of this software and associated documentation files (the "Software"), to deal
/// in the Software without restriction, including without limitation the rights
/// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
/// copies of the Software, and to permit persons to whom the Software is
/// furnished to do so, subject to the following conditions:
///
/// The above copyright notice and this permission notice shall be included in all
/// copies or substantial portions of the Software.
///
/// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
/// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
/// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
/// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
/// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
/// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
/// SOFTWARE.

class _FoldLine {
  const _FoldLine(this.a, this.b, this.slope, this.intercept);

  final math.Point<double> a;
  final math.Point<double> b;
  final double slope;
  final double intercept;
}

_FoldLine _lineEquation(math.Point<double> p1, math.Point<double> p2) {
  double slope;
  if (p1.x == p2.x) {
    slope = p1.y == p2.y
        ? double.nan
        : (p1.y > p2.y ? double.infinity : double.negativeInfinity);
  } else {
    slope = (p1.y - p2.y) / (p1.x - p2.x);
  }
  final intercept =
      (slope.isNaN || slope.isInfinite) ? double.nan : p1.y - slope * p1.x;
  return _FoldLine(p1, p2, slope, intercept);
}

math.Point<double> _cross(
  math.Point<double> a,
  math.Point<double> b,
  math.Point<double> m,
  math.Point<double> n,
) {
  final line1 = _lineEquation(a, b);
  final line2 = _lineEquation(m, n);
  final x = (line2.intercept - line1.intercept) / (line1.slope - line2.slope);
  return math.Point<double>(x, x * line1.slope + line1.intercept);
}

math.Point<double> _project(_FoldLine line, double distance) {
  final slope = line.slope;
  if (slope.isNaN) return line.a;
  if (slope.isInfinite) {
    final direction = line.b.y >= line.a.y ? 1.0 : -1.0;
    return math.Point<double>(line.a.x, line.a.y + direction * distance);
  }
  final k = math.sqrt(distance * distance / (1 + slope * slope));
  if (slope > 0 || line.a.y >= line.b.y) {
    return math.Point<double>(line.a.x - k, line.a.y - k * slope);
  }
  return math.Point<double>(line.a.x + k, line.a.y + k * slope);
}

/// 折角九点几何（含折面阴影投影点）。书角 f 固定在右下角。
class ReaderCurlFold {
  ReaderCurlFold(Offset touch, this.size) {
    a = math.Point<double>(touch.dx, touch.dy);
    f = math.Point<double>(size.width, size.height);
    final invalidSize = size.width <= 0 || size.height <= 0;
    final invalidTouch = !touch.dx.isFinite || !touch.dy.isFinite;
    _fullyTurned = !invalidSize && touch.dx <= -size.width;
    if (invalidSize ||
        invalidTouch ||
        _fullyTurned ||
        touch.dx >= size.width - 0.5 ||
        touch.dy >= size.height - 0.5) {
      a = _fullyTurned
          ? math.Point<double>(touch.dx, touch.dy)
          : f;
      g = f;
      e = f;
      c = f;
      h = f;
      j = f;
      b = f;
      k = f;
      d = f;
      i = f;
      p1 = f;
      p2 = f;
      _flat = !_fullyTurned;
      return;
    }

    g = math.Point<double>((a.x + f.x) / 2, (a.y + f.y) / 2);
    e = math.Point<double>(
      g.x - _square(f.y - g.y) / (f.x - g.x),
      f.y,
    );
    var cx = e.x - (f.x - e.x) / 2;
    // 模拟左侧书封：折角不越过左边界。
    if (a.x > 0 && cx <= 0) {
      final fc = f.x - cx;
      final fa = f.x - a.x;
      final bb1 = size.width * fa / fc;
      final fd = bb1 * (f.y - a.y) / fa;
      a = math.Point<double>(f.x - bb1, f.y - fd);
      g = math.Point<double>((a.x + f.x) / 2, (a.y + f.y) / 2);
      e = math.Point<double>(
        g.x - _square(f.y - g.y) / (f.x - g.x),
        f.y,
      );
      cx = 0;
    }
    c = math.Point<double>(cx, f.y);
    h = math.Point<double>(
      f.x,
      g.y - _square(f.x - g.x) / (f.y - g.y),
    );
    j = math.Point<double>(f.x, h.y - (f.y - h.y) / 2);
    b = _cross(c, j, a, e);
    k = _cross(c, j, a, h);
    final tp = math.Point<double>((c.x + b.x) / 2, (c.y + b.y) / 2);
    final to = math.Point<double>((j.x + k.x) / 2, (j.y + k.y) / 2);
    d = math.Point<double>((tp.x + e.x) / 2, (tp.y + e.y) / 2);
    i = math.Point<double>((to.x + h.x) / 2, (to.y + h.y) / 2);
    p1 = _project(_lineEquation(a, h), elevation);
    p2 = _project(_lineEquation(a, e), elevation);
    _flat = false;
    if (!_allFinite) {
      a = f;
      g = f;
      e = f;
      c = f;
      h = f;
      j = f;
      b = f;
      k = f;
      d = f;
      i = f;
      p1 = f;
      p2 = f;
      _flat = true;
    }
  }

  /// 手指折点，可能因左边界约束被修正。
  late math.Point<double> a;
  final Size size;
  late final math.Point<double> f;
  late math.Point<double> g;
  late math.Point<double> e;
  late math.Point<double> c;
  late math.Point<double> h;
  late math.Point<double> j;
  late math.Point<double> b;
  late math.Point<double> k;
  late math.Point<double> d;
  late math.Point<double> i;
  late math.Point<double> p1;
  late math.Point<double> p2;

  static const double elevation = 12;
  bool _flat = true;
  bool _fullyTurned = false;

  static double _square(double value) => value * value;

  bool get _allFinite => <math.Point<double>>[
    a,
    g,
    e,
    c,
    h,
    j,
    b,
    k,
    d,
    i,
    p1,
    p2,
  ].every((point) => point.x.isFinite && point.y.isFinite);

  /// 无折角时不应执行路径差集，避免零面积数值误差。
  bool get isFlat => _flat;

  /// 折起纸片的外轮廓 c→e→b→a→k→h→j→f。
  Path flapPath() => Path()
    ..moveTo(c.x, c.y)
    ..quadraticBezierTo(e.x, e.y, b.x, b.y)
    ..lineTo(a.x, a.y)
    ..lineTo(k.x, k.y)
    ..quadraticBezierTo(h.x, h.y, j.x, j.y)
    ..lineTo(f.x, f.y)
    ..close();

  /// 完全翻到屏幕左侧后，当前页不再保留可见区域。
  bool get pageFullyTurned => _fullyTurned;
}

/// 翻动页可见区域 = 整页 − 折角。
class ReaderCurlFrontClipper extends CustomClipper<Path> {
  const ReaderCurlFrontClipper(this.fold, {required this.mirror});

  final ReaderCurlFold fold;
  final bool mirror;

  @override
  Path getClip(Size size) {
    final rect = Path()..addRect(Offset.zero & size);
    if (fold.pageFullyTurned) return Path();
    if (fold.isFlat) return rect;
    var flap = fold.flapPath();
    if (mirror) flap = _mirrorPath(flap, size.width);
    return Path.combine(PathOperation.difference, rect, flap);
  }

  @override
  bool shouldReclip(ReaderCurlFrontClipper oldClipper) =>
      oldClipper.fold != fold || oldClipper.mirror != mirror;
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

/// 不透明纸背与折痕多层渐变阴影。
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

  Offset _offset(math.Point<double> point) => Offset(point.x, point.y);

  @override
  void paint(Canvas canvas, Size size) {
    if (fold.pageFullyTurned || fold.isFlat) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (mirror) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    final shadowSoft = Colors.black.withValues(alpha: 0.12);
    final shadowMid = Colors.black.withValues(alpha: 0.16);
    final shadowStrong = Colors.black.withValues(alpha: 0.22);
    final clear = Colors.black.withValues(alpha: 0);
    final flap = fold.flapPath();
    final paint = Paint()..style = PaintingStyle.fill;

    // 折痕在当前页上的投影。纸片外区域只裁剪一次，供两片阴影复用。
    final dx1 = fold.a.x - fold.p1.x;
    final dy1 = fold.a.y - fold.p1.y;
    final shadowLeft = Path()
      ..moveTo(fold.c.x - dx1, fold.c.y)
      ..quadraticBezierTo(
        fold.e.x - dx1,
        fold.e.y - dy1,
        fold.b.x - dx1,
        fold.b.y - dy1,
      )
      ..lineTo(fold.p1.x, fold.p1.y)
      ..lineTo(fold.k.x, fold.k.y)
      ..lineTo(fold.f.x, fold.f.y)
      ..close();

    final dx2 = fold.a.x - fold.p2.x;
    final dy2 = fold.a.y - fold.p2.y;
    final shadowRight = Path()
      ..moveTo(fold.j.x, fold.j.y - dy2)
      ..quadraticBezierTo(
        fold.i.x - dx2,
        fold.i.y - dy2,
        fold.k.x - dx2,
        fold.k.y - dy2,
      )
      ..lineTo(fold.p2.x, fold.p2.y)
      ..lineTo(fold.b.x, fold.b.y)
      ..lineTo(fold.f.x, fold.f.y)
      ..close();

    final outsideFlap = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      flap,
    );
    canvas.save();
    canvas.clipPath(outsideFlap);
    canvas.drawPath(
      shadowLeft,
      paint
        ..shader = ui.Gradient.linear(
          _offset(fold.a),
          _offset(fold.p1),
          <Color>[shadowSoft, clear],
        ),
    );
    canvas.drawPath(
      shadowRight,
      paint
        ..shader = ui.Gradient.linear(
          _offset(fold.a),
          _offset(fold.p2),
          <Color>[shadowSoft, clear],
        ),
    );
    canvas.restore();

    final apex = _cross(
      math.Point<double>(fold.b.x - dx1, fold.b.y - dy1),
      fold.p1,
      fold.p2,
      math.Point<double>(fold.k.x - dx2, fold.k.y - dy2),
    );
    canvas.drawPath(
      Path()
        ..moveTo(fold.a.x, fold.a.y)
        ..lineTo(apex.x, apex.y)
        ..lineTo(fold.p1.x, fold.p1.y)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          _offset(fold.a),
          _offset(fold.p1),
          <Color>[shadowSoft, clear],
        ),
    );
    canvas.drawPath(
      Path()
        ..moveTo(fold.a.x, fold.a.y)
        ..lineTo(apex.x, apex.y)
        ..lineTo(fold.p2.x, fold.p2.y)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          _offset(fold.a),
          _offset(fold.p2),
          <Color>[shadowSoft, clear],
        ),
    );

    // 折起的纸背使用不透明底色，避免正文反字透出。
    final backTriangle = Path()
      ..moveTo(fold.d.x, fold.d.y)
      ..lineTo(fold.a.x, fold.a.y)
      ..lineTo(fold.i.x, fold.i.y)
      ..close();
    canvas.save();
    canvas.clipPath(flap);
    // 先铺满整个折起轮廓。原实现只画了纸背三角，其余区域透明，
    // 下一页文字会从折页里透出来，与当前页残留文字形成重影。
    canvas.drawPath(flap, Paint()..color = paperColor);
    canvas.drawPath(backTriangle, Paint()..color = paperColor);

    final backArea = Path()
      ..moveTo(fold.c.x, fold.c.y)
      ..lineTo(fold.j.x, fold.j.y)
      ..lineTo(fold.h.x, fold.h.y)
      ..lineTo(fold.e.x, fold.e.y)
      ..close();
    final backOutsideTriangle = Path.combine(
      PathOperation.difference,
      backArea,
      backTriangle,
    );
    final gradientOrigin = _cross(fold.a, fold.f, fold.d, fold.i);
    canvas.drawPath(
      backOutsideTriangle,
      Paint()
        ..shader = ui.Gradient.linear(
          _offset(gradientOrigin),
          _offset(fold.g),
          <Color>[isDark ? shadowStrong : shadowMid, clear],
        ),
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(ReaderCurlFoldPainter oldDelegate) =>
      oldDelegate.fold != fold ||
      oldDelegate.paperColor != paperColor ||
      oldDelegate.isDark != isDark ||
      oldDelegate.mirror != mirror;
}
