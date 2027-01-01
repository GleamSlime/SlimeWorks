part of 'demo_kit.dart';

class KoiPond extends StatelessWidget {
  const KoiPond({super.key});

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Clocked(
      running: !MediaQuery.disableAnimationsOf(context),
      builder: (context, t) =>
          CustomPaint(size: Size.infinite, painter: _PondPainter(t)),
    ),
  );
}

class _PondPainter extends CustomPainter {
  const _PondPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final u = size.shortestSide / 360;
    canvas.drawRect(
      box,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.3, -0.4),
          radius: 1.25,
          colors: [Color(0xFF2E8C86), Color(0xFF17605F), Color(0xFF0B3A41)],
        ).createShader(box),
    );
    final random = math.Random(11);
    for (var i = 0; i < 46; i++) {
      final at = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: at,
          width: (10 + random.nextDouble() * 26) * u,
          height: (8 + random.nextDouble() * 18) * u,
        ),
        Paint()
          ..color = Color.lerp(
            const Color(0xFF9CC7AE),
            const Color(0xFF0B3A41),
            random.nextDouble(),
          )!.withValues(alpha: 0.22),
      );
    }
    final c = size.center(Offset.zero);
    _koi(canvas, c + Offset(-10, 6) * u, 104 * u, 0.3, -t * 0.34, u, 0);
    _koi(canvas, c + Offset(24, 14) * u, 92 * u, 2.7, -t * 0.34, u * 0.86, 1);
    _koi(canvas, c + Offset(-6, -20) * u, 138 * u, 4.4, -t * 0.25, u * 1.05, 2);
    _pad(canvas, Offset(size.width * 0.14, size.height * 0.16), 50 * u, 0.6);
    _pad(canvas, Offset(size.width * 0.3, size.height * 0.06), 32 * u, 2.4);
    _pad(canvas, Offset(size.width * 0.89, size.height * 0.84), 58 * u, 3.6);
    _pad(canvas, Offset(size.width * 0.7, size.height * 0.95), 34 * u, 5.2);
    _flower(canvas, Offset(size.width * 0.86, size.height * 0.8), 19 * u);
  }

  void _pad(Canvas canvas, Offset c, double r, double turn) {
    final leaf = Path()
      ..moveTo(0, 0)
      ..arcTo(
        Rect.fromCircle(center: Offset.zero, radius: r),
        0.22,
        math.pi * 2 - 0.44,
        false,
      )
      ..close();
    canvas
      ..save()
      ..translate(c.dx, c.dy)
      ..rotate(turn + math.sin(t * 0.5 + turn) * 0.03);
    canvas.drawPath(
      leaf.shift(Offset(r * 0.06, r * 0.12)),
      Paint()..color = const Color(0x40052024),
    );
    canvas.drawPath(leaf, Paint()..color = const Color(0xFF6FAE5B));
    canvas.clipPath(leaf);
    final vein = Paint()
      ..color = const Color(0xFF8CC673)
      ..strokeWidth = r * 0.035;
    for (var i = 1; i < 9; i++) {
      canvas.drawLine(
        Offset.zero,
        Offset.fromDirection(0.22 + i * (math.pi * 2 - 0.44) / 9, r * 0.86),
        vein,
      );
    }
    canvas.restore();
  }

  void _flower(Canvas canvas, Offset c, double r) {
    for (final (ring, color, reach) in const [
      (8, Color(0xFFF3A9BE), 1.0),
      (7, Color(0xFFF9CBD7), 0.76),
      (5, Color(0xFFFDE9EC), 0.5),
    ]) {
      for (var i = 0; i < ring; i++) {
        canvas
          ..save()
          ..translate(c.dx, c.dy)
          ..rotate(i * math.pi * 2 / ring + ring)
          ..drawOval(
            Rect.fromLTWH(0, -r * 0.24 * reach, r * reach, r * 0.48 * reach),
            Paint()..color = color,
          )
          ..restore();
      }
    }
    canvas.drawCircle(c, r * 0.16, Paint()..color = const Color(0xFFF4C542));
  }

  void _koi(
    Canvas canvas,
    Offset c,
    double r,
    double phase,
    double turn,
    double u,
    int coat,
  ) {
    const n = 18;
    final length = 92 * u;
    Offset spine(double s) {
      // A wave runs down the body and grows towards the tail.
      final sway = math.sin(t * 5 + phase - s * 4.6) * s * s * 6.5 * u;
      final a = phase + turn + s * length / r;
      return c + Offset.fromDirection(a, r + sway);
    }

    double half(double s) =>
        12.5 *
        u *
        math.pow(math.sin(math.pi * math.pow(s * 0.86 + 0.07, 0.62)), 0.8);
    final left = <Offset>[], right = <Offset>[];
    for (var i = 0; i <= n; i++) {
      final s = i / n;
      final p = spine(s);
      final d = spine(s + 0.02) - p;
      final normal = Offset(-d.dy, d.dx) / d.distance * half(s);
      left.add(p + normal);
      right.add(p - normal);
    }
    final body = Path()..addPolygon([...left, ...right.reversed], true);
    final head = spine(0), tail = spine(1);
    final back = spine(1.22), away = (spine(1.02) - spine(0.94));
    final side = Offset(-away.dy, away.dx) / away.distance;
    final fan = Path()
      ..moveTo(tail.dx, tail.dy)
      ..quadraticBezierTo(
        tail.dx + side.dx * 6 * u,
        tail.dy + side.dy * 6 * u,
        back.dx + side.dx * 15 * u,
        back.dy + side.dy * 15 * u,
      )
      ..quadraticBezierTo(
        tail.dx + (back.dx - tail.dx) * 0.6,
        tail.dy + (back.dy - tail.dy) * 0.6,
        back.dx - side.dx * 15 * u,
        back.dy - side.dy * 15 * u,
      )
      ..quadraticBezierTo(
        tail.dx - side.dx * 6 * u,
        tail.dy - side.dy * 6 * u,
        tail.dx,
        tail.dy,
      );
    const white = Color(0xFFFBF3E6);
    final coats = [
      const Color(0xFFE8562A),
      const Color(0xFFF0A02F),
      const Color(0xFFD9372B),
    ];
    final fins = Path();
    final wrist = spine(0.27), along = spine(0.4) - spine(0.27);
    final out = Offset(-along.dy, along.dx) / along.distance;
    for (final k in const [-1.0, 1.0]) {
      final root = wrist + out * (k * 9 * u);
      final tip = root + out * (k * 15 * u) + along * 1.05;
      fins
        ..moveTo(root.dx, root.dy)
        ..quadraticBezierTo(
          root.dx + out.dx * k * 14 * u,
          root.dy + out.dy * k * 14 * u,
          tip.dx,
          tip.dy,
        )
        ..quadraticBezierTo(
          root.dx + along.dx * 0.8,
          root.dy + along.dy * 0.8,
          root.dx + along.dx * 0.5,
          root.dy + along.dy * 0.5,
        )
        ..close();
    }
    final shade = Paint()..color = const Color(0x38041E24);
    canvas
      ..drawPath(body.shift(Offset(7, 13) * u), shade)
      ..drawPath(fan.shift(Offset(7, 13) * u), shade)
      ..drawPath(fins, Paint()..color = white.withValues(alpha: 0.72))
      ..drawPath(fan, Paint()..color = white.withValues(alpha: 0.78))
      ..drawPath(body, Paint()..color = coat == 1 ? coats[1] : white)
      ..save()
      ..clipPath(body);
    final patch = Paint()..color = coat == 1 ? white : coats[coat];
    for (final (s, w) in switch (coat) {
      0 => const [(0.12, 15.0), (0.44, 17.0), (0.76, 11.0)],
      1 => const [(0.0, 9.0), (0.97, 8.0)],
      _ => const [(0.02, 11.0), (0.33, 13.0), (0.52, 16.0), (0.84, 9.0)],
    }) {
      canvas.drawCircle(spine(s) + out * (s * 7 - 3) * u, w * u, patch);
    }
    canvas.restore();
    for (final k in const [-1.0, 1.0]) {
      canvas.drawCircle(
        Offset.lerp(head, spine(0.1), 0.75)! + out * (k * 6.4 * u),
        1.7 * u,
        Paint()..color = const Color(0xFF1E2426),
      );
    }
  }

  @override
  bool shouldRepaint(_PondPainter old) => old.t != t;
}

/// Evening sky over reeds, for the flock.
