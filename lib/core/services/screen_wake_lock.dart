import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 屏幕常亮的跨页面共享锁。
///
/// 阅读器、视频等持有方各自 acquire/release；只有最后一个持有方释放后
/// 才恢复系统自动锁屏，避免退出阅读器时误关仍在播放的视频常亮。
class ScreenWakeLock {
  ScreenWakeLock({Future<void> Function(bool enabled)? setEnabled})
    : _setEnabled =
          setEnabled ?? ((enabled) => WakelockPlus.toggle(enable: enabled));

  final Future<void> Function(bool enabled) _setEnabled;
  final Set<ScreenWakeLockToken> _tokens = <ScreenWakeLockToken>{};
  Future<void> _operations = Future<void>.value();

  Future<void> _acquire(ScreenWakeLockToken token) async {
    if (!_tokens.add(token) || _tokens.length > 1) return;
    _enqueue(true);
  }

  Future<void> _release(ScreenWakeLockToken token) async {
    if (!_tokens.remove(token) || _tokens.isNotEmpty) return;
    _enqueue(false);
  }

  void _enqueue(bool enabled) {
    _operations = _operations.then((_) => _setEnabled(enabled)).catchError((
      Object error,
    ) {
      // 系统不支持常亮时不能影响阅读或产生未处理异步异常。
    });
  }
}

class ScreenWakeLockToken {
  ScreenWakeLockToken(this._lock);

  final ScreenWakeLock _lock;
  bool _held = false;

  Future<void> acquire() async {
    if (_held) return;
    _held = true;
    await _lock._acquire(this);
  }

  Future<void> release() async {
    if (!_held) return;
    _held = false;
    await _lock._release(this);
  }
}

/// 页面或阅读器挂载期间保持屏幕唤醒，销毁时自动释放。
class ScreenWakeLockScope extends StatefulWidget {
  const ScreenWakeLockScope({
    super.key,
    required this.child,
    ScreenWakeLock? lock,
  }) : _lock = lock;

  final Widget child;
  final ScreenWakeLock? _lock;

  @override
  State<ScreenWakeLockScope> createState() => _ScreenWakeLockScopeState();
}

class _ScreenWakeLockScopeState extends State<ScreenWakeLockScope> {
  late final ScreenWakeLockToken _token = ScreenWakeLockToken(
    widget._lock ?? _sharedScreenWakeLock,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_token.acquire());
  }

  @override
  void dispose() {
    unawaited(_token.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

ScreenWakeLock _sharedScreenWakeLock = ScreenWakeLock();

ScreenWakeLock get sharedScreenWakeLock => _sharedScreenWakeLock;

@visibleForTesting
set debugSharedScreenWakeLock(ScreenWakeLock lock) {
  _sharedScreenWakeLock = lock;
}
