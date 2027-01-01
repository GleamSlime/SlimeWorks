import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

part 'demo_kit_painters.dart';
part 'demo_kit_scenes.dart';
part 'demo_kit_paths.dart';
part 'demo_kit_landscapes.dart';


/// Holds one mutable value for a demo.
class Hold<T> extends StatefulWidget {
  const Hold(this.initial, this.builder, {super.key});
  final T initial;
  final Widget Function(BuildContext context, T value, ValueChanged<T> set)
  builder;

  @override
  State<Hold<T>> createState() => _HoldState<T>();
}

class _HoldState<T> extends State<Hold<T>> {
  late T _value = widget.initial;

  @override
  Widget build(BuildContext context) => widget.builder(context, _value, (v) {
    if (mounted) setState(() => _value = v);
  });
}

/// Keeps a disposable object alive for the lifetime of a demo.
class Keep<T> extends StatefulWidget {
  const Keep({
    super.key,
    required this.create,
    required this.dispose,
    required this.builder,
  });
  final T Function(TickerProvider vsync) create;
  final void Function(T value) dispose;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<Keep<T>> createState() => _KeepState<T>();
}

class _KeepState<T> extends State<Keep<T>> with TickerProviderStateMixin {
  late final T _value = widget.create(this);

  @override
  void dispose() {
    widget.dispose(_value);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

/// A white sheet that groups demo content.
class Sheet extends StatelessWidget {
  const Sheet({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
  });
  final Widget child;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(24),
    ),
    child: child,
  );
}

/// A plain filled text field for demos whose subject is something else.
class PlainField extends StatelessWidget {
  const PlainField(this.label, {super.key, this.icon, this.obscure = false});
  final String label;
  final IconData? icon;
  final bool obscure;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      obscureText: obscure,
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        hintText: label,
        isDense: true,
        prefixIcon: icon == null ? null : Icon(icon, size: 19),
        filled: true,
        fillColor: scheme.onSurface.withValues(alpha: 0.055),
        contentPadding: const EdgeInsets.all(14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

/// Generated portraits, so the demos ship without photographs of anyone.
class Portrait extends StatelessWidget {
  const Portrait(this.seed, {super.key});
  final int seed;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _PortraitPainter(seed),
    child: const SizedBox.expand(),
  );
}

class _PortraitPainter extends CustomPainter {
  _PortraitPainter(this.seed);
  final int seed;

  static const _sets = [
    // background, shirt, skin, hair, blush
    [0xFFFFC46B, 0xFF3657E0, 0xFFC98058, 0xFF2B1B2E, 0xFFB56A49],
    [0xFF9AD1C3, 0xFFF0442E, 0xFFF2C29B, 0xFF7A3B1D, 0xFFE8A27F],
    [0xFFC9BDF5, 0xFFFFB02E, 0xFF8D5638, 0xFF17141F, 0xFF7B462C],
    [0xFFF7A8B8, 0xFF0C7A69, 0xFFE9B68F, 0xFFD9791F, 0xFFDE9A78],
    [0xFF9CC7F2, 0xFF1B2038, 0xFFDDA27C, 0xFF3B2A20, 0xFFCB8B66],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final set = _sets[seed % _sets.length].map(Color.new).toList();
    final u = size.shortestSide;
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = set[0])
      ..translate(size.width / 2, size.height / 2);
    final fill = Paint();
    // A low sun behind each head.
    canvas.drawCircle(
      Offset(u * 0.2, -u * 0.16),
      u * 0.34,
      fill..color = Color.lerp(set[0], Colors.white, 0.35)!,
    );
    final long = seed.isOdd;
    fill.color = set[3];
    if (long) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-u * 0.26, -u * 0.24, u * 0.26, u * 0.3),
          Radius.circular(u * 0.24),
        ),
        fill,
      );
    }
    canvas
      ..drawOval(
        Rect.fromCenter(
          center: Offset(0, u * 0.56),
          width: u * 0.86,
          height: u * 0.6,
        ),
        fill..color = set[1],
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-u * 0.085, u * 0.08, u * 0.085, u * 0.33),
          Radius.circular(u * 0.08),
        ),
        fill..color = set[4],
      )
      ..drawOval(
        Rect.fromCenter(
          center: Offset(0, -u * 0.03),
          width: u * 0.36,
          height: u * 0.43,
        ),
        fill..color = set[2],
      );
    // Fringe.
    fill.color = set[3];
    final hair = Path()
      ..moveTo(-u * 0.2, -u * 0.01)
      ..cubicTo(-u * 0.27, -u * 0.38, u * 0.27, -u * 0.38, u * 0.2, -u * 0.01)
      ..cubicTo(
        u * 0.17,
        -u * 0.13,
        u * (long ? 0.02 : 0.1),
        -u * 0.17,
        -u * (long ? 0.02 : 0.06),
        -u * 0.16,
      )
      ..cubicTo(-u * 0.12, -u * 0.15, -u * 0.17, -u * 0.1, -u * 0.2, -u * 0.01)
      ..close();
    canvas.drawPath(hair, fill);
    // Closed, content eyes and a small smile.
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.013
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xCC1B1320);
    for (final x in [-0.075, 0.075]) {
      canvas.drawArc(
        Rect.fromCenter(
          center: Offset(u * x, -u * 0.01),
          width: u * 0.055,
          height: u * 0.035,
        ),
        0.2,
        math.pi - 0.4,
        false,
        line,
      );
    }
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(0, u * 0.07),
        width: u * 0.1,
        height: u * 0.06,
      ),
      0.3,
      math.pi - 0.6,
      false,
      line,
    );
  }

  @override
  bool shouldRepaint(_PortraitPainter old) => old.seed != seed;
}

