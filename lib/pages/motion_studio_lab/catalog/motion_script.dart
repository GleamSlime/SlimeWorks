import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// A finger on the stage, in stage coordinates.
class TouchPoint {
  const TouchPoint(this.position, {required this.down});
  final Offset position;
  final bool down;
}

/// Performs a demo by sending real pointer events to the stage.
///
/// The same scripts drive autoplay in the app, the GIF recorder and the widget
/// tests; only [wait] differs between them.
abstract class MotionScript {
  /// Lets [ms] milliseconds of animation time pass.
  Future<void> wait(int ms);

  /// Context of the stage's design canvas.
  BuildContext get stage;

  final ValueNotifier<TouchPoint?> touch = ValueNotifier(null);

  /// Pointers sent by scripts start here, which tells them from real fingers.
  static const firstPointer = 7000;
  static int _nextPointer = firstPointer;
  int? _down;

  /// Lifts the finger without completing its gesture.
  void cancel() {
    final pointer = _down;
    _down = null;
    touch.value = null;
    if (pointer == null) return;
    GestureBinding.instance.handlePointerEvent(
      PointerCancelEvent(
        pointer: pointer,
        timeStamp: Duration(milliseconds: _clock),
      ),
    );
  }

  static const _frame = 20;
  int _clock = 0;

  Future<void> _step(int ms) async {
    _clock += ms;
    await wait(ms);
  }

  /// Resolves a target to stage coordinates.
  ///
  /// Accepts an [Offset], a widget [Type], an [IconData], or a [String] that
  /// matches either visible text or a `ValueKey`.
  Offset locate(Object target, [Alignment at = Alignment.center]) {
    if (target is Offset) return target;
    Element? found;
    void visit(Element element) {
      final widget = element.widget;
      final key = widget.key;
      final hit = switch (target) {
        final Type type => widget.runtimeType == type,
        final IconData icon => widget is Icon && widget.icon == icon,
        final String text =>
          (widget is Text && widget.data == text) ||
              (key is ValueKey<String> && key.value == text),
        _ => false,
      };
      // The last match wins: later routes and overlays paint on top.
      if (hit && element.findRenderObject() is RenderBox) found = element;
      element.visitChildElements(visit);
    }

    stage.visitChildElements(visit);
    final element = found;
    if (element == null) throw StateError('No "$target" on the stage');
    final box = element.findRenderObject()! as RenderBox;
    final canvas = stage.findRenderObject()! as RenderBox;
    return box.localToGlobal(at.alongSize(box.size), ancestor: canvas);
  }

  Offset _global(Offset p) =>
      (stage.findRenderObject()! as RenderBox).localToGlobal(p);

  void _send(
    PointerEvent Function(Offset global, Duration time, int view) make,
    Offset p,
  ) {
    GestureBinding.instance.handlePointerEvent(
      make(_global(p), Duration(milliseconds: _clock), View.of(stage).viewId),
    );
  }

  Future<void> tap(Object target, {Alignment at = Alignment.center}) =>
      hold(target, 100, at: at);

  Future<void> hold(Object target, int ms, {Alignment at = Alignment.center}) =>
      drag(target, Offset.zero, ms: ms, at: at, settle: 0);

  /// Drags by [delta]. A [flick] is still accelerating when it lets go.
  Future<void> drag(
    Object target,
    Offset delta, {
    int ms = 600,
    Alignment at = Alignment.center,
    bool flick = false,
    int settle = 0,
  }) => path(target, [delta], ms: ms, at: at, flick: flick, settle: settle);

  /// Drags through several points, each relative to the starting position.
  Future<void> path(
    Object target,
    List<Offset> points, {
    int ms = 600,
    Alignment at = Alignment.center,
    bool flick = false,
    int settle = 0,
  }) async {
    final start = locate(target, at);
    final pointer = _nextPointer++;
    touch.value = TouchPoint(start, down: false);
    await _step(160);
    if (!stage.mounted) return;
    touch.value = TouchPoint(start, down: true);
    _down = pointer;
    _send(
      (g, t, v) => PointerDownEvent(
        viewId: v,
        pointer: pointer,
        position: g,
        timeStamp: t,
      ),
      start,
    );
    var from = start;
    var now = start;
    for (final point in points) {
      final to = start + point;
      final steps = (ms / _frame).ceil();
      for (var i = 1; i <= steps; i++) {
        await _step(_frame);
        if (!stage.mounted) return;
        final curve = flick ? Curves.easeIn : Curves.easeInOut;
        final next = Offset.lerp(from, to, curve.transform(i / steps))!;
        if (next == now) continue;
        final moved = _global(next) - _global(now);
        now = next;
        touch.value = TouchPoint(now, down: true);
        _send(
          (g, t, v) => PointerMoveEvent(
            viewId: v,
            pointer: pointer,
            position: g,
            delta: moved,
            timeStamp: t,
          ),
          now,
        );
      }
      from = to;
    }
    if (settle > 0) {
      await _step(settle);
      if (!stage.mounted) return;
    }
    _down = null;
    _send(
      (g, t, v) => PointerUpEvent(
        viewId: v,
        pointer: pointer,
        position: g,
        timeStamp: t,
      ),
      now,
    );
    touch.value = TouchPoint(now, down: false);
    await _step(_frame);
    if (stage.mounted) touch.value = null;
  }

  /// Types into the text field at [target], one character at a time.
  Future<void> type(Object target, String text, {int perKey = 90}) async {
    final field = _editable(target);
    field.widget.focusNode.requestFocus();
    await _step(200);
    var value = field.textEditingValue.text;
    for (final char in text.characters) {
      if (!field.mounted) return;
      value += char;
      field.userUpdateTextEditingValue(
        TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        ),
        SelectionChangedCause.keyboard,
      );
      await _step(perKey);
    }
  }

  void unfocus() => FocusManager.instance.primaryFocus?.unfocus();

  EditableTextState _editable(Object target) {
    final at = locate(target);
    final canvas = stage.findRenderObject()! as RenderBox;
    EditableTextState? best;
    var distance = double.infinity;
    void visit(Element element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        final box = element.findRenderObject()! as RenderBox;
        final p = box.localToGlobal(
          box.size.center(Offset.zero),
          ancestor: canvas,
        );
        final d = (p - at).distance;
        if (d < distance) {
          distance = d;
          best = element.state as EditableTextState;
        }
      }
      element.visitChildElements(visit);
    }

    stage.visitChildElements(visit);
    return best ?? (throw StateError('No text field near "$target"'));
  }
}
