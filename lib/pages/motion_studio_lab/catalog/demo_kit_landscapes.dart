part of 'demo_kit.dart';

class LakeShore extends StatelessWidget {
  const LakeShore({super.key, required this.horizon});
  final double horizon;

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: _ShorePainter(horizon)));
}

class _ShorePainter extends CustomPainter {
  const _ShorePainter(this.horizon);
  final double horizon;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * horizon;
    Path ridge(double tall, double phase, double rough) {
      final path = Path()..moveTo(0, y);
      for (var i = 0; i <= 90; i++) {
        final x = i / 90;
        final h =
            0.55 +
            0.3 * math.sin(x * 4.2 + phase) +
            0.16 * math.sin(x * 9.7 + phase * 2) +
            rough * math.sin(x * 41 + phase) * math.sin(x * 23);
        path.lineTo(x * size.width, y - h.clamp(0.08, 2) * tall * size.height);
      }
      return path
        ..lineTo(size.width, y)
        ..close();
    }

    for (final (tall, phase, rough, color) in const [
      (0.13, 0.3, 0.05, Color(0xFF0C2230)),
      (0.065, 2.5, 0.09, Color(0xFF050E17)),
    ]) {
      final path = ridge(tall, phase, rough);
      canvas
        ..drawPath(path, Paint()..color = color)
        ..save()
        ..translate(0, y * 1.8)
        ..scale(1, -0.8)
        ..drawPath(path, Paint()..color = color.withValues(alpha: 0.72))
        ..restore();
    }
    canvas.drawRect(
      Rect.fromLTWH(0, y - 0.6, size.width, 1.2),
      Paint()..color = const Color(0x553F8C86),
    );
  }

  @override
  bool shouldRepaint(_ShorePainter old) => old.horizon != horizon;
}

/// Tall trunks fading into green haze.
class Woodland extends StatelessWidget {
  const Woodland({super.key});

  @override
  Widget build(BuildContext context) =>
      const RepaintBoundary(child: CustomPaint(painter: _WoodPainter()));
}

class _WoodPainter extends CustomPainter {
  const _WoodPainter();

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
          colors: [Color(0xFF3F6B57), Color(0xFF2B5348), Color(0xFF16332F)],
        ).createShader(box),
    );
    const tones = [
      Color(0xFF2F5A4C),
      Color(0xFF21463E),
      Color(0xFF14322E),
      Color(0xFF0A1F1E),
    ];
    for (final (layer, color) in tones.indexed) {
      final random = math.Random(layer * 17 + 5);
      final paint = Paint()..color = color;
      final near = (layer + 1) / tones.length;
      final ground = size.height * (0.72 + 0.075 * layer);
      final step = (30 + 46 * near) * u;
      for (
        var x = step * random.nextDouble();
        x < size.width + step;
        x += step * (0.7 + 0.8 * random.nextDouble())
      ) {
        final w =
            (5 + 17 * near * near) * u * (0.7 + 0.5 * random.nextDouble());
        final lean = (random.nextDouble() - 0.5) * 16 * u;
        canvas.drawPath(
          Path()
            ..moveTo(x + lean - w * 0.4, -10)
            ..lineTo(x + lean + w * 0.4, -10)
            ..quadraticBezierTo(
              x + w * 0.45,
              ground * 0.6,
              x + w * 0.9,
              ground + 14 * u, //
            )
            ..lineTo(x - w * 0.9, ground + 14 * u)
            ..quadraticBezierTo(
              x - w * 0.45,
              ground * 0.6,
              x + lean - w * 0.4,
              -10, //
            )
            ..close(),
          paint,
        );
        for (var b = 0; b < 2; b++) {
          final y = ground * (0.12 + 0.4 * random.nextDouble());
          final way = random.nextBool() ? 1.0 : -1.0;
          canvas.drawPath(
            Path()
              ..moveTo(x + lean * 0.6, y)
              ..quadraticBezierTo(
                x + way * 20 * u,
                y - 8 * u,
                x + way * (28 + 26 * near) * u,
                y - 30 * u * near, //
              ),
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = w * 0.16
              ..strokeCap = StrokeCap.round,
          );
        }
      }
      final floor = Path()..moveTo(0, size.height);
      for (var i = 0; i <= 50; i++) {
        final x = i / 50;
        floor.lineTo(
          x * size.width,
          ground +
              (7 * math.sin(x * 6 + layer * 2) + 4 * math.sin(x * 17 + layer)) *
                  u,
        );
      }
      canvas.drawPath(
        floor
          ..lineTo(size.width, size.height)
          ..close(),
        paint,
      );
      final ferns = Path();
      for (var i = 0; i < 26 * near; i++) {
        final x = random.nextDouble() * size.width;
        for (var blade = -3; blade <= 3; blade++) {
          final l = (12 + 20 * near) * u * (1 - blade.abs() * 0.08);
          final a = -math.pi / 2 + blade * 0.36;
          final tip = Offset(x, ground + 4 * u) + Offset.fromDirection(a, l);
          ferns
            ..moveTo(x - 1.4 * u, ground + 10 * u)
            ..quadraticBezierTo(
              x + blade * 1.5 * u,
              ground - l * 0.6,
              tip.dx,
              tip.dy, //
            )
            ..lineTo(x + 1.4 * u, ground + 10 * u);
        }
      }
      canvas.drawPath(ferns, paint);
      if (layer < 3) {
        final haze = Rect.fromLTRB(
          0,
          ground * 0.62,
          size.width,
          ground + 20 * u,
        );
        canvas.drawRect(
          haze,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x006FA583), Color(0x2E6FA583)],
            ).createShader(haze),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_WoodPainter old) => false;
}

