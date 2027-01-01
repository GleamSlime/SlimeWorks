import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.digital;

final List<MotionEntry> digitalEntries = [
  MotionEntry(
    id: 'crt-screen',
    name: 'Old television',
    component: 'CrtScreen',
    file: 'crt_screen',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Puts any screen on curved glass with scan lines and stray colour. Switched off, the picture collapses to a dot.',
    approach: 'The position is bent before the picture is read, so everything lies on the bulge. Red and blue miss each other towards the corners, bright parts bleed, and scan lines swell where the picture is bright. Switching off squeezes the picture to a line, then a point, and it gets brighter as it shrinks.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'Ticker'],
    performance: 'One shader pass with eleven reads of the picture per pixel, for as long as it is on. Set live only when the child moves, as it is then captured every frame. Without shaders, a flat picture with scan lines is drawn.',
    accessibility: 'Fine text suffers: use it for display type and pictures. Grain is faint and nothing flashes. With reduced motion the picture is still and switches at once.',
    keywords: [
      'retro',
      'tv',
      'scanlines',
      'arcade',
      'shader',
      'monitor',
      'power',
    ],
    hint: 'Switch it off and on',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('curve', 'Bulge', 1, min: 0, max: 2, decimals: 1),
      RangeKnob('lines', 'Scan lines', 0.55, min: 0, max: 1, decimals: 2),
      RangeKnob('pitch', 'Line distance', 3, min: 2, max: 8, unit: ' px'),
      RangeKnob('fringe', 'Stray colour', 1, min: 0, max: 4, decimals: 1),
      RangeKnob('glow', 'Glow', 0.8, min: 0, max: 2, decimals: 1),
    ],
    state: 'bool _on = true;',
    demo: (context, k) => Hold<bool>(
      true,
      (context, on, set) => Column(
        children: [
          Expanded(
            child: CrtScreen(
              on: on,
              curve: k.number('curve'),
              scanLines: k.number('lines'),
              linePitch: k.number('pitch'),
              fringe: k.number('fringe'),
              glow: k.number('glow'),
              child: const _TestCard(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: TextButton(
              onPressed: () => set(!on),
              child: Text(on ? 'Switch off' : 'Switch on'),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _on = !_on),
  child: CrtScreen(
    on: _on,
    curve: ${k.numCode('curve', 1)},
    scanLines: ${k.numCode('lines', 2)},
    linePitch: ${k.numCode('pitch')},
    fringe: ${k.numCode('fringe', 1)},
    glow: ${k.numCode('glow', 1)},
    child: const ColoredBox(
      color: Color(0xFF241A4A),
      child: Center(
        child: Text('PRESS START', style: TextStyle(fontSize: 34)),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.tap('Switch off');
      await s.wait(1300);
      await s.tap('Switch on');
      await s.wait(2200);
    },
  ),
  MotionEntry(
    id: 'halftone-picture',
    name: 'Halftone print',
    component: 'HalftonePicture',
    file: 'halftone_picture',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A picture breaks up into dots of four inks, like an old comic. Hold a glass over it to see the original.',
    approach: 'The picture is split into cyan, magenta, yellow and black. Each ink has its own screen at the angle printers use, with dots as large as that spot needs, and the plates miss each other a little. Inks are multiplied onto the paper, slightly impure, as real ones are.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'Listener', 'Ticker'],
    performance: 'One shader pass with 17 reads per pixel, painted only while something changes. A finished print costs nothing. Without shaders the picture is tinted like paper.',
    accessibility: 'The child keeps its semantics. With reduced motion the print appears at once and the glass follows the finger directly.',
    keywords: ['comic', 'cmyk', 'dots', 'print', 'pop art', 'shader', 'loupe'],
    hint: 'Hold a finger on the picture',
    fullBleed: true,
    knobs: const [
      SwitchKnob('printed', 'Printed', initial: true),
      RangeKnob('dot', 'Dot distance', 7, min: 4, max: 20, unit: ' px'),
      RangeKnob(
        'slip',
        'Plate slip',
        0.8,
        min: 0,
        max: 4,
        unit: ' px',
        decimals: 1,
      ),
      RangeKnob('lens', 'Glass', 62, min: 0, max: 120, unit: ' px'),
      ColorKnob('paper', 'Paper', Color(0xFFF7EFDC)),
    ],
    state: 'bool _printed = true;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, plain, set) => Stack(
        fit: StackFit.expand,
        children: [
          HalftonePicture(
            printed: k.flag('printed') != plain,
            dot: k.number('dot'),
            slip: k.number('slip'),
            lens: k.number('lens'),
            paper: k.color('paper'),
            child: const StillLife(),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF1D1A24),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                ),
                onPressed: () => set(!plain),
                child: Text(
                  k.flag('printed') != plain ? 'Show original' : 'Print it',
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onDoubleTap: () => setState(() => _printed = !_printed),
  child: HalftonePicture(
    printed: _printed,
    dot: ${k.numCode('dot')},
    slip: ${k.numCode('slip', 1)},
    lens: ${k.numCode('lens')},
    paper: ${k.colorCode('paper')},
    child: const ColoredBox(color: Color(0xFFE8432F)),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.path(
        HalftonePicture,
        const [Offset(110, 10), Offset(140, 110), Offset(20, 120)],
        at: const Alignment(-0.45, -0.25),
        ms: 620,
        settle: 200,
      );
      await s.wait(400);
      await s.tap('Show original');
      await s.wait(1500);
      await s.tap('Print it');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'kaleidoscope',
    name: 'Kaleidoscope',
    component: 'Kaleidoscope',
    file: 'kaleidoscope',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Any picture becomes a turning rosette of mirrored pieces. Drag to turn the tube.',
    approach: 'Every point is folded back into one wedge between two mirrors, and a third mirror repeats the pattern outwards. The picture behind turns and wanders by itself, so the figure never quite repeats. Mirrors are slightly uneven, which makes the facets visible.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'GestureDetector'],
    performance: 'One read of the picture per pixel, at any number of mirrors. Runs while visible unless speed is zero. Without shaders the wedges are drawn one by one.',
    accessibility: 'Decorative. Exclude the child from semantics if it says nothing. With reduced motion it only turns with the finger.',
    keywords: ['mandala', 'mirror', 'symmetry', 'pattern', 'shader', 'rosette'],
    hint: 'Turn the tube',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('sides', 'Mirrors', 6, min: 2, max: 14),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 4, decimals: 1),
      RangeKnob('zoom', 'Zoom', 1.1, min: 0.6, max: 3, decimals: 1),
      RangeKnob('facets', 'Facets', 0.6, min: 0, max: 1, decimals: 2),
    ],
    demo: (context, k) => Kaleidoscope(
      sides: k.number('sides').round(),
      speed: k.number('speed'),
      zoom: k.number('zoom'),
      facets: k.number('facets'),
      child: const ExcludeSemantics(child: StillLife()),
    ),
    code: (k) =>
        '''
Kaleidoscope(
  sides: ${k.numCode('sides')},
  speed: ${k.numCode('speed', 1)},
  zoom: ${k.numCode('zoom', 1)},
  facets: ${k.numCode('facets', 2)},
  child: const DecoratedBox(
    decoration: BoxDecoration(
      gradient: SweepGradient(
        colors: [Color(0xFFE8432F), Color(0xFFF6B92F), Color(0xFF2E8C9E)],
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.drag(
        Kaleidoscope,
        const Offset(150, 40),
        at: const Alignment(-0.4, 0),
        ms: 420,
        flick: true,
      );
      await s.wait(2300);
    },
  ),
  MotionEntry(
    id: 'glitch-burst',
    name: 'Glitch burst',
    component: 'GlitchBurst',
    file: 'glitch_burst',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The signal slips: bands tear, colours split and blocks go astray, then everything locks back into place.',
    approach: 'The picture is captured once and put back together from bands, drawn three times in red, green and blue. Torn bands wrap round, so there is never a gap. Faults hold for 70 milliseconds, as a bad signal does, and arrive in one hard shock and a smaller second one.',
    apis: ['OffsetLayer.toImageSync', 'Canvas.saveLayer', 'BlendMode.plus'],
    performance: 'About ninety image draws in three layers per frame during a burst of under a second. Nothing at rest. No shader.',
    accessibility: 'It moves the picture and never flashes it, but keep bursts rare. With reduced motion nothing happens, so do not let it be the only sign of an error.',
    keywords: ['error', 'rgb split', 'cyber', 'tear', 'distortion', 'noise'],
    hint: 'Tap to disturb the signal',
    fullBleed: true,
    knobs: const [
      RangeKnob('intensity', 'Strength', 1, min: 0.1, max: 2, decimals: 1),
      RangeKnob('split', 'Colour split', 10, min: 0, max: 30, unit: ' px'),
      RangeKnob('bands', 'Bands', 14, min: 4, max: 40),
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2500),
    ],
    state: 'int _faults = 0;',
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => Semantics(
        button: true,
        label: 'Disturb the signal',
        child: GestureDetector(
          onTap: () => set(i + 1),
          child: GlitchBurst(
            trigger: i,
            intensity: k.number('intensity'),
            split: k.number('split'),
            bands: k.number('bands').round(),
            duration: k.ms('duration'),
            child: const _Poster(),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _faults++),
  child: GlitchBurst(
    trigger: _faults,
    intensity: ${k.numCode('intensity', 1)},
    split: ${k.numCode('split')},
    bands: ${k.numCode('bands')},
    duration: ${k.msCode('duration')},
    child: const ColoredBox(
      color: Color(0xFF17141F),
      child: Center(
        child: Text('SIGNAL', style: TextStyle(fontSize: 60)),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(700);
      await s.tap(const Offset(180, 200));
      await s.wait(1700);
      await s.tap(const Offset(180, 200));
      await s.wait(1700);
    },
  ),
];

class _TestCard extends StatelessWidget {
  const _TestCard();

  @override
  Widget build(BuildContext context) => const RepaintBoundary(
    child: CustomPaint(painter: _TestCardPainter(), child: SizedBox.expand()),
  );
}

/// A late-night programme: a car on a road under a striped sun.
class _TestCardPainter extends CustomPainter {
  const _TestCardPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final u = size.shortestSide / 330;
    final horizon = size.height * 0.62;
    canvas
      ..clipRect(box)
      ..drawRect(
        box,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1B1452), Color(0xFF7A2A86), Color(0xFFF2676B)],
            stops: [0, 0.4, 0.62],
          ).createShader(box),
      );
    final sun = Rect.fromCircle(
      center: Offset(size.width / 2, horizon - 40 * u),
      radius: 92 * u,
    );
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, horizon))
      ..drawOval(
        sun,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFE27A), Color(0xFFFF8A5B)],
          ).createShader(sun),
      );
    for (var i = 0; i < 5; i++) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          sun.top + (92 + i * 17) * u,
          size.width,
          (2.5 + i * 2) * u,
        ),
        Paint()..color = const Color(0xFFD9566F),
      );
    }
    canvas.restore();
    final hills = Path()..moveTo(0, horizon);
    for (var i = 0; i <= 12; i++) {
      final x = i / 12;
      final d = (x - 0.5).abs() * 2;
      hills.lineTo(
        x * size.width,
        horizon - (i.isEven ? 0.35 : 1) * (14 + 58 * d) * u,
      );
    }
    canvas
      ..drawPath(
        hills
          ..lineTo(size.width, horizon)
          ..close(),
        Paint()..color = const Color(0xFF3B1D63),
      )
      ..drawRect(
        Rect.fromLTRB(0, horizon, size.width, size.height),
        Paint()..color = const Color(0xFF1C1140),
      );
    final wire = Paint()
      ..color = const Color(0xFF5FE3E0)
      ..strokeWidth = 1.6 * u;
    for (var i = -9; i <= 9; i++) {
      canvas.drawLine(
        Offset(size.width / 2 + i * 14 * u, horizon),
        Offset(size.width / 2 + i * 92 * u, size.height),
        wire,
      );
    }
    for (var i = 0; i < 7; i++) {
      final y = horizon + (size.height - horizon) * i * i / 38;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), wire);
    }
    final title = TextPainter(
      text: TextSpan(
        text: 'NIGHT DRIVE',
        style: TextStyle(
          fontFamily: Fonts.text,
          fontWeight: FontWeight.w900,
          fontSize: 42 * u,
          letterSpacing: -1,
          color: const Color(0xFFFFF4DC),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    title
      ..paint(
        canvas,
        Offset((size.width - title.width) / 2, size.height * 0.12),
      )
      ..dispose();
  }

  @override
  bool shouldRepaint(_TestCardPainter old) => false;
}

class _Poster extends StatelessWidget {
  const _Poster();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFF14131A),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(26, 24, 26, 118),
          child: ClipOval(child: Scenery(2)),
        ),
        Align(
          alignment: Alignment(0, 0.86),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'STATIC',
              style: TextStyle(
                fontFamily: Fonts.text,
                fontSize: 92,
                height: 1,
                letterSpacing: -4,
                fontWeight: FontWeight.w900,
                color: Color(0xFFF7F1E4),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
