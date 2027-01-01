part of 'demo_kit.dart';

class DuskSky extends StatelessWidget {
  const DuskSky({super.key});

  @override
  Widget build(BuildContext context) =>
      const RepaintBoundary(child: CustomPaint(painter: _DuskPainter()));
}

class _DuskPainter extends CustomPainter {
  const _DuskPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawRect(
      box,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, 0.32, 0.6, 0.8, 1],
          colors: [
            Color(0xFF6E7FA8),
            Color(0xFFB9A3B4),
            Color(0xFFF0B99A),
            Color(0xFFF9D08B),
            Color(0xFFF7B56A),
          ],
        ).createShader(box),
    );
    final sun = Offset(size.width * 0.7, size.height * 0.8);
    canvas
      ..drawCircle(
        sun,
        size.shortestSide * 0.42,
        Paint()
          ..shader =
              const RadialGradient(
                colors: [Color(0xAAFFF1CB), Color(0x00FFF1CB)],
              ).createShader(
                Rect.fromCircle(center: sun, radius: size.shortestSide * 0.42),
              ),
      )
      ..drawCircle(
        sun,
        size.shortestSide * 0.075,
        Paint()..color = const Color(0xFFFFF6DE),
      );
    void land(double top, double sway, Color color, double phase) {
      final path = Path()..moveTo(0, size.height);
      for (var i = 0; i <= 60; i++) {
        final x = i / 60;
        path.lineTo(
          x * size.width,
          size.height *
              (top +
                  sway * math.sin(x * 5 + phase) +
                  sway * 0.4 * math.sin(x * 13 + phase * 2)),
        );
      }
      canvas.drawPath(
        path
          ..lineTo(size.width, size.height)
          ..close(),
        Paint()..color = color,
      );
    }

    land(0.86, 0.012, const Color(0xFFC98E79), 0.4);
    land(0.9, 0.012, const Color(0xFF8C5F68), 2.2);
    land(0.95, 0.008, const Color(0xFF3B2A3C), 4);
    final random = math.Random(3);
    final reed = Paint()
      ..color = const Color(0xFF3B2A3C)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final u = size.shortestSide / 360;
    for (var i = 0; i < 44; i++) {
      final x = math.pow(random.nextDouble(), 1.6) * size.width * 0.75;
      final h = (26 + random.nextDouble() * 74) * u * (1 - x / size.width);
      final lean = (random.nextDouble() - 0.3) * 18 * u;
      final foot = Offset(x, size.height),
          tip = Offset(x + lean, size.height * 0.96 - h);
      canvas.drawPath(
        Path()
          ..moveTo(foot.dx, foot.dy)
          ..quadraticBezierTo(foot.dx, tip.dy + h * 0.4, tip.dx, tip.dy),
        reed..strokeWidth = 1.5 * u,
      );
      if (i % 3 == 0) {
        canvas.drawLine(
          tip,
          tip + Offset(-lean * 0.12, 13 * u),
          reed..strokeWidth = 4.2 * u,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DuskPainter old) => false;
}

/// A meadow at night, for the fireflies.
class NightMeadow extends StatelessWidget {
  const NightMeadow({super.key});

  @override
  Widget build(BuildContext context) =>
      const RepaintBoundary(child: CustomPaint(painter: _MeadowPainter()));
}

class _MeadowPainter extends CustomPainter {
  const _MeadowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final u = size.shortestSide / 360;
    canvas.drawRect(
      box,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, 0.45, 0.78, 1],
          colors: [
            Color(0xFF0B1730),
            Color(0xFF16344B),
            Color(0xFF1E4A4C),
            Color(0xFF0F2A2B),
          ],
        ).createShader(box),
    );
    final random = math.Random(14);
    for (var i = 0; i < 70; i++) {
      canvas.drawCircle(
        Offset(
          random.nextDouble() * size.width,
          math.pow(random.nextDouble(), 1.4) * size.height * 0.5,
        ),
        (0.4 + random.nextDouble() * 0.8) * u,
        Paint()
          ..color = const Color(0xFFDCE8F2)
              .withValues(alpha: 0.2 + 0.5 * random.nextDouble()),
      );
    }
    // Two lines of trees, the nearer one darker.
    for (final (base, tall, color, step, seed) in [
      (0.6, 0.2, const Color(0xFF17394A), 17.0, 2),
      (0.68, 0.26, const Color(0xFF102C38), 27.0, 6),
    ]) {
      final r = math.Random(seed);
      final paint = Paint()..color = color;
      final ground = size.height * base;
      canvas.drawRect(Rect.fromLTRB(0, ground, size.width, size.height), paint);
      for (var x = -step * u; x < size.width + step * u; x += step * u) {
        final h = size.height * tall * (0.45 + 0.55 * r.nextDouble());
        final w = step * u * (0.7 + 0.5 * r.nextDouble());
        final cx = x + (r.nextDouble() - 0.5) * step * u;
        final tree = Path();
        for (var k = 0; k < 5; k++) {
          final top = ground - h + h * 0.17 * k;
          final half = w * (0.24 + 0.19 * k);
          tree
            ..moveTo(cx, top)
            ..lineTo(cx + half, top + h * 0.34)
            ..lineTo(cx - half, top + h * 0.34)
            ..close();
        }
        canvas.drawPath(tree..fillType = PathFillType.nonZero, paint);
      }
    }
    final mist = Rect.fromLTRB(
      0,
      size.height * 0.56,
      size.width,
      size.height * 0.86, //
    );
    canvas.drawRect(
      mist,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x0049807C), Color(0x5549807C), Color(0x0049807C)],
        ).createShader(mist),
    );
    for (final (top, count, color, tall) in const [
      (0.8, 150, Color(0xFF14383A), 58.0),
      (0.9, 130, Color(0xFF0A2225), 84.0),
    ]) {
      canvas.drawRect(
        Rect.fromLTRB(0, size.height * (top + 0.04), size.width, size.height),
        Paint()..color = color,
      );
      final blades = Path();
      for (var i = 0; i < count; i++) {
        final x = random.nextDouble() * size.width;
        final y = size.height * (top + 0.05 + random.nextDouble() * 0.06);
        final h = tall * u * (0.4 + 0.6 * random.nextDouble());
        final lean = (random.nextDouble() - 0.42) * h * 0.7;
        final w = 2.1 * u;
        blades
          ..moveTo(x - w, y)
          ..quadraticBezierTo(x - w * 0.4, y - h * 0.6, x + lean, y - h)
          ..quadraticBezierTo(x + w * 0.8, y - h * 0.5, x + w, y)
          ..close();
      }
      canvas.drawPath(blades, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_MeadowPainter old) => false;
}

