part of 'demo_kit.dart';

class _FacePainter extends CustomPainter {
  _FacePainter(this.kind);
  final FaceKind kind;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.shortestSide;
    canvas.translate(size.width / 2, size.height / 2);
    if (kind == FaceKind.love) {
      final heart = Path()
        ..moveTo(0, u * 0.42)
        ..cubicTo(-u * 0.75, -u * 0.05, -u * 0.4, -u * 0.6, 0, -u * 0.2)
        ..cubicTo(u * 0.4, -u * 0.6, u * 0.75, -u * 0.05, 0, u * 0.42)
        ..close();
      canvas
        ..drawPath(heart, Paint()..color = const Color(0xFFF0385C))
        ..drawOval(
          Rect.fromCenter(
            center: Offset(-u * 0.2, -u * 0.17),
            width: u * 0.16,
            height: u * 0.1,
          ),
          Paint()..color = const Color(0x8CFFFFFF),
        );
      return;
    }
    final skin = kind == FaceKind.cross
        ? const Color(0xFFF26B3A)
        : const Color(0xFFFFC83D);
    const dark = Color(0xFF4A2B12);
    final fill = Paint()..color = dark;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.065
      ..strokeCap = StrokeCap.round
      ..color = dark;
    canvas.drawCircle(Offset.zero, u * 0.47, Paint()..color = skin);
    void eyes(double y, double w, double h) {
      for (final x in [-0.17, 0.17]) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(u * x, u * y),
            width: u * w,
            height: u * h,
          ),
          fill,
        );
      }
    }

    switch (kind) {
      case FaceKind.love:
        break;
      case FaceKind.laugh:
        for (final x in [-0.18, 0.18]) {
          canvas.drawPath(
            Path()
              ..moveTo(u * (x - 0.09), -u * 0.05)
              ..quadraticBezierTo(u * x, -u * 0.2, u * (x + 0.09), -u * 0.05),
            line,
          );
        }
        final mouth = Path()
          ..moveTo(-u * 0.27, u * 0.06)
          ..lineTo(u * 0.27, u * 0.06)
          ..cubicTo(
            u * 0.25,
            u * 0.42,
            -u * 0.25,
            u * 0.42,
            -u * 0.27,
            u * 0.06,
          )
          ..close();
        canvas
          ..drawPath(mouth, fill)
          ..save()
          ..clipPath(mouth)
          ..drawCircle(
            Offset(0, u * 0.36),
            u * 0.14,
            Paint()..color = const Color(0xFFF0385C),
          )
          ..restore();
      case FaceKind.wow:
        eyes(-0.1, 0.1, 0.15);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(0, u * 0.2),
            width: u * 0.2,
            height: u * 0.26,
          ),
          fill,
        );
      case FaceKind.sad:
        eyes(-0.03, 0.09, 0.12);
        canvas
          ..drawPath(
            Path()
              ..moveTo(-u * 0.15, u * 0.26)
              ..quadraticBezierTo(0, u * 0.13, u * 0.15, u * 0.26),
            line,
          )
          ..drawPath(
            Path()
              ..moveTo(u * 0.22, u * 0.07)
              ..quadraticBezierTo(u * 0.34, u * 0.24, u * 0.22, u * 0.27)
              ..quadraticBezierTo(u * 0.1, u * 0.24, u * 0.22, u * 0.07),
            Paint()..color = const Color(0xFF4FA8F0),
          );
      case FaceKind.cross:
        eyes(0, 0.09, 0.1);
        canvas
          ..drawLine(
            Offset(-u * 0.28, -u * 0.17),
            Offset(-u * 0.09, -u * 0.09),
            line,
          )
          ..drawLine(
            Offset(u * 0.28, -u * 0.17),
            Offset(u * 0.09, -u * 0.09),
            line,
          )
          ..drawLine(
            Offset(-u * 0.12, u * 0.22),
            Offset(u * 0.12, u * 0.22),
            line,
          );
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) => old.kind != kind;
}

/// Invented books, drawn rather than photographed.
class BookCover extends StatelessWidget {
  const BookCover(this.seed, {super.key, this.radius = 4});
  final int seed;
  final double radius;

  static const titles = [
    'The Salt Road',
    'Nine Lanterns',
    'Low Tide',
    'The Quiet Orchard',
    'Paper Boats',
    'Winter Keys',
    'The Map Room',
    'Small Weather',
  ];

