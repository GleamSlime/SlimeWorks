import 'dart:async';

/// 阅读器栏目的自动隐藏状态。
///
/// 选区、面板和正文错误都会抑制自动沉浸；翻页是明确的阅读操作，会立即隐藏
/// 栏目，而普通指针/触摸活动只重新计时，避免用户调整选区时栏来回闪动。
class ReaderImmersiveController {
  ReaderImmersiveController({
    required this.onEnter,
    this.onExit,
    this.canEnter,
    this.idleTimeout = const Duration(seconds: 30),
  });

  static const Duration defaultIdleTimeout = Duration(seconds: 30);

  final void Function() onEnter;
  final void Function()? onExit;
  final bool Function()? canEnter;
  final Duration idleTimeout;

  Timer? _timer;
  bool _entered = false;
  bool _selectionActive = false;
  bool _panelOpen = false;
  bool _disposed = false;
  DateTime? _lastActivity;

  bool get isImmersive => _entered;
  bool get _blocked =>
      _selectionActive || _panelOpen || !(canEnter?.call() ?? true);

  void setSelectionActive(bool active) {
    if (_disposed || _selectionActive == active) return;
    _selectionActive = active;
    if (active) {
      _timer?.cancel();
      exit();
    } else {
      scheduleIdle();
    }
  }

  void setPanelOpen(bool open) {
    if (_disposed || _panelOpen == open) return;
    _panelOpen = open;
    if (open) {
      _timer?.cancel();
      exit();
    } else {
      scheduleIdle();
    }
  }

  /// 普通用户活动：若栏目已隐藏则先恢复，再开始新一轮空闲计时。
  void userActivity() {
    if (_disposed) return;
    exit();
    scheduleIdle();
  }

  /// 仅重置空闲计时，不改变当前可见状态（例如鼠标移动）。
  /// 高频指针事件最多每 5 秒重建一次计时器。
  void noteActivity() {
    if (_disposed || _entered) return;
    final now = DateTime.now();
    final last = _lastActivity;
    if (last != null && now.difference(last) < const Duration(seconds: 5)) {
      return;
    }
    _lastActivity = now;
    scheduleIdle();
  }

  /// 左右翻页后立即进入沉浸，并取消即将到来的重复回调。
  void pageTurned() {
    if (_disposed || _blocked) return;
    _timer?.cancel();
    if (!_entered) {
      _entered = true;
      onEnter();
    }
  }

  void scheduleIdle() {
    _timer?.cancel();
    if (_disposed || _entered || _blocked) return;
    _timer = Timer(idleTimeout, () {
      if (_disposed || _entered || _blocked) return;
      _entered = true;
      onEnter();
    });
  }

  void enter() {
    if (_disposed || _blocked || _entered) return;
    _timer?.cancel();
    _entered = true;
    onEnter();
  }

  void exit() {
    _timer?.cancel();
    if (_disposed || !_entered) return;
    _entered = false;
    onExit?.call();
  }

  void toggle() {
    if (_entered) {
      exit();
      scheduleIdle();
    } else {
      enter();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
