import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 仿真翻页几何与纸背绘制。
///
/// 几何思路沿用 flutter_book_reader 1.5.13 的 SimulationReader 九点折角算法：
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

/// 卷曲起手位置：侧边中部、右上角、右下角。
///
/// 侧边使用贯穿全高的弧形折痕；书角按起手纵向位置镜像到上/下角，
/// 并用不同曲率与阴影高度区分上下两种卷曲方向。
enum ReaderCurlFoldRegion { side, topCorner, bottomCorner }

/// 折角几何与路径缓存。
///
/// 一帧内的裁剪、纸背、阴影共用同一组路径，避免重复构造和边缘错位。
class ReaderCurlFold {
  ReaderCurlFold(Offset touch, Size size) : this._(touch, size, start: null);

  factory ReaderCurlFold.sideDrag({
    required Offset touch,
    required Offset start,
    required Size size,
  }) => ReaderCurlFold._(touch, size, start: start);

  ReaderCurlFold._(Offset touch, this.size, {required Offset? start}) {
    _dragStart = start;
    final invalidSize = size.width <= 0 || size.height <= 0;
    final invalidTouch = !touch.dx.isFinite || !touch.dy.isFinite;
    _sideFromRight = (start?.dx ?? size.width) >= size.width / 2;
    isSideDrag = start != null && isSideStart(start, size);
    if (isSideDrag) {
      _region = ReaderCurlFoldRegion.side;
      _initSide(touch, invalidSize || invalidTouch);
      return;
    }
    final topTrigger = start != null ? start.dy < size.height / 2 : touch.dy < size.height / 2;
    _region = topTrigger
        ? ReaderCurlFoldRegion.topCorner
        : ReaderCurlFoldRegion.bottomCorner;
    _initCorner(touch, invalidSize || invalidTouch);
  }

  /// 手指折点，可能因页面边界约束被修正。
  late math.Point<double> a;
  final Size size;
  late math.Point<double> f;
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

  /// 右上角卷曲更紧，使用比右下角更小的曲率系数。
  static const double topCurvature = 0.84;
  static const double bottomCurvature = 1.0;

  bool _flat = true;
  bool _fullyTurned = false;
  late final bool isSideDrag;
  ReaderCurlFoldRegion _region = ReaderCurlFoldRegion.bottomCorner;
  Offset? _dragStart;
  bool _sideFromRight = true;
  double _sideFoldX = 0;
  double _sideCurlWidth = 0;

  Path? _flapCache;
  Path? _exposedCache;
  Path? _frontCache;
  Path? _creaseCache;

  ReaderCurlFoldRegion get region => _region;
  bool get isTopCorner => _region == ReaderCurlFoldRegion.topCorner;
  bool get isBottomCorner => _region == ReaderCurlFoldRegion.bottomCorner;
  double get curvature => isTopCorner ? topCurvature : bottomCurvature;
  double get shadowElevation => isTopCorner ? 9.0 : elevation;

  /// 无折角时不应执行路径裁剪，避免零面积数值误差。
  bool get isFlat => _flat;

  /// 完全翻到屏幕另一侧后，当前页不再保留可见区域。
  bool get pageFullyTurned => _fullyTurned;

  /// 只有左右边缘的纵向中间区域才是侧边横翻；上下角仍走书角算法。
  static bool isSideStart(Offset start, Size size) =>
      size.width > 0 &&
      size.height > 0 &&
      start.dx >= 0 &&
      start.dx <= size.width &&
      (start.dx >= size.width * 0.7 || start.dx <= size.width * 0.3) &&
      start.dy > size.height * 0.2 &&
      start.dy < size.height * 0.72;

