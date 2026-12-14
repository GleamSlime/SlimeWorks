import 'dart:math' as math;
import 'dart:ui';

/// 仿真翻页的方向：forward 为下一页，backward 为上一页。
enum ReaderCurlDirection { forward, backward }

/// 页角卷曲手势的纯状态模型。
///
/// 只关心手指位移、提交阈值和速度，不依赖 PageController 或 RenderObject，
/// 便于本机与远程阅读器共用同一套翻页判定。
class ReaderCurlGesture {
  static const double _horizontalSlop = 12;

  /// 手势进度 1.0 对应的横向行程；页角几何据此映射到真实手指位置。
  static const double travelFraction = 0.82;
  static const double _commitProgress = 1 / 3;
  static const double _flingVelocity = 650;
  static const double _reverseFlingVelocity = 500;

  Offset? _down;
  ReaderCurlDirection? _direction;
  bool _rejected = false;
  double _progress = 0;

  bool get active => _direction != null;
  ReaderCurlDirection? get direction => _direction;
  double get progress => _progress;

  void down(Offset position) {
    _down = position;
    _direction = null;
    _rejected = false;
    _progress = 0;
  }

  /// 更新手指位置。返回 true 表示本次手势应由卷曲翻页接管。
  bool move(
    Offset position, {
    required double width,
    required bool canTurnForward,
    required bool canTurnBackward,
  }) {
    final down = _down;
    if (down == null || _rejected) return false;
    final dx = position.dx - down.dx;
    final dy = position.dy - down.dy;

    var direction = _direction;
    if (direction == null) {
      if (dx.abs() < _horizontalSlop && dy.abs() < _horizontalSlop) {
        return false;
      }
      // 纵向意图更明确时交给正文滚动/面板手势，不在同一次触摸中抢占。
      if (dx.abs() <= _horizontalSlop || dx.abs() < dy.abs() * 1.15) {
        _rejected = true;
        return false;
      }
      direction = dx < 0
          ? ReaderCurlDirection.forward
          : ReaderCurlDirection.backward;
      final available = direction == ReaderCurlDirection.forward
          ? canTurnForward
          : canTurnBackward;
      if (!available) {
        _rejected = true;
        return false;
      }
      _direction = direction;
    }

    final travel = math.max(1.0, width * travelFraction);
    final dragged = direction == ReaderCurlDirection.forward ? -dx : dx;
    _progress = (dragged / travel).clamp(0.0, 1.0);
    return true;
  }

  /// 抬手后是翻完还是回弹。[velocityX] 与 Flutter 拖动速度同号。
  bool shouldCommit({required double velocityX}) {
    final direction = _direction;
    if (direction == null) return false;
    final forward = direction == ReaderCurlDirection.forward;
    final closingVelocity = forward ? -velocityX : velocityX;
    final openingVelocity = forward ? velocityX : -velocityX;
    if (openingVelocity >= _reverseFlingVelocity) return false;
    if (closingVelocity >= _flingVelocity) return true;
    return _progress >= _commitProgress;
  }

  void reset() {
    _down = null;
    _direction = null;
    _rejected = false;
    _progress = 0;
  }
}
