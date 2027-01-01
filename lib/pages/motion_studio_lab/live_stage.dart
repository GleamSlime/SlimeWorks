import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog/entry.dart';
import 'catalog/motion_script.dart';
import 'motion_stage.dart';

class _Cancelled implements Exception {}

/// Runs a script on the app's own frame clock, so it slows and pauses together
/// with the animation it is demonstrating.
class _LiveScript extends MotionScript {
  _LiveScript(TickerProvider vsync, this._canvas) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  final GlobalKey _canvas;
  late final Ticker _ticker;
  Duration _now = Duration.zero;
  Duration _until = Duration.zero;
  Completer<void>? _waiting;

  @override
  BuildContext get stage => _canvas.currentContext ?? (throw _Cancelled());

  void _tick(Duration elapsed) {
    _now = elapsed;
    if (_waiting != null && _now >= _until) {
      final done = _waiting!;
      _waiting = null;
      done.complete();
    }
  }

  @override
  Future<void> wait(int ms) {
    // Measured from the last deadline, not the last frame, so rounding to
    // frames does not add up over a long gesture.
    if (_now - _until > const Duration(milliseconds: 50)) _until = _now;
    _until += Duration(milliseconds: ms);
    return (_waiting = Completer<void>()).future;
  }

  void stop() {
    _ticker.dispose();
    cancel();
    final waiting = _waiting;
    _waiting = null;
    waiting?.completeError(_Cancelled());
  }
}

enum Playback { idle, playing, paused }

/// Preview stage plus the machinery behind the transport buttons.
class LiveStageController extends ChangeNotifier {
  Playback _playback = Playback.idle;
  Playback get playback => _playback;

  double _speed = 1;
  double get speed => _speed;

  _LiveStageState? _stage;

  /// Restarts the component and performs the demo gestures.
  void replay() => _stage?._play(fresh: true);

  /// Plays, pauses or resumes.
  void toggle() {
    switch (_playback) {
      case Playback.idle:
        _stage?._play(fresh: true);
      case Playback.playing:
        _set(Playback.paused);
      case Playback.paused:
        _set(Playback.playing);
    }
  }

  /// Rebuilds the component in its first state and leaves it for the visitor.
  void reset() => _stage?._reset();

  void setSpeed(double value) {
    _speed = value;
    _applyClock();
    notifyListeners();
  }

  void _set(Playback value) {
    if (_playback == value) return;
    _playback = value;
    _applyClock();
    notifyListeners();
  }

  // Flutter's global dilation is the only clock that reaches controllers
  // owned by a component. It is restored when the preview closes.
  void _applyClock() =>
      timeDilation = _playback == Playback.paused ? 1e7 : 1 / _speed;

  @override
  void dispose() {
    timeDilation = 1;
    super.dispose();
  }
}

class LiveStage extends StatefulWidget {
  const LiveStage({
    super.key,
    required this.entry,
    required this.knobs,
    required this.controller,
    this.radius = 28,
    this.autoplay = true,
    this.size,
  });

  final MotionEntry entry;
  final KnobValues knobs;
  final LiveStageController controller;
  final double radius;
  final bool autoplay;

  /// Canvas size, when the stage is not the usual one.
  final Size? size;

  @override
  State<LiveStage> createState() => _LiveStageState();
}

class _LiveStageState extends State<LiveStage> with TickerProviderStateMixin {
  GlobalKey _canvas = GlobalKey();
  int _generation = 0;
  _LiveScript? _script;
  Timer? _autoplay;
  final ValueNotifier<TouchPoint?> _noTouch = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    widget.controller._stage = this;
  }

  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    if (widget.autoplay && !Motion.reduced(context)) {
      // Let the page transition finish before touching anything.
      _autoplay = Timer(
        const Duration(milliseconds: 700),
        () => _play(fresh: true),
      );
    }
  }

  @override
  void didUpdateWidget(LiveStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entry.replayOnTune &&
        !identical(oldWidget.knobs, widget.knobs)) {
      _stopScript();
      _generation++;
      _canvas = GlobalKey();
    }
  }

  @override
  void dispose() {
    _autoplay?.cancel();
    _script?.stop();
    _script = null;
    widget.controller._stage = null;
    _noTouch.dispose();
    super.dispose();
  }

  void _stopScript() {
    _autoplay?.cancel();
    final script = _script;
    _script = null;
    script?.stop();
  }

  void _reset() {
    _stopScript();
    setState(() {
      _generation++;
      _canvas = GlobalKey();
    });
    widget.controller._set(Playback.idle);
  }

  Future<void> _play({required bool fresh}) async {
    _reset();
    final script = _script = _LiveScript(this, _canvas);
    setState(() {});
    widget.controller._set(Playback.playing);
    await WidgetsBinding.instance.endOfFrame;
    try {
      if (!mounted || script != _script) return;
      await widget.entry.script(script);
    } on _Cancelled {
      return;
    } on StateError {
      // The visitor changed something the script was about to touch.
      script.cancel();
    }
    if (mounted && script == _script) {
      _stopScript();
      setState(() {});
      widget.controller._set(Playback.idle);
    }
  }

  /// A real finger takes over from the script.
  void _onPointerDown(PointerDownEvent event) {
    if (event.pointer >= MotionScript.firstPointer) return;
    if (_script == null && !(_autoplay?.isActive ?? false)) {
      if (widget.controller.playback == Playback.paused) {
        widget.controller._set(Playback.idle);
      }
      return;
    }
    _stopScript();
    setState(() {});
    widget.controller._set(Playback.idle);
  }

  @override
  Widget build(BuildContext context) {
    // Inside a scrolling page, a drag that the component ignores would scroll
    // the page. While the stage needs drags for itself it claims them.
    final claim = widget.entry.fullBleed || _script != null;
    return Listener(
      onPointerDown: _onPointerDown,
      child: GestureDetector(
        excludeFromSemantics: true,
        onVerticalDragStart: claim ? (_) {} : null,
        child: MotionStage(
          key: ValueKey(_generation),
          entry: widget.entry,
          knobs: widget.knobs,
          touch: _script?.touch ?? _noTouch,
          canvasKey: _canvas,
          radius: widget.radius,
          size: widget.size,
        ),
      ),
    );
  }
}