/// Outline of a heart filling [size].
Path heartPath(Size size) {
  final w = size.width, h = size.height;
  final s = math.min(w, h), x = (w - s) / 2, y = (h - s) / 2;
  Offset p(double a, double b) => Offset(x + a * s, y + b * s);
  final path = Path()..moveTo(p(0.5, 0.94).dx, p(0.5, 0.94).dy);
  void to(Offset a, Offset b, Offset c) =>
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
  to(p(0.2, 0.7), p(0.02, 0.52), p(0.02, 0.32));
  to(p(0.02, 0.02), p(0.4, -0.02), p(0.5, 0.25));
  to(p(0.6, -0.02), p(0.98, 0.02), p(0.98, 0.32));
  to(p(0.98, 0.52), p(0.8, 0.7), p(0.5, 0.94));
  return path..close();
}

/// A crescent and a star filling [size].
Path moonPath(Size size) {
  final s = size.shortestSide;
  final c = size.center(Offset.zero);
  final moon = Path.combine(
    PathOperation.difference,
    Path()..addOval(Rect.fromCircle(center: c, radius: s * 0.46)),
    Path()..addOval(
      Rect.fromCircle(center: c + Offset(s * 0.2, -s * 0.1), radius: s * 0.38),
    ),
  );
  final at = c + Offset(s * 0.24, -s * 0.12);
  for (var i = 0; i < 10; i++) {
    final p =
        at +
        Offset.fromDirection(
          -math.pi / 2 + i * math.pi / 5,
          s * (i.isEven ? 0.17 : 0.07),
        );
    i == 0 ? moon.moveTo(p.dx, p.dy) : moon.lineTo(p.dx, p.dy);
  }
  return moon..close();
}

/// Black hills and their reflection, meeting at [horizon].
