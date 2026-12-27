part of 'content_resolve.dart';

class _LeftWipeClipper extends CustomClipper<Rect> {
  const _LeftWipeClipper({required this.progress, required this.pad});

  final double progress;
  final double pad;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTRB(
      -pad,
      -pad,
      -pad + progress * (size.width + pad * 2),
      size.height + pad,
    );
  }

  @override
  bool shouldReclip(_LeftWipeClipper oldClipper) =>
      oldClipper.progress != progress || oldClipper.pad != pad;
}

class _ResolveBar {
  const _ResolveBar({
    required this.key,
    required this.piece,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.r,
    required this.p0,
    required this.p1,
  });

  final String key;
  final int piece;
  final double x;
  final double y;
  final double w;
  final double h;
  final double r;
  final double p0;
  final double p1;

  @override
  bool operator ==(Object other) {
    return other is _ResolveBar &&
        other.key == key &&
        other.piece == piece &&
        other.x == x &&
        other.y == y &&
        other.w == w &&
        other.h == h &&
        other.r == r &&
        other.p0 == p0 &&
        other.p1 == p1;
  }

  @override
  int get hashCode => Object.hash(key, piece, x, y, w, h, r, p0, p1);
}

class _LineBox {
  _LineBox({
    required this.l,
    required this.r,
    required this.m,
    required this.h,
  });

  double l;
  double r;
  final double m;
  double h;
}

class _ResolveBarsPainter extends CustomPainter {
  const _ResolveBarsPainter({
    required this.bars,
    required this.phase,
    required this.elapsedMs,
    required this.wipeMs,
    required this.delays,
    required this.shimmerT,
    required this.contentWidth,
    required this.reduce,
    required this.isDark,
    required this.fg,
    required this.barOpacity,
    required this.lightHalfWidth,
    required this.lightPad,
  });

  final List<_ResolveBar> bars;
  final _ResolvePhase phase;
  final double elapsedMs;
  final double wipeMs;
  final List<double> delays;
  final double shimmerT;
  final double contentWidth;
  final bool reduce;
  final bool isDark;
  final Color fg;
  final double barOpacity;
  final double lightHalfWidth;
  final double lightPad;

  static const Color _violetLight = Color(0xFF7C6CF0);
  static const Color _violetDark = Color(0xFFB9AFFF);

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || barOpacity <= 0) return;
    final baseAlpha = (0.08 * barOpacity).clamp(0.0, 1.0).toDouble();
    final shimmerAlpha = (0.07 * barOpacity).clamp(0.0, 1.0).toDouble();
    final violet = isDark ? _violetDark : _violetLight;
    final violetStrong = isDark ? 0.60 : 0.55;
    final violetMid = isDark ? 0.20 : 0.18;
    for (final b in bars) {
      final delay = b.piece >= 0 && b.piece < delays.length
          ? delays[b.piece]
          : 0.0;
      final local = elapsedMs - delay;
      final progress = phase == _ResolvePhase.resolving && wipeMs > 0
          ? (local / wipeMs).clamp(0.0, 1.0).toDouble()
          : 0.0;
      var clipLeft = 0.0;
      if (phase == _ResolvePhase.resolving && wipeMs > 0) {
        final p0 = b.p0;
        final p1 = math.max(b.p0, b.p1);
        if (progress >= p1) {
          clipLeft = b.w;
        } else if (progress > p0 && p1 > p0) {
          clipLeft = b.w * ((progress - p0) / (p1 - p0));
        }
      }
      final visibleWidth = b.w - clipLeft;
      if (visibleWidth > 0) {
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(b.x + clipLeft, b.y, visibleWidth, b.h));
        final rrect = RRect.fromRectAndRadius(
          Rect.fromLTWH(b.x, b.y, b.w, b.h),
          Radius.circular(b.r),
        );
        canvas.drawRRect(
          rrect,
          Paint()..color = fg.withValues(alpha: baseAlpha),
        );
        if (!reduce && shimmerAlpha > 0) {
          final centerGlobal = contentWidth * (2 * shimmerT - 0.5);
          final centerLocal = centerGlobal - b.x;
          final shaderRect = Rect.fromCenter(
            center: Offset(centerLocal, b.h / 2),
            width: contentWidth * 3,
            height: b.h,
          );
          final shimmer = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[
              fg.withValues(alpha: 0),
              fg.withValues(alpha: shimmerAlpha),
              fg.withValues(alpha: 0),
            ],
            stops: const <double>[0.42, 0.5, 0.58],
          );
          canvas.drawRRect(
            rrect,
            Paint()..shader = shimmer.createShader(shaderRect),
          );
        }
        canvas.restore();
      }
      if (phase != _ResolvePhase.resolving || reduce || wipeMs <= 0) continue;
      if (local < 0) continue;
      final p0 = b.p0;
      final p1 = math.max(b.p0, b.p1);
      final times = <double>[0, p0, p1, 1];
      final lightOpacity = _sampleKeyframes(progress, times, const <double>[
        0,
        1,
        1,
        0,
      ]);
      if (lightOpacity <= 0) continue;
      final travel = _sampleKeyframes(progress, times, <double>[
        -lightHalfWidth,
        -lightHalfWidth,
        b.w - lightHalfWidth,
        b.w - lightHalfWidth,
      ]);
      final lightRect = Rect.fromLTWH(
        b.x + travel,
        b.y - lightPad,
        lightHalfWidth * 2,
        b.h + lightPad * 2,
      );
      final radial = RadialGradient(
        colors: <Color>[
          violet.withValues(alpha: violetStrong * lightOpacity),
          violet.withValues(alpha: violetMid * lightOpacity),
          violet.withValues(alpha: 0),
        ],
        stops: const <double>[0, 0.55, 1],
      );
      final paint = Paint()
        ..shader = radial.createShader(lightRect)
        ..maskFilter = ui.MaskFilter.blur(
          ui.BlurStyle.normal,
          math.max(0.5, scaleW(1)),
        );
      canvas.drawRect(lightRect, paint);
    }
  }

  double _sampleKeyframes(double t, List<double> times, List<double> values) {
    if (t <= times.first) return values.first;
    for (var i = 1; i < times.length; i++) {
      if (t <= times[i]) {
        final span = times[i] - times[i - 1];
        if (span <= 0) return values[i];
        final f = ((t - times[i - 1]) / span).clamp(0.0, 1.0);
        return values[i - 1] + (values[i] - values[i - 1]) * f;
      }
    }
    return values.last;
  }

  @override
  bool shouldRepaint(covariant _ResolveBarsPainter oldDelegate) {
    return true;
  }
}

List<int> _resolveRanks(int n, ContentResolveOrder order, int seed) {
  final indices = List<int>.generate(n, (i) => i);
  if (order != ContentResolveOrder.random) return indices;
  final shuffled = List<int>.of(indices);
  var state = seed & 0x7fffffff;
  if (state == 0) state = 1;
  double next() {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    return state / 0x80000000;
  }

  for (var i = n - 1; i > 0; i--) {
    final j = (next() * (i + 1)).floor();
    final tmp = shuffled[i];
    shuffled[i] = shuffled[j];
    shuffled[j] = tmp;
  }
  final ranks = List<int>.filled(n, 0);
  for (var rank = 0; rank < shuffled.length; rank++) {
    ranks[shuffled[rank]] = rank;
  }
  return ranks;
}
