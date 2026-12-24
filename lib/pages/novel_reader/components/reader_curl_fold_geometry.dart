import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/reader_curl_gesture.dart';

part 'reader_curl_fold_painter.dart';

/// 仿真翻页几何与纸背绘制。
///
/// 三种起手方式呈现不同的纸张形变：
/// - 右下角（向前）/ 左上角（向后）：九点书角折叠，折角尖端跟随手指；
/// - 侧面：贯穿全高的弧形折痕，整页像握持书页边缘一样掀起。
///
/// 几何思路参考 flutter_book_reader 1.5.13 的 SimulationReader 九点折角算法，
/// 并在其上重构了区域判定、镜像、三模式互切与纸张明暗层次：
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

/// 卷曲起手位置：侧边、上角、下角。
enum ReaderCurlFoldRegion { side, topCorner, bottomCorner }

/// 折角几何与路径缓存。
///
/// 一帧内的裁剪、纸背、阴影共用同一组路径，避免重复构造和边缘错位。
class ReaderCurlFold {
  ReaderCurlFold(Offset touch, Size size, {ReaderCurlDirection? direction})
    : this._(touch, size, start: null, direction: direction);

  factory ReaderCurlFold.sideDrag({
    required Offset touch,
    required Offset start,
    required Size size,
    ReaderCurlDirection? direction,
  }) => ReaderCurlFold._(touch, size, start: start, direction: direction);