/// Layered hills, used wherever a demo needs a picture.
class Scenery extends StatelessWidget {
  const Scenery(this.seed, {super.key, this.child});
  final int seed;
  final Widget? child;

  static const palettes = [
    [0xFFFFB36B, 0xFFFFE2AE, 0xFFE0633C, 0xFFA63A3A, 0xFF4E2340],
    [0xFF8FD0E8, 0xFFFDF3D0, 0xFF4FA38F, 0xFF2A7468, 0xFF123F45],
    [0xFF3B3F7F, 0xFFF7A6A0, 0xFF6A5BB5, 0xFF43398A, 0xFF1E1B52],
    [0xFFF7C9D4, 0xFFFFF4E3, 0xFFE58AA6, 0xFFB9527D, 0xFF6D2A5B],
    [0xFFB9E3C6, 0xFFFDF8D6, 0xFF7BBF6A, 0xFF3F8F5B, 0xFF1D5546],
  ];

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _SceneryPainter(seed),
    child: child ?? const SizedBox.expand(),
  );
}

class _SceneryPainter extends CustomPainter {
  _SceneryPainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final set = Scenery.palettes[seed % Scenery.palettes.length]
        .map(Color.new)
        .toList();
    final rect = Offset.zero & size;
    canvas
      ..clipRect(rect)
      ..drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [set[0], set[1]],
            stops: const [0, 0.7],
          ).createShader(rect),
      )
      ..drawCircle(
        Offset(size.width * (0.3 + 0.12 * (seed % 4)), size.height * 0.36),
        size.shortestSide * 0.13,
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    for (var layer = 0; layer < 3; layer++) {
      final base = size.height * (0.54 + layer * 0.15);
      final path = Path()..moveTo(0, size.height);
      for (var i = 0; i <= 40; i++) {
        final x = i / 40;
        final y =
            math.sin(x * (3.2 + layer) + seed * 1.7 + layer * 2.1) * 0.07 +
            math.sin(x * (7.5 - layer) + seed + layer) * 0.028;
        path.lineTo(x * size.width, base + y * size.height);
      }
      path
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(path, Paint()..color = set[2 + layer]);
    }
  }

  @override
  bool shouldRepaint(_SceneryPainter old) => old.seed != seed;
}

/// Simple app bar for full-bleed demos.
class DemoBar extends StatelessWidget {
  const DemoBar(
    this.title, {
    super.key,
    this.leading,
    this.trailing,
    this.color,
  });
  final String title;
  final Widget? leading;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Row(
      children: [
        SizedBox(width: leading == null ? 20 : 6),
        ?leading,
        if (leading != null) const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              letterSpacing: -0.3,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
        ?trailing,
        const SizedBox(width: 10),
      ],
    ),
  );
}

/// A glazed vase, for shopping demos.
class Vase extends StatelessWidget {
  const Vase(this.color, {super.key});
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _VasePainter(color), child: const SizedBox.expand());
}

class _VasePainter extends CustomPainter {
  _VasePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = math.min(size.width, h * 0.72);
    canvas.translate(size.width / 2, 0);
    double x(double v) => w * v;
    double y(double v) => h * v;
    final body = Path()
      ..moveTo(x(-0.2), y(0.03))
      ..cubicTo(x(-0.12), y(0.16), x(-0.12), y(0.22), x(-0.17), y(0.3))
      ..cubicTo(x(-0.6), y(0.48), x(-0.52), y(0.86), x(-0.22), y(0.98))
      ..lineTo(x(0.22), y(0.98))
      ..cubicTo(x(0.52), y(0.86), x(0.6), y(0.48), x(0.17), y(0.3))
      ..cubicTo(x(0.12), y(0.22), x(0.12), y(0.16), x(0.2), y(0.03))
      ..close();
    canvas
      ..drawPath(body, Paint()..color = color)
      ..save()
      ..clipPath(body)
      // Raw clay below the dip line of the glaze.
      ..drawRect(
        Rect.fromLTRB(-w, y(0.8), w, h),
        Paint()..color = const Color(0xFFE9D3B8),
      )
      ..drawOval(
        Rect.fromCenter(
          center: Offset(x(0.42), y(0.6)),
          width: w * 0.62,
          height: h * 0.9,
        ),
        Paint()..color = Colors.black.withValues(alpha: 0.1),
      )
      ..drawOval(
        Rect.fromCenter(
          center: Offset(x(-0.25), y(0.5)),
          width: w * 0.1,
          height: h * 0.22,
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.35),
      )
      ..restore()
      ..drawOval(
        Rect.fromCenter(
          center: Offset(0, y(0.03)),
          width: w * 0.42,
          height: h * 0.05,
        ),
        Paint()..color = Color.lerp(color, Colors.black, 0.4)!,
      );
  }

  @override
  bool shouldRepaint(_VasePainter old) => old.color != color;
}

/// Rebuilds every frame while [running], with the seconds since it started.
class Clocked extends StatefulWidget {
  const Clocked({super.key, required this.running, required this.builder});
  final bool running;
  final Widget Function(BuildContext context, double seconds) builder;

  @override
  State<Clocked> createState() => _ClockedState();
}

class _ClockedState extends State<Clocked> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _seconds = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(
      (t) => setState(() => _seconds = t.inMicroseconds / 1e6),
    );
    if (widget.running) _ticker.start();
  }

  @override
  void didUpdateWidget(Clocked oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running == widget.running) return;
    _seconds = 0;
    widget.running ? _ticker.start() : _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _seconds);
}

enum FaceKind { love, laugh, wow, sad, cross }

/// Drawn reactions, so the demos do not depend on an emoji font.
class Face extends StatelessWidget {
  const Face(this.kind, {super.key});
  final FaceKind kind;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _FacePainter(kind), child: const SizedBox.expand());
}