  void _initSide(Offset touch, bool invalid) {
    if (invalid) {
      _flat = true;
      _fullyTurned = false;
      a = math.Point<double>(0, 0);
      f = a;
      g = a;
      e = a;
      c = a;
      h = a;
      j = a;
      b = a;
      k = a;
      d = a;
      i = a;
      p1 = a;
      p2 = a;
      return;
    }
    final width = size.width;
    // 绘制层会对 backward 做水平镜像，因此这里统一按右侧起手计算。
    var start = _dragStart!;
    if (!_sideFromRight) {
      touch = Offset(width - touch.dx, touch.dy);
      start = Offset(width - start.dx, start.dy);
    }
    // 折痕从起手时的右边缘位置跟随实际横拖位移，不能直接吸附到手指
    // 的绝对横坐标，否则从离边缘 20px 处起手会在接受手势时瞬跳 20px。
    final distance = (start.dx - touch.dx).clamp(0.0, width);
    final progress = (distance / (width * 0.82)).clamp(0.0, 1.0);
    _fullyTurned = distance >= width;
    _sideFoldX = width - distance;
    _sideCurlWidth =
        math.min(width * 0.12, 48.0) *
        (0.35 + 0.65 * math.sin(progress * math.pi));
    _flat = distance <= 0.5;
    a = math.Point<double>(_sideFoldX, touch.dy);
    f = math.Point<double>(width, start.dy);
    g = a;
    e = a;
    c = a;
    h = a;
    j = a;
    b = a;
    k = a;
    d = a;
    i = a;
    p1 = a;
    p2 = a;
  }

  void _initCorner(Offset touch, bool invalid) {
    final width = size.width;
    final height = size.height;
    final geometryInvalid = invalid || width <= 0 || height <= 0;
    // 统一在“右下角 f=(w,h)”坐标系里算九点几何，右上角在纵向镜像后再还原。
    final canonicalY = isTopCorner ? height - touch.dy : touch.dy;
    final canonical = math.Point<double>(touch.dx, canonicalY);
    final realCorner = _mapCanonicalPoint(
      math.Point<double>(width, height),
      height,
    );
    f = realCorner;
    _fullyTurned = !geometryInvalid && canonical.x <= -width;
    if (geometryInvalid ||
        !canonical.x.isFinite ||
        !canonical.y.isFinite ||
        _fullyTurned ||
        canonical.x >= width - 0.5 ||
        canonical.y >= height - 0.5 ||
        canonical.y <= 0.5) {
      final fallbackA = geometryInvalid || !canonical.x.isFinite || !canonical.y.isFinite
          ? realCorner
          : _mapCanonicalPoint(canonical, height);
      a = _fullyTurned ? fallbackA : realCorner;
      g = realCorner;
      e = realCorner;
      c = realCorner;
      h = realCorner;
      j = realCorner;
      b = realCorner;
      k = realCorner;
      d = realCorner;
      i = realCorner;
      p1 = realCorner;
      p2 = realCorner;
      _flat = !_fullyTurned;
      return;
    }

    final ax = canonical.x.clamp(0.0, width).toDouble();
    final ay = canonical.y.clamp(0.0, height).toDouble();
    if (width - ax <= 0.5 || height - ay <= 0.5) {
      a = realCorner;
      g = realCorner;
      e = realCorner;
      c = realCorner;
      h = realCorner;
      j = realCorner;
      b = realCorner;
      k = realCorner;
      d = realCorner;
      i = realCorner;
      p1 = realCorner;
      p2 = realCorner;
      _flat = true;
      return;
    }

    final dx = width - ax;
    final dy = height - ay;
    final kCurve = curvature;
    final gx = (ax + width) / 2;
    final gy = (ay + height) / 2;

    // 折痕是 a-f 的中垂线，与底边、右边的交点 e/h 决定折起的三角形。
    var ex = gx - kCurve * (dy * dy) / (2 * dx);
    var hy = gy - kCurve * (dx * dx) / (2 * dy);
    // 手指拖到页面左/上方时折痕会出界，按边界截断并保持直线斜率连续。
    if (ex < 0) {
      ex = 0;
      hy = height - (width * dx / dy);
    }
    if (hy < 0) {
      hy = 0;
      ex = width - (height * dy / dx);
    }
    ex = ex.clamp(0.0, width).toDouble();
    hy = hy.clamp(0.0, height).toDouble();

    final canonicalA = math.Point<double>(ax, ay);
    final canonicalG = math.Point<double>(gx, gy);
    final canonicalE = math.Point<double>(ex, height);
    final canonicalH = math.Point<double>(width, hy);
    final canonicalC = math.Point<double>(
      math.max(0.0, ex - (width - ex) * 0.5),
      height,
    );
    final canonicalJ = math.Point<double>(
      width,
      math.max(0.0, hy - (height - hy) * 0.5),
    );
    final canonicalB = _lerpPoint(canonicalE, canonicalA, 0.5);
    final canonicalK = _lerpPoint(canonicalA, canonicalH, 0.5);
    final canonicalCenter = math.Point<double>(
      (canonicalA.x + canonicalE.x + canonicalH.x) / 3,
      (canonicalA.y + canonicalE.y + canonicalH.y) / 3,
    );
    final canonicalP1 = _projectPoint(
      canonicalA,
      canonicalH,
      shadowElevation,
    );
    final canonicalP2 = _projectPoint(
      canonicalA,
      canonicalE,
      shadowElevation,
    );

    a = _mapCanonicalPoint(canonicalA, height);
    g = _mapCanonicalPoint(canonicalG, height);
    e = _mapCanonicalPoint(canonicalE, height);
    c = _mapCanonicalPoint(canonicalC, height);
    h = _mapCanonicalPoint(canonicalH, height);
    j = _mapCanonicalPoint(canonicalJ, height);
    b = _mapCanonicalPoint(canonicalB, height);
    k = _mapCanonicalPoint(canonicalK, height);
    d = _mapCanonicalPoint(canonicalCenter, height);
    i = _mapCanonicalPoint(canonicalCenter, height);
    p1 = _mapCanonicalPoint(canonicalP1, height);
    p2 = _mapCanonicalPoint(canonicalP2, height);
    _flat = false;

    if (!_allFinite) {
      a = realCorner;
      g = realCorner;
      e = realCorner;
      c = realCorner;
      h = realCorner;
      j = realCorner;
      b = realCorner;
      k = realCorner;
      d = realCorner;
      i = realCorner;
      p1 = realCorner;
      p2 = realCorner;
      _flat = true;
    }
  }