  ReaderCurlFold._(
    Offset touch,
    this.size, {
    required Offset? start,
    ReaderCurlDirection? direction,
  }) {
    _dragStart = start;
    final width = size.width;
    final height = size.height;
    final invalidSize = width <= 0 || height <= 0;
    final invalidTouch = !touch.dx.isFinite || !touch.dy.isFinite;
    final invalidStart =
        start != null && (!start.dx.isFinite || !start.dy.isFinite);

    // 水平镜像：向后翻页时手指向右拖动，几何统一按“从右向左掀起”计算，
    // 绘制与裁剪时再整体镜像回左侧起手。
    _mirrorX = direction != null
        ? direction == ReaderCurlDirection.backward
        : (start != null && start.dx < width / 2);
    // 纵向锚点：右下角起手锚定底边，左上角（或上角）起手锚定顶边。
    _anchorTop = start != null
        ? start.dy < height / 2
        : direction == ReaderCurlDirection.backward
        ? true
        : (touch.dy.isFinite && touch.dy < height / 2);

    isSideDrag = start != null && isSideStart(start, size);
    if (isSideDrag) {
      _region = ReaderCurlFoldRegion.side;
      _initSide(touch, invalidSize || invalidTouch || invalidStart);
      return;
    }
    _region = _anchorTop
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

  /// 上角卷曲更紧，使用比下角更小的曲率系数。
  static const double topCurvature = 0.84;
  static const double bottomCurvature = 1.0;

  bool _flat = true;
  bool _fullyTurned = false;
  late final bool isSideDrag;
  ReaderCurlFoldRegion _region = ReaderCurlFoldRegion.bottomCorner;
  Offset? _dragStart;
  bool _mirrorX = false;
  bool _anchorTop = false;
  double _sideFoldX = 0;
  double _sideCurlWidth = 0;
  double _sideDistance = 0;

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

  /// 起手点是否落在四个书角区域。
  ///
  /// 右下角/左上角用于书角折叠，其余（含侧边中部与正文中部）使用整页侧翻。
  static bool isCornerStart(Offset start, Size size) {
    if (size.width <= 0 || size.height <= 0) return false;
    final x = start.dx / size.width;
    final y = start.dy / size.height;
    if (x < 0 || x > 1 || y < 0 || y > 1) return false;
    final outerX = x >= 0.62 || x <= 0.38;
    final outerY = y >= 0.62 || y <= 0.34;
    return outerX && outerY;
  }

  /// 侧面横翻区域：未命中书角起手区域时都走侧边卷曲。
  static bool isSideStart(Offset start, Size size) {
    if (size.width <= 0 || size.height <= 0) return false;
    return !isCornerStart(start, size);
  }

  void _initSide(Offset touch, bool invalid) {
    final width = size.width;
    final height = size.height;
    _sideFoldX = 0;
    _sideCurlWidth = 0;
    _sideDistance = 0;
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
    if (invalid || width <= 0 || height <= 0) return;

    final start = _dragStart!;
    // 统一在“右侧起手、向左拖动”的坐标系里计算，绘制/裁剪层再镜像。
    final canonicalStartX = _mirrorX ? width - start.dx : start.dx;
    final canonicalTouchX = _mirrorX ? width - touch.dx : touch.dx;
    final distance = (canonicalStartX - canonicalTouchX)
        .clamp(0.0, width)
        .toDouble();
    final startY = start.dy.clamp(0.0, height).toDouble();
    final touchY = touch.dy.clamp(0.0, height).toDouble();
    if (distance <= 0.5) {
      _flat = true;
      a = math.Point<double>(width, touchY);
      f = math.Point<double>(width, startY);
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

    _sideDistance = distance;
    _sideFoldX = width - distance;
    _fullyTurned = distance >= width - 0.5;
    final progress = (distance / width).clamp(0.0, 1.0);
    _sideCurlWidth =
        math.min(width * 0.18, 56.0) *
        (0.25 + 0.75 * math.sin(progress * math.pi));
    _flat = false;
    final foldX = _sideFoldX;
    a = math.Point<double>(foldX, touchY);
    f = math.Point<double>(width, startY);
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
    // 统一在“右下角 f=(w,h)”坐标系里算九点几何；
    // 水平镜像由绘制/裁剪层完成，纵向锚点在输出时还原。
    final canonical = math.Point<double>(
      _mirrorX ? width - touch.dx : touch.dx,
      _anchorTop ? height - touch.dy : touch.dy,
    );
    final realCorner = _outputPoint(math.Point<double>(width, height), height);
    f = realCorner;
    final finite = canonical.x.isFinite && canonical.y.isFinite;
    _fullyTurned = !geometryInvalid && finite && canonical.x <= -width;
    if (geometryInvalid ||
        !finite ||
        _fullyTurned ||
        canonical.x >= width - 0.5 ||
        canonical.y >= height - 0.5 ||
        canonical.y <= 0.5) {
      final fallbackA = geometryInvalid || !finite
          ? realCorner
          : _outputPoint(canonical, height);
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
    final canonicalP1 = _projectPoint(canonicalA, canonicalH, shadowElevation);
    final canonicalP2 = _projectPoint(canonicalA, canonicalE, shadowElevation);

    a = _outputPoint(canonicalA, height);
    g = _outputPoint(canonicalG, height);
    e = _outputPoint(canonicalE, height);
    c = _outputPoint(canonicalC, height);
    h = _outputPoint(canonicalH, height);
    j = _outputPoint(canonicalJ, height);
    b = _outputPoint(canonicalB, height);
    k = _outputPoint(canonicalK, height);
    d = _outputPoint(canonicalCenter, height);
    i = _outputPoint(canonicalCenter, height);
    p1 = _outputPoint(canonicalP1, height);
    p2 = _outputPoint(canonicalP2, height);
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

  math.Point<double> _outputPoint(math.Point<double> point, double height) =>
      _anchorTop ? math.Point<double>(point.x, height - point.y) : point;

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
    final amp = _sideArcAmplitude;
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

  double get _sideArcAmplitude => sideCurlWidth * 0.42;

  Path _buildSideFrontPath() {
    final x = _sideFoldX;
    final strip = sideCurlWidth;
    final left = x - strip;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(left, 0)
      ..cubicTo(
        x - strip * 0.55,
        size.height * 0.28,
        x - strip * 0.55,
        size.height * 0.72,
        left,
        size.height,
      )
      ..lineTo(0, size.height)
      ..close();
  }

  Path _buildSideExposedPath() {
    final x = _sideFoldX;
    final amp = _sideArcAmplitude;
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
    final amp = _sideArcAmplitude;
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
    final bulge = isTopCorner ? 0.10 : 0.15;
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

  /// 当前页仍可见的未翻部分。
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

  /// 侧边掀起距离（用于绘制卷曲张力与动画收束）。
  double get sideDistance => _sideDistance;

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