/// A fruit bowl in flat, strong colours. Opaque, and good to bend and print.
class StillLife extends StatelessWidget {
  const StillLife({super.key});

  @override
  Widget build(BuildContext context) => const RepaintBoundary(
    child: CustomPaint(painter: _StillLifePainter(), child: SizedBox.expand()),
  );
}

class _StillLifePainter extends CustomPainter {
  const _StillLifePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas
      ..clipRect(box)
      ..drawRect(
        box,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF6FC6C9), Color(0xFF2E8C9E)],
          ).createShader(box),
      );
    final u = size.shortestSide / 360;
    // Sun through a window.
    canvas
      ..save()
      ..translate(size.width * 0.12, 0)
      ..skew(-0.35, 0);
    for (var i = 0; i < 2; i++) {
      for (var j = 0; j < 2; j++) {
        canvas.drawRect(
          Rect.fromLTWH((90 + i * 74) * u, (24 + j * 84) * u, 64 * u, 74 * u),
          Paint()..color = const Color(0x59FFF3C4),
        );
      }
    }
    canvas.restore();
    final table = size.height * 0.68;
    canvas.drawRect(
      Rect.fromLTRB(0, table, size.width, size.height),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF2B15C), Color(0xFFDE7F3E)],
        ).createShader(Rect.fromLTRB(0, table, size.width, size.height)),
    );
    final c = Offset(size.width / 2, table + 20 * u);
    canvas.drawOval(
      Rect.fromCenter(
        center: c + Offset(34 * u, 42 * u),
        width: 300 * u,
        height: 52 * u,
      ),
      Paint()
        ..color = const Color(0x80822F22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7 * u),
    );
    void fruit(Offset at, double r, Color light, Color main, Color dark) {
      final o = c + at * u;
      final ball = Rect.fromCircle(center: o, radius: r * u);
      canvas
        ..drawOval(
          ball,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(-0.45, -0.5),
              radius: 1.15,
              colors: [light, main, dark],
              stops: const [0, 0.5, 1],
            ).createShader(ball),
        )
        ..drawOval(
          Rect.fromCenter(
            center: o + Offset(-r * 0.4, -r * 0.48) * u,
            width: r * 0.42 * u,
            height: r * 0.26 * u,
          ),
          Paint()..color = const Color(0x8CFFFFFF),
        );
    }

    fruit(
      const Offset(-6, -108),
      47,
      const Color(0xFFFFE27A),
      const Color(0xFFF6B92F),
      const Color(0xFFC46E16),
    ); //
    fruit(
      const Offset(66, -80),
      50,
      const Color(0xFFFF9A6B),
      const Color(0xFFE8432F),
      const Color(0xFF8E1730),
    ); //
    fruit(
      const Offset(-70, -78),
      46,
      const Color(0xFFD7EC7E),
      const Color(0xFF86B737),
      const Color(0xFF3C6E28),
    ); //
    for (var i = 0; i < 9; i++) {
      fruit(
        Offset(-22.0 + (i % 4) * 15 + (i ~/ 4) * 7, -84.0 + (i ~/ 4) * 14),
        11,
        const Color(0xFFB08BE8),
        const Color(0xFF6A3FA8),
        const Color(0xFF331A5C),
      );
    }
    canvas
      ..drawPath(
        Path()
          ..moveTo(c.dx - 4 * u, c.dy - 152 * u)
          ..quadraticBezierTo(
            c.dx + 2 * u,
            c.dy - 176 * u,
            c.dx + 20 * u,
            c.dy - 184 * u, //
          ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5 * u
          ..color = const Color(0xFF5B3A22),
      )
      ..drawPath(
        Path()
          ..moveTo(c.dx, c.dy - 164 * u)
          ..quadraticBezierTo(
            c.dx + 30 * u,
            c.dy - 196 * u,
            c.dx + 58 * u,
            c.dy - 166 * u, //
          )
          ..quadraticBezierTo(
            c.dx + 28 * u,
            c.dy - 150 * u,
            c.dx,
            c.dy - 164 * u, //
          ),
        Paint()..color = const Color(0xFF3E8E4C),
      );
    // The bowl in front of it all.
    final bowl = Path()
      ..moveTo(c.dx - 128 * u, c.dy - 62 * u)
      ..cubicTo(
        c.dx - 118 * u,
        c.dy + 34 * u,
        c.dx - 56 * u,
        c.dy + 46 * u,
        c.dx,
        c.dy + 46 * u,
      ) //
      ..cubicTo(
        c.dx + 56 * u,
        c.dy + 46 * u,
        c.dx + 118 * u,
        c.dy + 34 * u,
        c.dx + 128 * u,
        c.dy - 62 * u,
      ) //
      ..close();
    final area = bowl.getBounds();
    canvas
      ..drawPath(
        bowl,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFFFDF6E6), Color(0xFFE7D4BE), Color(0xFF9C6E74)],
            stops: [0.1, 0.55, 1],
          ).createShader(area),
      )
      ..save()
      ..clipPath(bowl);
    for (var i = 0; i < 9; i++) {
      canvas.drawCircle(
        Offset(area.left + (16 + i * 28) * u, area.top + 30 * u),
        9 * u,
        Paint()..color = const Color(0xFF1F5F8B),
      );
    }
    canvas
      ..drawRect(
        Rect.fromLTWH(area.left, area.top, area.width, 7 * u),
        Paint()..color = const Color(0xFF1F5F8B),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_StillLifePainter old) => false;
}