  math.Point<double> _mapCanonicalPoint(
    math.Point<double> point,
    double height,
  ) => isTopCorner
      ? math.Point<double>(point.x, height - point.y)
      : point;

  static math.Point<double> _lerpPoint(
    math.Point<double> from,
    math.Point<double> to,
    double t,
  ) => math.Point<double>(
    from.x + (to.x - from.x) * t,
    from.y + (to.y - from.y) * t,
  );

  static math.Point<double> _projectPoint(
    math.Point<double> origin,
    math.Point<double> toward,
    double distance,
  ) {
    final vx = toward.x - origin.x;
    final vy = toward.y - origin.y;
    final length = math.sqrt(vx * vx + vy * vy);
    if (!length.isFinite || length <= 0.001) return origin;
    // 沿折边法向投影，阴影宽度随卷曲方向同步变化。
    return math.Point<double>(
      origin.x - vy / length * distance,
      origin.y + vx / length * distance,
    );
  }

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

  Offset _offset(math.Point<double> point) => Offset(point.x, point.y);

  /// 侧边折痕弧线，裁剪、纸背与阴影共用同一条曲线。
  Path _buildSideCreasePath() {
    final x = _sideFoldX;
    final amp = sideCurlWidth * 0.32;
    return Path()
      ..moveTo(x, 0)
      ..cubicTo(
        x + amp,
        size.height * 0.28,
        x + amp,
        size.height * 0.72,
        x,
        size.height,
      );
  }

  Path _buildSideFrontPath() {
    final x = _sideFoldX;
    final left = x - sideCurlWidth;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(left, 0)
      ..cubicTo(
        x - sideCurlWidth * 0.55,
        size.height * 0.28,
        x - sideCurlWidth * 0.55,
        size.height * 0.72,
        left,
        size.height,
      )
      ..lineTo(0, size.height)
      ..close();
  }

