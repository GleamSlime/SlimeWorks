import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.dimension;

const _routes = [
  GlobeRoute(
    fromLatitude: 42,
    fromLongitude: -30,
    toLatitude: 8,
    toLongitude: 48,
  ),
  GlobeRoute(
    fromLatitude: -18,
    fromLongitude: 10,
    toLatitude: 36,
    toLongitude: 84,
  ),
  GlobeRoute(
    fromLatitude: 52,
    fromLongitude: 130,
    toLatitude: -8,
    toLongitude: 196,
  ),
  GlobeRoute(
    fromLatitude: 14,
    fromLongitude: -110,
    toLatitude: 48,
    toLongitude: -42,
  ),
];

final List<MotionEntry> dimensionEntries = [
  MotionEntry(
    id: 'dot-globe',
    name: 'Dot globe',
    component: 'DotGlobe',
    file: 'dot_globe',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A globe of evenly spaced dots with journeys arcing over it. Flick it and it keeps spinning.',
    approach: 'Dots follow a Fibonacci spiral, which spaces them evenly with no crowding at the poles. They are projected with real perspective, far side first. Arcs take the shortest way over the sphere, lifted in the middle, and vanish exactly where the globe hides them.',
    apis: [
      'Canvas.drawRawAtlas',
      'GestureDetector',
      'Ticker',
      'RadialGradient',
    ],
    performance: 'All dots are two draw calls, whatever their number. Without spin and routes the clock stops once it has settled.',
    accessibility: 'Announced as an image: describe your data in semanticLabel. With reduced motion it only turns with the finger.',
    keywords: [
      'world',
      'planet',
      'earth',
      'map',
      'sphere',
      'routes',
      'network',
    ],
    hint: 'Spin the globe',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('dots', 'Dots', 2600, min: 600, max: 5000),
      RangeKnob('spin', 'Idle spin', 0.22, min: 0, max: 1.5, decimals: 2),
      ColorKnob('land', 'Land', Color(0xFF2B50E0)),
      ColorKnob('route', 'Routes', Color(0xFFE8552D)),
    ],
    demo: (context, k) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return Padding(
        padding: const EdgeInsets.all(12),
        child: DotGlobe(
          routes: _routes,
          dots: k.number('dots').round(),
          idleSpin: k.number('spin'),
          landColor: dark
              ? Color.lerp(k.color('land'), Colors.white, 0.35)!
              : k.color('land'),
          seaColor: dark ? const Color(0xFF4B5A8C) : const Color(0xFFB0BCE0),
          routeColor: k.color('route'),
        ),
      );
    },
    code: (k) =>
        '''
DotGlobe(
  routes: const [
    GlobeRoute(
      fromLatitude: 51.5,
      fromLongitude: -0.1,
      toLatitude: 27.7,
      toLongitude: 85.3,
    ),
  ],
  dots: ${k.numCode('dots')},
  idleSpin: ${k.numCode('spin', 2)},
  landColor: ${k.colorCode('land')},
  routeColor: ${k.colorCode('route')},
)''',
    script: (s) async {
      await s.wait(2400);
      await s.drag(
        DotGlobe,
        const Offset(-150, -16),
        at: const Alignment(0.35, 0.1),
        ms: 380,
        flick: true,
      );
      await s.wait(3600);
    },
  ),
  MotionEntry(
    id: 'knot-ribbon',
    name: 'Knot',
    component: 'KnotRibbon',
    file: 'knot_ribbon',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A glossy tube tied into a mathematical knot. Ask for a different knot and it retraces itself.',
    approach: 'The tube follows a torus knot. A frame carried along the curve keeps it from twisting. Each corner is lit with a soft and a sharp highlight, faces turned away are dropped and the rest are drawn from back to front as one mesh.',
    apis: ['Canvas.drawVertices', 'Vertices.raw', 'GestureDetector', 'Ticker'],
    performance: '4,160 corners are lit on the CPU each frame. One or two on screen is fine, a list of them is not. Without idle spin it stops when settled.',
    accessibility: 'Decorative unless labelled. With reduced motion it only turns with the finger and changes knot at once.',
    keywords: ['torus', 'tube', '3d', 'loop', 'abstract', 'glossy', 'infinity'],
    hint: 'Turn it, or tie another',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob('tone', 'Colours', Tone.values, Tone.sunset),
      RangeKnob(
        'thickness',
        'Thickness',
        0.3,
        min: 0.08,
        max: 0.4,
        decimals: 2,
      ),
      RangeKnob('gloss', 'Gloss', 0.8, min: 0, max: 1, decimals: 2),
      RangeKnob('spin', 'Idle spin', 0.5, min: 0, max: 2, decimals: 1),
    ],
    state: 'bool _tight = false;',
    demo: (context, k) {
      final tone = k.choice<Tone>('tone');
      const kinds = [(2, 3), (3, 2), (2, 5), (3, 4)];
      return Hold<int>(
        0,
        (context, i, set) => Stack(
          children: [
            Positioned.fill(
              top: 8,
              bottom: 52,
              child: KnotRibbon(
                windings: kinds[i % 4].$1,
                loops: kinds[i % 4].$2,
                thickness: k.number('thickness'),
                gloss: k.number('gloss'),
                idleSpin: k.number('spin'),
                colors: [
                  Color.lerp(tone.ground, tone.main, 0.12)!,
                  tone.main,
                  tone.second,
                ],
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextButton(
                  onPressed: () => set(i + 1),
                  child: const Text('Tie another'),
                ),
              ),
            ),
          ],
        ),
      );
    },
    code: (k) {
      final tone = k.choice<Tone>('tone');
      return '''
GestureDetector(
  onDoubleTap: () => setState(() => _tight = !_tight),
  child: KnotRibbon(
    windings: 2,
    loops: _tight ? 5 : 3,
    thickness: ${k.numCode('thickness', 2)},
    gloss: ${k.numCode('gloss', 2)},
    idleSpin: ${k.numCode('spin', 1)},
    colors: const [${hex(tone.ground)}, ${hex(tone.main)}, ${hex(tone.second)}],
  ),
)''';
    },
    script: (s) async {
      await s.wait(1500);
      await s.tap('Tie another');
      await s.wait(2200);
      await s.drag(
        KnotRibbon,
        const Offset(120, 40),
        at: const Alignment(-0.3, 0),
        ms: 400,
        flick: true,
      );
      await s.wait(1300);
      await s.tap('Tie another');
      await s.wait(2400);
    },
  ),
  MotionEntry(
    id: 'block-field',
    name: 'Block field',
    component: 'BlockField',
    file: 'block_field',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Blocks seen from a corner heave like the sea. Tap to drop something in and watch the ring run out.',
    approach: 'Three slow waves set the height of every block, and each tap adds a ring that spreads and dies. Height also picks the colour of the top; the sides are darker shades of it that sink into shadow. The tap is turned back into a place on the ground by undoing the projection.',
    apis: ['Canvas.drawVertices', 'Vertices.raw', 'Ticker', 'Listener'],
    performance: 'One mesh with six triangles per block, already in the right order, so nothing is sorted. The clock stops when speed is zero and the rings are gone.',
    accessibility: 'Decorative. With reduced motion the swell stands still.',
    keywords: ['isometric', 'cubes', 'wave', 'grid', 'terrain', '3d', 'ripple'],
    hint: 'Tap the field',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('blocks', 'Blocks', 18, min: 5, max: 26),
      RangeKnob('height', 'Swell', 0.9, min: 0, max: 1.8, decimals: 1),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 3, decimals: 1),
      RangeKnob('gap', 'Gap', 0.1, min: 0, max: 0.5, decimals: 2),
      RangeKnob('zoom', 'Zoom', 1.75, min: 0.6, max: 3, decimals: 2),
    ],
    demo: (context, k) => BlockField(
      blocks: k.number('blocks').round(),
      height: k.number('height'),
      speed: k.number('speed'),
      gap: k.number('gap'),
      zoom: k.number('zoom'),
    ),
    code: (k) =>
        '''
BlockField(
  blocks: ${k.numCode('blocks')},
  height: ${k.numCode('height', 1)},
  speed: ${k.numCode('speed', 1)},
  gap: ${k.numCode('gap', 2)},
  zoom: ${k.numCode('zoom', 2)},
)''',
    script: (s) async {
      await s.wait(1300);
      await s.tap(BlockField, at: const Alignment(-0.1, 0));
      await s.wait(1900);
      await s.tap(BlockField, at: const Alignment(0.4, 0.2));
      await s.wait(2900);
    },
  ),
];