  static const _inks = [
    [0xFF21405B, 0xFFF2C879, 0xFFE4572E],
    [0xFFB23A2E, 0xFFFFE3B0, 0xFF511A2B],
    [0xFF2F7F86, 0xFFF4EBD6, 0xFF123F4B],
    [0xFF54703A, 0xFFF6E7B4, 0xFFD9623B],
    [0xFFE9B44C, 0xFF3B2A4A, 0xFFFFF4DC],
    [0xFF5A4A86, 0xFFF3D6C6, 0xFFEFA35C],
    [0xFFEADBC0, 0xFF7A2E2E, 0xFF2E4A4F],
    [0xFFC96F8B, 0xFFFFF0E6, 0xFF4B2142],
  ];

  static List<Color> inks(int seed) => [
    for (final c in _inks[seed % _inks.length]) Color(c),
  ];

  @override
  Widget build(BuildContext context) {
    final ink = inks(seed);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CustomPaint(
        painter: _CoverPainter(seed % _inks.length, ink),
        child: LayoutBuilder(
          builder: (context, box) => Padding(
            padding: EdgeInsets.all(box.maxWidth * 0.1),
            child: Align(
              alignment: Alignment.topLeft,
              child: Text(
                titles[seed % titles.length],
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontFamily: 'Literata',
                  fontSize: box.maxWidth * 0.155,
                  height: 1.08,
                  letterSpacing: 0,
                  fontWeight: FontWeight.w700,
                  color: ink[1],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CoverPainter extends CustomPainter {
  _CoverPainter(this.kind, this.ink);
  final int kind;
  final List<Color> ink;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final a = Paint()..color = ink[1];
    final b = Paint()..color = ink[2];
    canvas.drawRect(Offset.zero & size, Paint()..color = ink[0]);
    switch (kind) {
      case 0:
        canvas.drawCircle(Offset(w * 0.68, h * 0.55), w * 0.17, b);
        for (var i = 0; i < 4; i++) {
          final y = h * (0.7 + i * 0.085);
          canvas.drawPath(
            Path()
              ..moveTo(0, y)
              ..quadraticBezierTo(w * 0.3, y - h * 0.06, w * 0.55, y)
              ..quadraticBezierTo(w * 0.8, y + h * 0.05, w, y - h * 0.02),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = w * 0.022
              ..color = ink[1],
          );
        }
      case 1:
        for (var i = 0; i < 9; i++) {
          final c = Offset(
            w * (0.24 + 0.26 * (i % 3)),
            h * (0.5 + 0.16 * (i ~/ 3)),
          );
          canvas
            ..drawOval(
              Rect.fromCenter(center: c, width: w * 0.15, height: w * 0.18),
              i == 4 ? a : b,
            )
            ..drawRect(
              Rect.fromCenter(
                center: c - Offset(0, w * 0.11),
                width: w * 0.06,
                height: w * 0.025,
              ),
              a,
            );
        }
      case 2:
        for (var i = 0; i < 5; i++) {
          canvas.drawArc(
            Rect.fromCircle(
              center: Offset(w * 0.5, h),
              radius: w * (0.8 - i * 0.15),
            ),
            math.pi,
            math.pi,
            true,
            i.isEven ? b : a,
          );
        }
      case 3:
        for (var i = 0; i < 3; i++) {
          final x = w * (0.24 + 0.27 * i);
          canvas
            ..drawRect(
              Rect.fromLTWH(x - w * 0.015, h * 0.68, w * 0.03, h * 0.22),
              a,
            )
            ..drawCircle(Offset(x, h * (0.62 - 0.04 * (i % 2))), w * 0.13, a)
            ..drawCircle(Offset(x + w * 0.03, h * 0.61), w * 0.03, b);
        }
      case 4:
        for (var i = 0; i < 3; i++) {
          final x = w * (0.3 + 0.18 * i);
          final y = h * (0.86 - 0.15 * i);
          canvas.drawPath(
            Path()
              ..moveTo(x - w * 0.18, y - h * 0.04)
              ..lineTo(x + w * 0.18, y - h * 0.04)
              ..lineTo(x + w * 0.1, y + h * 0.02)
              ..lineTo(x - w * 0.1, y + h * 0.02)
              ..close()
              ..moveTo(x, y - h * 0.14)
              ..lineTo(x + w * 0.11, y - h * 0.05)
              ..lineTo(x - w * 0.11, y - h * 0.05)
              ..close(),
            i == 1 ? a : b,
          );
        }
      case 5:
        for (var i = 0; i < 4; i++) {
          final x = w * (0.2 + 0.2 * i);
          canvas
            ..drawCircle(
              Offset(x, h * 0.55),
              w * 0.065,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = w * 0.035
                ..color = i == 2 ? ink[2] : ink[1],
            )
            ..drawRect(
              Rect.fromLTWH(x - w * 0.016, h * 0.6, w * 0.032, h * 0.26),
              i == 2 ? b : a,
            )
            ..drawRect(
              Rect.fromLTWH(x, h * (0.76 + 0.02 * i), w * 0.065, h * 0.022),
              i == 2 ? b : a,
            );
        }
      case 6:
        for (var i = 0; i < 4; i++) {
          for (var j = 0; j < 4; j++) {
            if ((i * 3 + j * 5) % 4 == 0) continue;
            canvas.drawRect(
              Rect.fromLTWH(
                w * (0.1 + 0.2 * i),
                h * (0.42 + 0.13 * j),
                w * 0.18,
                h * 0.115,
              ),
              (i + j).isEven ? a : b,
            );
          }
        }
      default:
        canvas
          ..drawCircle(Offset(w * 0.38, h * 0.62), w * 0.16, a)
          ..drawCircle(Offset(w * 0.6, h * 0.58), w * 0.2, a)
          ..drawRRect(
            RRect.fromLTRBR(
              w * 0.2,
              h * 0.6,
              w * 0.84,
              h * 0.72,
              Radius.circular(w * 0.1),
            ),
            a,
          );
        for (var i = 0; i < 4; i++) {
          canvas.drawRect(
            Rect.fromLTWH(
              w * (0.28 + 0.15 * i),
              h * (0.77 + 0.03 * (i % 2)),
              w * 0.02,
              h * 0.09,
            ),
            b,
          );
        }
    }
    // Hinge of the binding.
    canvas.drawRect(
      Rect.fromLTWH(w * 0.045, 0, w * 0.012, h),
      Paint()..color = Colors.black.withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(_CoverPainter old) => old.kind != kind;
}

/// Prose written for the demos.
abstract final class Prose {
  static const orchard =
      'The orchard kept its own hours. By the time the gate had stopped '
      'swinging, the light was already leaving the lower rows, and Ines could '
      'hear pears letting go one after another in the dark.';

  static const pages = [
    'The road ran along the salt pans, white on both sides, so that walking it '
        'felt like crossing a page nobody had written on yet.\n\nTomas counted '
        'the marker stones out loud. At the ninth he stopped, because the ninth '
        'was not where he had left it.',
    'Somebody had moved it a few steps toward the sea. The hollow where it used '
        'to stand was still damp.\n\nHe set down his bag and listened. The wind '
        'had dropped, and a long way off a bell was ringing without any hurry.',
    'By evening he had found three more. Each stood a little closer to the '
        'water than the map allowed.\n\nIt was not theft, he decided. It was '
        'more like someone turning down the corner of a page to find their '
        'place again.',
    'So he turned round and walked them back, one stone at a time, and slept in '
        'the hut with the door open.\n\nIn the morning the ninth stone was wet '
        'again.',
  ];

  static TextStyle style(BuildContext context, [double size = 17]) => TextStyle(
    fontFamily: 'Literata',
    fontSize: size,
    height: 1.5,
    color: Theme.of(context).colorScheme.onSurface,
  );
}

/// Colour schemes for the motion graphics. The last colour is the ground.
enum Tone {
  sunset([
    Color(0xFFE5502B),
    Color(0xFFF2B53C),
    Color(0xFFF6EBD3),
    Color(0xFF17305C),
  ]),
  garden([
    Color(0xFF2F7D5B),
    Color(0xFFF4C95D),
    Color(0xFFF7F0DC),
    Color(0xFF16302B),
  ]),
  berry([
    Color(0xFFD13A6B),
    Color(0xFFF7A48B),
    Color(0xFFFBEDE4),
    Color(0xFF3A1838),
  ]),
  sea([
    Color(0xFF1E7FA6),
    Color(0xFF8AD1C2),
    Color(0xFFF1F3E4),
    Color(0xFF0E2A3F),
  ]);

  const Tone(this.colors);
  final List<Color> colors;

  Color get main => colors[0];
  Color get second => colors[1];
  Color get pale => colors[2];
  Color get ground => colors[3];
}

/// Dart source of a colour.
String hex(Color c) =>
    'Color(0x${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()})';

/// A pond seen from above, with carp circling under the lily pads.