  Path _buildSideExposedPath() {
    final x = _sideFoldX;
    final amp = sideCurlWidth * 0.32;
    return Path()
      ..moveTo(x, 0)
      ..cubicTo(
        x + amp,
        size.height * 0.28,
        x + amp,
        size.height * 0.72,
        x,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
  }

  Path _buildSideFlapPath() {
    final x = _sideFoldX;
    final amp = sideCurlWidth * 0.32;
    final strip = sideCurlWidth;
    return Path()
      ..moveTo(x, 0)
      ..cubicTo(
        x + amp,
        size.height * 0.28,
        x + amp,
        size.height * 0.72,
        x,
        size.height,
      )
      ..lineTo(x - strip, size.height)
      ..cubicTo(
        x - strip * 0.55,
        size.height * 0.72,
        x - strip * 0.55,
        size.height * 0.28,
        x - strip,
        0,
      )
      ..close();
  }

  Path _buildCornerFlapPath() {
    if (_flat || _fullyTurned) return Path();
    final eOff = _offset(e);
    final aOff = _offset(a);
    final hOff = _offset(h);
    final fOff = _offset(f);
    final bulge = isTopCorner ? 0.10 : 0.16;
    Offset control(Offset from, Offset to) {
      final dx = to.dx - from.dx;
      final dy = to.dy - from.dy;
      final length = math.sqrt(dx * dx + dy * dy);
      if (!length.isFinite || length <= 0.001) return from;
      var normal = Offset(dy / length, -dx / length);
      final mid = Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2);
      final away = mid - fOff;
      if (normal.dx * away.dx + normal.dy * away.dy < 0) {
        normal = Offset(-normal.dx, -normal.dy);
      }
      return mid + normal * (length * bulge);
    }

    final c1 = control(eOff, aOff);
    final c2 = control(aOff, hOff);
    return Path()
      ..moveTo(eOff.dx, eOff.dy)
      ..quadraticBezierTo(c1.dx, c1.dy, aOff.dx, aOff.dy)
      ..quadraticBezierTo(c2.dx, c2.dy, hOff.dx, hOff.dy)
      ..close();
  }

  Path _buildCornerExposedPath() {
    if (_flat || _fullyTurned) return Path();
    return Path()
      ..moveTo(f.x, f.y)
      ..lineTo(e.x, e.y)
      ..lineTo(h.x, h.y)
      ..close();
  }

  Path _buildCornerCreasePath() {
    if (_flat || _fullyTurned) return Path();
    return Path()
      ..moveTo(e.x, e.y)
      ..lineTo(h.x, h.y);
  }

  /// 折起纸片的纸背轮廓。
  Path flapPath() {
    if (_flat || _fullyTurned) return _flapCache ??= Path();
    return _flapCache ??= isSideDrag
        ? _buildSideFlapPath()
        : _buildCornerFlapPath();
  }

  /// 已翻起、露出下一页的区域。
  Path exposedPath() {
    if (_flat || _fullyTurned) return _exposedCache ??= Path();
    if (_exposedCache != null) return _exposedCache!;
    return _exposedCache = isSideDrag
        ? _buildSideExposedPath()
        : _buildCornerExposedPath();
  }

  /// 当前页仍可见的未翻部分 = 整页 − 折起纸背 − 已翻开区域。
  ///
  /// 三个区域互不重叠：下一页只铺在最底层，纸背不透明覆盖折起区域，
  /// 当前页只保留未翻部分，避免翻页过程中正文与下一页重叠。
  Path frontPath() {
    if (_fullyTurned) return _frontCache ??= Path();
    if (_frontCache != null) return _frontCache!;
    if (_flat) {
      return _frontCache = Path()..addRect(Offset.zero & size);
    }
    if (isSideDrag) {
      return _frontCache = _buildSideFrontPath();
    }
    _frontCache = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(flapPath(), Offset.zero)
      ..addPath(exposedPath(), Offset.zero);
    return _frontCache!;
  }

  /// 折痕/卷曲轮廓，阴影沿它绘制。
  Path get creasePath {
    if (_flat || _fullyTurned) return _creaseCache ??= Path();
    if (_creaseCache != null) return _creaseCache!;
    _creaseCache = isSideDrag
        ? _buildSideCreasePath()
        : _buildCornerCreasePath();
    return _creaseCache!;
  }

  /// 侧边折页宽度（供绘制层同步阴影/高光范围），折痕贴近左边界时自动收窄。
  double get sideCurlWidth =>
      math.min(_sideCurlWidth, math.max(0.0, _sideFoldX));

  /// 侧边折痕横坐标（未镜像的右侧坐标系）。
  double get sideFoldX => _sideFoldX;

  /// 供测试与绘制层读取的弧线采样：返回折痕在纵向 [t] 处的点。
  Offset creasePointAt(double t) {
    // PathMetrics 只能迭代一次，不能先 isEmpty 再 first。
    final iterator = creasePath.computeMetrics().iterator;
    if (!iterator.moveNext()) return Offset.zero;
    final curve = iterator.current;
    final tangent = curve.getTangentForOffset(
      curve.length * t.clamp(0.0, 1.0).toDouble(),
    );
    return tangent?.position ?? Offset.zero;
  }
}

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
  }) {
    if (opacity <= 0) return;
    final unit = math.max(8.0, math.min(size.width, size.height) * 0.03);
    final baseAlpha = isDark ? 0.34 : 0.20;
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
          ..color = Colors.black.withValues(
            alpha: (baseAlpha * opacity * weights[index])
                .clamp(0.0, 1.0)
                .toDouble(),
          ),
      );
    }
  }

  void _paintPaperBackBase(Canvas canvas, Path flap) {
    final paint = Paint()..style = PaintingStyle.fill;
    // 先铺满整个折起轮廓，保证纸背不透明，下一页不会从折页里透出。
    canvas.drawPath(flap, paint..color = paperColor);
  }

  void _paintSide(Canvas canvas, Size size) {
    final flap = fold.flapPath();
    final front = fold.frontPath();
    final exposed = fold.exposedPath();
    final crease = fold.creasePath;

    // 下一页上的投影：沿卷曲折痕绘制，裁剪到已翻开的露出区域。
    canvas.save();
    canvas.clipPath(exposed);
    _paintContourShadow(canvas, crease, size, opacity: 0.55);
    canvas.restore();

    // 当前未翻页上的投影：沿纸背外轮廓绘制，跟着曲线收窄。
    canvas.save();
    canvas.clipPath(front);
    _paintContourShadow(canvas, flap, size, opacity: 0.7);
    canvas.restore();

    // 纸背主体与内侧阴影。
    canvas.save();
    canvas.clipPath(flap);
    _paintPaperBackBase(canvas, flap);
    final foldX = fold.sideFoldX;
    final strip = math.max(1.0, fold.sideCurlWidth);
    final tip = foldX - strip;
    final clear = Colors.black.withValues(alpha: 0);
    final shade = Colors.black.withValues(alpha: isDark ? 0.24 : 0.14);
    canvas.drawPath(
      flap,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(tip, 0),
          Offset(foldX, 0),
          <Color>[clear, shade],
          <double>[0.2, 1],
        ),
    );
    _paintContourShadow(canvas, crease, size, opacity: 0.9);
    canvas.restore();

    // 折痕高光沿同一条曲线绘制，不再画直线。
    canvas.drawPath(
      crease,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = Colors.black.withValues(alpha: isDark ? 0.28 : 0.16),
    );
  }

  void _paintCorner(Canvas canvas, Size size) {
    final flap = fold.flapPath();
    final front = fold.frontPath();
    final exposed = fold.exposedPath();
    final crease = fold.creasePath;

    // 当前未翻页上的折角投影，沿纸背曲线轮廓。
    canvas.save();
    canvas.clipPath(front);
    _paintContourShadow(canvas, flap, size, opacity: 0.75);
    canvas.restore();

    // 下一页上的折痕投影，裁剪到折角露出的区域。
    canvas.save();
    canvas.clipPath(exposed);
    _paintContourShadow(canvas, crease, size, opacity: 0.5);
    canvas.restore();

    // 折起纸背：不透明底色 + 从折痕向手指方向的渐变。
    canvas.save();
    canvas.clipPath(flap);
    _paintPaperBackBase(canvas, flap);
    final creaseMid = Offset((fold.e.x + fold.h.x) / 2, (fold.e.y + fold.h.y) / 2);
    final touch = Offset(fold.a.x, fold.a.y);
    final clear = Colors.black.withValues(alpha: 0);
    final strong = Colors.black.withValues(alpha: isDark ? 0.24 : 0.14);
    canvas.drawPath(
      flap,
      Paint()
        ..shader = ui.Gradient.linear(
          creaseMid,
          touch,
          <Color>[strong, clear],
        ),
    );
    _paintContourShadow(canvas, flap, size, opacity: 0.8);
    _paintContourShadow(canvas, crease, size, opacity: 0.7);
    canvas.restore();

    // 折痕高光。
    canvas.drawPath(
      crease,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = Colors.black.withValues(alpha: isDark ? 0.26 : 0.14),
    );
  }

  @override
  bool shouldRepaint(ReaderCurlFoldPainter oldDelegate) =>
      !identical(oldDelegate.fold, fold) ||
      oldDelegate.paperColor != paperColor ||
      oldDelegate.isDark != isDark ||
      oldDelegate.mirror != mirror;
}
